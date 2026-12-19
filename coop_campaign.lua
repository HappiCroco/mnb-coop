-- =============================================================================
-- CO-OP CAMPAIGN
-- Every player has their own co-op save on their own PC: the game's campaign on
-- a SEPARATE profile (own XP, ranks, career, squad). The player's real campaign is
-- never read or written while it runs.
--
-- How: while co-op is active, every love.filesystem call that names one of the
-- game's save files goes to the co-op's saves instead (coop_store.lua: one file,
-- which QuarterMaster keeps per save slot and backs up with it). The game's own code
-- then loads and saves the co-op profile without knowing it.
--   enter(): keep the real `player` in memory, switch the redirect on, load the
--            co-op profile (or make a new one with fresh rookies), and show the
--            game's main menu on it (Career, Squad, Campaign...).
--   exit():  save the co-op profile, switch the redirect off, put the real
--            `player` back. Happens on Back from the Multiplayer lobby, and on quit.
-- Settings (volume, fullscreen, particles...) live in the profile too, so they're
-- copied into the co-op profile on enter and back to the real one on exit.
--
-- ROSTERS (DESIGN.md "Own rosters"):
-- squad slots 1..6 of a player's co-op profile ARE that player's roster. On the
-- Squad screen it can be sorted (right-drag a card onto another). The soldiers a
-- player brings to a mission are the top of that order: PRIORITY below, top row
-- first, as many as their share of the 6 (solo 6, duo 3, trio 2).
--   clients send their top soldiers to the host ("roster"), kept up to date;
--   the host builds the mission squad from everyone's (arrangeSquad);
--   after the mission the host sends each player their soldiers back ("results"),
--   and soldiers who stayed home get half the average XP the fielded ones gained.
-- A soldier who falls is gone for good, whoever's he is and however the mission ends (1.6.0):
-- the host tells his player the moment he dies ("kia"), and his place on the roster goes to a
-- recruit. Every soldier has a coopUid; what comes back from a mission is matched by it, never by
-- the place on the roster alone.
-- A player who leaves mid-mission: their soldiers pull out, and nothing that happens to the
-- living ones counts (no results are sent back).
-- =============================================================================
local campaign = {}
local store = require("includes/mods/mnb_coop/coop_store")
local ops = require("includes/mods/mnb_coop/coop_operations") -- sectors and difficulties

campaign.store = store
campaign.active = false
campaign.profile = nil -- the co-op profile table while active (even while `player` is a battle mirror)
-- While a teammate's campaign is played on this machine (THE GAME HOST, further down): who he is
-- { id, name }, and this player's own co-op profile, which waits here.
campaign.guest, campaign.own = nil, nil
-- co-op Classic's own profile (section further down); its redirect shares the machinery below
campaign.classic = { active = false }

-- the game's save file -> the co-op save that stands in for it (coop_store.lua). The campaign
-- and Classic share them, as the game's own do: one co-op career shows both.
local REDIRECT = { ["saveMNB3.lua"] = "campaign", ["backUp.lua"] = "backup", ["saveMNB2.lua"] = "classic" }

local fs = love.filesystem
local realFs = {}
for _, name in ipairs({ "write", "load", "getInfo", "read", "remove", "exists", "append", "newFile", "lines", "newFileData" }) do
    if type(fs[name]) == "function" then realFs[name] = fs[name] end
end

-- The co-op save the game's `path` means right now, or nil (then it is the file itself).
local function partFor(path)
    if not (campaign.active or campaign.classic.active) or type(path) ~= "string" then return nil end
    local part = REDIRECT[path]
    -- (a teammate's campaign being played here: never into this player's own save)
    if campaign.guest and (part == "campaign" or part == "backup") then return "guest" end
    return part
end

-- QuarterMaster tells mods (QM.Events) about the game's saves from its own load and write;
-- the co-op ones don't pass there, so they are told here.
local function tellQm(what, path)
    local qm = rawget(_G, "QM")
    local events = type(qm) == "table" and qm.Events
    if type(events) == "table" and type(events[what]) == "function" then pcall(events[what], path) end
end

local function plain(data, size)
    if type(data) ~= "string" then data = data:getString() end
    return size and data:sub(1, size) or data
end

-- What each file function does for a co-op save.
local COOP_FS = {
    write = function(part, path, data, size)
        local ok, err = store.set(part, plain(data, size))
        if ok then tellQm("saved", path) end
        return ok, err
    end,
    append = function(part, _, data, size) return store.set(part, (store.get(part) or "") .. plain(data, size)) end,
    load = function(part, path)
        local text = store.get(part)
        if not text then return nil, path .. ": no co-op save" end
        local chunk, err = loadstring(text, "@coop/" .. path)
        if chunk then tellQm("loading", path) end
        return chunk, err
    end,
    read = function(part, path, size)
        local text = store.get(part)
        if not text then return nil, path .. ": no co-op save" end
        text = type(size) == "number" and text:sub(1, size) or text
        return text, #text
    end,
    getInfo = function(part)
        local text = store.get(part)
        return text and { type = "file", size = #text, modtime = os.time() } or nil
    end,
    exists = function(part) return store.has(part) end,
    remove = function(part)
        if not store.has(part) then return false end
        return (store.set(part, nil))
    end,
    newFileData = function(part, path)
        local text = store.get(part)
        if not text then return nil, path .. ": no co-op save" end
        return realFs.newFileData(text, path)
    end,
    lines = function(part) return (store.get(part) or ""):gmatch("[^\r\n]+") end,
    -- (the game opens no save this way; never hand out the real one)
    newFile = function(_, path) return nil, path .. ": a co-op save has no file of its own" end,
}

for name, fn in pairs(realFs) do
    fs[name] = function(path, ...)
        local part = partFor(path)
        -- (newFileData(text, name) makes data out of a text: not a file)
        if part and not (name == "newFileData" and select("#", ...) > 0) then return COOP_FS[name](part, path, ...) end
        return fn(path, ...)
    end
end

local realPlayer = nil

-- profile fields that are really settings, kept the same in both profiles
local function isSetting(k)
    return type(k) == "string" and (k:match("^option_") or k == "fullScreen" or k == "borderLess" or k == "brutalityWarn")
end

local function copySettings(from, to)
    if type(from) ~= "table" or type(to) ~= "table" then return end
    for k, v in pairs(from) do
        if isSetting(k) and type(v) ~= "table" then to[k] = v end
    end
end

local function serialize(t)
    local ok, ser = pcall(require, "includes/ser")
    if ok and type(ser) == "function" then return ser(t) end
    return nil
end

local net = require("includes/mods/mnb_coop/coop_net")
local profile = require("includes/mods/mnb_coop/coop_profile")

local function log(fmt, ...)
    if net.isOn("debug", false) then print("[mnb_coop] " .. string.format(fmt, ...)) end
end

-- Runs fn with the global `player` set to p (the game's helpers, like
-- createAlliedSoldier and giveXp, read the global).
local function asPlayer(p, fn, ...)
    local saved = player
    player = p
    local ok, a, b = pcall(fn, ...)
    player = saved
    if not ok then print("[mnb_coop] " .. tostring(a)) end
    return a, b
end

function campaign.hasSave()
    return store.has("campaign")
end

local function writeSaveFile(p, part)
    local data = serialize(p)
    if data then store.set(part or "campaign", data) end
end

-- The co-op profile from disk, or a brand-new one with fresh rookies (the game's
-- newProfile, which works on the global `player`). `base` gives the startup flags.
function campaign.loadProfile(base)
    local p = store.table("campaign")
    local fresh = false
    if not p then
        p = asPlayer({}, function()
            newProfile()
            return player
        end)
        if type(p) ~= "table" then return nil, "could not make a co-op profile" end
        fresh = true
    end
    -- same order as the game's own startup: bloop is set before updateProfile, or
    -- updateProfile takes the profile for an old one and resets it
    p.bloop = (type(base) == "table" and base.bloop) or p.bloop or 0
    local updated = asPlayer(p, function()
        updateProfile(player)
        return player -- updateProfile may swap the table
    end)
    if type(updated) == "table" then p = updated end
    p.coopCampaign = 1
    campaign.mendMemorial(p)
    -- A save with a mission still open keeps its squad as it is: the first six are everyone's,
    -- not this player's roster. (Before 1.6 they became the host's here, teammates' soldiers
    -- and all, and his own who had stayed home were gone.)
    if type(p.coopMission) ~= "table" then
        campaign.normalize(p)
        campaign.replaceFallen(p)
    end
    return p, fresh
end

-- Open the co-op profile (any player). Returns false (and a reason) if it can't.
function campaign.enter()
    if campaign.active then return true end
    if campaign.classic.active then campaign.classic.exit() end -- the real profile back first
    if type(player) ~= "table" then return false, "no profile loaded" end
    local p, fresh = campaign.loadProfile(player)
    if not p then return false, fresh end
    realPlayer = player
    campaign.active = true
    player = p
    campaign.profile = p
    campaign.showPickedSide(p) -- Career shows the side that is picked (German Side)
    copySettings(realPlayer, p)
    p.gameState = 1
    campaign.page = 1
    -- the game was closed on the mission report: that mission is over, its soldiers go home
    if type(p.coopMission) == "table" and not campaign.underWay(p) then campaign.settleMission() end
    ops.rollMissing(p) -- each difficulty's battle conditions, saved now: reopening doesn't change them
    campaign.save()
    print("[mnb_coop] co-op profile " .. (fresh and "started" or "opened") .. ", day " .. tostring(p.dayz))
    return true
end

-- The game sometimes replaces `player` with a fresh load of the save (the pause
-- menu's Options does, urb_engine.lua:45029). While co-op is open and this
-- machine isn't showing a host's battle, the co-op profile IS whatever `player` is.
function campaign.track()
    if not campaign.active or type(player) ~= "table" then return end
    if mnbCoop and mnbCoop.battle and mnbCoop.battle.viewing then return end
    campaign.profile = player
end

function campaign.save()
    campaign.track()
    if not campaign.active or type(campaign.profile) ~= "table" then return end
    writeSaveFile(campaign.profile, campaign.guest and "guest" or nil)
end

-- Runs fn(profile) on this player's OWN co-op profile, open or not, and saves it.
function campaign.withProfile(fn)
    campaign.track()
    local p = campaign.own or campaign.active and campaign.profile or campaign.loadProfile(player)
    if type(p) ~= "table" then return end
    asPlayer(p, fn, p)
    if campaign.active and not campaign.own then campaign.save() else writeSaveFile(p) end
end

-- Leave co-op: save it and give the real profile back.
function campaign.exit()
    if not campaign.active then return end
    campaign.closeGuest()
    campaign.track()
    campaign.setPage(1)
    campaign.save()
    local coopPlayer = campaign.profile or player
    campaign.active = false
    campaign.profile = nil
    player = realPlayer or player
    copySettings(coopPlayer, player) -- settings changed during co-op carry over
    player.gameState = 1
    realPlayer = nil
    print("[mnb_coop] back to your own campaign profile")
end

-- Throw the co-op campaign away (keeps a .old copy, just in case).
function campaign.reset()
    if campaign.active then return false end
    for _, part in ipairs({ "campaign", "backup" }) do
        if store.keepCopy(part, ".old") then store.set(part, nil) end
    end
    return true
end

-- Called every frame (menu button pass). The co-op profile stays loaded on the
-- game's main menu (that menu is the co-op hub: Career, Squad, Campaign...); it
-- ends when the player goes Back from the Multiplayer lobby, or quits.
function campaign.update()
    campaign.classic.update()
    campaign.track()
    campaign.watchRoster() -- a teammate's soldiers changed: the host needs to know
    if #campaign.pendingCareer > 0 and not (mnbCoop and mnbCoop.battle and mnbCoop.battle.viewing) then
        campaign.applyPendingCareer()
    end
    if not campaign.active then return end
    -- a teammate's campaign was played here and its battle and report are over: back to our own
    local battle = mnbCoop and mnbCoop.battle
    if campaign.guest and player.gameState ~= 0 and (tonumber(menuPage) or 0) ~= 0 and not (battle and battle.DEBRIEF_PAGES[menuPage]) then
        campaign.closeGuest()
    end
    if not campaign.onSquadPage() then campaign.setPage(1) end
    -- no main menu while co-op is open: every "back to the main menu" lands on the co-op page,
    -- or on the lobby when Career or Squad was opened from there
    local lobby = mnbCoop and mnbCoop.lobby
    if menuPage == 1 and lobby then menuPage = lobby.backPage() end
end

-- The game saves on quit; with the redirect on, that save lands in the co-op files.
-- Afterwards put the real profile back and save it the way the game would have.
function campaign.onQuitAfterGameSaved()
    if campaign.classic.active then
        campaign.classic.exit()
    elseif campaign.active then
        campaign.exit()
    else
        return
    end
    local data = serialize(player)
    if data then pcall(realFs.write, player.gameType == 0 and "saveMNB3.lua" or "saveMNB2.lua", data) end
end

-- =============================================================================
-- CO-OP CLASSIC PROFILE (v0.9.11)
-- A co-op Classic game never touches the player's real Classic profile (rank,
-- ribbons, the ribbon counters). Same trick as the campaign: while it is open,
-- the game's save files are the co-op's, so menu_classicButton loads and
-- saves "saveMNB2.lua" there (a first game starts a fresh Classic profile by
-- the game's own newProfile path).
-- The Classic code also reads and writes "saveMNB3.lua" (leaving Classic loads
-- the campaign profile and copies the Classic rank and ribbons into it,
-- mnb2.lua:1142-1192). That is the CO-OP CAMPAIGN profile (one co-op career, like
-- the real game, where Career shows campaign and Classic together). The real
-- campaign save is never read.
-- With German Side the Classic save holds two careers, as the real one does: the
-- side last played is the save itself (gsSide), the other rides in it (gsOther).
--   enter(): keep the real `player`, redirect on, put the co-op profile in its place.
--   exit():  save what is loaded, redirect off, real `player` back. Happens when
--            the menus come back to the lobby or the main menu, on Back from the
--            lobby, on opening the co-op campaign, and on quit.
-- =============================================================================
local classic = campaign.classic
local classicReal = nil -- the real `player`, kept aside while co-op Classic is open
local classicMaxWave = nil -- the game's mnb3Tomnb2_maxWave of the real session (kept aside too)
-- settings that menu_classicButton carries into the Classic profile besides isSetting's
local CLASSIC_SETTINGS = { "scrollSpeed", "fadeTimer" }

local function copyClassicSettings(from, to)
    copySettings(from, to)
    if type(from) ~= "table" or type(to) ~= "table" then return end
    for _, k in ipairs(CLASSIC_SETTINGS) do
        if from[k] ~= nil and type(from[k]) ~= "table" then to[k] = from[k] end
    end
end

function classic.hasSave()
    return store.has("classic")
end

-- German Side's two careers: which one a Classic save is (gsSide), which one a campaign
-- profile shows (gsWantSide). "us" without that mod.
local function sideOf(name) return name == "german" and "german" or "us" end

-- The career of `side` in a Classic save, or nil if that side was never played.
local function careerIn(save, side)
    if sideOf(save.gsSide) == side then return save end
    return type(save.gsOther) == "table" and save.gsOther or nil
end

-- The side CO-OP CLASSIC would open with: the one picked on the main menu (German Side,
-- germanSide.menuSide), or nil: the save as it is.
local function pickedSide()
    local gs = rawget(_G, "germanSide")
    return type(gs) == "table" and gs.menuSide and sideOf(gs.menuSide) or nil
end

-- The side co-op Classic plays (German Side), or nil without that mod: what the Multiplayer
-- page's switch shows. One pick for the main menu and co-op; the careers stay apart.
function campaign.side()
    local gs = rawget(_G, "germanSide")
    if type(gs) ~= "table" or type(gs.tradeMirror) ~= "function" then return nil end
    return pickedSide() or sideOf(type(player) == "table" and player.gsWantSide)
end

-- profile `p` shows `side`: its Classic numbers and ribbons traded for that side's
local function putSide(p, side)
    if type(p) ~= "table" or sideOf(p.gsWantSide) == side then return end
    germanSide.tradeMirror(p)
    p.gsWantSide = side
end

function campaign.showPickedSide(p)
    if campaign.side() then putSide(p, campaign.side()) end
end

-- The Multiplayer page's switch: your own profile follows (the main menu shows the same pick),
-- and the co-op's if it is open. Saved at once, like the main menu's switch.
function campaign.chooseSide(side)
    if not campaign.side() or classic.active then return false end
    side = sideOf(side)
    local mine = campaign.active and realPlayer or player
    if type(mine) ~= "table" or mine.gameType == 1 then return false end
    germanSide.menuSide = side
    putSide(mine, side)
    -- (the best wave the game hands to the next Classic save it opens: your own)
    rawset(_G, "mnb3Tomnb2_maxWave", mine.maxWave)
    campaign.saveRealProfile(mine)
    if campaign.active then
        campaign.track()
        putSide(campaign.profile, side)
        campaign.save()
    end
    return true
end

-- the co-op Classic save holds a battle under way (CO-OP CLASSIC carries it on at once,
-- without the mode select: urb_engine.lua:40021-40033), on the side that would open
function classic.battleUnderWay()
    local c = store.table("classic")
    local side = pickedSide()
    if c and side then c = careerIn(c, side) end
    return c ~= nil and (tonumber(c.ui_gameStarted) or 0) ~= 0
end

-- Open the co-op Classic profile. Returns false (and a reason) if it can't.
function classic.enter()
    if classic.active then return true end
    if campaign.active then return false, "leave the co-op campaign first" end
    if type(player) ~= "table" then return false, "no profile loaded" end
    local base = player
    classic.active = true -- before anything below can make the game write a file
    -- the co-op campaign profile (made with fresh rookies if there is none yet)
    local p = campaign.loadProfile(base)
    if type(p) ~= "table" then
        classic.active = false
        return false, "could not make a co-op profile"
    end
    p.gameType, p.gameState = 0, 1
    copyClassicSettings(base, p)
    classicReal = base
    -- the game hands this on to the next Classic profile it loads: the co-op one's, not the real session's
    classicMaxWave = rawget(_G, "mnb3Tomnb2_maxWave")
    rawset(_G, "mnb3Tomnb2_maxWave", tonumber(p.maxWave))
    player = p
    writeSaveFile(p)
    print("[mnb_coop] co-op Classic profile " .. (classic.hasSave() and "opened" or "started") .. ", real Classic untouched")
    return true
end

-- Leave co-op Classic: save what is loaded and give the real profile back.
function classic.exit()
    if not classic.active then return end
    local cur = player
    local viewing = mnbCoop and mnbCoop.battle and mnbCoop.battle.viewing
    if type(cur) == "table" and not viewing then
        local data = serialize(cur)
        if data then store.set(cur.gameType == 1 and "classic" or "campaign", data) end
    end
    classic.active = false
    rawset(_G, "mnb3Tomnb2_maxWave", classicMaxWave)
    classicMaxWave = nil
    if type(classicReal) == "table" then
        player = classicReal
        if type(cur) == "table" then copyClassicSettings(cur, player) end -- settings changed meanwhile carry over
        player.gameState = 1
    end
    classicReal = nil
    print("[mnb_coop] back to your own Classic profile")
end

-- Every menu frame: once the menus are back on the lobby or the main menu, the game
-- is done with the Classic files, and the real profile returns.
function classic.update()
    if not classic.active or type(player) ~= "table" or player.gameState == 0 then return end
    if mnbCoop and mnbCoop.battle and mnbCoop.battle.viewing then return end
    local lobby = mnbCoop and mnbCoop.lobby
    local lobbyPage = lobby and lobby.getPage and lobby.getPage()
    if menuPage == 1 or (lobbyPage and menuPage == lobbyPage) then
        classic.exit()
        -- co-op Classic was opened from the Multiplayer lobby: the game's Back (to its main
        -- menu) goes back there instead
        if menuPage == 1 and lobbyPage then
            menuPage = lobbyPage
            mouseOverText = ""
        end
    end
end

-- =============================================================================
-- ROSTER
-- =============================================================================
-- The order soldiers are brought in: the top row of the Squad screen first
-- (cards 1, 3, 5), then the bottom row (2, 4, 6).
campaign.PRIORITY = { 1, 3, 5, 2, 4, 6 }
local PRIORITY = campaign.PRIORITY

-- The squad size the game should use right now (6 outside co-op; more only in a
-- later 4-player mode). qm.toml patches the game's "6" checks to ask this.
function coopSquadMax()
    local p = campaign.profile
    if campaign.active and type(p) == "table" and tonumber(p.coopSquadTarget) then
        return p.coopSquadTarget
    end
    return 6
end

-- players in the session right now (1 when not connected)
function campaign.playersNow()
    if net.role == "host" or net.role == "client" then return math.max(1, net.playerCount()) end
    return 1
end

-- how many of the 6 each player brings
function campaign.share(players)
    return math.max(1, math.floor(6 / math.max(1, players or campaign.playersNow())))
end

function campaign.isGoing(slot, players)
    local share = campaign.share(players)
    for k = 1, share do if PRIORITY[k] == slot then return true end end
    return false
end

-- Who plays this session (host side): { {id, name, seat}, ... } in seat order.
function campaign.owners()
    local list = {}
    if net.role == "host" then
        for seat = 1, net.MAX_SEATS do
            local s = net.seats[seat]
            if s then list[#list + 1] = { id = s.steamId or ("seat" .. seat), name = s.name, seat = seat } end
        end
    end
    if #list == 0 then list[1] = { id = profile.steamId() or "host", name = profile.name(), seat = 1 } end
    return list
end

local function newUid()
    return (profile.steamId() or "local") .. ":" .. os.time() .. ":" .. love.math.random(1, 999999)
end

-- a fresh rookie, the way the game makes one (needs `player` = the profile)
local function newSoldier()
    local s = {}
    createAlliedSoldier(s)
    s.perks = { randNbr(21) }
    pcall(assignNextPerk, s)
    s.coopUid = newUid()
    return s
end

local function isAlive(t)
    return type(t) == "table" and (tonumber(t.health) or 0) > 0 and (tonumber(t.dead) or 0) == 0
end

campaign.isAlive = isAlive

-- The memorial (player.cimetery) of profile p: this soldier, once. The game writes the day
-- and the place itself when he dies in its battle (urb_engine.lua:42220).
local function bury(p, s, day, place)
    p.cimetery = type(p.cimetery) == "table" and p.cimetery or {}
    for _, g in ipairs(p.cimetery) do
        if g == s or (s.coopUid and type(g) == "table" and g.coopUid == s.coopUid) then return end
    end
    s.dead, s.health = 1, math.min(0, tonumber(s.health) or 0)
    s.dateOfDeath = tonumber(s.dateOfDeath) or tonumber(day) or tonumber(p.dayz) or 1
    s.locationOfDeath = type(s.locationOfDeath) == "string" and s.locationOfDeath or place or "the front"
    p.cimetery[#p.cimetery + 1] = s
end

-- Headstones without a day or a place: the memorial's mouse-over joins them into a text and
-- would stop the game (urb_engine.lua:8625). Teammates' dead were buried without one before 1.6.
function campaign.mendMemorial(p)
    if type(p.cimetery) ~= "table" then return end
    for _, s in ipairs(p.cimetery) do
        if type(s) == "table" then
            s.dateOfDeath = tonumber(s.dateOfDeath) or 1
            if type(s.locationOfDeath) ~= "string" then s.locationOfDeath = "the front" end
        end
    end
end

-- The dead on the roster go to the memorial and a recruit takes each one's place. Returns their names.
function campaign.replaceFallen(p)
    local lost = {}
    for i = 1, 6 do
        local s = p.deployedTroops[i]
        if type(s) == "table" and not isAlive(s) then
            lost[#lost + 1] = tostring(s.name or "?")
            bury(p, s)
            p.deployedTroops[i] = asPlayer(p, newSoldier)
        end
    end
    return lost
end

-- fields only a mission uses; a soldier going home or abroad loses them
local BATTLE_TAGS = { "coopSeat", "coopOwner", "coopXpBefore", "coopNew", "coopNpc", "coopCapNoted", "selected" }
local function untag(s)
    for _, k in ipairs(BATTLE_TAGS) do s[k] = nil end
    s.coopSquad = 1
    return s
end

-- Deep copy of plain data (soldiers are plain tables), depth-limited.
local function copyData(v, depth)
    if type(v) ~= "table" then
        local tv = type(v)
        if tv == "number" or tv == "string" or tv == "boolean" then return v end
        return nil
    end
    if (depth or 0) > 6 then return nil end
    local out = {}
    for k, x in pairs(v) do
        local tk = type(k)
        if tk == "string" or tk == "number" then out[k] = copyData(x, (depth or 0) + 1) end
    end
    return out
end
campaign.copyData = copyData

-- A soldier received over the network becomes a normal squad soldier: plain data
-- only, and the fields the game relies on forced to sane values.
local function sanitize(s)
    local t = copyData(s, 0) or {}
    t.faction, t.tag, t.playerControlled, t.npc = "allied", "allied", 1, 0
    t.health = tonumber(t.health) or 100
    t.maxHealth = tonumber(t.maxHealth) or 100
    t.dead = tonumber(t.dead) or 0
    t.xp = tonumber(t.xp) or 0
    t.id = tonumber(t.id) or randNbr(9999999999)
    -- an edited save can't bring values the game never makes: level tops out at 11
    -- (giveXp, urb_engine.lua:14694-14730), combat skill starts at 30 and grows slowly
    local function clamp(k, lo, hi, default)
        local v = tonumber(t[k]) or default
        if v < lo then v = lo elseif v > hi then v = hi end
        t[k] = v
    end
    clamp("xp", 0, 10000, 0)
    clamp("level", 1, 11, 1)
    clamp("rank", 0, 8, 0)
    clamp("skill", 0, 150, 30)
    clamp("maxHealth", 1, 400, 100)
    clamp("health", -1000, t.maxHealth, t.maxHealth)
    clamp("maxMorale", 1, 400, 100)
    clamp("promo", 0, 11, 0)
    if type(t.weapon) ~= "table" then t.weapon = {} end
    if type(t.perks) ~= "table" then t.perks = {} end
    if type(t.awards) ~= "table" then t.awards = {} end
    if type(t.coopUid) ~= "string" or #t.coopUid > 40 then t.coopUid = nil end
    for _, k in ipairs(BATTLE_TAGS) do t[k] = nil end

    -- Fields the game turns into sprite or text names (security pass 2026-11-12): a value
    -- it never makes would make its drawing code fail on every machine that shows him.
    -- Each must name something the game has loaded; otherwise a safe default.
    local function loaded(name) return rawget(_G, name) ~= nil end
    -- every number finite and sane, every string short
    for k, v in pairs(t) do
        if type(v) == "number" and (v ~= v or v > 1e9 or v < -1e9) then t[k] = 0
        elseif type(v) == "string" and #v > 64 then t[k] = v:sub(1, 64) end
    end
    if type(t.name) == "string" then t.name = t.name:sub(1, 40) end
    if type(t.spec) ~= "string" or not loaded("spec_" .. t.spec) then t.spec = "" end -- drawFiles.lua:1273
    if type(t.state) ~= "string" or not loaded("allied_" .. t.state) then t.state = "idle" end -- drawFiles.lua:513
    for _, part in ipairs({ "eyes", "nose", "mouth", "hair" }) do -- urb_engine.lua:7969-7972
        local n = tonumber(t[part])
        if not n or not loaded("face_" .. part .. n) then t[part] = 1 end
    end
    -- perks: ids with a perk picture (1..21, main.lua:528), no more than there are
    local perks = {}
    for _, n in ipairs(t.perks) do
        n = tonumber(n)
        if n and n == math.floor(n) and loaded("perk_" .. n) and #perks < 21 then perks[#perks + 1] = n end
    end
    t.perks = perks
    local np = tonumber(t.nextPerk)
    local names = rawget(_G, "perks")
    if t.nextPerk ~= nil and not (np and type(names) == "table" and names[np] and loaded("perkText" .. np)) then
        t.nextPerk = nil
        if type(assignNextPerk) == "function" then pcall(assignNextPerk, t) end
    end
    -- awards: { name, called, icon } with an award picture (urb_engine.lua:41243, drawFiles.lua:3457)
    local awards = {}
    for _, a in ipairs(t.awards) do
        local icon = type(a) == "table" and tonumber(a.icon)
        if icon and loaded("award" .. icon) and #awards < 100 then
            awards[#awards + 1] = { name = tostring(a.name or ""):sub(1, 60), called = tonumber(a.called) == 0 and 0 or 1, icon = icon }
        end
    end
    t.awards = awards
    -- the weapon, rebuilt from its tag by the game (weaponCreator, urb_engine.lua:12876: an
    -- unknown tag becomes a k98), so no crafted damage, range or rate of fire comes along.
    -- Nothing else changes a weapon's stats for good (only a battle condition, bcChecks.lua:558).
    if type(weaponCreator) == "function" then
        local old = t.weapon
        local w = {}
        if pcall(weaponCreator, w, type(old.tag) == "string" and old.tag or "m1") then
            local ammo = tonumber(old.ammo)
            if ammo and tonumber(w.maxAmmo) then w.ammo = math.max(0, math.min(ammo, w.maxAmmo)) end
            t.weapon = w
        end
    end
    return t
end
campaign.sanitize = sanitize

-- Makes squad slots 1..6 of a profile its six roster soldiers, each with a stable
-- coopUid. Also turns an older co-op save (v0.4: up to 12 soldiers + coopBench)
-- into a roster: the first six stay, any others are kept aside in coopExtra.
function campaign.normalize(p)
    if type(p) ~= "table" then return end
    local troops = p.deployedTroops
    if type(troops) ~= "table" then
        troops = {}
        p.deployedTroops = troops
    end
    local squad = {}
    for i = #troops, 1, -1 do
        local t = troops[i]
        if type(t) == "table" and t.faction == "allied" and t.playerControlled == 1 and t.npc ~= 1 and t.coopNpc ~= 1 then
            table.insert(squad, 1, table.remove(troops, i))
        end
    end
    for _, s in ipairs(p.coopBench or {}) do squad[#squad + 1] = s end
    p.coopBench = nil
    if #squad > 6 then
        p.coopExtra = p.coopExtra or {}
        for k = 7, #squad do p.coopExtra[#p.coopExtra + 1] = squad[k] end
    end
    for i = 1, 6 do
        local s = squad[i]
        if type(s) ~= "table" then s = asPlayer(p, newSoldier) end
        untag(s)
        if type(s.coopUid) ~= "string" then s.coopUid = newUid() end
        table.insert(troops, i, s)
    end
    p.coopSquadTarget = 6
    p.coopSlotSeats = { 1, 1, 1, 1, 1, 1 }
    p.coopSlotPos = { 1, 2, 3, 4, 5, 6 }
    p.coopSlotOwners = {}
end

-- ---------------------------------------------------------------- host: missions
-- In a saved battle, slot seat 1 means the soldiers of the save's owner: this player. In a
-- teammate's campaign played here (campaign.guest) nobody's are: every seat is a guest's.
local function isOwnersSeat(seat) return seat == 1 and not campaign.guest end

-- A message for the player in `seat`. In a teammate's campaign the player of this machine gets the
-- same ones as everybody else, without the network.
local function tell(seat, msg)
    if seat == 1 and campaign.guest then return campaign.onHostMessage(msg) end
    net.sendTo(seat, msg)
end

-- What a host says about this player's soldiers and career. True if it was one of those.
function campaign.onHostMessage(msg)
    if msg.t == "results" then campaign.applyResults(msg) -- my soldiers, when the mission ends
    elseif msg.t == "kia" then campaign.onFallen(msg) -- one of them died in the battle
    elseif msg.t == "front" then campaign.onFront(msg) -- a win: the sector on my map too
    elseif msg.t == "career" then campaign.queueCareer(msg) -- my career XP from the battle
    elseif msg.t == "campaign" then campaign.applyCampaign(msg) -- the battle was fought on my campaign
    else return false end
    return true
end

campaign.friendRosters = {} -- seat -> { steamId, soldiers = { {pos, soldier}, ... } }

-- "roster" from a client: the soldiers they would bring, in their order
function campaign.onClientMessage(seat, msg)
    if msg.t ~= "roster" then return false end
    if type(msg.soldiers) ~= "table" then return true end
    local list = {}
    for i = 1, math.min(6, #msg.soldiers) do
        local e = msg.soldiers[i]
        local pos = type(e) == "table" and tonumber(e.pos)
        if pos and pos >= 1 and pos <= 6 and type(e.soldier) == "table" then
            list[#list + 1] = { pos = math.floor(pos), soldier = sanitize(e.soldier) }
        end
    end
    campaign.friendRosters[seat] = { steamId = net.seats[seat] and net.seats[seat].steamId, soldiers = list, finished = msg.finished == true }
    log("seat %d sent %d soldiers", seat, #list)
    pcall(campaign.reseat) -- back in a battle that still has their soldiers: theirs to command again
    pcall(campaign.fillFreeSlots) -- joined during a mission: in as reinforcements, if a slot is free
    return true
end

-- Who in the lobby hasn't secured the whole map yet (names; a teammate whose roster isn't here
-- yet counts). MASTER opens when nobody is left: the soldiers lost in it are lost for good, so nobody
-- is taken there before they have seen the rest.
function campaign.unfinished()
    local out, p = {}, campaign.own or campaign.profile
    if type(p) ~= "table" or not ops.finished(p) then
        -- (with another game host it is him who reads this)
        out[1] = net.role == "host" and net.leader ~= 1 and net.seats[1] and net.seats[1].name or "you"
    end
    if net.role == "host" then
        for seat = 2, net.MAX_SEATS do
            local s, fr = net.seats[seat], campaign.friendRosters[seat]
            if s and not (fr and fr.finished and fr.steamId == s.steamId) then out[#out + 1] = s.name or ("player " .. seat) end
        end
    end
    return out
end

-- Why a mission on difficulty d can't start for this lobby, or nil.
function campaign.closedFor(d)
    if not ops.diff(d).finished then return nil end
    local who = campaign.unfinished()
    if #who == 0 then return nil end
    return "Opens when everyone here has secured all " .. #ops.SECTORS .. " sectors. Still to do it: " .. table.concat(who, ", ") .. "."
end

local function priorityIndex(pos)
    for k, p in ipairs(PRIORITY) do if p == pos then return k end end
    return 99
end

-- Before a mission (host, or alone): the mission squad from everyone's rosters.
function campaign.arrangeSquad()
    if not campaign.active then return end
    campaign.track()
    local p = campaign.profile
    campaign.settleMission() -- a mission the host quit before settling
    campaign.setPage(1)
    campaign.normalize(p)
    local troops = p.deployedTroops
    campaign.replaceFallen(p) -- (settling did it already; a save from before 1.6 may still have some)
    local roster = {}
    for i = 1, 6 do roster[i] = table.remove(troops, 1) end

    local seats = {}
    if net.role == "host" then
        for seat = 1, net.MAX_SEATS do if net.seats[seat] then seats[#seats + 1] = seat end end
    end
    if #seats == 0 then seats = { 1 } end
    local share = campaign.share(#seats)

    local usedIds = {}
    for _, t in ipairs(troops) do if type(t) == "table" and t.id then usedIds[t.id] = true end end
    local slots, slotSeats, slotPos, slotOwners, slotUids, slotFirst = {}, {}, {}, {}, {}, {}
    local function add(s, seat, pos)
        s.coopSquad, s.coopSeat, s.coopPos = 1, seat, pos
        if type(s.coopUid) ~= "string" then s.coopUid = newUid() end
        slotUids[#slotUids + 1], slotFirst[#slotFirst + 1] = s.coopUid, s.coopUid
        s.coopXpBefore = tonumber(s.xp) or 0
        if not s.id or usedIds[s.id] then s.id = randNbr(9999999999) end
        usedIds[s.id] = true
        slots[#slots + 1] = s
        slotSeats[#slotSeats + 1] = seat
        slotPos[#slotPos + 1] = pos
        local sitting = net.seats[seat]
        slotOwners[#slotOwners + 1] = sitting and (sitting.steamId or sitting.name) or nil
    end

    -- the host's: the top of its roster; the rest stay home. (A teammate's campaign: the six in it are
    -- stand-ins, and the host's own come the way everyone else's do, openGuest.)
    local going, home = {}, {}
    if not campaign.guest then
        for k = 1, share do
            local pos = PRIORITY[k]
            going[pos] = true
            add(roster[pos], 1, pos)
        end
        for pos = 1, 6 do if not going[pos] then home[pos] = roster[pos] end end
    end

    -- each teammate's: the top of the roster they sent
    local missionSeats = {}
    for _, seat in ipairs(seats) do
        missionSeats[seat] = net.seats[seat] and (net.seats[seat].steamId or net.seats[seat].name) or true
        if not isOwnersSeat(seat) then
            local fr = campaign.friendRosters[seat]
            local list = {}
            if fr and fr.steamId == (net.seats[seat] and net.seats[seat].steamId) then
                for _, e in ipairs(fr.soldiers) do
                    if isAlive(e.soldier) then list[#list + 1] = e end
                end
            end
            table.sort(list, function(a, b) return priorityIndex(a.pos) < priorityIndex(b.pos) end)
            local n = 0
            for _, e in ipairs(list) do
                if n < share then
                    add(copyData(e.soldier, 0), seat, e.pos)
                    n = n + 1
                end
            end
            -- a teammate whose roster never arrived still gets soldiers for this mission
            while n < share do
                local s = asPlayer(p, newSoldier)
                s.coopNew = 1
                add(s, seat, nil)
                n = n + 1
            end
        end
    end

    for i = #slots, 1, -1 do table.insert(troops, 1, slots[i]) end
    p.coopHome = home
    p.coopSlotSeats, p.coopSlotPos, p.coopSlotOwners = slotSeats, slotPos, slotOwners
    p.coopSlotUids, p.coopSlotFirst = slotUids, slotFirst -- who stands in each slot now / who it was given to
    p.coopSquadTarget = #slots
    -- the share and the level cap stay fixed for the whole mission; fallen = the uids of the dead told about
    p.coopMission = { seats = missionSeats, share = share, fallen = {},
        cap = type(p.coopOp) == "table" and ops.diff(p.coopOp.diff).cap or nil }
    print(string.format("[mnb_coop] mission squad: %d soldiers, %d each for %d player(s)", #slots, share, #seats))
end

-- ---------------------------------------------------------------- a battle under way
-- A battle saved and left (BACK TO LOBBY, the game closed): the next start carries it on
-- as it stands. Before 1.6 the squad was dealt out again then, and recruits stood in for
-- everyone who had fallen in it.
function campaign.underWay(p)
    p = p or campaign.profile
    return type(p) == "table" and type(p.coopMission) == "table" and (tonumber(p.ui_gameStarted) or 0) ~= 0
end

-- The seats of a battle's slots, for who sits where now (a slot belongs to a person). Seat 0:
-- that person isn't here, and the host commands his soldiers (coop_squad.ownerOf).
function campaign.reseat()
    local p = campaign.profile
    if not campaign.active or type(p) ~= "table" or type(p.coopMission) ~= "table" then return end
    local seats, owners = p.coopSlotSeats or {}, p.coopSlotOwners or {}
    for i = 1, tonumber(p.coopSquadTarget) or 6 do
        if seats[i] and not isOwnersSeat(seats[i]) and owners[i] then
            local now = 0
            for seat = campaign.guest and 1 or 2, net.MAX_SEATS do
                local s = net.seats[seat]
                if s and (s.steamId or s.name) == owners[i] then
                    now = seat
                    p.coopMission.seats = p.coopMission.seats or {}
                    p.coopMission.seats[seat] = owners[i]
                end
            end
            seats[i] = now
        end
    end
    -- those who are here hear of everyone they lost while they were away (twice does no harm)
    for seat = campaign.guest and 1 or 2, net.MAX_SEATS do
        local s = net.seats[seat]
        for _, f in ipairs(s and p.coopMission.lost or {}) do
            if f.owner == (s.steamId or s.name) then campaign.tellFallen(seat, f.uid) end
        end
    end
end

-- ---------------------------------------------------------------- host: the fallen
-- His body: the game puts the soldier itself on the memorial when he dies, also when it gives his
-- slot to a replacement in the same moment (death, urb_engine.lua:42220-42249).
local function bodyOf(p, uid)
    for i = #(p.cimetery or {}), 1, -1 do
        local g = p.cimetery[i]
        if type(g) == "table" and g.coopUid == uid then return g end
    end
end

-- The person a slot's soldiers belong to, if they are in this mission and here: their seat.
local function seatHere(p, i)
    local seat = (p.coopSlotSeats or {})[i]
    if seat == 1 and campaign.guest then return 1 end -- (the player of this machine: always here)
    if not seat or seat == 1 or net.role ~= "host" or not net.seats[seat] then return nil end
    local want = p.coopMission.seats and p.coopMission.seats[seat]
    local s = net.seats[seat]
    return (want == nil or want == true or (s.steamId or s.name) == want) and seat or nil
end

local function plainSoldier(s)
    local c = copyData(s, 0)
    for _, tag in ipairs(BATTLE_TAGS) do c[tag] = nil end
    return c
end

function campaign.tellFallen(seat, uid)
    local p = campaign.profile
    local body = bodyOf(p, uid)
    tell(seat, { t = "kia", uid = uid, soldier = body and plainSoldier(body) or nil, day = p.dayz })
end

-- Every battle frame: a squad soldier who died is told to his player at once. It is final
-- then: leaving, a crash or a lost mission doesn't bring him back.
function campaign.watchCasualties()
    local p = campaign.profile
    if not campaign.active or type(p) ~= "table" or type(p.coopMission) ~= "table" or type(p.coopSlotUids) ~= "table" then return end
    local troops, uids, mission = p.deployedTroops, p.coopSlotUids, p.coopMission
    mission.fallen = mission.fallen or {}
    for i = 1, tonumber(p.coopSquadTarget) or 6 do
        local t, uid = troops[i], uids[i]
        if type(t) == "table" and t.coopNpc ~= 1 and t.faction == "allied" and uid then
            local replaced = t.coopUid ~= uid
            if (replaced or not isAlive(t)) and not mission.fallen[uid] then
                mission.fallen[uid] = true
                if not replaced then bury(p, t) end -- (the game did, unless another mod killed him)
                local owner, seat = (p.coopSlotOwners or {})[i], seatHere(p, i)
                if not isOwnersSeat((p.coopSlotSeats or {})[i]) and owner then
                    mission.lost = mission.lost or {}
                    mission.lost[#mission.lost + 1] = { uid = uid, owner = owner }
                end
                if seat then campaign.tellFallen(seat, uid) end
                log("slot %d: %s fell", i, uid)
            end
            if replaced then -- the game's replacement: a soldier of his own from here on
                if type(t.coopUid) ~= "string" then t.coopUid = newUid() end
                uids[i] = t.coopUid
                t.coopXpBefore = t.coopXpBefore or tonumber(t.xp) or 0
            end
        end
    end
end

-- The moment a mission ends (and, at the latest, when it is settled): each teammate's
-- soldiers as they came out of it, once. Before 1.6 this waited for the host to leave the
-- mission report, and a host who closed the game there never sent it.
function campaign.sendResults()
    local p = campaign.profile
    if not campaign.active or type(p) ~= "table" or type(p.coopMission) ~= "table" or p.coopMission.sent then return end
    campaign.watchCasualties()
    p.coopMission.sent = true
    local results, first = {}, p.coopSlotFirst or {}
    for i = 1, math.min(tonumber(p.coopSquadTarget) or 6, #p.deployedTroops) do
        local t, seat = p.deployedTroops[i], seatHere(p, i)
        if seat and type(t) == "table" and t.coopNpc ~= 1 and t.faction == "allied" then
            results[seat] = results[seat] or {}
            results[seat][#results[seat] + 1] = { pos = (p.coopSlotPos or {})[i], first = first[i], soldier = plainSoldier(t) }
        end
    end
    for seat, list in pairs(results) do
        tell(seat, { t = "results", soldiers = list, day = p.dayz, cap = p.coopMission.cap })
        -- our copy of their roster too, until the new one is here: nobody who fell goes out again
        local roster = campaign.friendRosters[seat]
        for _, e in ipairs(list) do
            for k = #(roster and roster.soldiers or {}), 1, -1 do
                if roster.soldiers[k].soldier.coopUid == (e.first or e.soldier.coopUid) then
                    if isAlive(e.soldier) then roster.soldiers[k].soldier = copyData(e.soldier, 0) else table.remove(roster.soldiers, k) end
                end
            end
        end
        log("results to seat %d: %d soldiers", seat, #list)
    end
end

-- After a mission (host): own soldiers back on the roster, the fallen replaced. Runs when the
-- host leaves the mission-end page (and, if the game was closed there, before the next
-- mission). Safe to call twice. Returns the names of the host's dead.
function campaign.settleMission()
    campaign.track()
    local p = campaign.profile
    if not campaign.active or type(p) ~= "table" or type(p.coopMission) ~= "table" then return end
    campaign.sendResults()
    local troops = p.deployedTroops
    local k = math.min(tonumber(p.coopSquadTarget) or 6, #troops)
    local seats, poss = p.coopSlotSeats or {}, p.coopSlotPos or {}
    local back, gains = {}, {}
    for i = 1, k do
        local t = troops[i]
        if type(t) == "table" and t.coopNpc ~= 1 and t.faction == "allied" and isOwnersSeat(seats[i] or 1) and poss[i] then
            back[poss[i]] = t
            if t.coopXpBefore and isAlive(t) then gains[#gains + 1] = (tonumber(t.xp) or 0) - t.coopXpBefore end
        end
    end
    for i = k, 1, -1 do table.remove(troops, i) end
    -- soldiers who pulled out with a player who left are gone for good
    for i = #troops, 1, -1 do
        if type(troops[i]) == "table" and troops[i].coopNpc == 1 then table.remove(troops, i) end
    end

    -- the host's roster back in its order; home soldiers get half the average gain
    local home = p.coopHome or {}
    local sum = 0
    for _, g in ipairs(gains) do sum = sum + g end
    local half = #gains > 0 and math.floor(sum / #gains / 2) or 0
    for pos = 1, 6 do
        local s = back[pos] or home[pos]
        if type(s) ~= "table" then s = asPlayer(p, newSoldier) end
        if not back[pos] and half >= 1 and isAlive(s) then asPlayer(p, giveXp, s, half) end
        untag(s)
        if type(s.coopUid) ~= "string" then s.coopUid = newUid() end
        table.insert(troops, pos, s)
    end
    -- the host's dead are gone the same way a teammate's are (before 1.6 they stayed on the
    -- roster, shown as going, until the next mission started)
    local lost = campaign.replaceFallen(p)
    p.coopMission, p.coopHome = nil, nil
    p.coopSquadTarget = 6
    p.coopSlotSeats = { 1, 1, 1, 1, 1, 1 }
    p.coopSlotPos = { 1, 2, 3, 4, 5, 6 }
    p.coopSlotOwners, p.coopSlotUids, p.coopSlotFirst = {}, nil, nil
    campaign.save()
    if #lost > 0 and mnbCoop and mnbCoop.notice then pcall(mnbCoop.notice, "Killed in action: " .. table.concat(lost, ", ")) end
    print("[mnb_coop] mission settled: squad back on the rosters")
    return lost
end

-- A battle under way given up: what happened in it stays, and the soldiers go home.
function campaign.abandon()
    local p = campaign.profile
    if not campaign.active or not campaign.underWay(p) then return false end
    campaign.settleMission()
    p = campaign.profile
    p.ui_gameStarted, p.ui_mapReset = 0, 1
    if type(p.coopOp) == "table" then p.coopOp.field = 0 end
    campaign.save()
    return true
end

-- The game's end-of-mission bookkeeping ran (host). won: the map was passed. The sector goes
-- on the host's map and on every teammate's, and everyone's soldiers are settled for them.
function campaign.missionOver(won)
    campaign.track()
    local p = campaign.profile
    if not campaign.active or type(p) ~= "table" then return end
    local op = p.coopOp
    local sector, secured = ops.finish(p, won)
    if sector and won then
        for seat = 2, net.MAX_SEATS do
            if net.role == "host" and net.seats[seat] then net.sendTo(seat, { t = "front", sector = sector, diff = op.diff }) end
        end
        if campaign.guest then
            tell(1, { t = "front", sector = sector, diff = op.diff })
        elseif secured and mnbCoop and mnbCoop.notice then
            pcall(mnbCoop.notice, ops.sector(sector).name .. " is secured")
        end
    end
    if sector and campaign.guest then campaign.sendCampaign(p, won) end
    campaign.sendResults()
    campaign.save()
end

-- Teammate: a win with the host counts on your own map.
function campaign.onFront(msg)
    local s = ops.sector(msg.sector)
    if not s then return end
    local secured
    campaign.withProfile(function(p) secured = ops.record(p, tonumber(msg.sector), msg.diff) end)
    if mnbCoop and mnbCoop.notice then
        pcall(mnbCoop.notice, s.name .. (secured and " is secured, on your own map too" or ": a win, on your own map too"))
    end
end

-- Host: a player left mid-mission. Their soldiers go with
-- them: they walk off the nearest edge (top or bottom) and are gone. Nothing that
-- happens to them counts (no results go back; their roster stays as it was). Their
-- slots are free: a player who joins during the mission brings soldiers in there.
local LEAVE_TIMEOUT = 30 -- seconds; a soldier who can't reach the edge is taken off anyway

function campaign.onSeatLeft(seat)
    campaign.friendRosters[seat] = nil
    local p = campaign.profile
    if not campaign.active or type(p) ~= "table" or type(p.coopMission) ~= "table" then return end
    if type(player) ~= "table" or player.gameState ~= 0 then return end
    local now = love.timer.getTime()
    for _, t in ipairs(p.deployedTroops or {}) do
        if type(t) == "table" and t.coopSquad == 1 and t.coopSeat == seat then
            t.coopNpc, t.coopLeaving, t.coopLeftAt, t.coopSquad = 1, 1, now, nil
            t.selected = false
            t.coopExitY = ((tonumber(t.y) or 360) < 360) and -200 or 920
        end
    end
    print("[mnb_coop] seat " .. seat .. " left: their soldiers are pulling out")
end

-- Host, every battle frame: soldiers pulling out keep walking to their edge; once
-- off the map (or after the timeout) they are taken off: parked far away, out of
-- the squad, removed by the game with the other NPCs after the mission.
function campaign.updateLeavers()
    local p = campaign.profile
    if not campaign.active or type(p) ~= "table" or type(p.coopMission) ~= "table" then return end
    if type(player) ~= "table" or player.gameState ~= 0 then return end
    local now = love.timer.getTime()
    for _, t in ipairs(p.deployedTroops or {}) do
        if type(t) == "table" and t.coopLeaving == 1 then
            local gone = (tonumber(t.y) or 0) < -80 or (tonumber(t.y) or 0) > 800
                or now - (t.coopLeftAt or now) > LEAVE_TIMEOUT or not isAlive(t)
            if gone then
                t.coopLeaving, t.coopGone = nil, 1
                t.playerControlled, t.npc = 0, 1
                t.x, t.y, t.targetx, t.targety = -9999, -9999, -9999, -9999
            else
                t.targetx, t.targety = t.x, t.coopExitY
                t.selected = false
            end
        end
    end
    campaign.fillFreeSlots()
end

-- Host: a player who joined during the mission brings their soldiers into the
-- slots a leaver freed: in from the left edge, like the game's reinforcements
-- (bcChecks.lua:1348-1379: x 50, y 350 +-50, heading for the front).
function campaign.fillFreeSlots()
    local p = campaign.profile
    if not campaign.active or type(p) ~= "table" or type(p.coopMission) ~= "table" then return end
    if type(player) ~= "table" or player.gameState ~= 0 or net.role ~= "host" then return end
    local troops, seats, poss = p.deployedTroops, p.coopSlotSeats or {}, p.coopSlotPos or {}
    p.coopSlotOwners = p.coopSlotOwners or {}
    local owners = p.coopSlotOwners
    -- a seat number is reused by whoever joins next: slots belong to a PERSON
    -- (Steam id, else name), so compare who sits in the seat now
    local function who(seat)
        local s = net.seats[seat]
        return s and (s.steamId or s.name) or nil
    end
    local free, inMission = {}, {}
    for i = 1, tonumber(p.coopSquadTarget) or 6 do
        local t, s = troops[i], seats[i]
        if s and s ~= 1 then
            local here = who(s) ~= nil and who(s) == owners[i]
            if here then
                inMission[s] = (inMission[s] or 0) + 1 -- soldiers this person already has out there
            elseif type(t) == "table" and t.coopNpc == 1 and t.coopLeaving ~= 1 then -- (not one the host commands for someone away)
                free[#free + 1] = i
            end
        end
    end
    if #free == 0 then return end
    for seat = 2, net.MAX_SEATS do
        local fr = campaign.friendRosters[seat]
        local share = tonumber(p.coopMission.share) or campaign.share() -- as at mission start, at most the free slots
        local already = inMission[seat] or 0
        -- (someone who joins a MASTER battle without having secured the map watches it)
        local allowed = fr and (fr.finished or not (type(p.coopOp) == "table" and ops.diff(p.coopOp.diff).finished))
        if #free > 0 and net.seats[seat] and already < share and allowed then
            -- their roster in order, minus the soldiers already out there
            local out = {}
            for i2 = 1, tonumber(p.coopSquadTarget) or 6 do
                local t2 = troops[i2]
                if type(t2) == "table" and seats[i2] == seat and owners[i2] == who(seat) and t2.coopPos then out[t2.coopPos] = true end
            end
            local list = {}
            for _, e in ipairs(fr.soldiers) do
                if isAlive(e.soldier) and not out[e.pos] then list[#list + 1] = e end
            end
            table.sort(list, function(a, b) return priorityIndex(a.pos) < priorityIndex(b.pos) end)
            local usedIds = {}
            for _, t in ipairs(troops) do if type(t) == "table" and t.id then usedIds[t.id] = true end end
            local n = already
            for _, e in ipairs(list) do
                if n < share and #free > 0 then
                    local i = table.remove(free, 1)
                    local old = troops[i]
                    local s = copyData(e.soldier, 0)
                    s.coopSquad, s.coopSeat, s.coopPos = 1, seat, e.pos
                    s.coopXpBefore = tonumber(s.xp) or 0
                    if not s.id or usedIds[s.id] then s.id = randNbr(9999999999) end
                    s.x, s.y = 50, 350 + randNbr(100) - 50
                    s.targetx = type(alliedFrontLine) == "function" and alliedFrontLine() or 300
                    s.targety = s.y
                    s.state, s.morale = "idle", math.max(tonumber(s.morale) or 100, 30)
                    troops[i] = s
                    if type(old) == "table" then troops[#troops + 1] = old end -- the parked leaver, out of the squad
                    seats[i], poss[i] = seat, e.pos
                    owners[i] = who(seat)
                    if type(s.coopUid) ~= "string" then s.coopUid = newUid() end
                    if p.coopSlotUids then p.coopSlotUids[i] = s.coopUid end
                    if p.coopSlotFirst then p.coopSlotFirst[i] = s.coopUid end
                    n = n + 1
                end
            end
            if n > already then
                p.coopMission.seats[seat] = who(seat) or true
                inMission[seat] = n
                print(string.format("[mnb_coop] seat %d's soldiers come in as reinforcements (%d)", seat, n - already))
            end
        end
    end
end

-- =============================================================================
-- LEVEL CAP: no farming the easy missions. Each difficulty has the highest level a
-- soldier can reach on it (coop_operations.DIFFS: EASY 2, NORMAL 5, HARD 8, BRUTAL none;
-- before 1.6 it went by the war's day). A veteran above it fights along and earns nothing. A
-- soldier reaches level L at 10*(L-1) XP (giveXp, urb_engine.lua:14694-14730), so a
-- cap of L keeps XP below 10*L.
-- =============================================================================

-- the cap that applies right now: the results being applied, else the mission's
function campaign.currentCap()
    if campaign.applyingCap then return campaign.applyingCap end
    local p = campaign.profile
    return type(p) == "table" and type(p.coopMission) == "table" and tonumber(p.coopMission.cap) or 11
end

-- How much of `xp` a soldier may still earn under a cap (0 when he's at it).
function campaign.cappedXp(dude, xp, cap)
    if cap >= 11 then return xp end
    local top = 10 * cap - 0.01
    local have = tonumber(dude.xp) or 0
    if have >= top then return 0 end
    return math.min(xp, top - have)
end

-- =============================================================================
-- ASSIST XP: a veteran's soldiers make most of the hits, so a newcomer's would hardly level.
-- A hit is worth damage/10 XP, divided by the shooter's level (soldierHit, urb_engine.lua:21980;
-- cqc, 17482). Each standing soldier of the OTHER players near the shooter gets ASSIST_SHARE
-- of that worth, divided by his own level. The shooter loses nothing, his own player's
-- other soldiers get nothing, and the difficulty's level cap counts as for any XP.
-- =============================================================================
campaign.ASSIST_SHARE = 0.10
campaign.ASSIST_RANGE = 2000 -- px, the game's own "in the fight" distance (isInFightBubble)
local hitBy = nil            -- the soldier whose hit the game is working out right now

-- soldierHit and cqc, wrapped. who: finds the shooter from the first argument (a troop id).
function campaign.wrapHit(orig, who)
    return function(a, ...)
        if not campaign.active or net.role ~= "host" or net.playerCount() < 2 then return orig(a, ...) end
        local before = hitBy
        hitBy = a
        if who then hitBy = who(a) end
        local r = { pcall(orig, a, ...) }
        hitBy = before
        if not r[1] then error(r[2], 0) end
        return unpack(r, 2)
    end
end

-- groupXp (the Campaign Star award): everybody gets XP from that hit already, so no assists
function campaign.wrapGroupXp(orig)
    return function(...)
        hitBy = nil
        return orig(...)
    end
end

-- xp: what the hit gave the shooter
function campaign.assist(shooter, xp)
    local squad = mnbCoop and mnbCoop.squad
    local seat = squad and squad.ownerOf(shooter)
    if not seat or xp <= 0 then return end
    local worth = xp * math.max(1, tonumber(shooter.level) or 1) * campaign.ASSIST_SHARE
    for _, t in ipairs(player.deployedTroops) do
        local owner = squad.ownerOf(t)
        if owner and owner ~= seat and (t.health or 0) > 10 and (t.dead or 0) == 0 and t.coopGone ~= 1 then
            local dx, dy = (t.x or 0) - (shooter.x or 0), (t.y or 0) - (shooter.y or 0)
            if dx * dx + dy * dy <= campaign.ASSIST_RANGE ^ 2 then
                giveXp(t, worth / math.max(1, tonumber(t.level) or 1))
            end
        end
    end
end

-- Wraps the game's giveXp (installed from mnb_coop_main). Only in the co-op
-- campaign; Classic and the single-player campaign are untouched.
function campaign.wrapGiveXp(realGiveXp)
    return function(dude, xp, ...)
        if campaign.active and type(dude) == "table" and dude.faction == "allied" and type(xp) == "number"
            and type(player) == "table" and player.gameType ~= 1 then
            if dude == hitBy then
                hitBy = nil -- once per hit
                campaign.assist(dude, xp) -- before his own cap: a veteran who earns nothing still helps the others
            end
            local cap = campaign.currentCap()
            local allowed = campaign.cappedXp(dude, xp, cap)
            if allowed < xp and dude.coopCapNoted ~= 1 and player.gameState == 0 then
                dude.coopCapNoted = 1 -- once per soldier per mission
                pcall(floatyText, dude, "XP capped: level " .. cap .. " on this difficulty")
            end
            if allowed <= 0 then return end
            return realGiveXp(dude, allowed, ...)
        end
        return realGiveXp(dude, xp, ...)
    end
end

-- =============================================================================
-- D-DAY KEEPS VETERANS AS THEY ARE
-- On D-Day the game gives squad slots 1..6 new perks and, on the easier
-- difficulty, a fresh M1 (preGameAdmin, urb_engine.lua:40220-40283). Fine for
-- rookies; a veteran joining a teammate's D-Day, or landing again in a New war,
-- would lose his for good. Soldiers who already earned XP keep theirs.
-- =============================================================================
function campaign.stashVeterans()
    if not campaign.active or type(player) ~= "table" then return nil end
    local stash = {}
    for i = 1, coopSquadMax() do
        local t = player.deployedTroops and player.deployedTroops[i]
        if type(t) == "table" and (tonumber(t.xp) or 0) > 0 then
            stash[t] = { perks = copyData(t.perks, 0), weapon = copyData(t.weapon, 0) }
        end
    end
    return stash
end

function campaign.restoreVeterans(stash)
    if type(stash) ~= "table" then return end
    for t, kept in pairs(stash) do
        if type(kept.perks) == "table" then t.perks = kept.perks end
        if type(kept.weapon) == "table" and next(kept.weapon) then t.weapon = kept.weapon end
    end
end

-- =============================================================================
-- RESTARTS: new war, new career, new squad, or a fresh start
--   "war"    back to D-Day: the day, sector and map progress (a new profile), keeping the
--            career and the six soldiers with their levels (the day 1 XP cap applies again);
--   "career" rank, XP, skill credits, commander abilities, the career scores, ribbons and
--            the co-op Classic rank (its save too) start over; the war and soldiers stay;
--   "squad"  six new rookies; the war and the career stay;
--   "fresh"  all of it.
-- The old save is kept as a plain file first (coop/campaign/saveMNB3.lua.<kind><time>).
-- German Side's other career (gsMirror) and which one is showing (gsWantSide) go with the rest.
-- A mission still under way in the save is abandoned first: soldiers go home as after any.
-- The career is what the game's Career page shows (drawFiles.lua:2740) plus the Classic
-- scores the game copies between Classic and the profile (mnb2.lua:1158-1186) and ours.
-- =============================================================================
campaign.CAREER_KEYS = {
    "rank", "experience", "skillCredit", "skill", "ribs", "lastRib",
    "tacticCareer", "maneuveringCareer", "fireCareer", "aggressionCareer",
    "mnb2Rank", "mnb2Experience", "totalMNB2Game", "mnb2vcGames", "mnb2VCWave", "mnb2vcDeploy",
    "maxWave", "avWave", "waveSum", "wings", "paraChallengeCredit", "paraFight", "mnb2LeftOverTp",
    "mnb2lifeTimeSum", "mnb2OrdinanceDroppedTotal", "mnb2OrdinanceRecievedTotal",
    "trenchModeXP", "trenchModeXPGain", "trenchModeStrike", "trenchSkill",
    "coopStats",
    "gsWantSide", "gsMirror", "gsOfficerRibs", -- (German Side: script_side.lua, script_ribbons.lua)
}

local function copyKeys(from, to, keys)
    for _, k in ipairs(keys) do
        local v = from[k]
        to[k] = type(v) == "table" and copyData(v, 0) or v
    end
end

-- a brand-new profile (the game's own newProfile), settings carried over from `old`
local function blankProfile(old)
    local fresh = asPlayer({}, function()
        newProfile()
        return player
    end)
    if type(fresh) ~= "table" then return nil end
    fresh.bloop = old.bloop or 0
    local updated = asPlayer(fresh, function()
        updateProfile(player)
        return player
    end)
    if type(updated) == "table" then fresh = updated end
    fresh.coopCampaign = 1
    copySettings(old, fresh)
    campaign.normalize(fresh)
    return fresh
end

-- the co-op Classic save goes aside (a fresh Classic rank next time)
local function resetClassicSave()
    if store.keepCopy("classic", ".old" .. os.time()) then store.set("classic", nil) end
end

function campaign.restart(kind)
    if not campaign.active then return false, "open your co-op save first" end
    campaign.track()
    local p = campaign.profile
    if type(p) ~= "table" then return false, "no co-op save" end
    if type(p.coopMission) == "table" then
        campaign.settleMission()
        p = campaign.profile
        if type(p) ~= "table" or type(p.coopMission) == "table" then return false, "could not close the mission under way" end
    end
    campaign.normalize(p)
    campaign.save()
    store.keepCopy("campaign", "." .. kind .. os.time())

    local result = p
    if kind == "war" or kind == "fresh" then
        local fresh = blankProfile(p)
        if not fresh then return false, "could not start a new war" end
        if kind == "war" then
            copyKeys(p, fresh, campaign.CAREER_KEYS)
            for i = 1, 6 do
                local s = p.deployedTroops[i]
                if type(s) == "table" then
                    untag(s)
                    fresh.deployedTroops[i] = s
                end
            end
        else
            resetClassicSave()
        end
        result = fresh
    elseif kind == "career" then
        local blank = blankProfile(p)
        if not blank then return false, "could not start a new career" end
        copyKeys(blank, p, campaign.CAREER_KEYS)
        resetClassicSave()
    elseif kind == "squad" then
        for i = 1, 6 do
            local s = asPlayer(p, newSoldier)
            if type(s) == "table" then p.deployedTroops[i] = s end
        end
    else
        return false, "unknown restart"
    end
    result.gameState = 1
    campaign.showPickedSide(result) -- (a blank career shows the US side)
    player = result
    campaign.profile = result
    ops.rollMissing(result)
    campaign.save()
    print("[mnb_coop] restart: " .. kind)
    return true
end

-- =============================================================================
-- THE GAME HOST: A TEAMMATE'S CAMPAIGN, PLAYED ON THIS MACHINE
-- Two kinds of host. The server host is this machine: everyone connects to it and the battle
-- runs on it (best for the player with the best line to the others). The game host is whose
-- campaign is played: their map, picks, battle conditions, START, commander abilities and
-- ribbons. Usually one person; the server host can make any teammate the game host (net.leader).
--   Picking a mission: the game host's machine sends a sheet, what a battle needs of their
--   campaign (campaign.sheet), never their save: the server host checks it value by value.
--   START: openGuest() makes a profile from it, a blank one with the sheet's values, and puts
--   it in the place of this player's own, which waits in campaign.own. Everyone's soldiers,
--   this player's too, come and go the way teammates' always do (roster, kia, results).
--   The end: the win goes on everyone's map ("front"), and what the battle gave the game host
--   goes back to him ("campaign": ribbons, ability uses, grades, new conditions).
--   A battle left half way, or lost, stays here (coop_store part "guest") until he is the game host
--   on this machine again: nobody else has it.
-- =============================================================================
local SKILL_SLOTS = 12 -- (newProfile, urb_engine.lua:4599)
local GRADES = { "maneuveringCareer", "aggressionCareer", "fireCareer", "tacticCareer" }

local function sendable(list, keep)
    local out = {}
    for i, v in ipairs(type(list) == "table" and list or {}) do out[i] = keep(v) end
    return out
end

-- Teammate: what the server host needs to play this campaign.
function campaign.sheet(p)
    return { front = copyData(ops.progress(p), 0), bc = copyData(ops.rollMissing(p), 0),
        rank = p.rank, experience = p.experience, winStreak = p.winStreak, noCasWin = p.noCasWin,
        ribs = sendable(p.ribs, tonumber),
        skill = sendable(p.skill, function(s) return { id = s.id, rarity = s.rarity, use = s.use, timer = s.timer } end) }
end

local function whole(v, lo, hi)
    v = tonumber(v) or lo
    return v >= lo and math.floor(math.min(v, hi)) or lo -- (nan and infinities too)
end

-- Server host: a sheet from the network, only values the game itself makes.
function campaign.cleanSheet(s)
    if type(s) ~= "table" then return nil end
    local out = { coopFront = ops.cleanProgress(s.front), coopBc = ops.cleanConditions(s.bc), rank = whole(s.rank, 0, 13),
        experience = whole(s.experience, 0, 1e9), winStreak = whole(s.winStreak, 0, 1e5), noCasWin = whole(s.noCasWin, 0, 1e5),
        ribs = {}, skill = {} }
    local has = {}
    for i, r in ipairs(type(s.ribs) == "table" and s.ribs or {}) do
        r = whole(r, 0, 1e5)
        if i <= 400 and not has[r] and rawget(_G, "ribName_" .. r) then
            has[r] = true
            out.ribs[#out.ribs + 1] = r
        end
    end
    for i = 1, SKILL_SLOTS do
        local k = type(s.skill) == "table" and type(s.skill[i]) == "table" and s.skill[i] or {}
        local id = whole(k.id, 0, 1000)
        local name = id > 0 and rawget(_G, "skillText_" .. id)
        out.skill[i] = name and { name = name, id = id, rarity = whole(k.rarity, 1, 10), use = whole(k.use, 0, 10), timer = whole(k.timer, 0, 1800) }
            or { name = "", id = 0, rarity = 0, use = 0, timer = 0 }
    end
    return out
end

-- The battlefield kept here of the game host `id`, or nil.
local guestSeen = {} -- { stamp, p }: the file is read once, not every time somebody asks
function campaign.guestSave(id)
    local now = store.stamp()
    if guestSeen.stamp ~= now then guestSeen = { stamp = now, p = store.table("guest") } end
    local p = guestSeen.p
    return id and type(p) == "table" and p.coopGuest == id and p or nil
end

-- the person in a seat, as slots and saves name them
function campaign.personIn(seat)
    local s = net.seats[seat]
    return s and (s.steamId or s.name) or nil
end

-- A teammate's campaign in the place of this player's own. sheet: cleanSheet's, or nil to open
-- the battle of his that is kept here as it stands.
function campaign.openGuest(seat, sheet)
    if campaign.guest or not campaign.enter() then return false end
    local id = campaign.personIn(seat)
    campaign.save()
    local own = campaign.profile
    local p = store.table("guest")
    if type(p) ~= "table" or p.coopGuest ~= id then p = nil end
    if not id or not (p or sheet) then return false end
    if p then
        p.bloop = own.bloop or 0
        p = asPlayer(p, function()
            updateProfile(player)
            return player
        end)
        copySettings(own, p)
    else
        p = blankProfile(own)
    end
    if type(p) ~= "table" then return false end
    p.coopGuest, p.gameState, p.gameType = id, 1, 0
    if sheet and not campaign.underWay(p) then
        -- other conditions than the lost battle's (he rerolled them): a new field
        local op = p.coopOp
        if type(op) == "table" and table.concat(sheet.coopBc[op.diff] or {}, ",") ~= table.concat(type(p.coopBc) == "table" and p.coopBc[op.diff] or {}, ",") then op.field = 0 end
        for k, v in pairs(sheet) do p[k] = copyData(v, 0) end
        p.cimetery = {}
        p.lastRib, p.lastRankTold = #p.ribs, p.rank -- (no pop-ups for what he has had for long)
        p.coopRibsBefore = copyData(p.ribs, 0)
        for _, k in ipairs(GRADES) do p[k] = {} end
    end
    campaign.own, campaign.guest = own, { id = id, name = net.seats[seat].name }
    campaign.profile, player = p, p
    ops.rollMissing(p)
    -- this player's soldiers, the way a teammate's roster arrives
    local list = {}
    for k = 1, 3 do
        local s = campaign.cardSoldier(own, PRIORITY[k])
        if type(s) == "table" then list[#list + 1] = { pos = PRIORITY[k], soldier = plainSoldier(s) } end
    end
    campaign.friendRosters[1] = { steamId = net.seats[1] and net.seats[1].steamId, soldiers = list, finished = ops.finished(own) }
    print("[mnb_coop] playing " .. tostring(campaign.guest.name) .. "'s campaign")
    return true
end

-- Back to this player's own campaign. The battlefield stays while it can be carried on or tried again.
function campaign.closeGuest()
    if not campaign.guest then return end
    campaign.track()
    local p, own = campaign.profile, campaign.own
    local again = type(p.coopOp) == "table" and p.coopOp.field == 1
    if campaign.underWay(p) or again then writeSaveFile(p, "guest") else store.set("guest", nil) end
    copySettings(p, own)
    campaign.guest, campaign.own = nil, nil
    campaign.friendRosters[1] = nil
    campaign.profile, player = own, own
    own.gameState = 1
    campaign.save()
    print("[mnb_coop] back to your own co-op campaign")
end

-- The battle of the game host in `seat` that is kept here, given up.
function campaign.abandonGuest(seat)
    local p = campaign.guestSave(campaign.personIn(seat))
    if not campaign.underWay(p or {}) or not campaign.openGuest(seat) then return false end
    campaign.reseat()
    local ok = campaign.abandon()
    campaign.closeGuest()
    return ok
end

-- The mission is over: what it gave the game host, if he is still here. (His career XP and the sector
-- go to him as to everyone.)
function campaign.sendCampaign(p, won)
    local seat
    for i = 2, net.MAX_SEATS do if campaign.personIn(i) == campaign.guest.id then seat = i end end
    if not seat or net.role ~= "host" then return end
    local had, ribs = {}, {}
    for _, r in ipairs(p.coopRibsBefore or {}) do had[r] = true end
    for _, r in ipairs(p.ribs or {}) do if not had[r] then ribs[#ribs + 1] = r end end
    p.coopRibsBefore = copyData(p.ribs, 0)
    local grades = {}
    for i, k in ipairs(GRADES) do grades[i] = type(p[k]) == "table" and p[k][#p[k]] or 0 end
    net.sendTo(seat, { t = "campaign", won = won or false, ribs = ribs, grades = grades, winStreak = p.winStreak, noCasWin = p.noCasWin,
        diff = p.coopOp.diff, bc = p.coopBc,
        skill = sendable(p.skill, function(s) return { id = s.id, use = s.use, timer = s.timer } end) })
end

-- Teammate who was the game host: the same, onto the own campaign. It only adds (ribbons, grades)
-- or counts on (uses), so nothing earned elsewhere meanwhile is lost.
function campaign.applyCampaign(msg)
    campaign.withProfile(function(p)
        local d = tonumber(msg.diff)
        local bc = ops.cleanConditions(msg.bc)[d or 0]
        if bc then ops.rollMissing(p)[d] = bc end
        p.ribs = type(p.ribs) == "table" and p.ribs or {}
        local has = {}
        for _, r in ipairs(p.ribs) do has[r] = true end
        for i, r in ipairs(type(msg.ribs) == "table" and msg.ribs or {}) do
            r = whole(r, 0, 1e5)
            if i <= 50 and not has[r] and rawget(_G, "ribName_" .. r) then
                has[r] = true
                p.ribs[#p.ribs + 1] = r
            end
        end
        for i, k in ipairs(GRADES) do
            p[k] = type(p[k]) == "table" and p[k] or {}
            p[k][#p[k] + 1] = whole(type(msg.grades) == "table" and msg.grades[i], 0, 100)
        end
        p.winStreak, p.noCasWin = whole(msg.winStreak, 0, 1e5), whole(msg.noCasWin, 0, 1e5)
        for i, s in ipairs(type(p.skill) == "table" and p.skill or {}) do
            local now = type(msg.skill) == "table" and msg.skill[i]
            if type(now) == "table" and tonumber(now.id) == s.id and s.id ~= 0 then
                s.use, s.timer = whole(now.use, 0, 10), whole(now.timer, 0, 1800)
            end
        end
    end)
end

-- (the older call: freshStart = everything, else the war)
function campaign.newWar(freshStart)
    return campaign.restart(freshStart and "fresh" or "war")
end

-- Control follows the slot: whoever stands in squad slot i belongs to
-- that slot's player, including a replacement the game puts in a dead soldier's
-- slot (a new table without our tags). Stamped every frame; cheap. A slot whose
-- player isn't connected is commanded by the host (coop_squad.ownerOf).
function campaign.retag()
    local p = campaign.profile
    if not campaign.active or type(p) ~= "table" or type(p.coopMission) ~= "table" then return end
    local troops, owners, seats = p.deployedTroops, p.coopSlotOwners or {}, p.coopSlotSeats
    if type(troops) ~= "table" or type(seats) ~= "table" then return end
    if campaign.page ~= 1 then return end
    for i = 1, coopSquadMax() do
        local t = troops[i]
        if type(t) == "table" and t.faction == "allied" and t.playerControlled == 1 and t.npc ~= 1 and t.coopNpc ~= 1 then
            t.coopSquad, t.coopOwner = 1, owners[i]
            if seats[i] then t.coopSeat = seats[i] end
        end
    end
end

-- After the game set up the mission: soldiers 7+ (later 4-player mode) stand next
-- to soldiers 1..6 and, on D-Day, get the same perks and rifles the game gives 1..6.
-- Also: a teammate's soldier comes with the position he had when his roster was last
-- saved (the end of some earlier mission, or, after a game closed mid-battle, wherever he
-- was walking), and the game's profile repair puts one with no position at x 12650, the
-- far right (urb_engine.lua:41587), where a teammate's soldiers could spawn. So a
-- teammate's soldier who starts far from the host's own soldiers is put
-- beside them.
function campaign.placeExtras(dday)
    if not campaign.active or campaign.resuming then return end -- (a battle carried on: everyone stays where he was)
    local troops = player.deployedTroops
    if not dday then
        local seats = (campaign.profile or player).coopSlotSeats or {}
        local sum, n = 0, 0
        for i = 1, 6 do
            local t = troops[i]
            if type(t) == "table" and isOwnersSeat(seats[i] or 1) and tonumber(t.x) then sum, n = sum + t.x, n + 1 end
        end
        local homeX = n > 0 and sum / n or campaign.guest and 300 or nil -- (300: where the game makes a soldier)
        local k = 0
        for i = 1, coopSquadMax() do
            local t = troops[i]
            if homeX and type(t) == "table" and not isOwnersSeat(seats[i] or 1) and (not tonumber(t.x) or math.abs(t.x - homeX) > 600) then
                k = k + 1
                t.x = math.floor(homeX) + randNbr(80) - 40
                t.y = 300 + ((k * 47) % 260)
                t.targetx, t.targety = t.x, t.y
            end
        end
        if k > 0 then print(string.format("[mnb_coop] %d teammate soldier(s) moved to the start, beside the host's", k)) end
    end
    for i = 7, coopSquadMax() do
        local t, buddy = troops[i], troops[((i - 1) % 6) + 1]
        if type(t) == "table" and type(buddy) == "table" then
            t.x = (buddy.x or 300) + randNbr(40) - 20
            t.y = (buddy.y or 500) + 30 + randNbr(20)
            t.targetx, t.targety = t.x, t.y
            t.morale = 100
            if dday then
                t.og = 1
                t.perks = { randNbr(21) }
                pcall(assignNextPerk, t)
                if player.diff == 0 and t.weapon then pcall(weaponCreator, t.weapon, "m1") end
            end
        end
    end
end

-- ---------------------------------------------------------------- client: rosters
-- The top of this player's roster goes to the host (as many as the biggest share a
-- teammate can have: 3). Sent on joining, after results, and whenever it changed (watchRoster).
local rosterSent, rosterLooked = nil, 0

-- Where roster card `pos` of profile p is kept: its squad slot, or, while the save holds a
-- battle of this player's own, that battle's slot or the soldiers who stayed home.
local function cardPlace(p, pos)
    if type(p.coopMission) ~= "table" then return p.deployedTroops, pos end
    local seats, poss = p.coopSlotSeats or {}, p.coopSlotPos or {}
    for i = 1, tonumber(p.coopSquadTarget) or 6 do
        if (seats[i] or 1) == 1 and poss[i] == pos then return p.deployedTroops, i end
    end
    p.coopHome = type(p.coopHome) == "table" and p.coopHome or {}
    return p.coopHome, pos
end

-- the soldier on roster card `pos` (1..6)
function campaign.cardSoldier(p, pos)
    local list, k = cardPlace(p, pos)
    return list[k]
end

local function rosterStamp(p)
    local out = {}
    for i = 1, 6 do
        local s = campaign.cardSoldier(p, i)
        out[i] = "-"
        if type(s) == "table" then
            out[i] = table.concat({ tostring(s.coopUid), tostring(s.name), tostring(s.xp), tostring(s.level), tostring(s.spec),
                tostring(type(s.weapon) == "table" and s.weapon.tag), type(s.perks) == "table" and #s.perks or 0 }, ",")
        end
    end
    out[7] = tostring(ops.finished(p))
    return table.concat(out, ";")
end

-- Once a second, on a teammate's machine with the co-op save open: the host's copy of the
-- roster is out of date (sorted, renamed, promoted, a restart). Before 1.6 only some changes
-- were sent: after a New squad the host still fielded the old soldiers, and the results put them
-- back on the roster and buried the new ones.
function campaign.watchRoster()
    if net.role ~= "client" or not campaign.active or (mnbCoop and mnbCoop.battle and mnbCoop.battle.viewing) then return end
    local now = love.timer.getTime()
    if now - rosterLooked < 1 then return end
    rosterLooked = now
    if rosterStamp(campaign.profile) ~= rosterSent then campaign.sendRoster() end
end

function campaign.sendRoster()
    if net.role ~= "client" then return end
    campaign.withProfile(function(p)
        rosterSent = rosterStamp(p)
        local list = {}
        for k = 1, 3 do
            local pos = PRIORITY[k]
            local s = campaign.cardSoldier(p, pos)
            if type(s) == "table" then list[#list + 1] = { pos = pos, soldier = copyData(s, 0) } end
        end
        net.sendToHost({ t = "roster", soldiers = list, finished = ops.finished(p) })
        log("sent my top %d soldiers to the host", #list)
    end)
end

-- the roster card whose soldier has this in field `key` (coopUid, coopFor), or nil
local function cardWith(p, key, uid)
    if type(uid) ~= "string" then return nil end
    for pos = 1, 6 do
        local s = campaign.cardSoldier(p, pos)
        if type(s) == "table" and s[key] == uid then return pos end
    end
end

-- Card `pos` fell: the memorial, and a recruit in his place who remembers whose it was
-- (the game may have sent a replacement into the battle, who then gets that place: applyResults).
local function cardFell(p, pos, body, day)
    local list, k = cardPlace(p, pos)
    local old = list[k]
    if type(body) == "table" then body.coopUid = old.coopUid end
    bury(p, type(body) == "table" and body or old, day)
    local recruit = newSoldier()
    recruit.coopFor = old.coopUid
    list[k] = recruit
    return tostring(old.name or "?")
end

-- "kia" from the host: one of this player's soldiers died in the battle, now. Saved at once,
-- also while watching (the save isn't the mirror).
function campaign.onFallen(msg)
    if type(msg.uid) ~= "string" then return end
    local name
    campaign.withProfile(function(p)
        local pos = cardWith(p, "coopUid", msg.uid)
        if pos then name = cardFell(p, pos, type(msg.soldier) == "table" and sanitize(msg.soldier) or nil, msg.day) end
    end)
    if name then
        print("[mnb_coop] killed in action: " .. name)
        campaign.sendRoster()
    end
end

-- "results" from the host when the mission ends: this player's soldiers as they came out of
-- it. Matched by coopUid: a soldier who isn't on this roster (any more) is ignored, and nobody
-- is buried for standing on a card where the host had somebody else.
function campaign.applyResults(msg)
    if type(msg) ~= "table" or type(msg.soldiers) ~= "table" then return end
    campaign.withProfile(function(p)
        local fielded, gains = {}, {}
        for n, e in ipairs(msg.soldiers) do
            if n > 6 then break end
            if type(e) == "table" and type(e.soldier) == "table" then
                local s = sanitize(e.soldier)
                local pos = cardWith(p, "coopUid", s.coopUid)
                if pos then
                    local list, k = cardPlace(p, pos)
                    fielded[pos] = true
                    if isAlive(s) then
                        gains[#gains + 1] = (tonumber(s.xp) or 0) - (tonumber(list[k].xp) or 0)
                        list[k] = untag(s)
                    else
                        cardFell(p, pos, s, msg.day)
                    end
                elseif isAlive(s) and type(e.first) == "string" then
                    -- a replacement the game sent into the battle: the place of the one who fell
                    pos = cardWith(p, "coopUid", e.first)
                    if pos then cardFell(p, pos, nil, msg.day) end
                    pos = pos or cardWith(p, "coopFor", e.first)
                    if pos then
                        local list, k = cardPlace(p, pos)
                        fielded[pos] = true
                        if type(s.coopUid) ~= "string" then s.coopUid = newUid() end
                        list[k] = untag(s)
                    end
                end
            end
        end
        local sum = 0
        for _, g in ipairs(gains) do sum = sum + g end
        local half = #gains > 0 and math.floor(sum / #gains / 2) or 0
        if half >= 1 then
            -- home soldiers' half follows the level cap of the host's mission
            local cap = tonumber(msg.cap) or 11
            campaign.applyingCap = cap
            for pos = 1, 6 do
                local s = campaign.cardSoldier(p, pos)
                if not fielded[pos] and isAlive(s) and not s.coopFor then
                    local amount = campaign.cappedXp(s, half, cap)
                    if amount > 0 then pcall(giveXp, s, amount) end
                end
            end
            campaign.applyingCap = nil
        end
        for pos = 1, 6 do
            local s = campaign.cardSoldier(p, pos)
            if type(s) == "table" then s.coopFor = nil end
        end
        print(string.format("[mnb_coop] mission results: %d soldiers back, home soldiers +%d XP", #gains, half))
    end)
    campaign.sendRoster()
end

-- ---------------------------------------------------------------- who goes
-- Two roster cards trade places: the first ones (PRIORITY) go on the mission, the rest stay home.
function campaign.swapCards(a, b)
    if a == b then return false end
    campaign.withProfile(function(p)
        local la, ka = cardPlace(p, a)
        local lb, kb = cardPlace(p, b)
        if type(p.coopMission) == "table" or type(la[ka]) ~= "table" or type(lb[kb]) ~= "table" then return end
        la[ka], lb[kb] = lb[kb], la[ka]
    end)
    if net.role == "client" then campaign.sendRoster() end
    return true
end

-- What a soldier's card shows, few and small values (it travels on the lobby update).
function campaign.card(s)
    if type(s) ~= "table" then return nil end
    return { name = tostring(s.name or "?"):sub(1, 24), level = tonumber(s.level) or 1, spec = type(s.spec) == "string" and s.spec or "",
        gun = type(s.weapon) == "table" and tostring(s.weapon.tag or "") or "", face = { tonumber(s.eyes) or 1, tonumber(s.nose) or 1, tonumber(s.mouth) or 1, tonumber(s.hair) or 1 } }
end

function campaign.cleanCard(c)
    if type(c) ~= "table" then return nil end
    local out = { name = tostring(c.name or "?"):gsub("%c", " "):sub(1, 24), level = math.max(1, math.min(11, math.floor(tonumber(c.level) or 1))) }
    out.spec = type(c.spec) == "string" and rawget(_G, "spec_" .. c.spec) and c.spec or ""
    out.gun = type(c.gun) == "string" and rawget(_G, "side_" .. c.gun) and c.gun or ""
    out.face = {}
    for i, part in ipairs({ "eyes", "nose", "mouth", "hair" }) do
        local n = type(c.face) == "table" and tonumber(c.face[i]) or 1
        out.face[i] = rawget(_G, "face_" .. part .. n) and n or 1
    end
    return out
end

-- Host: the cards of the soldiers each seat would bring now, for the ready room: { [seat] = { card... } }.
-- In a battle that is carried on: the ones standing in it. saved: that battle, when it is another
-- game host's, kept here (campaign.guestSave).
function campaign.goingCards(saved)
    local out, p = {}, saved or campaign.profile
    if not campaign.active or type(p) ~= "table" then return out end
    local share = campaign.share()
    local under = saved or net.leader == 1 and campaign.underWay(p)
    for seat = 1, net.role == "host" and net.MAX_SEATS or 1 do
        if seat == 1 or net.seats[seat] then
            local cards = {}
            if under then
                local want = campaign.personIn(seat)
                for i = 1, tonumber(p.coopSquadTarget) or 6 do
                    local mine = not saved and (p.coopSlotSeats or {})[i] == 1
                    if isAlive(p.deployedTroops[i]) and ((seat == 1 and mine) or ((seat ~= 1 or saved) and not mine and (p.coopSlotOwners or {})[i] == want)) then
                        cards[#cards + 1] = campaign.card(p.deployedTroops[i])
                    end
                end
            elseif seat == 1 then
                for k = 1, share do cards[k] = campaign.card(campaign.cardSoldier(p, PRIORITY[k])) end
            else
                local fr = campaign.friendRosters[seat]
                local list = {}
                for _, e in ipairs(fr and fr.soldiers or {}) do if isAlive(e.soldier) then list[#list + 1] = e end end
                table.sort(list, function(a, b) return priorityIndex(a.pos) < priorityIndex(b.pos) end)
                for k = 1, math.min(share, #list) do cards[k] = campaign.card(list[k].soldier) end
            end
            out[seat] = cards
        end
    end
    return out
end

-- ---------------------------------------------------------------- career XP
-- (teammates got no career XP from campaign or Classic) The game gives the
-- player's own career experience at the end of a battle, on the host's machine only:
-- campaign postMissionAdmin (player.experience += ui_xpTotal, a promotion past nextLevel,
-- urb_engine.lua:39332), Classic postMNB2Mission (mnb2Experience += wave*50 + kills*5, the
-- game counters, mnb2.lua:983-1001). The host sends each teammate the same gain ("career"),
-- and their co-op profile gets it the way the game would have given it.
-- Classic also goes into the teammate's own co-op Classic save: leaving Classic copies that
-- save's rank over the profile's (mnb2.lua:1161).
-- `side`: which career the battle was (German Side: "us" or "german"), so a game as the
-- Germans counts for the teammate's German career, whatever side they last played themselves.

-- Host, after the game's end-of-battle bookkeeping: tell every teammate what it gave.
function campaign.sendCareer(kind, xp, wave, side)
    if (net.role ~= "host" or net.playerCount() < 2) and not campaign.guest then return end
    xp = math.floor(tonumber(xp) or 0)
    if xp <= 0 and kind ~= "classic" then return end
    for seat = 2, net.MAX_SEATS do
        if net.seats[seat] then
            net.sendTo(seat, { t = "career", kind = kind, xp = math.max(0, xp), wave = math.floor(tonumber(wave) or 0),
                side = kind == "classic" and sideOf(side) or nil })
        end
    end
    -- (a teammate's campaign: the game gave it to his copy here, so our own career is owed it too)
    if campaign.guest then tell(1, { t = "career", kind = kind, xp = math.max(0, xp), wave = 0 }) end
    log("career: %s +%d XP sent to the teammates", kind, xp)
end

local function promote(p, xpKey, rankKey, extra)
    local ok, need = pcall(nextLevel, tonumber(p[rankKey]) or 0)
    if ok and tonumber(need) and (tonumber(p[xpKey]) or 0) > need then
        p[rankKey] = (tonumber(p[rankKey]) or 0) + 1
        if extra then extra(p) end
        return true
    end
    return false
end

-- the game's Classic end-of-game counters (mnb2.lua:992-1001)
local function addClassicGame(p, xp, wave)
    p.mnb2Experience = (tonumber(p.mnb2Experience) or 0) + xp
    p.totalMNB2Game = (tonumber(p.totalMNB2Game) or 0) + 1
    p.mnb2vcGames = (tonumber(p.mnb2vcGames) or 0) + 1
    p.waveSum = (tonumber(p.waveSum) or 0) + wave
    p.avWave = math.floor(p.waveSum / math.max(1, p.totalMNB2Game))
    if wave > (tonumber(p.maxWave) or 0) then p.maxWave = wave end
    return promote(p, "mnb2Experience", "mnb2Rank", function(q)
        q.paraChallengeCredit = (tonumber(q.paraChallengeCredit) or 0) + 1
    end)
end

-- Test cheats (coop_cheats.lua): career XP on profile `p`, promoted as far as it reaches.
-- kind "campaign" (experience, rank up to 13, a skill credit each) or "classic"
-- (mnb2Experience, command rank, a para credit each). Returns the number of promotions.
function campaign.addCareerXp(p, kind, xp)
    local n = 0
    if kind == "campaign" then
        p.experience = (tonumber(p.experience) or 0) + xp
        while n < 20 and (tonumber(p.rank) or 0) < 13 and promote(p, "experience", "rank", function(q)
            q.skillCredit = (tonumber(q.skillCredit) or 0) + 1
        end) do n = n + 1 end
    else
        p.mnb2Experience = (tonumber(p.mnb2Experience) or 0) + xp
        while n < 20 and promote(p, "mnb2Experience", "mnb2Rank", function(q)
            q.paraChallengeCredit = (tonumber(q.paraChallengeCredit) or 0) + 1
        end) do n = n + 1 end
    end
    return n
end

-- The same on a Classic save (leaving Classic copies its rank over the profile's), for the
-- career that profile `p` shows. coop: the co-op Classic save, else your own one, read and
-- written without the co-op redirect. False if there's no such save.
function campaign.addClassicSaveXp(coop, xp, p)
    local c
    if coop then
        c = store.table("classic")
    elseif realFs.getInfo("saveMNB2.lua") then
        local okl, chunk = pcall(realFs.load, "saveMNB2.lua")
        local ok2, t = false, nil
        if okl and type(chunk) == "function" then ok2, t = pcall(chunk) end
        c = ok2 and type(t) == "table" and t or nil
    end
    local career = c and careerIn(c, sideOf(type(p) == "table" and p.gsWantSide))
    if not career then return false end
    campaign.addCareerXp(career, "classic", xp)
    local data = serialize(c)
    if not data then return false end
    if coop then store.set("classic", data) else pcall(realFs.write, "saveMNB2.lua", data) end
    return true
end

-- Runs fn with profile `p` showing the Classic numbers of `side`, then puts back the side it
-- showed (German Side trades the two sets: script_side.lua). False if it can't: that mod is
-- off here and the profile shows the other side.
local function showingSide(p, side, fn)
    local shown = sideOf(p.gsWantSide)
    if shown == side then fn() return true end
    local gs = rawget(_G, "germanSide")
    if type(gs) ~= "table" or type(gs.tradeMirror) ~= "function" then return false end
    gs.tradeMirror(p)
    local ok, err = pcall(fn)
    gs.tradeMirror(p)
    if not ok then error(err, 0) end
    return true
end

-- A Classic save for a side never played here, carrying the numbers the profile has for it:
-- without one, the first co-op Classic game this player hosts would start at rank 0 and copy
-- that over the rank earned in other hosts' games.
local SEED = { "mnb2Experience", "mnb2Rank", "totalMNB2Game", "mnb2vcGames", "waveSum", "avWave", "maxWave", "paraChallengeCredit" }
local function newCareer(p, side)
    local c = asPlayer({}, function()
        newProfile()
        return player
    end)
    if type(c) ~= "table" then return nil end
    c.gameType, c.gameState, c.bloop, c.gsSide = 1, 1, p.bloop or 0, side
    for _, k in ipairs(SEED) do if p[k] ~= nil then c[k] = p[k] end end
    return c
end

-- the real profile's save, written now (test cheats on the main menu), redirect or not
function campaign.saveRealProfile(p)
    local data = serialize(p)
    if data then pcall(realFs.write, "saveMNB3.lua", data) end
end

-- Teammate: apply one "career" message to this player's co-op profile (and Classic save).
function campaign.applyCareer(msg)
    local xp = math.floor(tonumber(msg.xp) or 0)
    local wave = math.floor(tonumber(msg.wave) or 0)
    if xp < 0 or xp > 1e6 or wave < 0 or wave > 1e5 then return end
    local promoted = false
    if msg.kind == "campaign" then
        if xp <= 0 then return end
        campaign.withProfile(function(p)
            p.experience = (tonumber(p.experience) or 0) + xp
            if (tonumber(p.rank) or 0) < 13 then
                promoted = promote(p, "experience", "rank", function(q)
                    q.skillCredit = (tonumber(q.skillCredit) or 0) + 1
                end)
            end
        end)
    elseif msg.kind == "classic" then
        local side = sideOf(msg.side)
        -- the co-op Classic save, so leaving Classic later doesn't copy an older rank back
        local c = store.table("classic")
        local career = c and careerIn(c, side)
        if career then addClassicGame(career, xp, wave) end
        local shown
        campaign.withProfile(function(p)
            shown = showingSide(p, side, function()
                promoted = addClassicGame(p, xp, wave)
                if career then return end
                local made = newCareer(p, side)
                if c then c.gsOther = made else c = made end
            end)
        end)
        local data = c and serialize(c)
        if data then store.set("classic", data) end
        if not shown then
            print("[mnb_coop] career: a game on the other side, and German Side is off here: not on the profile")
            return
        end
    else
        return
    end
    local text = string.format("Career: +%d XP%s", xp, promoted and ", promoted!" or "")
    if mnbCoop and mnbCoop.notice then pcall(mnbCoop.notice, text) end
    print("[mnb_coop] " .. text .. " (" .. tostring(msg.kind) .. ")")
end

-- Teammate: "career" from the host, kept until this machine is back from the battle view
-- (its `player` is the host's mirror until then).
campaign.pendingCareer = {}
function campaign.queueCareer(msg)
    if #campaign.pendingCareer >= 8 then return end
    campaign.pendingCareer[#campaign.pendingCareer + 1] = msg
    if not (mnbCoop and mnbCoop.battle and mnbCoop.battle.viewing) then campaign.applyPendingCareer() end
end

function campaign.applyPendingCareer()
    local list = campaign.pendingCareer
    campaign.pendingCareer = {}
    for _, msg in ipairs(list) do
        local ok, err = pcall(campaign.applyCareer, msg)
        if not ok then print("[mnb_coop] career: " .. tostring(err)) end
    end
end

-- ---------------------------------------------------------------- squad screen
-- The game's Squad screen (menuPage 3) shows slots 1..6 as cards: columns at x 50,
-- 275, 500; rows at y 185 (1, 3, 5) and 430 (2, 4, 6); 200x220 each
-- (drawFiles.lua:3020-3025). Right-drag a card onto another to swap them (the same
-- gesture as the battle's face drag). Each card says GOING or HOME.
campaign.page = 1
local SQUAD_PAGES = { [3] = true, [4] = true, [5] = true }
local CARD_X, CARD_Y, CARD_W, CARD_H = { 50, 275, 500 }, { 185, 430 }, 200, 220

local function cardAt(x, y)
    for c = 1, 3 do
        for r = 1, 2 do
            if x >= CARD_X[c] and x <= CARD_X[c] + CARD_W and y >= CARD_Y[r] and y <= CARD_Y[r] + CARD_H then
                return (c - 1) * 2 + r
            end
        end
    end
    return nil
end

local drag = nil

function campaign.squadPress(x, y, button)
    if not campaign.active or menuPage ~= 3 or button ~= 2 then return false end
    local slot = cardAt(x, y)
    if not slot then return false end
    drag = slot
    pcall(function() iconSlide:clone():play() end)
    return true
end

function campaign.squadRelease(x, y, button)
    if button ~= 2 or not drag then return false end
    local from = drag
    drag = nil
    if not campaign.active or menuPage ~= 3 then return true end
    local to = cardAt(x, y)
    if not to or to == from or type(campaign.profile) ~= "table" or type(campaign.profile.coopMission) == "table" then
        pcall(function() iconBad:clone():play() end)
        return true
    end
    campaign.swapCards(from, to)
    if soldierHighLight == from then soldierHighLight = to elseif soldierHighLight == to then soldierHighLight = from end
    pcall(function() iconGood:clone():play() end)
    return true
end

function campaign.drawSquadTags()
    if not campaign.active or menuPage ~= 3 then return end
    local font = nonoFont or love.graphics.getFont()
    love.graphics.setFont(font)
    local players = campaign.playersNow()
    if campaign.underWay() then -- (these six are the battle's squad, teammates' soldiers too)
        love.graphics.setColor(0.85, 0.85, 0.85, 1)
        love.graphics.print("A battle is under way: this is the squad that is in it.", 50, 655)
        love.graphics.setColor(1, 1, 1, 1)
        return
    end
    for c = 1, 3 do
        for r = 1, 2 do
            local slot = (c - 1) * 2 + r
            local going = campaign.isGoing(slot, players)
            local x, y = CARD_X[c] + 6, CARD_Y[r] + 4
            love.graphics.setColor(0, 0, 0, 1)
            love.graphics.print(going and "GOING" or "HOME", x + 1, y + 1)
            if going then love.graphics.setColor(0.45, 0.8, 0.35, 1) else love.graphics.setColor(0.75, 0.75, 0.75, 1) end
            love.graphics.print(going and "GOING" or "HOME", x, y)
        end
    end
    local share = campaign.share(players)
    local hint = "You bring " .. share .. (share == 1 and " soldier" or " soldiers") .. " with " .. players ..
        (players == 1 and " player" or " players") .. ": pick them in the ready room, or right-drag a card onto another here."
    love.graphics.setColor(0, 0, 0, 1)
    love.graphics.print(hint, 51, 656)
    love.graphics.setColor(0.85, 0.85, 0.85, 1)
    love.graphics.print(hint, 50, 655)
    if drag then
        local s = campaign.profile and campaign.profile.deployedTroops[drag]
        local mx, my = love.mouse.getPosition()
        love.graphics.setColor(1, 1, 1, 0.9)
        love.graphics.print(type(s) == "table" and tostring(s.name) or "?", mx + 12, my)
    end
    love.graphics.setColor(1, 1, 1, 1)
end

-- ---------------------------------------------------------------- squad screens, 7..12
-- (later 4-player mode) The game's squad screens draw slots 1..6. A page switch
-- swaps soldiers 1..6 with 7..N in the list, so the second group gets the same screens.
function campaign.setPage(page)
    local p = campaign.profile
    if page == campaign.page or type(p) ~= "table" or type(p.deployedTroops) ~= "table" then return end
    local troops = p.deployedTroops
    local owners, seats, poss = p.coopSlotOwners or {}, p.coopSlotSeats or {}, p.coopSlotPos or {}
    local extra = math.min(6, coopSquadMax() - 6)
    for k = 1, extra do
        troops[k], troops[6 + k] = troops[6 + k], troops[k]
        owners[k], owners[6 + k] = owners[6 + k], owners[k]
        seats[k], seats[6 + k] = seats[6 + k], seats[k]
        poss[k], poss[6 + k] = poss[6 + k], poss[k]
    end
    campaign.page = page
end

function campaign.onSquadPage()
    return SQUAD_PAGES[menuPage] == true
end

function campaign.registerButtons()
    if not campaign.active or not SQUAD_PAGES[menuPage] or coopSquadMax() <= 6 then return end
    buttons[#buttons + 1] = Button.new(150, 686, 230, 30, "coopSquadPage", "active", true,
        "Show the other soldiers of the co-op squad on this screen")
end

function coopSquadPageButton()
    pcall(function() _G["weaponInspect" .. randNbr(5)]:clone():play() end)
    campaign.setPage(campaign.page == 1 and 2 or 1)
    soldierHighLight = 1
end

function campaign.squadPageLabel()
    if not campaign.active or not SQUAD_PAGES[menuPage] or coopSquadMax() <= 6 then return nil end
    local n = coopSquadMax()
    if campaign.page == 1 then return "SOLDIERS 7-" .. n .. " >" end
    return "< SOLDIERS 1-6"
end

-- name of the player who owns the soldier in slot i (for the squad screens)
function campaign.slotOwnerName(i)
    local t = type(player) == "table" and player.deployedTroops and player.deployedTroops[i]
    local seat = type(t) == "table" and t.coopSeat
    return seat and net.seats[seat] and net.seats[seat].name or nil
end

return campaign
