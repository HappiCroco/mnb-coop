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
local command = require("includes/mods/mnb_coop/coop_command") -- the player's own tree (1.9.0)
local integrity = require("includes/mods/mnb_coop/coop_integrity") -- what a teammate's save claims, checked (1.8.4)
local landing = require("includes/mods/mnb_coop/coop_landing") -- Omaha's side boats: their course on the way in
local letters = require("includes/mods/mnb_coop/coop_letters") -- the letters home of the fallen
campaign.integrity = integrity
campaign.command = command
-- the co-op ribbons (a test that loads only some files goes without them)
local okRibbons, ribbons = pcall(require, "includes/mods/mnb_coop/coop_ribbons")
if not okRibbons then ribbons = nil end
local okBring, bring = pcall(require, "includes/mods/mnb_coop/coop_bring") -- the command abilities a player takes into a teammate's war
if not okBring then bring = nil end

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

-- THE SIDE OF THE WAR (1.14.0, with German Side): "us" or "german". Each is a co-op career of its own,
-- squad, front and rank, in a part of its own of the co-op save; the lobby's switch says which is open.
campaign.warSide = "us"
local GERMAN_PART = { campaign = "german", backup = "germanBackup" }
local function warPart(part)
    part = part or "campaign"
    return campaign.warSide == "german" and GERMAN_PART[part] or part
end
function campaign.warPart() return warPart() end

local fs = love.filesystem
local realFs = {}
for _, name in ipairs({ "write", "load", "getInfo", "read", "remove", "exists", "append", "newFile", "lines", "newFileData" }) do
    if type(fs[name]) == "function" then realFs[name] = fs[name] end
end

-- Game 1.0's ProfileStore writes each save as "<save>.pending" first, keeps the last two as
-- "<save>.bak" / ".bak2", reads every write back, and on load takes whichever of them has the
-- highest revision. Those files of a co-op save must never reach the real save folder: the real
-- campaign's next load could pick the co-op profile from them. They live here, in memory, for
-- this session (the co-op file itself is QuarterMaster's to back up).
local SIDE_FILES = {}
campaign._sideFiles = SIDE_FILES
-- (a teammate's campaign kept here: its side files go with it, never into the next one's load)
local function forgetSideFiles(part)
    for key in pairs(SIDE_FILES) do
        if key:sub(1, #part + 1) == part .. ":" then SIDE_FILES[key] = nil end
    end
end

-- The co-op save the game's `path` means right now, or nil (then it is the file itself).
local function partFor(path)
    if type(path) ~= "string" then return nil end
    local base = path:match("^(.-%.lua)%.[^/]+$")
    if campaign.mazocoreOn and (base or path) == "saveMazocore.lua" then -- (the co-op's shared run: coop_mazocore.lua)
        if base then return "mazocore:" .. path:sub(#base + 1), true end
        return "mazocore"
    end
    if not (campaign.active or campaign.classic.active) then return nil end
    local part = REDIRECT[base or path]
    -- (a teammate's campaign being played here: never into this player's own save)
    if campaign.guest and (part == "campaign" or part == "backup") then part = "guest" end
    if part then part = warPart(part) end
    if part and base then return part .. ":" .. path:sub(#base + 1), true end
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

-- The same for a save's side file (SIDE_FILES above): key = the co-op save's part and the suffix.
local SIDE_FS = {
    write = function(key, _, data, size) SIDE_FILES[key] = plain(data, size) return true end,
    append = function(key, _, data, size) SIDE_FILES[key] = (SIDE_FILES[key] or "") .. plain(data, size) return true end,
    load = function(key, path)
        local text = SIDE_FILES[key]
        if not text then return nil, path .. ": no co-op save" end
        return loadstring(text, "@coop/" .. path)
    end,
    read = function(key, path, size)
        local text = SIDE_FILES[key]
        if not text then return nil, path .. ": no co-op save" end
        text = type(size) == "number" and text:sub(1, size) or text
        return text, #text
    end,
    getInfo = function(key)
        local text = SIDE_FILES[key]
        return text and { type = "file", size = #text, modtime = os.time() } or nil
    end,
    exists = function(key) return SIDE_FILES[key] ~= nil end,
    remove = function(key)
        if SIDE_FILES[key] == nil then return false end
        SIDE_FILES[key] = nil
        return true
    end,
    newFileData = function(key, path)
        local text = SIDE_FILES[key]
        if not text then return nil, path .. ": no co-op save" end
        return realFs.newFileData(text, path)
    end,
    lines = function(key) return (SIDE_FILES[key] or ""):gmatch("[^\r\n]+") end,
    newFile = function(_, path) return nil, path .. ": a co-op save has no file of its own" end,
}

for name, fn in pairs(realFs) do
    fs[name] = function(path, ...)
        local part, side = partFor(path)
        -- (newFileData(text, name) makes data out of a text: not a file)
        if part and not (name == "newFileData" and select("#", ...) > 0) then
            return (side and SIDE_FS or COOP_FS)[name](part, path, ...)
        end
        return fn(path, ...)
    end
end

local realPlayer = nil

-- The game keeps the ribbons of the last Classic it left in one global list (tempRibs) and gives them to whichever
-- campaign it opens next, the pause menu's Options included (saveRibs, mnb2.lua:5912): your own career's went to the
-- co-op one, and the co-op's to yours. So each side has its own list; co-op's starts empty.
local realRibs = nil
local function ribsAside()
    if realRibs then return end
    realRibs = type(rawget(_G, "tempRibs")) == "table" and tempRibs or {}
    rawset(_G, "tempRibs", {})
end
local function ribsBack()
    if not realRibs then return end
    rawset(_G, "tempRibs", realRibs)
    realRibs = nil
end

-- profile fields that are really settings, kept the same in both profiles
local function isSetting(k)
    return type(k) == "string" and (k:match("^option_") or k == "fullScreen" or k == "borderLess" or k == "brutalityWarn"
        or k == "scrollSpeed" or k == "fadeTimer" -- (a player asked, 2026-12-24: co-op's campaign played at the default ones)
        or k == "muzzleFlash" or k == "deadSelectable") -- (Night muzzle flashes: always off in co-op until 2026-12-29)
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
    return store.has(warPart())
end

local function writeSaveFile(p, part)
    local data = serialize(p)
    if data then store.set(part or p.gsCampaign == "german" and "german" or "campaign", data) end
end

-- What a profile made from nothing starts with: a German one is marked before the game's newProfile runs
-- (German Side sees the mark: no landing at Omaha, German names).
local function seed(unit)
    if campaign.warSide ~= "german" then return {} end
    return { gsCampaign = "german", gameType = 0, gsUnit = unit or "wehr" }
end

-- German Side's part in this (script_coopWar.lua), or nil: without it there is only the American war
local function germans()
    local gs = rawget(_G, "germanSide")
    return type(gs) == "table" and type(gs.coopWar) == "table" and type(gs.shareProfile) == "function" and gs.coopWar or nil
end
campaign.germans = germans

-- The Classic numbers and ribbons are one career whatever side the campaign is on, and both campaign
-- profiles show them: the one opened last (coopTouched) hands them to the other.
local function shareClassic(p, fresh)
    if not germans() then return end
    local other = store.table(campaign.warSide == "german" and "campaign" or "german")
    local theirs, ours = type(other) == "table" and tonumber(other.coopTouched) or 0, tonumber(p.coopTouched) or 0
    if type(other) == "table" and (fresh or theirs > ours) then
        local ok, err = pcall(germanSide.shareProfile, other, p)
        if not ok then print("[mnb_coop] the other side's career: " .. tostring(err)) end
    end
    p.coopTouched = math.max(theirs, ours) + 1
end

-- The co-op profile from disk, or a brand-new one with fresh rookies (the game's
-- newProfile, which works on the global `player`). `base` gives the startup flags.
function campaign.loadProfile(base)
    if not (campaign.active or campaign.classic.active) then campaign.warSide = campaign.wantedSide() end
    local p = store.table(warPart())
    local fresh = false
    if not p then
        p = asPlayer(seed(), function()
            newProfile()
            return player
        end)
        if type(p) ~= "table" then return nil, "could not make a co-op profile" end
        fresh = true
    end
    shareClassic(p, fresh)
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
        campaign.enlist(p)
    end
    return p, fresh
end

-- The side the lobby plays: the host's pick (net.side), your own while you aren't in one.
function campaign.wantedSide()
    if not germans() then return "us" end
    local side = net.role == "client" and net.side or campaign.side()
    return side == "german" and "german" or "us"
end

-- The lobby's switch was turned (here or by the host): the other side's co-op career takes this one's
-- place. Only between battles; until then it waits (campaign.update).
function campaign.followSide()
    local want = campaign.wantedSide()
    if want == campaign.warSide or campaign.classic.active then return end
    if not campaign.active then
        campaign.warSide = want
        return
    end
    local battle = mnbCoop and mnbCoop.battle
    if campaign.guest or battle and (battle.viewing or battle.DEBRIEF_PAGES[menuPage]) or player.gameState == 0 then return end
    campaign.track()
    if type(campaign.profile.coopMission) == "table" and not campaign.underWay(campaign.profile) then campaign.settleMission() end
    campaign.save()
    local old, was = campaign.profile, campaign.warSide
    campaign.warSide = want
    local p = campaign.loadProfile(old)
    if type(p) ~= "table" then
        campaign.warSide = was
        return
    end
    copySettings(old, p)
    p.gameState = 1
    campaign.profile, player = p, p
    campaign.showPickedSide(p)
    if type(p.coopMission) == "table" and not campaign.underWay(p) then campaign.settleMission() end
    ops.rollMissing(p)
    campaign.save()
    if campaign.onSide then pcall(campaign.onSide) end
    print("[mnb_coop] the co-op campaign as the " .. (want == "german" and "Germans" or "Americans"))
end

-- ---------------------------------------------------------------- the unit you belong to (German Side)
-- In a German war every player's six belong to a unit of his choice (p.gsUnit); the six of a unit he
-- left wait for him in p.coopUnits (never sent with a battle: coop_battle.lua HOSTONLY).
function campaign.enlist(p)
    local g = germans()
    if not g or type(p) ~= "table" or p.gsCampaign ~= "german" or type(p.coopMission) == "table" then return end
    p.gsUnit = g.isUnit(p.gsUnit) and p.gsUnit or "wehr"
    if p.gsUnit == "wehr" then return end -- (the game's own recruit)
    for i = 1, 6 do
        local s = p.deployedTroops[i]
        if type(s) == "table" and not s.gsGroup and (tonumber(s.dead) or 0) == 0 then asPlayer(p, g.enlist, s, p.gsUnit) end
    end
end

function campaign.unit()
    local p = campaign.own or campaign.profile
    return type(p) == "table" and p.gsCampaign == "german" and (p.gsUnit or "wehr") or nil
end

-- Returns why not, or nil.
function campaign.chooseUnit(id)
    local g = germans()
    if not g or not g.isUnit(id) or not campaign.active or campaign.guest then return "Not now" end
    campaign.track()
    local p = campaign.profile
    if p.gsCampaign ~= "german" then return "Units are for the Germans" end
    if p.gsUnit == id then return nil end
    if type(p.coopMission) == "table" then return "Your soldiers are in a battle: finish it or give it up first" end
    local units = type(p.coopUnits) == "table" and p.coopUnits or {}
    p.coopUnits = units
    local six = {}
    for i = 1, 6 do six[i] = p.deployedTroops[i] end
    units[p.gsUnit or "wehr"] = six
    p.gsUnit = id
    local back = type(units[id]) == "table" and units[id] or {}
    units[id] = nil
    for i = 1, 6 do p.deployedTroops[i] = type(back[i]) == "table" and back[i] or asPlayer(p, campaign.newSoldier) end
    campaign.enlist(p)
    ops.warOf(p) -- (today's missions for this unit)
    campaign.save()
    if net.role == "client" then campaign.sendRoster() end
    return nil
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
    ribsAside()
    player = p
    campaign.profile = p
    campaign.showPickedSide(p) -- Career shows the side that is picked (German Side)
    copySettings(realPlayer, p)
    p.gameState = 1
    campaign.page = 1
    -- the game was closed on the mission report: that mission is over, its soldiers go home
    if type(p.coopMission) == "table" and not campaign.underWay(p) then campaign.settleMission() end
    campaign.awardOriginals(p) -- (Omaha won while the save wasn't open)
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
    ribsBack()
    player = realPlayer or player
    copySettings(coopPlayer, player) -- settings changed during co-op carry over
    player.gameState = 1
    realPlayer = nil
    print("[mnb_coop] back to your own campaign profile")
end

-- Throw the co-op campaign away (keeps a .old copy, just in case).
function campaign.reset()
    if campaign.active then return false end
    for _, part in ipairs({ warPart(), warPart("backup") }) do
        if store.keepCopy(part, ".old") then store.set(part, nil) end
        forgetSideFiles(part)
    end
    return true
end

-- Commander abilities recover in battle, a second a second (urb_engine.lua ~6355), and the game counts
-- that on the profile the battle runs on: the game host's. Everyone else's stood still (a player's
-- report, 2026-12-23: Westpointer at 60:00 for good), so theirs are counted here.
local function coolSkills(p, seconds)
    for _, s in ipairs(type(p) == "table" and type(p.skill) == "table" and p.skill or {}) do
        if type(s) == "table" and (tonumber(s.timer) or 0) > 0 then s.timer = math.max(0, s.timer - seconds) end
    end
end

-- a teammate, after `seconds` of a campaign battle (the game host's come back with "campaign")
function campaign.coolDown(seconds)
    if net.leader == net.mySeat then return end
    campaign.withProfile(function(p) coolSkills(p, seconds) end)
end

-- the server host, while a teammate's campaign is played here and his own waits
local guestClock
local function coolOwn()
    local t = campaign.guest and campaign.own and player.gameState == 0 and player.gameType == 0 and tonumber(player.missionTime) or nil
    if t and guestClock and t > guestClock and t - guestClock < 60 then coolSkills(campaign.own, t - guestClock) end
    guestClock = t
end

-- Called every frame (menu button pass). The co-op profile stays loaded on the
-- game's main menu (that menu is the co-op hub: Career, Squad, Campaign...); it
-- ends when the player goes Back from the Multiplayer lobby, or quits.
function campaign.update()
    campaign.classic.update()
    campaign.track()
    campaign.followSide()
    if campaign.active and not campaign.guest and player.gameState ~= 0 then campaign.enlist(campaign.profile) end -- (recruits)
    campaign.watchRoster() -- a teammate's soldiers changed: the host needs to know
    if #campaign.pendingCareer > 0 and not (mnbCoop and mnbCoop.battle and mnbCoop.battle.viewing) then
        campaign.applyPendingCareer()
    end
    if not campaign.active then return end
    coolOwn()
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
    -- Through the game's ProfileStore (1.0): it numbers each save, and a load takes the highest number
    -- of the save and its backups. Written straight to the file, the profile kept the number it had
    -- when it was loaded, so after any save since then the game opened the backup instead. (It also
    -- lets other mods' ways of saving in, German Side's two campaigns.)
    local slot = player.gameType == 0 and "saveMNB3.lua" or "saveMNB2.lua"
    local profiles = rawget(_G, "ProfileStore")
    if type(profiles) == "table" and type(profiles.save) == "function" then
        local ok, saved = pcall(profiles.save, slot, player)
        if not ok or saved == false then print("[mnb_coop] your own profile was not saved on quit; the last save stands") end
        return
    end
    local data = serialize(player)
    if data then pcall(realFs.write, slot, data) end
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

-- German Side's version here, "?" if its mod.json can't be read, nil when it isn't loaded (coop_net.lua sideGap)
function campaign.sideMod()
    if not campaign.side() then return nil end
    for _, m in ipairs(require("includes/mods/mnb_coop/coop_mods").mine() or {}) do
        if m.id == "german-side" then return m.v end
    end
    return "?"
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
    return c ~= nil and (tonumber(c.ui_gameStarted) or 0) ~= 0, c
end

-- Give that battle up: the next co-op Classic starts at the mode select. It counts for nothing.
function classic.giveUp()
    if classic.active then return false end
    local save = store.table("classic")
    if type(save) ~= "table" then return false end
    local side = pickedSide()
    local c = side and careerIn(save, side) or save
    c.ui_gameStarted, c.ui_mapReset, c.gameState = 0, 1, 1
    local data = serialize(save)
    return data ~= nil and store.set("classic", data) == true
end

-- Open the co-op Classic profile. Returns false (and a reason) if it can't.
function classic.enter()
    if classic.active then return true end
    if campaign.active then return false, "leave the co-op campaign first" end
    if type(player) ~= "table" then return false, "no profile loaded" end
    local base = player
    campaign.followSide()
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
    ribsAside()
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
        if data then store.set(cur.gameType == 1 and "classic" or cur.gsCampaign == "german" and "german" or "campaign", data) end
    end
    classic.active = false
    rawset(_G, "mnb3Tomnb2_maxWave", classicMaxWave)
    classicMaxWave = nil
    ribsBack()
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
    local maz = mnbCoop and mnbCoop.mazocore
    if maz and maz.squadMax() then return maz.squadMax() end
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

-- Since 1.7.0 every player brings four of his six, however many play (plans/front-line.md topic
-- 12: nobody's choices shrink when a teammate joins); a player alone gets two grunts beside them.
-- Before, the six were shared out (three each with two players, two each with three).
campaign.SHARE = 4
campaign.GRUNTS = 2
campaign.MAX_SQUAD = 12 -- (3 players x 4; the Squad screens show 1-6 and 7-12)
campaign.MEN_PER_PLAYER = 0.25 -- each player past the first: a quarter more Germans

-- A Hold (plans/front-line.md topic 7): everyone brings his whole platoon of six, no grunts.
-- campaign.holding: the ready room is about one (coop_lobby.lua sets it from the room's mission).
campaign.holding = nil
local function holdNow()
    local p = campaign.profile
    if campaign.holding then return true end
    if type(p) ~= "table" then return false end
    if type(p.coopMission) == "table" then return p.coopMission.hold == true end
    return false
end
campaign.holdNow = holdNow

-- how many of the 6 each player brings
function campaign.share()
    return holdNow() and 6 or campaign.SHARE
end

-- the squad's top size: three players, four each (a Hold: six each)
local function maxSquad() return holdNow() and 18 or campaign.MAX_SQUAD end

function campaign.isGoing(slot)
    for k = 1, campaign.share() do if PRIORITY[k] == slot then return true end end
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

-- A uid made on somebody else's PC: a replacement who joined the squad in a teammate's battle, or a copy of a
-- teammate's soldier (setPage, before 1.21.2). Between missions he gets one of this player's own: two men with one uid in
-- a battle, the copy and the one he was copied from, and followSwaps can't tell whose slot is whose.
local function foreignUid(uid)
    local mine = profile.steamId()
    local maker = type(uid) == "string" and uid:match("^(%d+):%d+:%d+$")
    return maker ~= nil and type(mine) == "string" and mine:match("^%d+$") ~= nil and maker ~= mine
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
campaign.newSoldier = newSoldier

-- A grunt (plans/front-line.md topic 12): a plain rifleman beside a lone player's four. Not on any
-- roster, no perks, no veterancy saves (bcChecks.lua:548 fills `save` from maxSave), 100 health;
-- what happens to him is not kept: no results, no memorial. Gone after the mission.
local function newGrunt()
    local s = {}
    createAlliedSoldier(s)
    s.perks, s.maxSave, s.save, s.ironCrossSave = {}, 0, 0, 0
    s.health, s.maxHealth = 100, 100
    s.coopGrunt, s.coopUid = 1, "grunt:" .. newUid()
    return s
end

-- The middle value of `key` among the soldiers in `list` (grunts left out): the median, so one
-- veteran or one rookie doesn't pull it. nil if there is nobody.
local function median(list, key)
    local xs = {}
    for _, t in ipairs(list) do
        if type(t) == "table" and t.coopGrunt ~= 1 and tonumber(t[key]) then xs[#xs + 1] = tonumber(t[key]) end
    end
    if #xs == 0 then return nil end
    table.sort(xs)
    local mid = math.floor((#xs + 1) / 2)
    return #xs % 2 == 1 and xs[mid] or (xs[mid] + xs[mid + 1]) / 2
end

-- 1.8.2 (owner): a grunt aims as well as the middle man of the squad he joins: the median skill
-- (in the campaign skill is the whole of a soldier's aim, urb_engine.lua:9871, and never grows for
-- a player's soldier). His XP stays the game's: 1.8.2 gave him the squad's median XP and level too,
-- but a level set by hand brings no promotion, so he never picked a speciality or a skill (calls
-- included), and a hit pays XP divided by level, so he never got there either. From 0 he levels up
-- in the battle like any rookie (owner, 1.8.3). Still no perks to start with, no veterancy saves.
-- (`tree`: the ranks of the player he comes with, coop_command.lua: Picked Men's aim on top,
-- Hardened Grunts' veterancy saves)
local function gruntLike(s, mates, tree)
    local skill = median(mates, "skill")
    if skill and skill > 0 then s.skill = math.floor(skill + 0.5) end
    local extra = command.gruntAim(tree)
    if extra > 0 and type(s.skill) == "number" then s.skill = s.skill + extra end
    local saves = command.gruntSaves(tree)
    if saves > 0 then s.maxSave, s.save = saves, saves end
    return s
end
campaign._gruntLike = gruntLike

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
    letters.mend(p.cimetery)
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
            p.deployedTroops[i] = campaign.recruitFor(p, asPlayer(p, newSoldier))
        end
    end
    return lost
end

-- A recruit taking a fallen man's place on the roster of profile p: Better Recruits (the
-- command tree, coop_command.lua) has him aim better.
function campaign.recruitFor(p, s)
    local extra = command.recruitAim(command.ranks(p))
    if type(s) == "table" and extra > 0 and type(s.skill) == "number" then s.skill = s.skill + extra end
    return s
end

-- After a mission, on profile p's roster: Field Hospital heals the wounded who came home.
function campaign.fieldHospital(p, tree)
    local heal = command.heal(tree or command.ranks(p))
    if heal <= 0 then return end
    for pos = 1, 6 do
        local s = campaign.cardSoldier(p, pos)
        if type(s) == "table" and isAlive(s) and tonumber(s.maxHealth) then
            s.health = math.min(s.maxHealth, (tonumber(s.health) or s.maxHealth) + heal)
        end
    end
end

-- fields only a mission uses; a soldier going home or abroad loses them
local BATTLE_TAGS = { "coopSeat", "coopOwner", "coopXpBefore", "coopNew", "coopNpc", "coopCapNoted", "selected", "coopDrop",
    "coopBoat", "coopBoatSpot" }
-- one whose battle ended while he was still coming down by parachute (campaign.startDrop) is
-- an ordinary soldier again at home
local function downFromDrop(s)
    if type(s) == "table" and s.coopDrop then s.playerControlled, s.npc = 1, 0 end
end
local function untag(s)
    downFromDrop(s)
    for _, k in ipairs(BATTLE_TAGS) do s[k] = nil end
    command.strip(s) -- (the command tree's buff and radio bonus are for one battle)
    local g = germans() -- (and so is what a doctrine gave him)
    if g and type(g.homeward) == "function" then pcall(g.homeward, s) end
    s.coopSquad = 1
    return s
end

-- Deep copy of plain data (soldiers are plain tables), depth-limited. What comes from another
-- machine goes through here before it reaches a save, so it also keeps it plain (security pass
-- 2026-12-21: before, any key and any length got in): keys are names or whole numbers, strings at
-- most COPY_TEXT long, numbers finite, at most COPY_KEYS entries a table (a soldier has some 300).
local COPY_KEYS, COPY_TEXT = 1500, 2000
local function copyData(v, depth)
    if type(v) ~= "table" then
        local tv = type(v)
        if tv == "number" then return (v == v and v > -1e15 and v < 1e15) and v or 0 end
        if tv == "string" then return #v <= COPY_TEXT and v or v:sub(1, COPY_TEXT) end
        if tv == "boolean" then return v end
        return nil
    end
    if (depth or 0) > 6 then return nil end
    local out, n = {}, 0
    for k, x in pairs(v) do
        local tk = type(k)
        if (tk == "string" and #k <= 64 and k:match("^[%a_][%w_]*$")) or (tk == "number" and k == math.floor(k) and k >= -100000 and k <= 100000) then
            n = n + 1
            if n > COPY_KEYS then break end
            out[k] = copyData(x, (depth or 0) + 1)
        end
    end
    return out
end
campaign.copyData = copyData

-- A soldier's id: the game's are random, 1 to 9999999999 (createAlliedSoldier), and 0 is its "no
-- target": a German whose nearest man has id 0 picks him, reads that as nobody, and stands idle, also
-- in front of everyone further away. sanitize made 0 of every number above a billion, nine ids in
-- ten, so nearly every battle had a teammate's soldier like that (found 2026-12-22, tests/aimtest;
-- there since 2026-11-12, "a target whose id is 0" in mnb_coop_main.lua).
local function goodId(id)
    id = tonumber(id)
    return id ~= nil and id >= 1 and id <= 9999999999 and id == math.floor(id)
end

-- ... and one that came from an older co-op (a roster, a battle under way) gets a new one.
function campaign.mendIds(troops)
    for _, t in ipairs(type(troops) == "table" and troops or {}) do
        if type(t) == "table" and not goodId(t.id) then t.id = randNbr(9999999999) end
    end
end

-- A soldier received over the network becomes a normal squad soldier: plain data
-- only, and the fields the game relies on forced to sane values.
local function sanitize(s)
    local t = copyData(s, 0) or {}
    t.faction, t.tag, t.playerControlled, t.npc = "allied", "allied", 1, 0
    t.health = tonumber(t.health) or 100
    t.maxHealth = tonumber(t.maxHealth) or 100
    t.dead = tonumber(t.dead) or 0
    t.xp = tonumber(t.xp) or 0
    t.id = goodId(t.id) and tonumber(t.id) or randNbr(9999999999)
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
    local g = germans() -- (German Side: the unit he belongs to)
    if not (g and g.isUnit(t.gsGroup)) then t.gsGroup = nil end
    for _, k in ipairs(BATTLE_TAGS) do t[k] = nil end
    letters.strip(t) -- (a fallen man's letter comes beside him, whole: coop_letters.lua)

    -- Fields the game turns into sprite or text names (security pass 2026-11-12): a value
    -- it never makes would make its drawing code fail on every machine that shows him.
    -- Each must name something the game has loaded; otherwise a safe default.
    local function loaded(name) return rawget(_G, name) ~= nil end
    -- every number finite and sane, every string short
    for k, v in pairs(t) do
        if k == "id" then -- (checked above: it goes past a billion)
        elseif type(v) == "number" and (v ~= v or v > 1e9 or v < -1e9) then t[k] = 0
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
        if type(s.coopUid) ~= "string" or foreignUid(s.coopUid) then s.coopUid = newUid() end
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

-- The player whose war the battle is: the save's owner, or in a teammate's campaign that teammate.
local function ownsTheWar(seat)
    return isOwnersSeat(seat) or (campaign.guest ~= nil and seat ~= nil and campaign.personIn(seat) == campaign.guest.id)
end
campaign.ownsTheWar = ownsTheWar

-- The command tree of the player in `seat` (coop_command.lua; it only touches his own soldiers):
-- the war's own player's is on the profile, a teammate's comes with his roster. {} for nobody.
function campaign.commandOf(seat)
    if seat == nil then return {} end
    if ownsTheWar(seat) or (seat == 1 and not campaign.guest) then return command.ranks(campaign.profile) end
    local fr = campaign.friendRosters[seat]
    return fr and fr.command or {}
end

-- The doctrine of the player in `seat` (a German war: German Side's script_doctrineCoop.lua makes, checks and plays it): this player's
-- own from his save, a teammate's as it came with his roster. nil without one.
function campaign.doctrineOf(seat)
    local g = germans()
    if not g or type(g.doctrineSheet) ~= "function" then return nil end
    if seat == 1 then return g.cleanDoctrine(g.doctrineSheet(campaign.own or campaign.profile)) end
    local fr = campaign.friendRosters[seat]
    return fr and fr.doctrine or nil
end
local function doctrineSheet(p)
    local g = germans()
    return g and type(g.doctrineSheet) == "function" and g.doctrineSheet(p) or nil
end
-- a soldier who goes home leaves behind what his player's doctrine gave him for the battle
local function homeward(s)
    local g = germans()
    if g and type(g.homeward) == "function" then pcall(g.homeward, s) end
    return s
end

-- The co-op ribbons on profile p (ids the registry knows), for the host: their bonuses go to the
-- player's own soldiers. Also cleans a list that came over the network.
function campaign.coopRibs(p)
    local out = {}
    for i, r in ipairs(type(p) == "table" and type(p.ribs) == "table" and p.ribs or {}) do
        r = tonumber(r)
        if i <= 400 and r and ribbons and ribbons.byId[r] and #out < 20 then out[#out + 1] = r end
    end
    return out
end

-- What the host needs to know of a player's own war, sent with his roster: won once (MASTER),
-- landed on Omaha (his trial of fire first), and the sector it is at (XP away from it).
local function warOf(p)
    return { finished = ops.wonWar(p), landed = ops.landed(p), at = ops.current(p) }
end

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
    elseif msg.t == "letters" then -- the letters home of my fallen, finished
        campaign.withProfile(function(p) letters.receive(p, msg.list) end)
    elseif msg.t == "front" then campaign.onFront(msg) -- a win: the sector on my map too
    elseif msg.t == "career" then campaign.queueCareer(msg) -- my career XP from the battle
    elseif msg.t == "campaign" then campaign.applyCampaign(msg) -- the battle was fought on my campaign
    elseif msg.t == "joinNo" then campaign.onJoinNo(msg) -- the pre-join screen's DEPLOY, refused
    elseif msg.t == "pulledBack" then campaign.onPulledBack() -- my soldiers pulled back alone
    else return false end
    return true
end

-- Teammate: why the host didn't let my soldiers into the battle (campaign.whyNotJoin). The pre-join
-- screen says it until the battle ends.
campaign.joinNo = nil
function campaign.onJoinNo(msg)
    campaign.joinNo = type(msg.why) == "string" and msg.why:sub(1, 120) or "You can't come into this battle"
    if mnbCoop and mnbCoop.notice then pcall(mnbCoop.notice, campaign.joinNo) end
end

function campaign.onPulledBack()
    campaign.joinNo = "You pulled back from this battle: you watch the rest of it"
    if mnbCoop and mnbCoop.notice then pcall(mnbCoop.notice, "Your soldiers pulled back: they are home, with what they earned") end
end

campaign.friendRosters = {} -- seat -> { steamId, soldiers = { {pos, soldier}, ... } }

-- Host: what the fair-play checks (coop_integrity.lua) found in a player's roster or campaign
-- sheet (`kind`), onto his lobby card. With the host's option refuseEdited on, a player whose save
-- shows any of it is sent away: true then (the message goes no further).
campaign.flagsOf = {} -- seat -> { roster = {...}, sheet = {...} }
function campaign.noteFlags(seat, kind, list)
    if net.role ~= "host" or seat == 1 then return false end
    local f = campaign.flagsOf[seat] or {}
    campaign.flagsOf[seat] = f
    f[kind] = (type(list) == "table" and #list > 0) and list or nil
    local all = {}
    for _, k in ipairs({ "roster", "sheet" }) do
        for _, line in ipairs(f[k] or {}) do if #all < integrity.MAX_REASONS then all[#all + 1] = line end end
    end
    if net.setFlags then net.setFlags(seat, all) end
    if #all == 0 then return false end
    local name = net.seats[seat] and net.seats[seat].name or ("player " .. seat)
    print(("[mnb_coop] %s's co-op save looks edited: %s"):format(name, table.concat(all, "; ")))
    if net.isOn("refuseEdited", false) and net.kick then
        net.kick(seat, "This host doesn't take edited co-op saves (" .. all[1] .. ")")
        campaign.flagsOf[seat] = nil
        return true
    end
    return false
end

-- "roster" from a client: the soldiers they would bring, in their order
function campaign.onClientMessage(seat, msg)
    if msg.t == "joinFight" then -- DEPLOY on the pre-join screen: in with the top four of the roster sent
        local fr = campaign.friendRosters[seat]
        local n = math.floor(tonumber(msg.n) or campaign.share())
        if fr then fr.deploy = math.max(1, math.min(campaign.share(), n)) end
        pcall(campaign.fillFreeSlots)
        return true
    end
    if msg.t ~= "roster" then return false end
    if type(msg.soldiers) ~= "table" then return true end
    -- what his save claims, checked before it is cleaned up (coop_integrity.lua): a flag on his
    -- card, or with refuseEdited on, he is sent away
    local sid = net.seats[seat] and net.seats[seat].steamId
    local flags = integrity.roster(msg, sid, campaign.own or campaign.profile, ribbons)
    if campaign.noteFlags(seat, "roster", flags) then return true end
    local list = {}
    for i = 1, math.min(6, #msg.soldiers) do
        local e = msg.soldiers[i]
        local pos = type(e) == "table" and tonumber(e.pos)
        if pos and pos >= 1 and pos <= 6 and type(e.soldier) == "table" then
            list[#list + 1] = { pos = math.floor(pos), soldier = sanitize(e.soldier) }
        end
    end
    local at = tonumber(msg.at)
    local old = campaign.friendRosters[seat]
    campaign.friendRosters[seat] = { steamId = net.seats[seat] and net.seats[seat].steamId, soldiers = list, finished = msg.finished == true,
        landed = msg.landed ~= false, at = ops.sector(at) and math.floor(at) or nil, -- (an older teammate says nothing: landed)
        deploy = old and old.steamId == (net.seats[seat] and net.seats[seat].steamId) and old.deploy or nil,
        ribs = campaign.coopRibs({ ribs = msg.ribs }), -- (his co-op ribbons: their bonuses for his soldiers)
        doctrine = germans() and type(germans().cleanDoctrine) == "function" and germans().cleanDoctrine(msg.doctrine) or nil,
        bring = bring and bring.clean(msg.bring) or nil, -- (coop_bring.lua)
        command = command.claimed(msg.command, msg.cmdEarned) } -- (his command tree: for his soldiers and grunts)
    log("seat %d sent %d soldiers", seat, #list)
    pcall(campaign.reseat) -- back in a battle that still has their soldiers: theirs to command again
    pcall(campaign.fillFreeSlots) -- joined during a mission: in as reinforcements, if a slot is free
    return true
end

-- Who in the lobby hasn't won the war once yet (names; a teammate whose roster isn't here
-- yet counts). MASTER opens when nobody is left: the soldiers lost in it are lost for good, so nobody
-- is taken there before they have seen the rest.
function campaign.unfinished()
    local out, p = {}, campaign.own or campaign.profile
    if type(p) ~= "table" or not ops.wonWar(p) then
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
    return "Opens when everyone here has won the war once. Still to do it: " .. table.concat(who, ", ") .. "."
end

-- Host: the teammate in `seat` (roster `fr`) fights in this battle, or only watches it: who hasn't
-- landed on Omaha Beach fights nowhere else first (his trial of fire, plans/front-line.md topic 1),
-- and who hasn't won the war once stays out of MASTER.
function campaign.mayFight(fr)
    local p = campaign.profile
    local op = type(p) == "table" and type(p.coopOp) == "table" and p.coopOp or nil
    if not fr then return true end
    if op and op.sector ~= 1 and fr.landed == false then return false end
    if op and ops.diff(op.diff).finished and not fr.finished then return false end
    return true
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
    local hold = type(p.coopOp) == "table" and p.coopOp.hold == true
    local share = hold and 6 or campaign.SHARE

    local usedIds = {}
    for _, t in ipairs(troops) do if type(t) == "table" and t.id then usedIds[t.id] = true end end
    local slots, slotSeats, slotPos, slotOwners, slotUids, slotFirst = {}, {}, {}, {}, {}, {}
    local function add(s, seat, pos)
        s.coopSquad, s.coopSeat, s.coopPos = 1, seat, pos
        if type(s.coopUid) ~= "string" then s.coopUid = newUid() end
        s.coopXpBefore = tonumber(s.xp) or 0
        if not goodId(s.id) or usedIds[s.id] then s.id = randNbr(9999999999) end
        usedIds[s.id] = true
        local k = #slots + 1 -- (pos and the owner can be nil: a grunt, a recruit, nobody's seat)
        slots[k], slotSeats[k], slotPos[k] = s, seat, pos
        slotUids[k], slotFirst[k] = s.coopUid, s.coopUid
        local sitting = net.seats[seat]
        slotOwners[k] = sitting and (sitting.steamId or sitting.name) or nil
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
        local fr = campaign.friendRosters[seat]
        if not isOwnersSeat(seat) and campaign.mayFight(fr) then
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

    -- a player alone gets two grunts (whoever only watches doesn't count)
    local fighting, lone = {}, nil
    for k = 1, #slots do
        if not fighting[slotSeats[k]] then fighting[slotSeats[k]], lone = true, (lone == nil) and slotSeats[k] or false end
    end
    if lone and not hold then
        local mates = {}
        for k = 1, #slots do if slotSeats[k] == lone then mates[#mates + 1] = slots[k] end end
        local tree = campaign.commandOf(lone) -- (Extra Grunt, Picked Men)
        for _ = 1, campaign.GRUNTS + command.grunts(tree) do add(gruntLike(asPlayer(p, newGrunt), mates, tree), lone, nil) end
    end

    for i = #slots, 1, -1 do table.insert(troops, 1, slots[i]) end
    p.coopHome = home
    p.coopSlotSeats, p.coopSlotPos, p.coopSlotOwners = slotSeats, slotPos, slotOwners
    p.coopSlotUids, p.coopSlotFirst = slotUids, slotFirst -- who stands in each slot now / who it was given to
    p.coopSquadTarget = #slots
    -- fallen = the uids of the dead told about; menFor = the players the Germans are sized for
    -- (campaign.updateFight); forward = who has been past the start line (a lone retreat)
    p.coopMission = { seats = missionSeats, share = share, fallen = {}, forward = {}, retreated = {} }
    p.coopMission.menFor = campaign.fightingCount(p)
    -- the war it is fought in: encircled, flank attacks (topic 6); a Hold has its waves instead (topic 7)
    p.coopMission.encircled, p.coopMission.ahead = (ops.encircled(p) and not hold) or nil, ops.ahead(p)
    p.coopMission.hold = hold or nil
    print(string.format("[mnb_coop] mission squad: %d soldiers, %d each for %d player(s)%s", #slots, share, #seats,
        lone and ", with two grunts" or ""))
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
    if type(p.coopSlotUids) == "table" then campaign.followSwaps(p) end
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
    downFromDrop(c)
    for _, tag in ipairs(BATTLE_TAGS) do c[tag] = nil end
    command.strip(c)
    return homeward(c)
end

function campaign.tellFallen(seat, uid)
    local p = campaign.profile
    local body = bodyOf(p, uid)
    -- a teammate's soldier dead in this host's battle: remembered on the host's own save, so he
    -- can't come back alive in a later game here (coop_integrity.lua)
    local s = net.role == "host" and seat ~= 1 and net.seats[seat]
    if s and s.steamId then integrity.sawFall(campaign.own or p, s.steamId, uid, body and body.name) end
    -- (his letter home beside him: a soldier's own texts are cut short on the way; finished when the mission
    -- is over, campaign.sendLetters)
    local mission = type(p.coopMission) == "table" and p.coopMission
    if mission and type(uid) == "string" then
        mission.fellSeat = mission.fellSeat or {}
        mission.fellSeat[uid] = seat
    end
    tell(seat, { t = "kia", uid = uid, soldier = body and plainSoldier(body) or nil, day = p.dayz, letter = letters.of(body) })
end

-- The letters home of this mission, now that the game has finished them (how many fell on the patrol, whom
-- a medic had saved): to each player his own men's.
function campaign.sendLetters(p)
    local mission = type(p.coopMission) == "table" and p.coopMission or {}
    for seat, list in pairs(letters.finished(p, mission.fellSeat or {})) do
        tell(seat, { t = "letters", list = list })
    end
end

-- Faces swapped in the face bar (the game's drag, main.lua:6908-6912; a teammate's, coop_squad.lua
-- runSwap) move soldiers between squad slots. Each slot's records (seat, card, owner, uid) go with
-- their soldier, found by his coopUid. (Until 1.7.1 they stayed behind: the next frame both slots
-- looked replaced, and the two who swapped were told to their player as fallen, 2026-12-20.)
-- A slot whose soldier came from nowhere (the game's replacement) keeps its own, or the ones left.
local SLOT_FIELDS = { "coopSlotSeats", "coopSlotPos", "coopSlotOwners", "coopSlotUids", "coopSlotFirst" }

function campaign.followSwaps(p)
    local uids, troops = p.coopSlotUids, p.deployedTroops
    local n = tonumber(p.coopSquadTarget) or 6
    local at = {}
    for i = 1, n do if type(uids[i]) == "string" then at[uids[i]] = i end end
    local from, used, moved = {}, {}, false
    for i = 1, n do
        local t = troops[i]
        local k = type(t) == "table" and type(t.coopUid) == "string" and at[t.coopUid] or nil
        if k and not used[k] then
            from[i], used[k] = k, true
            if k ~= i then moved = true end
        end
    end
    if not moved then return false end
    for i = 1, n do if not from[i] and not used[i] then from[i], used[i] = i, true end end
    local left = {}
    for k = 1, n do if not used[k] then left[#left + 1] = k end end
    for i = 1, n do if not from[i] then from[i] = table.remove(left, 1) or i end end
    for _, field in ipairs(SLOT_FIELDS) do
        local old = p[field]
        if type(old) == "table" then
            local new = {}
            for k, v in pairs(old) do new[k] = v end
            for i = 1, n do new[i] = old[from[i]] end
            p[field] = new
        end
    end
    return true
end

-- Every battle frame: a squad soldier who died is told to his player at once. It is final
-- then: leaving, a crash or a lost mission doesn't bring him back.
function campaign.watchCasualties()
    local p = campaign.profile
    if not campaign.active or type(p) ~= "table" or type(p.coopMission) ~= "table" or type(p.coopSlotUids) ~= "table" then return end
    campaign.followSwaps(p)
    local troops, uids, mission = p.deployedTroops, p.coopSlotUids, p.coopMission
    mission.fallen = mission.fallen or {}
    for i = 1, tonumber(p.coopSquadTarget) or 6 do
        local t, uid = troops[i], uids[i]
        local grunt = type(uid) == "string" and uid:sub(1, 6) == "grunt:"
        if grunt and type(t) == "table" and t.faction == "allied" then
            -- a grunt: nobody's to mourn. The game put him on the memorial (urb_engine.lua:42220); off
            -- again. A replacement the game sends into his place is a grunt too.
            if t.coopUid ~= uid or not isAlive(t) then
                for k = #(p.cimetery or {}), 1, -1 do
                    local g = p.cimetery[k]
                    if type(g) == "table" and (g == t or (g.coopUid == uid)) then table.remove(p.cimetery, k) end
                end
            end
            if t.coopUid ~= uid then
                t.coopGrunt, t.coopUid = 1, "grunt:" .. newUid()
                uids[i] = t.coopUid
            end
        elseif type(t) == "table" and t.coopNpc ~= 1 and t.faction == "allied" and uid then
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
        if seat and type(t) == "table" and t.coopNpc ~= 1 and t.coopGrunt ~= 1 and t.faction == "allied" then
            results[seat] = results[seat] or {}
            results[seat][#results[seat] + 1] = { pos = (p.coopSlotPos or {})[i], first = first[i], soldier = plainSoldier(t) }
        end
    end
    for seat, list in pairs(results) do campaign.deliverResults(seat, list) end
    campaign.sendLetters(p) -- (after them: his cross stands by then)
end

-- One teammate's soldiers as they came out of the battle: at its end, or when he pulled them out
-- alone (campaign.retreatAlone).
function campaign.deliverResults(seat, list)
    local p = campaign.profile
    -- (the XP his soldiers earned so far: his command points; once, the tally starts again)
    local m = type(p.coopMission) == "table" and p.coopMission or {}
    local earned = type(m.earned) == "table" and tonumber(m.earned[seat]) or 0
    if type(m.earned) == "table" then m.earned[seat] = nil end
    tell(seat, { t = "results", soldiers = list, day = p.dayz, earned = earned > 0 and earned or nil })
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
    -- the ones who pulled back alone (campaign.retreatAlone), as they were when they left
    for pos, t in pairs(type(p.coopMission.backHome) == "table" and p.coopMission.backHome or {}) do
        pos = tonumber(pos)
        if pos and type(t) == "table" and not back[pos] then
            back[pos] = t
            if t.coopXpBefore and isAlive(t) then gains[#gains + 1] = (tonumber(t.xp) or 0) - t.coopXpBefore end
        end
    end
    for i = k, 1, -1 do table.remove(troops, i) end
    -- soldiers who pulled out with a player who left are gone for good
    for i = #troops, 1, -1 do
        if type(troops[i]) == "table" and troops[i].coopNpc == 1 then table.remove(troops, i) end
    end

    -- the host's roster back in its order; home soldiers get half the average gain (more with Home Drill)
    local tree = command.ranks(p)
    local home = p.coopHome or {}
    local sum = 0
    for _, g in ipairs(gains) do sum = sum + g end
    local half = #gains > 0 and math.floor(sum / #gains * command.homeShare(tree)) or 0
    -- the XP his own soldiers earned: command points (a teammate's go with his results)
    local earned = 0
    for seat, xp in pairs(type(p.coopMission.earned) == "table" and p.coopMission.earned or {}) do
        if isOwnersSeat(tonumber(seat)) then earned = earned + (tonumber(xp) or 0) end
    end
    local points = command.credit(p, earned)
    for pos = 1, 6 do
        local s = back[pos] or home[pos]
        if type(s) ~= "table" then s = asPlayer(p, newSoldier) end
        if not back[pos] and half >= 1 and isAlive(s) then
            campaign.plainXp = true -- (from what the field earned, at the battle's rate already)
            pcall(asPlayer, p, giveXp, s, half)
            campaign.plainXp = false
        end
        untag(s)
        if type(s.coopUid) ~= "string" then s.coopUid = newUid() end
        table.insert(troops, pos, s)
    end
    -- the host's dead are gone the same way a teammate's are (before 1.6 they stayed on the
    -- roster, shown as going, until the next mission started)
    local lost = campaign.replaceFallen(p)
    campaign.fieldHospital(p, tree)
    p.coopMission, p.coopHome = nil, nil
    p.coopSquadTarget = 6
    p.coopSlotSeats = { 1, 1, 1, 1, 1, 1 }
    p.coopSlotPos = { 1, 2, 3, 4, 5, 6 }
    p.coopSlotOwners, p.coopSlotUids, p.coopSlotFirst = {}, nil, nil
    campaign.awardOriginals(p)
    campaign.save()
    if #lost > 0 and mnbCoop and mnbCoop.notice then pcall(mnbCoop.notice, "Killed in action: " .. table.concat(lost, ", ")) end
    if points > 0 and mnbCoop and mnbCoop.notice then
        pcall(mnbCoop.notice, ("+%d command point%s (COMMAND tab)"):format(points, points == 1 and "" or "s"))
    end
    print("[mnb_coop] mission settled: squad back on the rosters")
    return lost
end

-- Omaha Beach won for the first time (ops.record set coopOriginalsDue): the game's Original Six
-- award (urb_engine.lua:6711) for this player's whole roster, the men who stayed home too
-- (plans/front-line.md topic 1). Given once the soldiers are home, so the ones coming back from
-- the battle have it.
function campaign.awardOriginals(p)
    if type(p) ~= "table" or p.coopOriginalsDue ~= 1 or type(p.coopMission) == "table" then return end
    p.coopOriginalsDue = nil
    for pos = 1, 6 do
        local s = campaign.cardSoldier(p, pos)
        if type(s) == "table" and isAlive(s) then
            if type(s.awards) ~= "table" then s.awards = {} end
            local has = false
            for _, a in ipairs(s.awards) do if type(a) == "table" and a.name == "Original Six" then has = true end end
            if not has then s.awards[#s.awards + 1] = { name = "Original Six", called = 0, icon = 11 } end
            s.og = 1
        end
    end
    log("Omaha Beach: the Original Six award for the whole roster")
end

-- A battle under way given up: what happened in it stays, and the soldiers go home.
function campaign.abandon()
    local p = campaign.profile
    if not campaign.active or not campaign.underWay(p) then return false end
    campaign.settleMission()
    p = campaign.profile
    p.ui_gameStarted, p.ui_mapReset = 0, 1
    local war = type(p.coopOp) == "table" and p.coopOp.war
    if type(p.coopOp) == "table" then p.coopOp.field = 0 end
    -- (a German war: a lost day, for the one whose battle it was)
    if war and not campaign.guest then campaign.warDay(p, { war = war.type, won = false }) end
    campaign.save()
    return true, war and war.type or nil
end

-- The game's end-of-mission bookkeeping ran (host). won: the map was passed. The sector goes
-- on the host's map and on every teammate's, and everyone's soldiers are settled for them.
function campaign.missionOver(won)
    campaign.track()
    local p = campaign.profile
    if not campaign.active or type(p) ~= "table" then return end
    local op = p.coopOp
    -- teammates whose own war is behind this battle: a win here pulls them forward (Pathfinder, topic 8)
    local pulled = 0
    if won and type(op) == "table" and not op.war and type(p.coopMission) == "table" then
        for seat, fr in pairs(campaign.friendRosters) do
            local fought = (p.coopMission.seats or {})[seat] ~= nil or (seat == 1 and campaign.guest)
            if fought and not ownsTheWar(seat) and fr.landed ~= false and tonumber(fr.at) and fr.at < (tonumber(op.sector) or 0) then pulled = pulled + 1 end
        end
    end
    local sector, secured, kind, closed = ops.finish(p, won)
    if sector and op.war then
        -- a German war (German Side): the front of everyone who was there moves by the same
        -- (outcome: how far his own front moves and what he takes along, by his doctrine and what happened: German Side's Co.outcomes)
        local g = germans()
        local ok, all = pcall(function() return g and type(g.outcomes) == "function" and g.outcomes(op.war.type, won and true or false) or {} end)
        if not ok then print("[mnb_coop] the doctrine's outcomes: " .. tostring(all)) all = {} end
        local function msg(seat) return { t = "front", war = op.war.type, diff = op.war.level or op.diff, won = won and true or false, outcome = all[seat] } end
        for seat = 2, net.MAX_SEATS do
            if net.role == "host" and net.seats[seat] then net.sendTo(seat, msg(seat)) end
        end
        if campaign.guest then tell(1, msg(1)) else campaign.warDay(p, msg(1)) end
    -- the battle's result, the same for everyone it counts for (plans/front-line.md topic 1): a win on
    -- the map, and the days ahead (first try +1, after a retry 0, lost -1). own: it is his war.
    elseif sector then
        local msg = { t = "front", sector = sector, diff = op.diff, won = won and true or false, kind = kind }
        for seat = 2, net.MAX_SEATS do
            if net.role == "host" and net.seats[seat] then
                local m = msg
                if ownsTheWar(seat) then m = copyData(msg, 0) m.own = true end
                net.sendTo(seat, m)
            end
        end
        if campaign.guest then
            tell(1, msg)
        else
            -- the war's own player is this one: his ribbons (topic 8)
            if won and ribbons then
                pcall(ribbons.missionWon, p, op.diff)
                if kind == "hold" then pcall(ribbons.giveOn, p, 208) end
                if pulled > 0 and ribbons.statOn(p, "pulled", pulled) >= 5 then pcall(ribbons.giveOn, p, 211) end
            end
            if ribbons and ops.ahead(p) >= ops.MAX_AHEAD then pcall(ribbons.giveOn, p, 210) end
            if mnbCoop and mnbCoop.notice then
                if won and secured then pcall(mnbCoop.notice, ops.sector(sector).name .. " is secured") end
                if won and kind == "hold" then pcall(mnbCoop.notice, "The Hold is won: your war is out of the pocket") end
                if closed then pcall(mnbCoop.notice, "Encircled: " .. ops.ENCIRCLE_AT .. " days ahead, the line has closed behind you. Only a Hold breaks out") end
            end
        end
    end
    if sector and campaign.guest then campaign.sendCampaign(p, won, pulled) end
    campaign.sendResults()
    campaign.save()
end

-- A German war's mission is over (msg.war: its kind), on the war of one who was there.
function campaign.warDay(p, msg)
    local g = ops.german(p) and ops.germanWar()
    if not g or not g.mission(msg.war) then return end
    if msg.won == true and ribbons then pcall(ribbons.missionWon, p, math.min(tonumber(msg.diff) or 1, 4)) end
    local text = g.result(p, msg.war, msg.won == true, tonumber(msg.diff), type(msg.outcome) == "table" and msg.outcome or nil) -- (how hard: what his command abilities' numbers lose)
    ops.warOf(p) -- (tomorrow's conditions)
    if text and mnbCoop and mnbCoop.notice then pcall(mnbCoop.notice, text) end
end

-- Teammate: a win with the host, as it counts on your own map (ops.recordFor: your own sector, or
-- one step forward when the battle was ahead of your war; nothing when it was behind it).
-- A lost battle that counts on your war (in your sector or ahead of it) costs a day ahead (topic 5).
function campaign.onFront(msg)
    if msg.war then return campaign.withProfile(function(p) campaign.warDay(p, msg) end) end
    if not ops.sector(msg.sector) then return end
    local counted, secured, closed
    local hold = msg.kind == "hold"
    local kind = (msg.won == false and "lost") or (msg.kind == "retry" and "retry") or "first"
    campaign.withProfile(function(p)
        -- every mission won counts its difficulty's points (topic 8); a teammate's Hold won: the relief
        if kind ~= "lost" and ribbons then
            ribbons.missionWon(p, msg.diff)
            if hold and not msg.own then ribbons.giveOn(p, 209) end
        end
        if kind == "lost" then
            if ops.countsFor(p, msg.sector) then counted, closed = 0, ops.addResult(p, "lost") end
        elseif not hold then -- (a Hold won breaks the pocket of the war it was fought in, and moves nobody's map: topic 7)
            counted, secured = ops.recordFor(p, msg.sector, msg.diff)
            if counted then closed = ops.addResult(p, kind) end
        end
        if ribbons and ops.ahead(p) >= ops.MAX_AHEAD then ribbons.giveOn(p, 210) end
    end)
    if not (mnbCoop and mnbCoop.notice) then return end
    if counted and counted ~= 0 then
        local s = ops.sector(counted)
        local how = counted == tonumber(msg.sector) and "" or " (pulled forward by a teammate's war)"
        pcall(mnbCoop.notice, s.name .. (secured and " is secured on your map" or ": a win on your map") .. how)
    end
    if closed then pcall(mnbCoop.notice, "Encircled: your war is " .. ops.ENCIRCLE_AT .. " days ahead, the line has closed behind it. Only a Hold breaks out") end
end

-- Host: a player left mid-mission. Their soldiers go with
-- them: they walk off the nearest edge (top or bottom) and are gone. Nothing that
-- happens to them counts (no results go back; their roster stays as it was). Their
-- slots are free: a player who joins during the mission brings soldiers in there.
local LEAVE_TIMEOUT = 30 -- seconds; a soldier who can't reach the edge is taken off anyway

-- A squad soldier goes: he walks off the nearest edge, top or bottom (left: he pulled back to the
-- start line), and nobody commands him on the way.
local function pullOut(t, left)
    t.coopNpc, t.coopLeaving, t.coopLeftAt, t.coopSquad = 1, 1, love.timer.getTime(), nil
    t.selected = false
    if left then
        t.coopExitX, t.coopExitY = -200, nil
    else
        t.coopExitY = ((tonumber(t.y) or 360) < 360) and -200 or 920
    end
end

function campaign.onSeatLeft(seat)
    campaign.friendRosters[seat] = nil
    campaign.flagsOf[seat] = nil
    local p = campaign.profile
    if not campaign.active or type(p) ~= "table" or type(p.coopMission) ~= "table" then return end
    if type(player) ~= "table" or player.gameState ~= 0 then return end
    for _, t in ipairs(p.deployedTroops or {}) do
        if type(t) == "table" and t.coopSquad == 1 and t.coopSeat == seat then pullOut(t) end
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
    -- Those walking off still count in the game's squad (squadSize): the mission is won when every
    -- squad soldier is past the end line, and lost when every one is back past the start line
    -- (urb_engine.lua:6641, 6753). Once everyone else is past the one or back past the other, the
    -- ones leaving are taken off at once, so they don't hold that up.
    local standing, past, back = 0, 0, 0
    for i = 1, tonumber(p.coopSquadTarget) or 6 do
        local t = p.deployedTroops[i]
        if type(t) == "table" and t.coopLeaving ~= 1 and t.playerControlled == 1 and t.faction == "allied"
            and (tonumber(t.health) or 0) > 10 and (tonumber(t.dead) or 0) == 0 then
            standing = standing + 1
            if (tonumber(t.x) or 0) > (tonumber(player.endLine) or 12600) then past = past + 1 end
            if (tonumber(t.x) or 0) < 300 then back = back + 1 end
        end
    end
    local hurry = standing > 0 and (past == standing or back == standing)
    local leaving = campaign.boatsLeave(p) -- (a boat whose men all leave backs out with them)
    for _, t in ipairs(p.deployedTroops or {}) do
        if type(t) == "table" and t.coopLeaving == 1 then
            local gone = hurry or (tonumber(t.y) or 0) < -80 or (tonumber(t.y) or 0) > 800 or (tonumber(t.x) or 0) < -80
                or now - (t.coopLeftAt or now) > LEAVE_TIMEOUT or now < (t.coopLeftAt or now) or not isAlive(t)
                or (t.coopBoat and not leaving[t.coopBoat]) -- (in a boat others still ride: nowhere to walk to)
                or t.coopBoatOut -- (his boat has backed off the screen)
                or (t.coopExitBoat and math.abs((tonumber(t.x) or 0) - (t.coopExitX or 0)) + math.abs((tonumber(t.y) or 0) - (t.coopExitY or 0)) < 30)
            if gone then
                t.coopLeaving, t.coopGone, t.coopBoat, t.coopBoatSpot, t.coopExitBoat, t.coopBoatOut = nil, 1, nil, nil, nil, nil
                t.playerControlled, t.npc = 0, 1
                t.x, t.y, t.targetx, t.targety = -9999, -9999, -9999, -9999
            elseif t.coopBoat then
                t.targetx, t.targety, t.selected = t.x, t.y, false -- (riding his boat out: updateBoats carries him)
            else
                t.targetx, t.targety = t.coopExitX or t.x, t.coopExitY or t.y
                t.selected = false
            end
        end
    end
    campaign.fillFreeSlots()
    campaign.updateFight()
end

-- ---------------------------------------------------------------- host: joining and leaving a battle
-- (plans/front-line.md topics 10-12) A teammate who comes in during a battle picks his four on the
-- pre-join screen (lobby.drawJoin) and they come in near the front, from the top or the bottom
-- edge. A lone player's grunts pull out then, and come back when he is alone again. Germans follow
-- players: a quarter more of them come in with each player past the first, and when one goes, as
-- many Germans with nobody in sight leave the map, so leaving and coming back gains nothing. A
-- player can pull his soldiers back past the start line alone: they go home with what they
-- earned, it costs no day, and he watches the rest of the battle.

-- Around the game's clearNPCs (mnb_coop_main.lua): the soldiers parked in squad slots look like
-- squad soldiers to it for that moment, so it leaves them where they are.
function campaign.holdSlots()
    local p = campaign.profile
    if type(p) ~= "table" or type(p.coopMission) ~= "table" or type(p.deployedTroops) ~= "table" then return nil end
    local kept = {}
    for i = 1, tonumber(p.coopSquadTarget) or 6 do
        local t = p.deployedTroops[i]
        if type(t) == "table" and t.faction == "allied" and t.playerControlled ~= 1 then
            kept[t] = t.playerControlled
            t.playerControlled = 1
        end
    end
    return kept
end

function campaign.releaseSlots(kept)
    for t, pc in pairs(kept) do t.playerControlled = pc end
end

-- whose squad slot i is: "owner" (this save's player) or the person's id
local function slotPerson(p, i)
    local seat = (p.coopSlotSeats or {})[i]
    if isOwnersSeat(seat) then return "owner" end
    return (p.coopSlotOwners or {})[i] or ("seat" .. tostring(seat))
end

-- How many players fight in the battle now: people with soldiers of their own in it who haven't
-- pulled out (the fallen count: their player is still in it). Grunts are nobody's. Also
-- { person = one of his slots }.
function campaign.fightingCount(p)
    p = p or campaign.profile
    local set, n = {}, 0
    if type(p) ~= "table" or type(p.deployedTroops) ~= "table" then return 0, set end
    for i = 1, tonumber(p.coopSquadTarget) or 6 do
        local t = p.deployedTroops[i]
        if type(t) == "table" and t.coopNpc ~= 1 and t.coopGrunt ~= 1 and t.faction == "allied" then
            local who = slotPerson(p, i)
            if not set[who] then set[who], n = i, n + 1 end
        end
    end
    return n, set
end

-- A newcomer's place in the squad: a slot whose soldier is gone (pulled out, off the map), else a
-- new one after the last, up to 12 (whoever stood there, an NPC or a German, goes to the end of the
-- list). nil: no room yet.
local function takeSlot(p, s)
    local troops = p.deployedTroops
    local n = tonumber(p.coopSquadTarget) or 6
    for i = 1, n do
        local t = troops[i]
        if type(t) == "table" and t.coopNpc == 1 and t.coopGone == 1 then
            troops[i] = s
            troops[#troops + 1] = t -- (parked out of the squad: the game clears him after the mission)
            return i
        end
    end
    if n >= maxSquad() then return nil end
    n = n + 1
    if troops[n] ~= nil then troops[#troops + 1] = troops[n] end
    troops[n] = s
    p.coopSquadTarget = n
    return n
end

-- how many newcomers the squad has room for now
local function roomFor(p)
    local n, room = tonumber(p.coopSquadTarget) or 6, 0
    for i = 1, n do
        local t = p.deployedTroops[i]
        if type(t) == "table" and t.coopNpc == 1 and t.coopGone == 1 then room = room + 1 end
    end
    return room + math.max(0, maxSquad() - n)
end

-- Soldier s of the player in `seat` (pos: his roster card; nil for a grunt) into the battle at x, y,
-- heading for tx, ty. Returns his slot, or nil if there is no room.
local function bringIn(p, s, seat, pos, x, y, tx, ty)
    local usedIds = {}
    for _, t in ipairs(p.deployedTroops) do if type(t) == "table" and t.id then usedIds[t.id] = true end end
    s.coopSquad, s.coopSeat, s.coopPos = 1, seat, pos
    s.coopXpBefore = tonumber(s.xp) or 0
    if not goodId(s.id) or usedIds[s.id] then s.id = randNbr(9999999999) end
    if type(s.coopUid) ~= "string" then s.coopUid = newUid() end
    s.x, s.y, s.targetx, s.targety = x, y, tx, ty
    s.state, s.morale = "idle", math.max(tonumber(s.morale) or 100, 30)
    s.playerControlled, s.npc, s.selected = 1, 0, false
    -- his veterancy saves, as the game gives them at a battle's start (bcChecks.lua:548); Pocket Survivor's one more
    s.save = (tonumber(s.maxSave) or 0) + ((ribbons and s.coopGrunt ~= 1 and ribbons.listHas(campaign.ribsOf(seat), 208)) and 1 or 0)
    if s.coopGrunt ~= 1 then command.applyStart(s, campaign.commandOf(seat), true) end -- (his player's tree)
    local i = takeSlot(p, s)
    if not i then return nil end
    p.coopSlotSeats, p.coopSlotPos, p.coopSlotOwners = p.coopSlotSeats or {}, p.coopSlotPos or {}, p.coopSlotOwners or {}
    p.coopSlotSeats[i], p.coopSlotPos[i] = seat, pos
    local sitting = net.seats[seat]
    p.coopSlotOwners[i] = sitting and (sitting.steamId or sitting.name) or nil
    if p.coopSlotUids then p.coopSlotUids[i] = s.coopUid end
    if p.coopSlotFirst then p.coopSlotFirst[i] = s.coopUid end
    return i
end

-- (plans/front-line.md topic 2) A squad joining a battle ahead of its own war comes by parachute; one
-- behind walks in, attached to the company; into a pocket (encircled), always by parachute. The
-- war's own player never does. They come down where they would have walked to.
function campaign.byChute(p, seat)
    if seat == nil or ownsTheWar(seat) then return false end
    local m, op = p.coopMission, p.coopOp
    if type(m) == "table" and (m.encircled or m.hold) then return true end
    if type(op) == "table" and op.war then return false end -- (a German war: nobody's is further than another's)
    local fr = campaign.friendRosters[seat]
    return fr ~= nil and tonumber(fr.at) ~= nil and type(op) == "table" and fr.at < (tonumber(op.sector) or 0)
end

-- A drop (owner, 2026-12-20: "the men must not be on the field until they land"). The game's C-47
-- (spawnAlliedCargo, urb_engine.lua:17166, as A Bridge Too Far flies it) starts DROP_LEAD px behind
-- the drop and crosses the screen; each man's parachute opens as its middle passes over him, and he
-- is in the battle when his parachute comes down, CHUTE_TIME later (the game's own parachuteAllied
-- lives 5 s, particlesSystem.lua:468). Until then he keeps his squad slot but is parked off the map,
-- not player-controlled (so the game's win and retreat checks, urb_engine.lua:6634, leave him out).
-- Everything is kept on the soldier (t.coopDrop), so a battle saved half way carries on.
local DROP_LEAD, CHUTE_TIME, PLANE_SPEED, PLANE_MIDDLE = 2400, 5, 3250, 450
campaign.CHUTE_TIME = CHUTE_TIME

local function parkForDrop(t)
    t.playerControlled, t.npc, t.selected = 0, 1, false
    t.x, t.y, t.targetx, t.targety = -9999, -9999, -9999, -9999
end

-- squad slots `slots` of profile p come down by parachute, from where they stand now
local function startDrop(p, slots)
    local minX
    for _, i in ipairs(slots) do
        local t = p.deployedTroops[i]
        if type(t) == "table" and tonumber(t.x) then minX = math.min(minX or t.x, t.x) end
    end
    if not minX then return end
    local plane, first = minX - DROP_LEAD, true
    for _, i in ipairs(slots) do
        local t = p.deployedTroops[i]
        if type(t) == "table" and tonumber(t.x) then
            local open = math.max(0, (t.x - plane - PLANE_MIDDLE) / PLANE_SPEED) -- (the plane's middle over him)
            t.coopDrop = { x = t.x, y = tonumber(t.y) or 360, t = 0, open = open, land = open + CHUTE_TIME, plane = first and plane or nil }
            first = false
            parkForDrop(t)
        end
    end
end
campaign._startDrop = startDrop -- (tests)

-- the game's own parachute at x, y (createAirborneParachute, urb_engine.lua:17038). Its kind is
-- renamed: the game's would land a paratrooper of its own when it ends (particlesSystem.lua:73-86).
local function chuteAt(x, y)
    if type(addParticle) ~= "function" or type(player) ~= "table" or type(player.topParticles) ~= "table" then return end
    local part = {}
    addParticle(part, "parachuteAllied", x, y, 0)
    part.typez = "coopChute"
    table.insert(player.topParticles, part)
end

local function playAt(sound, x)
    if not sound then return end
    pcall(function()
        local s = sound:clone()
        if type(ambiantScale) == "function" then s:setVolume(ambiantScale(x, 360)) end
        s:play()
    end)
end

-- Host, every battle frame (battle time dt): the planes, the parachutes, the landings.
local lastOpenSound = -10
local function updateDrops(p, dt)
    local now = love.timer.getTime()
    for i = 1, tonumber(p.coopSquadTarget) or 6 do
        local t = p.deployedTroops[i]
        local d = type(t) == "table" and t.coopDrop
        if type(d) == "table" then
            d.t = (tonumber(d.t) or 0) + dt
            if d.plane then
                if type(spawnAlliedCargo) == "function" then pcall(spawnAlliedCargo, d.plane) end
                d.plane = nil
            end
            if not d.chute and d.t >= (tonumber(d.open) or 0) then
                d.chute = true
                chuteAt(d.x, d.y)
                if now - lastOpenSound > 1 then
                    lastOpenSound = now
                    playAt(rawget(_G, "paraDrop"), d.x)
                end
            end
            if d.t >= (tonumber(d.land) or CHUTE_TIME) or not isAlive(t) then
                -- down: in the battle where his parachute landed, the parachute left on the ground
                t.coopDrop = nil
                t.x, t.y, t.targetx, t.targety = d.x, d.y, d.x, d.y
                t.playerControlled, t.npc, t.selected = 1, 0, false
                if type(player.deco) == "table" then
                    player.deco[#player.deco + 1] = { name = "groundParachute", x = d.x, y = d.y, size = 10, rotation = math.rad(randNbr(360)) }
                end
                playAt(rawget(_G, "paraLand" .. randNbr(6)), d.x)
            else
                parkForDrop(t) -- (an order given on the way waits for the ground)
            end
        end
    end
end
campaign._updateDrops = updateDrops -- (tests)

-- ---------------------------------------------------------------- host: the D-Day boats
-- (owner, 2026-12-20: "each boat was for 1 player... if a player joins in the middle, the boat is
-- catching up") On Omaha Beach every player's squad rides a landing craft of its own: the host's is
-- the game's (the middle one, urb_engine.lua:40184), a teammate's sails beside it, below or above, in
-- the place of game 1.0's escort of that side and on its course (coop_landing.lua). The ride stays the game's: the boats keep still while the sea and then the beach slide past
-- (drawFiles.lua:2100). One who joins on the way in sails up from behind the screen and keeps
-- station beside the others, and his ramp drops with theirs. One who joins too late for that
-- (or once they are ashore, while the fight is still on the sand) lands a moment after them: his
-- boat goes on to the beach and opens there. Until his boat is beside the others his men ride it
-- where they stand; then they move about in it as the game's own men do, and go ashore when
-- the ramp drops. Everything is kept in the mission (coopMission.boats, t.coopBoat), so a battle
-- saved half way carries on.
local BOAT_X, BOAT_OPEN_DX, BOAT_START, BOAT_LENGTH = 640, 43, -300, 530 -- (closed at 640 and open at 683: the same hull)
local BOAT_ROWS = { 360, 535, 185 } -- row 1: the game's own boat; then below, so that with two players the upper escort still blows up
-- where the men stand in a boat, from its middle: the game's six (urb_engine.lua:40218-40272), then three between
local BOAT_SPOTS = { { 25, -45 }, { 88, -45 }, { 170, -45 }, { 25, 35 }, { 88, 35 }, { 170, 35 }, { 25, -5 }, { 88, -5 }, { 170, -5 } }
local BOAT_FAST, BOAT_SLOW, BOAT_SMOKE = 420, 90, 12 -- px/s while catching up; exhaust puffs a second
campaign.BOAT_UNTIL = 2600 -- a newcomer comes by boat while the front is still on the sand (the bunkers: 3000)
campaign.BOAT_ROWS = BOAT_ROWS

local function boatsOf(p)
    local m = p.coopMission
    m.boats = type(m.boats) == "table" and m.boats or {}
    return m.boats
end

local function landedNow() return (tonumber(player.landed) or 1) ~= 0 end

-- Omaha Beach (campaign day 1), not a Hold: a newcomer comes by boat while the boats are still coming
-- in, or while the front is still on the sand.
function campaign.byBoat(p)
    p = p or campaign.profile
    local m = type(p) == "table" and p.coopMission
    if type(m) ~= "table" or m.hold or type(player) ~= "table" or player.gameType == 1 or tonumber(player.gainz) ~= 1 then return false end
    if not landedNow() then return true end
    local front = type(alliedFrontLine) == "function" and tonumber(alliedFrontLine()) or 0
    return front < campaign.BOAT_UNTIL
end

-- (dockY: its place on the beach; boatY: where it is now)
local function dockY(b) return BOAT_ROWS[b.row] or BOAT_ROWS[1] end
local function boatY(b) return tonumber(b.y) or dockY(b) end

-- Where boat b should be now: on the escort's course on the way in, else at its dock.
local function boatPlace(b)
    if b.dock == BOAT_X and not landedNow() then
        local x, y = landing.course(landing.sideOf(dockY(b)), b.dock, dockY(b))
        if x then return x, y end
    end
    return b.dock, dockY(b)
end

-- the squad's men aboard boat b (alive or not; not the ones gone)
local function ridersOf(p, b)
    local out = {}
    for i = 1, tonumber(p.coopSquadTarget) or 6 do
        local t = p.deployedTroops[i]
        if type(t) == "table" and t.coopBoat == b.id and t.coopGone ~= 1 then out[#out + 1] = t end
    end
    return out
end

-- (a rectangle of ground: x, y, width, length)
local function cutOut(g, hx, hy, hw, hh)
    local x2, y2 = g.x + g.width, g.y + g.length
    local ix, iy, ix2, iy2 = math.max(g.x, hx), math.max(g.y, hy), math.min(x2, hx + hw), math.min(y2, hy + hh)
    if ix >= ix2 or iy >= iy2 then return nil end
    local pieces = {}
    local function piece(x, y, w, h)
        if w <= 0 or h <= 0 then return end
        local c = {}
        for k, v in pairs(g) do c[k] = v end
        c.x, c.y, c.width, c.length, c.cheeseID = x, y, w, h, randNbr(9999999999)
        pieces[#pieces + 1] = c
    end
    piece(g.x, g.y, g.width, iy - g.y)       -- above
    piece(g.x, iy2, g.width, y2 - iy2)       -- below
    piece(g.x, iy, ix - g.x, iy2 - iy)       -- left
    piece(ix2, iy, x2 - ix2, iy2 - iy)       -- right
    return pieces
end

-- The boat's deck: metal underfoot, as the game's own boat (urb_engine.lua:40323), and the sea the
-- game lays around its boat (40284-40321, which slows a man down) cut away under it.
local function boatGround(b)
    local ground = player.groundType
    if type(ground) ~= "table" then return end
    for _, g in ipairs(ground) do if g.coopBoat == b.id then return end end
    -- (on the way in it sails about in its lane: all of the lane, from the left edge to its bow at the dock)
    local hx, hy, hw, hh = 0, dockY(b) - 100, b.dock - BOAT_X + 900, 200
    if landedNow() then hx, hy, hw, hh = b.dock - BOAT_X + 376, dockY(b) - 68, 524, 150 end
    for i = #ground, 1, -1 do
        local g = ground[i]
        if type(g) == "table" and g.name == "water" and (tonumber(g.radius) or 0) == 0 and tonumber(g.width) and tonumber(g.length) then
            local pieces = cutOut(g, hx, hy, hw, hh)
            if pieces then
                table.remove(ground, i)
                for _, c in ipairs(pieces) do table.insert(ground, i, c) end
            end
        end
    end
    ground[#ground + 1] = { name = "metal", incline = 0, x = hx, y = hy, radius = 0, width = hw, length = hh, offSet = 0,
        noisy = "yes", noiseRange = 300, slowy = "no", parts = "no", smoke = "no", water = "no", cover = 0, midpoint = 0,
        cheeseID = randNbr(9999999999), coopBoat = b.id }
end

-- boat b's picture (one of player.placeables, as the game's boat is), made again if the battle lost it
local function boatPicture(b)
    player.placeables = type(player.placeables) == "table" and player.placeables or {}
    for _, pl in ipairs(player.placeables) do
        if type(pl) == "table" and pl.coopBoat == b.id then return pl end
    end
    local pl = { name = "lvcpSprite", x = b.x, y = boatY(b), size = 10, rotation = 0, losBlocker = 0, cover = 0, save = 0,
        cheeseID = randNbr(9999999999), coopBoat = b.id }
    player.placeables[#player.placeables + 1] = pl
    if not landedNow() then landing.take(landing.sideOf(dockY(b))) end
    boatGround(b)
    return pl
end

-- men into boat b, from its place `first` on: where they stand, as it is now
local function seatRiders(p, b, slots, first)
    for k, i in ipairs(slots) do
        local t = p.deployedTroops[i]
        if type(t) == "table" then
            local spot = BOAT_SPOTS[(first + k - 2) % #BOAT_SPOTS + 1]
            t.coopBoat, t.coopBoatSpot = b.id, { spot[1], spot[2] }
            t.x, t.y = b.x + spot[1], boatY(b) + spot[2]
            t.targetx, t.targety, t._pfGoalX, t._pfGoalY, t.pathQueue = t.x, t.y, nil, nil, nil
            t.selected = false
        end
    end
end

-- A boat for a newcomer's n men (on rows 2 and 3; row 1 is the host's): a row with no boat; else one
-- not yet ashore, the emptiest; else one more boat behind the ones on the beach. Returns the boat and
-- his first place in it, or nil (no room: he comes in as he would elsewhere).
local function boatFor(p, sail)
    local boats = boatsOf(p)
    local onRow = {}
    for _, b in ipairs(boats) do onRow[b.row] = (onRow[b.row] or 0) + 1 end
    local id = tonumber(p.coopMission.lastBoat) or 0 -- (never one a boat that backed out had)
    for _, b in ipairs(boats) do id = math.max(id, tonumber(b.id) or 0) end
    local function new(row, behind)
        local dock = BOAT_X - BOAT_LENGTH * behind
        local b = { id = id + 1, row = row, dock = dock, x = sail and BOAT_START - BOAT_LENGTH * behind or dock, state = sail and "sail" or "ride" }
        if not sail then b.x, b.y = boatPlace(b) end
        p.coopMission.lastBoat = b.id
        boats[#boats + 1] = b
        boatPicture(b)
        return b, 1
    end
    for row = 2, #BOAT_ROWS do
        if not onRow[row] then return new(row, 0) end
    end
    local best, bestN
    for _, b in ipairs(boats) do
        if b.row ~= 1 and (b.state == "sail" or b.state == "ride") then -- (not one backing out)
            local n = #ridersOf(p, b)
            if not best or n < bestN then best, bestN = b, n end
        end
    end
    if best then return best, bestN + 1 end
    for row = 2, #BOAT_ROWS do
        if (onRow[row] or 0) < 2 then return new(row, onRow[row]) end
    end
    return nil
end

-- The ramp drops: the open boat's picture, the splash at its bow (drawFiles.lua:2127-2172), and
-- its men free to go ashore.
local function openBoat(p, b, late)
    b.state, b.x, b.y = "open", b.dock, dockY(b)
    for i = #player.groundType, 1, -1 do -- (its deck: only the boat itself now)
        if player.groundType[i].coopBoat == b.id then table.remove(player.groundType, i) end
    end
    boatGround(b)
    local pl = boatPicture(b)
    pl.name, pl.x, pl.y = "lvcpSprite_open", b.dock + BOAT_OPEN_DX, boatY(b)
    local bowX, y = b.dock + 310, boatY(b)
    if type(addParticle) == "function" and type(player.particles) == "table" then
        for _ = 1, 30 do
            local part = {}
            addParticle(part, "pix" .. (randNbr(3) + 3), bowX, y, math.rad(180))
            table.insert(player.particles, part)
            part = {}
            addParticle(part, "waterDrip", bowX, y, math.rad(180))
            table.insert(player.particles, part)
        end
    end
    if late then playAt(rawget(_G, "metalSlam"), bowX) end -- (on time, the game's own slam is heard)
    for _, t in ipairs(ridersOf(p, b)) do t.coopBoat, t.coopBoatSpot = nil, nil end
end

-- A player left (or crashed) while his men were still in a closed boat (owner, 2026-12-21: they
-- vanished, and the empty boat landed on its own). A boat whose riders are all leaving backs out
-- with them, as the real landing craft backed off the beach, and is gone once off the screen; a
-- boat that others still ride keeps going, and the leavers in it are taken off at once. Called
-- by updateLeavers. Returns { [boat id] = true } for the boats backing out.
local BOAT_GONE_X = BOAT_START -- (where a boat sailing in starts, out of sight)
function campaign.boatsLeave(p)
    local out = {}
    local boats = type(p) == "table" and type(p.coopMission) == "table" and p.coopMission.boats
    if type(boats) ~= "table" then return out end
    for _, b in ipairs(boats) do
        if b.state == "sail" or b.state == "ride" then
            local riders, all = ridersOf(p, b), true
            for _, t in ipairs(riders) do if t.coopLeaving ~= 1 then all = false end end
            if all and #riders > 0 then b.state = "leave" end
        end
        if b.state == "leave" then out[b.id] = true end
    end
    return out
end

-- boat b off the field: its picture and its deck
local function boatAway(b)
    for _, list in ipairs({ player.placeables, player.groundType }) do
        if type(list) == "table" then
            for i = #list, 1, -1 do
                if type(list[i]) == "table" and list[i].coopBoat == b.id then table.remove(list, i) end
            end
        end
    end
end

-- "Get ready to fight! Move all six men to the front of your boat": the game sends the boats in once six
-- men stand past x 700 (urb_engine.lua:5980), the front half of ITS boat. A teammate's boat sails further
-- back: his men count by where they stand in their own. Then the same as the game does (5990-6009).
local BOW_X, BOW_MEN = 700, 6
local function bowsReady(p, boats)
    if tonumber(player.beachFade) ~= -9 or landedNow() or type(player.delayedAction) ~= "table" then return end
    local at, ready = {}, 0
    for _, b in ipairs(boats) do at[b.id] = b end
    for _, t in ipairs(p.deployedTroops) do
        if type(t) == "table" and t.playerControlled == 1 and tonumber(t.x) then
            local b = t.coopBoat and at[t.coopBoat]
            if t.x - (b and b.x - BOAT_X or 0) > BOW_X and not (b and b.state == "sail") then ready = ready + 1 end
        end
    end
    if ready < BOW_MEN then return end
    for _, a in ipairs({ { "bgSlide", 1 }, { "speeching", 3 } }) do
        table.insert(player.delayedAction, { action = a[1], timer = a[2], arg1 = 0, arg2 = 0, arg3 = 0, arg4 = 0, arg5 = 0 })
    end
    player.beachFade = -10
    if type(delayIntroScreen) == "function" then delayIntroScreen(2) end
end

-- Host, every battle frame: boats catching up, their men riding them, the ramps.
local smokeDue = 0
local function updateBoats(p, dt)
    local boats = type(p.coopMission.boats) == "table" and p.coopMission.boats
    if not boats or #boats == 0 or type(player.placeables) ~= "table" then return end
    local landed = landedNow()
    bowsReady(p, boats)
    smokeDue = smokeDue + dt * BOAT_SMOKE
    local puff = smokeDue >= 1
    if puff then smokeDue = smokeDue - 1 end
    for k = #boats, 1, -1 do
        local b = boats[k]
        if b.state == "leave" then
            b.x = b.x - BOAT_FAST * dt
            for _, t in ipairs(ridersOf(p, b)) do
                local s = type(t.coopBoatSpot) == "table" and t.coopBoatSpot or BOAT_SPOTS[1]
                t.x, t.y = b.x + s[1], boatY(b) + s[2]
                t.targetx, t.targety, t._pfGoalX, t._pfGoalY, t.pathQueue = t.x, t.y, nil, nil, nil
                if b.x <= BOAT_GONE_X then t.coopBoatOut = true end
            end
            if b.x <= BOAT_GONE_X then
                boatAway(b)
                table.remove(boats, k)
            end
        end
    end
    for _, b in ipairs(boats) do
        local toX, toY = boatPlace(b)
        if b.state == "sail" then
            b.x = math.min(toX, b.x + math.max(BOAT_SLOW, math.min(BOAT_FAST, toX - b.x)) * dt)
            b.y = toY
            for _, t in ipairs(ridersOf(p, b)) do -- (they ride it where they stand)
                local s = type(t.coopBoatSpot) == "table" and t.coopBoatSpot or BOAT_SPOTS[1]
                t.x, t.y = b.x + s[1], boatY(b) + s[2]
                t.targetx, t.targety, t._pfGoalX, t._pfGoalY, t.pathQueue = t.x, t.y, nil, nil, nil
            end
            if b.x >= toX then
                if landed then openBoat(p, b, true) else b.state = "ride" end
            end
        elseif b.state == "ride" then
            -- everyone aboard goes with it: where he stands and where he is walking to
            local dx, dy = toX - b.x, toY - boatY(b)
            for _, t in ipairs(ridersOf(p, b)) do
                t.x, t.y, t.targetx, t.targety = t.x + dx, t.y + dy, t.targetx + dx, t.targety + dy
                t._pfGoalX, t._pfGoalY, t.pathQueue = nil, nil, nil
            end
            b.x, b.y = toX, toY
            if landed then openBoat(p, b, false) end
        end
        if b.state ~= "open" then
            local pl = boatPicture(b)
            pl.name, pl.x, pl.y = "lvcpSprite", b.x, boatY(b) -- (the game's landing sends every closed boat away)
            -- the exhaust, as the game's boat smokes (drawFiles.lua:2080-2098)
            if puff and type(addParticle) == "function" and type(player.particles) == "table" then
                local part = {}
                addParticle(part, "smoke2", b.x, boatY(b), math.rad(90 + randNbr(20) - 10))
                part.velocity, part.fade, part.expand, part.alpha, part.scale = 300, 0, 1, 10, randNbr(15) / 10
                table.insert(player.particles, part)
            end
        end
    end
end
campaign._updateBoats = updateBoats -- (tests)

-- At the start of the battle on Omaha (the game has put its six in its own boat): the host's men in
-- the game's boat, each teammate's in a boat of his own beside it.
local function boardAtStart(p)
    local seats, groups, order = p.coopSlotSeats or {}, {}, {}
    for i = 1, coopSquadMax() do
        local t = p.deployedTroops[i]
        if type(t) == "table" and t.faction == "allied" and t.coopNpc ~= 1 then
            local who = (seats[i] or 1) == 1 and "host" or slotPerson(p, i)
            if not groups[who] then groups[who] = {} order[#order + 1] = who end
            table.insert(groups[who], i)
        end
    end
    p.coopMission.boats = {}
    landing.reset()
    for _, who in ipairs(order) do
        if who == "host" then
            seatRiders(p, { id = nil, x = BOAT_X, row = 1 }, groups[who], 1)
            for _, i in ipairs(groups[who]) do p.deployedTroops[i].coopBoat, p.deployedTroops[i].coopBoatSpot = nil, nil end
        else
            local b, first = boatFor(p, false)
            if b then seatRiders(p, b, groups[who], first) end
        end
    end
    if #order > 1 then print("[mnb_coop] Omaha Beach: " .. #order .. " boats, one for each player") end
end

-- Host, a teammate's order (coop_squad runMove): where his man's boat is against the game's own, whose
-- place the game's order code knows (main.lua:6678, 6733-6746). nil: none (ashore, or in the game's
-- boat); false: his boat is still catching up, he stays where he is.
function campaign.boatShift(t)
    local p = campaign.profile
    if type(t) ~= "table" or not t.coopBoat or type(p) ~= "table" or type(p.coopMission) ~= "table" or landedNow() then return nil end
    for _, b in ipairs(boatsOf(p)) do
        if b.id == t.coopBoat then
            if b.state == "sail" then return false end
            if b.state == "ride" then return { b.x - BOAT_X, boatY(b) - BOAT_ROWS[1] } end
        end
    end
    return nil
end

-- Why the teammate in `seat` (roster fr, person who) can't come into this battle now, or nil.
function campaign.whyNotJoin(fr, who)
    local p = campaign.profile
    local op = type(p) == "table" and type(p.coopOp) == "table" and p.coopOp or nil
    if not campaign.mayFight(fr) then
        if op and ops.diff(op.diff).finished and not fr.finished then return "MASTER is for those who have won the war once: you watch this one" end
        return "Your war starts on Omaha Beach: you watch this one"
    end
    local m = type(p) == "table" and p.coopMission
    if type(m) == "table" and m.retreated and m.retreated[who] then return "You pulled back from this battle: you watch the rest of it" end
    return nil
end

-- Host, every battle frame: a teammate who pressed DEPLOY on the pre-join screen ("joinFight") comes
-- in with the top four of his roster, near the front, from the top or the bottom edge.
function campaign.fillFreeSlots()
    local p = campaign.profile
    if not campaign.active or type(p) ~= "table" or type(p.coopMission) ~= "table" then return end
    if type(player) ~= "table" or player.gameState ~= 0 or net.role ~= "host" then return end
    local m = p.coopMission
    m.seats, m.forward = m.seats or {}, m.forward or {}
    local _, set = campaign.fightingCount(p)
    for seat = 2, net.MAX_SEATS do
        local fr, who = campaign.friendRosters[seat], campaign.personIn(seat)
        if fr and fr.deploy and who and set[who] then fr.deploy = nil end -- (in it already)
        local boat = campaign.byBoat(p)
        if fr and fr.deploy and who and (landedNow() or boat) then
            local why = campaign.whyNotJoin(fr, who)
            local list = {}
            for _, e in ipairs(fr.soldiers) do if isAlive(e.soldier) then list[#list + 1] = e end end
            table.sort(list, function(a, b) return priorityIndex(a.pos) < priorityIndex(b.pos) end)
            local bring = math.min(campaign.share(), tonumber(fr.deploy) or campaign.share()) -- (he may bring fewer)
            for k = #list, bring + 1, -1 do list[k] = nil end
            if not why and #list == 0 then why = "None of your soldiers can fight" end
            if why then
                fr.deploy = nil
                tell(seat, { t = "joinNo", why = why })
            elseif roomFor(p) >= #list then -- (else: once the ones leaving are off the map)
                fr.deploy = nil
                local top = randNbr(2) == 1
                local chute = campaign.byChute(p, seat)
                local front = type(alliedFrontLine) == "function" and alliedFrontLine() or 600
                local x0 = math.max(360, front - 260)
                local dropped = {}
                -- On Omaha Beach: by boat (from behind the screen, at the boat's pace: it is placed as it goes)
                local b, first = nil, nil
                if boat then b, first = boatFor(p, true) end
                local aboard = {}
                for k, e in ipairs(list) do
                    local x = x0 + (k - 1) * 45 + randNbr(30)
                    local ty = top and 140 + randNbr(140) or 440 + randNbr(140)
                    if b then
                        local i = bringIn(p, copyData(e.soldier, 0), seat, e.pos, b.x, boatY(b), b.x, boatY(b))
                        if i then aboard[#aboard + 1] = i end
                    else
                        -- (by parachute: down where he would have walked to)
                        local i = bringIn(p, copyData(e.soldier, 0), seat, e.pos, x, chute and ty or (top and -40 or 760), x, ty)
                        if i and chute then dropped[#dropped + 1] = i end
                    end
                end
                if #dropped > 0 then startDrop(p, dropped) end
                if b then seatRiders(p, b, aboard, first) end
                m.seats[seat] = who
                if not b then m.forward[who] = true end -- (by boat: once he is ashore and past the start line)
                set[who] = true
                print(string.format("[mnb_coop] seat %d comes into the battle with %d soldiers, %s", seat, #list,
                    b and ("by boat (" .. b.state .. ")") or chute and "by parachute" or ("from the " .. (top and "top" or "bottom"))))
            end
        end
    end
end

-- How many Germans one player brings: a quarter of the field's (30, an assault 45, with the battle
-- conditions' and the difficulty's on top: resetEnemies, urb_engine.lua:40436). Kept for the battle.
function campaign.menShare(p)
    p = p or campaign.profile
    local m = type(p.coopMission) == "table" and p.coopMission or nil
    if m and tonumber(m.menShare) then return m.menShare end
    local base = ((tonumber(p.bcModAssault) or 0) > 0 and 45 or 30) + (tonumber(p.bcModAxisTroopBonus) or 0)
    local n = math.max(0, math.floor(base * campaign.MEN_PER_PLAYER + 0.5))
    local war = type(p.coopOp) == "table" and p.coopOp.war
    if war then n = math.floor((tonumber(war.us) or 0) * (tonumber((germans() or {}).MORE) or 0.3) + 0.5) end -- (script_coopWar.lua C.MORE)
    if m then m.menShare = n end
    return n
end

-- Host, as the game fills a new field (resetEnemies): how many Germans to add to its count for the
-- players past the first.
function campaign.startMen()
    local p = campaign.profile
    if not campaign.active or type(p) ~= "table" or type(p.coopMission) ~= "table" then return 0 end
    local n = campaign.fightingCount(p)
    p.coopMission.menShare = nil -- (this field's)
    p.coopMission.menFor = math.max(1, n)
    return campaign.menShare(p) * math.max(0, n - 1)
end

-- Germans come in for a player who joined: ahead of the front, further than anyone sees.
local function germansIn(n)
    if n <= 0 or type(spawnAxisTroops) ~= "function" then return end
    local front = type(alliedFrontLine) == "function" and alliedFrontLine() or 300
    -- (the boats still coming in: behind the bunkers, where the game keeps its own, urb_engine.lua:40513)
    if not landedNow() then front = math.max(front, 2100) end
    local far = (tonumber(player.endLine) or 12600) - 100
    for _ = 1, n do spawnAxisTroops(math.min(front + 900 + randNbr(900), far), randNbr(720), "") end
    print("[mnb_coop] " .. n .. " more Germans come in for the new player")
end

-- A co-op campaign battle fought on this machine (offline alone too; a teammate only watches).
local function coopBattleHere()
    return campaign.active and net.role ~= "client" and type(player) == "table" and player.gameType == 0
        and type(player.coopOp) == "table"
end

-- HARD and BRUTAL (1.8.2): our own small step on each German as the game makes him, wherever he
-- comes from (the field, flank attacks, Germans for a newcomer). The game's SS, FJ... are made from
-- these men afterwards (bcChecks.lua:633) and add theirs on top.
local spawnAxisTroopsBeforeCoop = spawnAxisTroops
if type(spawnAxisTroopsBeforeCoop) == "function" then
    function spawnAxisTroops(...)
        local troops = type(player) == "table" and player.deployedTroops
        local before = type(troops) == "table" and #troops or 0
        local results = { spawnAxisTroopsBeforeCoop(...) }
        if coopBattleHere() and type(player.deployedTroops) == "table" then
            local aim, health = ops.bump(player.coopOp.diff)
            if player.coopOp.war then aim, health = 0, 0 end -- (German Side makes them what the card says)
            if aim ~= 0 or health ~= 0 then
                for i = before + 1, #player.deployedTroops do
                    local d = player.deployedTroops[i]
                    if type(d) == "table" and d.faction == "axis" and not d.coopBumped then
                        d.coopBumped = true
                        if type(d.skill) == "number" then d.skill = d.skill + aim end
                        if type(d.maxHealth) == "number" then d.maxHealth = d.maxHealth + health end
                        if type(d.health) == "number" then d.health = d.health + health end
                    end
                end
            end
        end
        return unpack(results)
    end
end

-- The game's creep (urb_engine.lua:41250 skillCreep, 41344 combatCreep) makes every German
-- tougher and a better shot for the player's squad: +2 a man for two or more of one class (the
-- anti-cheese rule) and the squad's XP. It counts every player-controlled soldier, so a team
-- was punished for two gunners in two players' squads, and teammates' XP added up. Here it is
-- each player's own, and the Germans get the highest. (Grunts are nobody's choice: left out.)
local function perPlayer(orig, ...)
    local p = player
    local n = tonumber(p.coopSquadTarget) or 6
    local people, order, grunts = {}, {}, {}
    for i = 1, n do
        local t = p.deployedTroops[i]
        if type(t) == "table" and t.faction == "allied" and t.playerControlled == 1 then
            if t.coopGrunt == 1 then
                grunts[#grunts + 1] = t
            else
                local who = slotPerson(p, i)
                if not people[who] then people[who] = {} order[#order + 1] = who end
                local list = people[who]
                list[#list + 1] = t
            end
        end
    end
    if #order == 0 or (#order == 1 and #grunts == 0) then return orig(...) end
    local best = nil
    for _, who in ipairs(order) do
        local hidden = {}
        for _, other in ipairs(order) do
            if other ~= who then for _, t in ipairs(people[other]) do hidden[#hidden + 1] = t end end
        end
        for _, t in ipairs(grunts) do hidden[#hidden + 1] = t end
        for _, t in ipairs(hidden) do t.playerControlled = 0 end
        local ok, v = pcall(orig, ...)
        for _, t in ipairs(hidden) do t.playerControlled = 1 end
        if ok and type(v) == "number" and (best == nil or v > best) then best = v end
    end
    return best or orig(...)
end

local skillCreepBeforeCoop = skillCreep
if type(skillCreepBeforeCoop) == "function" then
    function skillCreep(...)
        if coopBattleHere() and type(player.deployedTroops) == "table" then return perPlayer(skillCreepBeforeCoop, ...) end
        return skillCreepBeforeCoop(...)
    end
end

local combatCreepBeforeCoop = combatCreep
if type(combatCreepBeforeCoop) == "function" then
    function combatCreep(...)
        if coopBattleHere() and type(player.deployedTroops) == "table" then return perPlayer(combatCreepBeforeCoop, ...) end
        return combatCreepBeforeCoop(...)
    end
end
campaign._perPlayerCreep = perPlayer

-- n Germans with nobody in sight (enemyDetected, urb_engine.lua:19080) leave the map, the ones
-- furthest from the front first: off the nearest edge, top or bottom.
local CHASE_TIMEOUT = 40
local function germansOut(n)
    local list = {}
    for _, t in ipairs(player.deployedTroops) do
        if type(t) == "table" and t.faction == "axis" and t.tag == "axis" and (tonumber(t.npc) or 0) == 1 and not t.coopChase
            and (tonumber(t.health) or 0) > 10 and (tonumber(t.dead) or 0) == 0 then
            local ok, seen = pcall(enemyDetected, t)
            if not ok or (tonumber(seen) or 0) == 0 then list[#list + 1] = t end
        end
    end
    table.sort(list, function(a, b) return (tonumber(a.x) or 0) > (tonumber(b.x) or 0) end)
    local now = love.timer.getTime()
    for k = 1, math.min(n, #list) do
        local t = list[k]
        t.coopChase, t.coopChaseAt = ((tonumber(t.y) or 360) < 360) and -200 or 920, now
    end
    print(string.format("[mnb_coop] %d Germans leave with the player who went", math.min(n, #list)))
end

-- every frame: the Germans who are leaving keep walking off; once off the map, they are gone
local function updateChasers(p)
    local troops, now = player.deployedTroops, love.timer.getTime()
    local squadEnd = tonumber(p.coopSquadTarget) or 6
    for i = #troops, squadEnd + 1, -1 do
        local t = troops[i]
        if type(t) == "table" and t.coopChase then
            local at = tonumber(t.coopChaseAt) or now
            if (tonumber(t.health) or 0) <= 10 or (tonumber(t.dead) or 0) ~= 0 then
                t.coopChase, t.coopChaseAt = nil, nil -- (caught on the way: he stays where he fell)
            elseif (tonumber(t.y) or 0) < -80 or (tonumber(t.y) or 0) > 800 or now - at > CHASE_TIMEOUT or now < at then
                table.remove(troops, i)
            else
                t.targetx, t.targety = t.x, t.coopChase
                t.retreating = math.max(tonumber(t.retreating) or 0, 2)
            end
        end
    end
end

-- A player's soldiers pulled back past the start line, alone: what they earned goes home with them
-- now (results to a teammate; the owner's settle with the mission), and they walk off the left edge.
local function retreatAlone(p, who, slots)
    local m = p.coopMission
    m.retreated = m.retreated or {}
    m.retreated[who] = true
    local list, seat = {}, nil
    for _, i in ipairs(slots) do
        local t = p.deployedTroops[i]
        if isAlive(t) then
            local pos = (p.coopSlotPos or {})[i]
            if who == "owner" then
                m.backHome = m.backHome or {}
                if pos then m.backHome[pos] = copyData(t, 0) end
            else
                seat = seat or seatHere(p, i)
                list[#list + 1] = { pos = pos, first = (p.coopSlotFirst or {})[i], soldier = plainSoldier(t) }
            end
            pullOut(t, true)
        elseif type(t) == "table" then
            t.coopNpc, t.coopGone = 1, 1 -- (a fallen one: told about already)
        end
    end
    if seat and #list > 0 then
        campaign.deliverResults(seat, list)
        tell(seat, { t = "pulledBack" })
    end
    local name = who == "owner" and "You" or (seat and net.seats[seat] and net.seats[seat].name) or "A teammate"
    if mnbCoop and mnbCoop.notice and who == "owner" then pcall(mnbCoop.notice, "Your soldiers pulled back: they are out of this battle") end
    print("[mnb_coop] " .. name .. " pulled back alone: their soldiers leave the battle")
end

local backSince = {} -- person -> when all his soldiers standing were back past the start line

-- Who pulls back alone: everyone of his still standing is behind the start line (x < 300, the
-- game's own retreat line, urb_engine.lua:6753) for a second, after he had been past it, while a
-- teammate still fights further on. (Everyone back: the game's own retreat.)
local function watchRetreats(p)
    local m = p.coopMission
    m.forward = m.forward or {}
    local per = {}
    for i = 1, tonumber(p.coopSquadTarget) or 6 do
        local t = p.deployedTroops[i]
        -- (one still coming down by parachute isn't on the field yet; one in a boat isn't ashore)
        if type(t) == "table" and t.coopNpc ~= 1 and t.coopGrunt ~= 1 and t.faction == "allied" and not t.coopDrop and not t.coopBoat then
            local who = slotPerson(p, i)
            local e = per[who] or { slots = {}, standing = 0, back = 0 }
            per[who] = e
            e.slots[#e.slots + 1] = i
            if isAlive(t) and (tonumber(t.health) or 0) > 10 then
                e.standing = e.standing + 1
                local x = tonumber(t.x) or 0
                if x >= 320 then m.forward[who] = true end
                if x < 300 then e.back = e.back + 1 end
            end
        end
    end
    local now = love.timer.getTime()
    for who, e in pairs(per) do
        local others = false
        for w2, e2 in pairs(per) do if w2 ~= who and e2.standing > e2.back then others = true end end
        if others and e.standing > 0 and e.back == e.standing and m.forward[who] then
            backSince[who] = backSince[who] or now
            if now - backSince[who] >= 1 then
                backSince[who] = nil
                retreatAlone(p, who, e.slots)
                return
            end
        else
            backSince[who] = nil
        end
    end
end

-- Encircled (plans/front-line.md topic 6): every ops.FLANK_EVERY seconds of battle (not paused), a
-- chance (ops.flankChance) that 2 to 4 Germans come in from the top or the bottom edge, a little ahead
-- of the squad, heading for it. No call needed: the line is behind you too.
local function flankAttacks(p, m, dt)
    if not m.encircled or (tonumber(player.landed) or 1) == 0 then return end
    m.flankT = (tonumber(m.flankT) or 0) + dt
    if m.flankT < ops.FLANK_EVERY then return end
    m.flankT = 0
    if love.math.random() >= ops.flankChance(m.ahead) or type(spawnAxisTroops) ~= "function" then return end
    -- the squad: where its men stand
    local sx, sy, n = 0, 0, 0
    for i = 1, tonumber(p.coopSquadTarget) or 6 do
        local t = p.deployedTroops[i]
        if type(t) == "table" and t.coopNpc ~= 1 and not t.coopDrop and isAlive(t) and tonumber(t.x) then sx, sy, n = sx + t.x, sy + (tonumber(t.y) or 360), n + 1 end
    end
    if n == 0 then return end
    sx, sy = sx / n, sy / n
    local top = love.math.random() < 0.5
    local count = 1 + randNbr(3) -- (2 to 4)
    for k = 1, count do
        local x = sx + 150 + randNbr(350) + k * 30
        spawnAxisTroops(x, top and -30 or 750, "")
        local g = player.deployedTroops[#player.deployedTroops]
        if type(g) == "table" and g.faction == "axis" then g.targetx, g.targety = x - 100, sy + randNbr(120) - 60 end
    end
    m.flanked = (tonumber(m.flanked) or 0) + count
    print(string.format("[mnb_coop] encircled: %d Germans at the %s flank", count, top and "top" or "bottom"))
end
campaign._flankAttacks = flankAttacks -- (tests)

-- ---------------------------------------------------------------- the Hold (plans/front-line.md topic 7)
-- A campaign battle on the sector's own ground, with no Germans on it at the start (resetEnemies is
-- skipped, mnb_coop_main.lua) and a camp built where the squad stands: the HQ tent in the middle, a
-- trench on the right facing the attack, bunkers at the top and the bottom. Three heavy waves made of
-- Classic's own blitzes (mnb2.lua:5729-5875: plain Wehrmacht 15, Volksgrenadiers 20, Grenadiers 14 and
-- an officer, two halftracks), never the V1 or the Special Weapons; a third of each wave's infantry at
-- the top and bottom flanks. Sizes go by the difficulty and the players, like the field's. Won when
-- the last wave is in and no German is left standing.
campaign.HOLD_X = 700 -- the camp's middle
campaign.HOLD_WAVES = {
    { { "wehrmacht", 15 } },
    { { "wehrmacht", 12 }, { "volks", 20 } },
    { { "grenadier", 14 }, { "halftrack", 2 } },
}
campaign.HOLD_FIRST, campaign.HOLD_GAP, campaign.HOLD_NEXT = 15, 150, 0.25 -- s to the first, s at most between, share left

-- the camp's ground cleared of the map's own pieces (houses, trees, wire, mines): a strip across the map
local function clearCamp(x1, x2)
    local function inside(o) return type(o) == "table" and tonumber(o.x) and o.x > x1 and o.x < x2 end
    for _, name in ipairs({ "buildings", "placeables", "deco", "forest", "rocks", "lootables", "mineField", "losBlockers" }) do
        local list = player[name]
        for k = #(type(list) == "table" and list or {}), 1, -1 do
            local o = list[k]
            if inside(o) then
                if o.cheeseID and type(deleteRelatedCover) == "function" then pcall(deleteRelatedCover, o.cheeseID) end
                table.remove(list, k)
            end
        end
    end
    local ground = type(player.groundType) == "table" and player.groundType or {}
    for k = #ground, 1, -1 do -- (cover and wire; water and roads stay)
        local g = ground[k]
        if inside(g) and ((tonumber(g.cover) or 0) > 0 or g.name == "wire") then table.remove(ground, k) end
    end
end

-- Host, after the game set the battle up: the camp, and everyone in it.
function campaign.setupHold()
    local p = campaign.profile
    local m = type(p) == "table" and p.coopMission
    if type(m) ~= "table" or not m.hold or m.camp then return end
    m.camp, m.wave, m.waveT = 1, 0, 0
    local cx = campaign.HOLD_X
    if type(clearEnemyNPCs) == "function" then pcall(clearEnemyNPCs) end -- (an assault's armour, anything the game put out)
    -- (its vehicle loop runs forward while removing, so of two German vehicles in a row it misses the
    -- second, urb_engine.lua:40640)
    local vehicles = type(player.deployedVehicles) == "table" and player.deployedVehicles or {}
    for k = #vehicles, 1, -1 do
        if type(vehicles[k]) == "table" and vehicles[k].faction ~= "allied" then table.remove(vehicles, k) end
    end
    clearCamp(cx - 360, cx + 560)
    local function build(fn, ...) if type(_G[fn]) == "function" then pcall(_G[fn], ...) end end
    build("createMNB2Tent", cx, 360) -- the HQ
    build("createMNB2Trench", cx + 250, 255) -- the trench on the right, facing the attack
    build("createMNB2Trench", cx + 250, 465)
    build("createMNB2WoodBunker", cx, 120) -- the top and bottom sides
    build("createMNB2WoodBunker", cx, 600)
    build("createMNB2Wire", cx + 430, 230) -- wire in front
    build("createMNB2Wire", cx + 430, 490)
    local troops, k = p.deployedTroops, 0
    for i = 1, tonumber(p.coopSquadTarget) or 6 do
        local t = troops[i]
        if type(t) == "table" and t.coopNpc ~= 1 then
            k = k + 1
            t.x = cx - 60 + (k % 4) * 70 + randNbr(20)
            t.y = 170 + ((k * 61) % 380)
            t.targetx, t.targety = t.x, t.y
        end
    end
    -- (the minimap keeps the field's length: coop_squad.lua)
    player.miniLine, player.endLine = player.endLine, 99999 -- (nobody wins this one by walking off the far end)
    print("[mnb_coop] the Hold: the camp is built, " .. k .. " soldiers in it")
end

-- the Germans still standing
local function germansLeft()
    local n = 0
    for _, t in ipairs(player.deployedTroops) do
        if type(t) == "table" and t.faction == "axis" and (tonumber(t.health) or 0) > 10 and (tonumber(t.dead) or 0) == 0 then n = n + 1 end
    end
    for _, v in ipairs(type(player.deployedVehicles) == "table" and player.deployedVehicles or {}) do
        if type(v) == "table" and v.faction == "axis" and (tonumber(v.health) or 0) > 0 then n = n + 1 end
    end
    return n
end
campaign.germansLeft = germansLeft

-- one blitz of a wave, `n` men of `kind`
local function holdBlitz(kind, n, cx)
    if kind == "halftrack" then
        for k = 1, n do
            if type(spawnSdkfz) == "function" and pcall(spawnSdkfz) then
                local v = player.deployedVehicles[#player.deployedVehicles]
                if type(v) == "table" then v.y, v.targety, v.maxMorale = 50 + k * 150 % 620, 50 + k * 150 % 620, 97 end
            end
        end
        return
    end
    local ify = ({ volks = "volksify", grenadier = "grenify" })[kind]
    for k = 1, n do
        local flank = k % 3 == 0 -- (encircled: a third of them at the top and bottom)
        local x = flank and cx + 350 + randNbr(700) or cx + 1900 + randNbr(900)
        local y = flank and ((k % 2 == 0) and -30 or 750) or randNbr(720)
        spawnAxisTroops(x, y, "")
        local g = player.deployedTroops[#player.deployedTroops]
        if type(g) == "table" and g.faction == "axis" then
            if ify and type(_G[ify]) == "function" then pcall(_G[ify], g) end
            g.x, g.y = x, y
            g.targetx, g.targety = cx + 150 + randNbr(300), flank and (y < 0 and 160 or 560) or y
        end
    end
    if kind == "grenadier" then -- (their officer, as the game's blitz has)
        spawnAxisTroops(cx + 2000, randNbr(720), "")
        local o = player.deployedTroops[#player.deployedTroops]
        if type(o) == "table" then o.tag, o.name, o.morale = "officer", "German Officer", 100 end
    end
end

-- Host, every battle frame of a Hold: the waves, and the win.
local function updateHold(p, m, dt)
    local cx = campaign.HOLD_X
    m.waveT = (tonumber(m.waveT) or 0) + dt
    local wave = tonumber(m.wave) or 0
    local left = germansLeft()
    if wave < #campaign.HOLD_WAVES then
        local due = wave == 0 and m.waveT >= campaign.HOLD_FIRST
            or wave > 0 and (m.waveT >= campaign.HOLD_GAP or left <= (tonumber(m.waveSize) or 0) * campaign.HOLD_NEXT)
        if not due then return end
        wave = wave + 1
        local D = ops.diff(type(p.coopOp) == "table" and p.coopOp.diff or 2)
        local players = math.max(1, (campaign.fightingCount(p)))
        local scale = D.men * (1 + campaign.MEN_PER_PLAYER * (players - 1))
        local size = 0
        for _, b in ipairs(campaign.HOLD_WAVES[wave]) do
            local n = math.max(1, math.floor(b[2] * scale + 0.5))
            if b[1] == "halftrack" then n = math.min(4, math.max(1, math.floor(b[2] * D.men + 0.5))) end
            holdBlitz(b[1], n, cx)
            size = size + n
        end
        m.wave, m.waveT, m.waveSize, m.clearT = wave, 0, size, nil
        pcall(anounceStuff, "Hold: wave " .. wave .. " of " .. #campaign.HOLD_WAVES .. (wave == #campaign.HOLD_WAVES and ", the last one" or ""))
        pcall(function() germanAlarm:clone():play() end)
        print(string.format("[mnb_coop] the Hold: wave %d, %d Germans", wave, size))
        return
    end
    -- the last wave is in: won when nobody is left standing (for a moment: a straggler may still come)
    if left > 0 then m.clearT = nil return end
    m.clearT = (tonumber(m.clearT) or 0) + dt
    if m.clearT >= 3 and not m.won then
        m.won = true
        campaign.winHold()
    end
end

-- The Hold (or a German war's mission) is won: the game's own end of a won mission, as its finish line does (urb_engine.lua:6729-6749).
function campaign.winHold()
    print("[mnb_coop] the field is won")
    player.ui_mapReset, player.ui_sack, player.currentCasualty = 1, 0, 0
    if type(postMissionAdmin) == "function" then postMissionAdmin() end
    pcall(love.audio.stop)
    if player.option_music == 1 then pcall(function() mudAndBloodVictory:clone():play() end) end
    menuPage = 4
    if type(clearNPCs) == "function" then clearNPCs() end
end

-- One is lost with men still standing: the game's own end of a retreat (urb_engine.lua ~6753).
function campaign.loseField()
    print("[mnb_coop] the mission is lost")
    player.ui_mapReset, player.ui_sack = 0, 1
    if type(postMissionAdmin) == "function" then postMissionAdmin() end
    pcall(love.audio.stop)
    if player.option_music == 1 then pcall(function() squadLost:clone():play() end) end
    menuPage = 5
end

-- Host (or alone), every battle frame: who pulls back alone, the grunts, the Germans following the
-- players, an encircled battle's flank attacks and a Hold's waves.
local battleClock = nil
function campaign.updateFight()
    local p = campaign.profile
    if not campaign.active or type(p) ~= "table" or type(p.coopMission) ~= "table" then return end
    if type(player) ~= "table" or player.gameState ~= 0 or player.gameType == 1 then return end
    if net.role == "client" then return end
    local m = p.coopMission
    -- battle time: the frames' time while the battle runs (not paused; a long stall counts as half a second)
    local now = love.timer.getTime()
    local dt = battleClock and math.max(0, math.min(0.5, now - battleClock)) or 0
    battleClock = now
    if (tonumber(rawget(_G, "pause")) or 0) == 1 then dt = 0 end
    campaign.mendIds(p.deployedTroops) -- (a battle started before 1.10.1 may hold a man with id 0)
    updateDrops(p, dt)
    updateBoats(p, dt)
    watchRetreats(p)
    updateChasers(p)
    flankAttacks(p, m, dt)
    if m.hold then updateHold(p, m, dt) end
    -- a German war's mission: German Side runs it and says how it ended (its script_coopWar.lua)
    local s = type(p.coopOp) == "table" and p.coopOp.war and type(p.gsSpecial) == "table" and p.gsSpecial
    if s and (s.won or s.lost) and not m.won then
        m.won = true -- (settled: once only)
        if s.won then return campaign.winHold() end
        return campaign.loseField()
    end
    local n, set = campaign.fightingCount(p)
    -- the grunts: out when a teammate fights beside the lone player, back when he is alone again.
    -- One left alone by a teammate who went (pulled back, left the lobby) gets them too, though the
    -- battle started with two (topic 10); never in a Hold. On the boats coming in to Omaha they stay
    -- aboard, and go or come once everyone is ashore.
    if n == 1 and (tonumber(m.menFor) or 1) >= 2 and not m.hold then m.gruntsAway = true end
    local ashore = landedNow() -- (the grunts wait for it; the Germans below don't)
    local grunts = {}
    for i = 1, tonumber(p.coopSquadTarget) or 6 do
        local t = p.deployedTroops[i]
        if type(t) == "table" and t.coopGrunt == 1 and t.coopNpc ~= 1 and isAlive(t) then grunts[#grunts + 1] = t end
    end
    if ashore and n >= 2 and #grunts > 0 then
        for _, t in ipairs(grunts) do
            pullOut(t)
            -- (still in the game's boat on Omaha: no walking off into the sea, they stay with the boat)
            if tonumber(player.gainz) == 1 and (tonumber(t.x) or 0) < 1000 then
                t.coopExitX, t.coopExitY, t.coopExitBoat = 620, math.max(310, math.min(410, tonumber(t.y) or 360)), true
            end
        end
        m.gruntsAway = true
        print("[mnb_coop] the grunts pull out: a teammate has come")
    elseif ashore and n == 1 and m.gruntsAway and #grunts == 0
        and roomFor(p) >= campaign.GRUNTS + command.grunts(campaign.commandOf((p.coopSlotSeats or {})[select(2, next(set))] or 1)) then
        m.gruntsAway = nil
        local _, i = next(set)
        local seat = (p.coopSlotSeats or {})[i] or 1
        local tree = campaign.commandOf(seat) -- (Extra Grunt, Picked Men)
        -- (near the front, behind the line, from the top or the bottom edge: never at the far left)
        local front = type(alliedFrontLine) == "function" and alliedFrontLine() or 600
        local top = randNbr(2) == 1
        local mates = {} -- (the one player left: his own soldiers in the squad)
        for k = 1, tonumber(p.coopSquadTarget) or 6 do
            local t = p.deployedTroops[k]
            if type(t) == "table" and t.faction == "allied" and t.coopNpc ~= 1 and t.coopGrunt ~= 1 then mates[#mates + 1] = t end
        end
        for k = 1, campaign.GRUNTS + command.grunts(tree) do
            local x = math.max(360, front - 400) + k * 50
            bringIn(p, gruntLike(asPlayer(p, newGrunt), mates, tree), seat, nil, x, top and -40 or 760, x,
                top and 160 + randNbr(120) or 440 + randNbr(120))
        end
        print("[mnb_coop] alone again: the grunts come back")
    end
    -- the Germans follow the players
    local menFor = tonumber(m.menFor) or n
    if n >= 1 and n ~= menFor then
        local share = campaign.menShare(p)
        if n > menFor then germansIn(share * (n - menFor)) else germansOut(share * (menFor - n)) end
        m.menFor = n
    end
end

-- =============================================================================
-- WHAT A BATTLE PAYS (1.7.0; the level caps of 1.6 are gone). A soldier reaches level L at
-- 10*(L-1) XP (giveXp, urb_engine.lua:14694-14730) and a hit pays damage/10/level, so levels
-- grow about with the square root of what a soldier earns.
-- =============================================================================

-- Since 1.7.0 there are no level caps (plans/front-line.md topic 4: a forward-only campaign can't
-- be farmed). What a battle pays goes by its difficulty (topic 3: EASY x0.5 ... BRUTAL x2) and, for
-- each soldier, by where it is against his own player's war (topic 1: +25% per area ahead, at most
-- +50%; -25% behind). XP that is not earned in the battle itself (the home soldiers' half of the
-- average, worked out from what the field earned) is given with campaign.plainXp set.
campaign.plainXp = false

-- The sector the war of the player in `seat` is at (his roster says so; the host's own is the battle's).
local function warAt(seat, op)
    if seat == nil or (seat == 1 and not campaign.guest) then return op.sector end
    local fr = campaign.friendRosters[seat]
    return fr and fr.at or op.sector
end

-- The co-op ribbons of the player in `seat` (their bonuses are for his own soldiers): the war's own
-- player's are on the profile, a teammate's come with his roster.
local function ribsOf(seat)
    if seat == nil then return nil end
    if ownsTheWar(seat) or (seat == 1 and not campaign.guest) then return campaign.profile and campaign.profile.ribs end
    local fr = campaign.friendRosters[seat]
    return fr and fr.ribs
end
campaign.ribsOf = ribsOf

-- Pocket Survivor (topic 8): that player's soldiers get one more veterancy save in a co-op battle,
-- on top of what the game gave them at its start (bcChecks.lua:548, save = maxSave). Host, after the
-- game's start; a soldier who comes in later gets it in bringIn.
function campaign.ribbonStart()
    local p = campaign.profile
    if not ribbons or type(p) ~= "table" or type(p.coopMission) ~= "table" then return end
    for i = 1, tonumber(p.coopSquadTarget) or 6 do
        local t = p.deployedTroops[i]
        if type(t) == "table" and t.coopGrunt ~= 1 and t.coopNpc ~= 1 and ribbons.listHas(ribsOf((p.coopSlotSeats or {})[i]), 208) then
            t.save = (tonumber(t.save) or 0) + 1
        end
    end
end

-- The command tree (coop_command.lua) on each player's soldiers at the battle's start: veterancy
-- saves (Old Hands, on top of the game's and Pocket Survivor's), comms bonus, pinning and medics'
-- buff. Host, after the game's start (mnb_coop_main.lua); a soldier who comes in later gets it in
-- bringIn. Grunts are nobody's: the tree's grunt nodes work when they are made.
function campaign.commandStart()
    local p = campaign.profile
    if type(p) ~= "table" or type(p.coopMission) ~= "table" then return end
    for i = 1, tonumber(p.coopSquadTarget) or 6 do
        local t = p.deployedTroops[i]
        if type(t) == "table" and t.coopGrunt ~= 1 and t.coopNpc ~= 1 and t.faction == "allied" then
            command.applyStart(t, campaign.commandOf((p.coopSlotSeats or {})[i]), true)
        end
    end
end

-- What a German is worth to soldier `dude` in this battle, times the game's own XP.
function campaign.xpFactor(dude)
    local p = campaign.profile
    if type(p) ~= "table" or type(p.coopMission) ~= "table" or type(p.coopOp) ~= "table" then return 1 end
    local op = p.coopOp
    local squad = mnbCoop and mnbCoop.squad
    local seat = squad and squad.ownerOf and squad.ownerOf(dude) or nil
    local bonus = ribbons and ribbons.xpBonus(ribsOf(seat)) or 0 -- (the tier ribbons, Ten Days Ahead: topic 8)
    if seat and dude.coopGrunt ~= 1 then bonus = bonus + command.xpBonus(campaign.commandOf(seat)) end -- (Field Training)
    -- (a German war: the card's difficulty pays, EASY half to VERY HARD double; no sectors to be ahead or behind in)
    return ops.diff(op.diff).xp * (op.war and 1 or ops.positionXp(op.sector, warAt(seat, op))) * (1 + bonus)
end

-- =============================================================================
-- ASSIST XP: a veteran's soldiers make most of the hits, so a newcomer's would hardly level.
-- A hit is worth damage/10 XP, divided by the shooter's level (soldierHit, urb_engine.lua:21980;
-- cqc, 17482). Each standing soldier of the OTHER players near the shooter gets ASSIST_SHARE
-- of that worth, divided by his own level. The shooter loses nothing, his own player's
-- other soldiers get nothing, and each helper's share is paid at his own rate (xpFactor).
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
                local relief = ribbons and ribbons.listHas(ribsOf(owner), 209) and 1.5 or 1 -- (Relief Column)
                giveXp(t, worth * relief / math.max(1, tonumber(t.level) or 1))
            end
        end
    end
end

-- The command tree's points (coop_command.lua): XP a player's own soldiers earn in this battle,
-- counted per seat as it is given (a level 11 soldier's too, whose XP no longer shows it). Grunts
-- and soldiers pulling out with a player who left are nobody's. Paid with the mission's results:
-- the host's own in settleMission, a teammate's with his "results" (campaign.deliverResults).
function campaign.tallyEarned(dude, xp)
    local p = campaign.profile
    if type(p) ~= "table" or type(p.coopMission) ~= "table" or dude.coopSquad ~= 1 or dude.coopGrunt == 1 or dude.coopNpc == 1 then return end
    local seat = tonumber(dude.coopSeat)
    if not seat or not (xp > 0) or xp == math.huge then return end
    local m = p.coopMission
    m.earned = type(m.earned) == "table" and m.earned or {}
    m.earned[seat] = (tonumber(m.earned[seat]) or 0) + xp
end

-- Wraps the game's giveXp (installed from mnb_coop_main). Only in the co-op
-- campaign; Classic and the single-player campaign are untouched.
function campaign.wrapGiveXp(realGiveXp)
    return function(dude, xp, ...)
        if campaign.active and type(dude) == "table" and dude.faction == "allied" and type(xp) == "number"
            and type(player) == "table" and player.gameType ~= 1 then
            if dude == hitBy then
                hitBy = nil -- once per hit
                campaign.assist(dude, xp) -- the hit's own worth: each helper's rate is applied to his share
            end
            if not campaign.plainXp then
                xp = xp * campaign.xpFactor(dude)
                campaign.tallyEarned(dude, xp)
            end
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
    "coopCommand", -- (the command tree: a new war keeps it, a new career starts it again)
    "gsWantSide", "gsMirror", "gsOfficerRibs", -- (German Side: script_side.lua, script_ribbons.lua)
    "gsWarRibs", -- (its cuff titles of Magdeburg, the Elbe and Berlin: script_warHonours.lua)
}

local function copyKeys(from, to, keys)
    for _, k in ipairs(keys) do
        local v = from[k]
        to[k] = type(v) == "table" and copyData(v, 0) or v
    end
end

-- a brand-new profile (the game's own newProfile), settings carried over from `old`
local function blankProfile(old)
    local fresh = asPlayer(seed(old.gsUnit), function()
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

-- the co-op Classic save goes aside (a fresh Classic rank next time), and the game's backups of it: it loads whichever
-- copy has the highest number, so one left over brought the whole career back (a player's report, 2026-12-26)
local function resetClassicSave(suffix)
    if store.keepCopy("classic", suffix or ".old" .. os.time()) then store.set("classic", nil) end
    forgetSideFiles("classic")
    if realRibs then rawset(_G, "tempRibs", {}) end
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
    store.keepCopy(warPart(), "." .. kind .. os.time())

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
            -- new game plus (plans/front-line.md topic 9): after a war won, the next one has the Germans
            -- a step tougher on every difficulty. Starting over half way changes nothing. The landing on
            -- Omaha is once per player, ever.
            local won = ops.finished(p)
            fresh.coopWar = ops.war(p) + (won and 1 or 0)
            fresh.coopWars = (tonumber(p.coopWars) or 0) + (won and 1 or 0)
            fresh.coopLanded = ops.landed(p) and 1 or nil
            fresh.coopUnits = p.coopUnits -- (the other units' men: German Side)
        else
            resetClassicSave()
        end
        result = fresh
    elseif kind == "career" then
        local blank = blankProfile(p)
        if not blank then return false, "could not start a new career" end
        copyKeys(blank, p, campaign.CAREER_KEYS)
        campaign.putClassic(blank, p) -- (the Classic totals too)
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
    result.coopTouched = math.max(tonumber(p.coopTouched) or 0, tonumber(result.coopTouched) or 0)
    campaign.enlist(result)
    campaign.showPickedSide(result) -- (a blank career shows the US side)
    player = result
    campaign.profile = result
    ops.rollMissing(result)
    forgetSideFiles(warPart()) -- (the old war's backups: resetClassicSave says why)
    forgetSideFiles(warPart("backup"))
    campaign.save()
    print("[mnb_coop] restart: " .. kind)
    return true
end

-- =============================================================================
-- RESET CO-OP DATA (1.17.1): from the lobby, without opening a war first. The restarts above are for the war you are in;
-- somebody who only plays Classic never saw them.
--   "classic"   the Classic career, both sides': rank, records, Classic ribbons, decks, the battle under way
--   "campaign"  both sides' wars: map, soldiers, rank, abilities, co-op ribbons. The Classic career stays
--   "all"       the whole co-op save, a teammate's battle kept here too
-- A copy of each goes in the coop folder first. Your own (single player) saves are never opened.
-- =============================================================================
-- the Classic career as both campaign profiles carry it (op_resetClassicButton, urb_engine.lua:8757)
local CLASSIC_KEYS = {}
for _, k in ipairs({ "totalMNB2Game", "maxWave", "avWave", "waveSum", "totalWave", "wings", "paraChallengeCredit", "paraFight", "lastMnb2RankTold",
    "classicRibbons", "battleRecords", "trench", "showAttrition", "toBeKilled", "abilityShop", "abilityPreShop", "germCommanderTP",
    "gsMirror", "gsOfficerRibs" }) do CLASSIC_KEYS[k] = true end
local CLASSIC_COOP_RIBS = { [201] = true, [202] = true, [203] = true } -- (coop_ribbons.lua: won in co-op Classic)
local function classicKey(k) return type(k) == "string" and (CLASSIC_KEYS[k] or k:match("^mnb2") ~= nil or k:match("^trench") ~= nil) end
local function classicRib(r) return CLASSIC_COOP_RIBS[r] or type(isMNB2Rib) == "function" and type(r) == "number" and isMNB2Rib(r) end

-- `to` gets `from`'s Classic career in the place of its own
local function putClassic(from, to)
    local keys = {}
    for _, p in ipairs({ from, to }) do for k in pairs(p) do if classicKey(k) then keys[k] = true end end end
    for k in pairs(keys) do to[k] = type(from[k]) == "table" and copyData(from[k], 0) or from[k] end
    local ribs = {}
    for _, r in ipairs(type(to.ribs) == "table" and to.ribs or {}) do if not classicRib(r) then ribs[#ribs + 1] = r end end
    for _, r in ipairs(type(from.ribs) == "table" and from.ribs or {}) do if classicRib(r) then ribs[#ribs + 1] = r end end
    to.ribs, to.lastRib = ribs, #ribs -- (no pop-ups for old ones)
end
campaign.putClassic = putClassic

-- Runs fn(p, part) on each side's war in the save; what it returns is written in its place, nil deletes it.
local function eachWar(fn)
    local was = campaign.warSide
    for _, side in ipairs({ "us", "german" }) do
        local part = side == "german" and "german" or "campaign"
        local p = store.table(part)
        if type(p) == "table" then
            campaign.warSide = side
            local ok, new = pcall(fn, p, part)
            campaign.warSide = was
            if not ok then return false, tostring(new) end
            local data = new and serialize(new)
            if new and not data then return false, "the new save could not be made" end
            local written, why = store.set(part, data)
            if not written then return false, tostring(why) end
        end
        forgetSideFiles(part)
    end
    return true
end

-- Why not now, or nil.
function campaign.wipeLocked()
    local battle = mnbCoop and mnbCoop.battle
    if type(player) ~= "table" or player.gameState == 0 or battle and (battle.viewing or battle.hostActive) then return "Finish the battle first" end
    if campaign.guest then return "You are playing a teammate's campaign" end
    return nil
end

function campaign.wipe(what)
    local why = campaign.wipeLocked()
    if why then return false, why end
    classic.exit()
    local open = campaign.active
    if open then campaign.exit() end -- (saves it: the copies below are of the last moment)
    local suffix, ok = ".reset" .. os.time(), true
    for _, part in ipairs({ "campaign", "german", "classic" }) do
        if part ~= "classic" and what ~= "classic" or part == "classic" and what ~= "campaign" then store.keepCopy(part, suffix) end
    end
    if what == "classic" then
        resetClassicSave(suffix)
        ok, why = eachWar(function(p)
            local blank = blankProfile(p)
            if not blank then error("could not make a new career", 0) end
            putClassic(blank, p)
            return p
        end)
    elseif what == "campaign" then
        ok, why = eachWar(function(p, part)
            if part == "german" and not germans() then return nil end -- (its mod is off: a new one is made when it is back)
            local blank = blankProfile(p)
            if not blank then error("could not make a new war", 0) end
            putClassic(p, blank)
            blank.gsWantSide, blank.coopTouched = p.gsWantSide, p.coopTouched
            return blank
        end)
        for _, part in ipairs({ "backup", "germanBackup" }) do
            if store.has(part) then store.set(part, nil) end
            forgetSideFiles(part)
        end
    elseif what == "all" then
        for _, part in ipairs({ "campaign", "backup", "classic", "guest", "german", "germanBackup" }) do
            if store.has(part) then
                local done, err = store.set(part, nil)
                if not done then ok, why = false, tostring(err) end
            end
            forgetSideFiles(part)
        end
        campaign.pendingCareer = {}
    else
        ok, why = false, "unknown reset"
    end
    store.forgetPrevious()
    if open then campaign.enter() end
    print("[mnb_coop] reset co-op data: " .. tostring(what) .. (ok and "" or " failed, " .. tostring(why)))
    return ok, why
end

-- What there is to lose, a line each (nil: nothing yet): the Classic career, and each side's war.
function campaign.wipeInfo()
    if campaign.active and not campaign.wipeLocked() then campaign.save() end
    local us, german, c = store.table("campaign"), store.table("german"), store.table("classic")
    local p = us
    if german and (not us or (tonumber(german.coopTouched) or 0) > (tonumber(us.coopTouched) or 0)) then p = german end
    local info = {}
    if p or c then
        local function best(k) return math.max(tonumber(p and p[k]) or 0, tonumber(c and c[k]) or 0) end
        local seen, n = {}, 0
        for _, t in ipairs({ p or {}, c or {} }) do
            for _, r in ipairs(type(t.ribs) == "table" and t.ribs or {}) do if classicRib(r) and not seen[r] then seen[r], n = true, n + 1 end end
        end
        local rank, wave = math.max(1, best("mnb2Rank")), best("maxWave")
        local under = c and (tonumber(c.ui_gameStarted) or 0) ~= 0
        if rank > 1 or wave > 0 or n > 0 or best("mnb2Experience") > 0 or best("totalMNB2Game") > 0 or under or type(p and p.gsMirror) == "table" then
            local okr, name = pcall(mnb2RankTell, math.min(13, rank))
            info.classic = (okr and tostring(name) or "Rank " .. rank) .. ", best wave " .. wave .. ", " .. n .. (n == 1 and " ribbon" or " ribbons")
                .. (under and ", a battle under way" or "")
        end
    end
    local wars = {}
    if us then
        local done, total = ops.securedCount(us)
        wars[1] = (german and "Americans: " or "") .. done .. " of " .. total .. " sectors" .. (campaign.underWay(us) and ", a battle under way" or "")
    end
    if german then
        wars[#wars + 1] = "Germans: day " .. (type(german.gsWar) == "table" and tonumber(german.gsWar.day) or 1) .. (campaign.underWay(german) and ", a battle under way" or "")
    end
    info.campaign = #wars > 0 and table.concat(wars, ". ") or nil
    return info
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
        war = ops.war(p), wars = p.coopWars, landed = ops.landed(p),
        ahead = ops.ahead(p), encircled = ops.encircled(p), grace = p.coopGrace,
        unit = p.gsUnit, day = type(p.gsWar) == "table" and p.gsWar.day or nil, -- (a German war)
        rank = p.rank, experience = p.experience, winStreak = p.winStreak, noCasWin = p.noCasWin,
        ribs = sendable(p.ribs, tonumber),
        skill = sendable(p.skill, function(s) return { id = s.id, rarity = s.rarity, use = s.use, timer = s.timer } end),
        command = command.ranks(p), points = type(p.coopStats) == "table" and tonumber(p.coopStats.diffPoints) or 0 }
end

-- Server host: what can't be true of a sheet (coop_integrity.lua): the win-point ribbons.
function campaign.sheetFlags(s)
    if type(s) ~= "table" or not ribbons then return {} end
    return integrity.ribbons(s.ribs, s.points, ribbons.TIERS, function(id)
        local d = ribbons.byId and ribbons.byId[id]
        return d and d.name or ("ribbon " .. id)
    end)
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
        coopWar = whole(s.war, 1, 100), coopWars = whole(s.wars, 0, 100), coopLanded = s.landed == true and 1 or nil,
        coopAhead = whole(s.ahead, 0, ops.MAX_AHEAD), coopEncircled = s.encircled == true and 1 or nil,
        coopGrace = whole(s.grace, 0, ops.HOLD_GRACE) > 0 and whole(s.grace, 0, ops.HOLD_GRACE) or nil,
        coopCommand = { ranks = command.clean(s.command) }, -- (his tree, for his soldiers; no points here)
        ribs = {}, skill = {} }
    local g = ops.germanWar()
    if g and campaign.warSide == "german" then
        out.gsUnit = g.isUnit(s.unit) and s.unit or "wehr"
        out.gsWar = { day = whole(s.day, 1, 99999), front = 10 } -- (the day: how tough they have become)
    end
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
        out.skill[i] = name and { name = name, id = id, rarity = whole(k.rarity, 1, 10), use = whole(k.use, 0, 10), timer = whole(k.timer, 0, 3600) }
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
    return id and type(p) == "table" and p.coopGuest == id and (p.gsCampaign == "german") == (campaign.warSide == "german") and p or nil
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
    if type(p) ~= "table" or p.coopGuest ~= id or (p.gsCampaign == "german") ~= (campaign.warSide == "german") then p = nil end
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
    forgetSideFiles("guest")
    campaign.own, campaign.guest = own, { id = id, name = net.seats[seat].name }
    campaign.profile, player = p, p
    ops.rollMissing(p)
    -- this player's soldiers, the way a teammate's roster arrives
    local list = {}
    for k = 1, 6 do -- (all six, in order: a Hold takes them all, a mission the top four)
        local s = campaign.cardSoldier(own, PRIORITY[k])
        if type(s) == "table" then list[#list + 1] = { pos = PRIORITY[k], soldier = plainSoldier(s) } end
    end
    local w = warOf(own)
    campaign.friendRosters[1] = { steamId = net.seats[1] and net.seats[1].steamId, soldiers = list,
        finished = w.finished, landed = w.landed, at = w.at, ribs = campaign.coopRibs(own), command = command.ranks(own) }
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
    forgetSideFiles("guest")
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
    local ok, war = campaign.abandon()
    campaign.closeGuest()
    if ok and war then net.sendTo(seat, { t = "front", war = war, won = false }) end
    return ok
end

-- The mission is over: what it gave the game host, if he is still here. (His career XP and the sector
-- go to him as to everyone.)
function campaign.sendCampaign(p, won, pulled)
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
        brokeOut = (won and type(p.coopOp) == "table" and p.coopOp.hold) and true or nil, -- (his Hold won: out of his pocket)
        pulled = (tonumber(pulled) or 0) > 0 and pulled or nil, -- (teammates pulled forward by his war: Pathfinder)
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
            while #p[k] > 2000 do table.remove(p[k], 1) end -- (one a battle: a ceiling, the oldest go)
        end
        p.winStreak, p.noCasWin = whole(msg.winStreak, 0, 1e5), whole(msg.noCasWin, 0, 1e5)
        if msg.brokeOut == true and ops.encircled(p) then
            ops.breakOut(p)
            if ribbons then ribbons.giveOn(p, 208) end
            if mnbCoop and mnbCoop.notice then pcall(mnbCoop.notice, "The Hold is won: your war is out of the pocket") end
        end
        local pulled = whole(msg.pulled, 0, net.MAX_SEATS)
        if ribbons and pulled > 0 and ribbons.statOn(p, "pulled", pulled) >= 5 then ribbons.giveOn(p, 211) end
        for i, s in ipairs(type(p.skill) == "table" and p.skill or {}) do
            local now = type(msg.skill) == "table" and msg.skill[i]
            if type(now) == "table" and tonumber(now.id) == s.id and s.id ~= 0 then
                s.use, s.timer = whole(now.use, 0, 10), whole(now.timer, 0, 3600) -- (Westpointer's: an hour)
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

-- After the game set up the mission: soldiers 7+ (two or three players) stand next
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
    for i = 1, coopSquadMax() do -- (the game's D-Day perk for slots 1-6: not for a grunt)
        local t = troops[i]
        if type(t) == "table" and t.coopGrunt == 1 then t.perks, t.og = {}, 0 end
    end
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
            -- (a veteran keeps his own, campaign.restoreVeterans; a grunt has none)
            if dday and t.coopGrunt ~= 1 and (tonumber(t.xp) or 0) <= 0 then
                t.og = 1
                t.perks = { randNbr(21) }
                pcall(assignNextPerk, t)
                if player.diff == 0 and t.weapon then pcall(weaponCreator, t.weapon, "m1") end
            end
        end
    end
    local pm = campaign.profile or player
    if dday and type(pm.coopMission) == "table" and not pm.coopMission.hold then
        local okb, errb = pcall(boardAtStart, pm) -- (a boat for each player)
        if not okb then print("[mnb_coop] the D-Day boats: " .. tostring(errb)) end
    end
    local okh, errh = pcall(campaign.setupHold) -- (a Hold: the camp, and everyone in it)
    if not okh then print("[mnb_coop] the Hold: " .. tostring(errh)) end
    -- a teammate's squad that comes to a war ahead of its own, or into a pocket, comes by parachute
    -- (topic 2): a plane for each player's squad, the men in the battle once they land
    local p = campaign.profile or player
    if not dday and type(p.coopMission) == "table" and not (type(p.coopOp) == "table" and p.coopOp.war) then -- (a German mission places everyone itself)
        local seats, k, bySeat, order = p.coopSlotSeats or {}, 0, {}, {}
        for i = 1, coopSquadMax() do
            local t = troops[i]
            if type(t) == "table" and t.coopGrunt ~= 1 and campaign.byChute(p, seats[i]) and tonumber(t.x) then
                if not bySeat[seats[i]] then bySeat[seats[i]] = {} order[#order + 1] = seats[i] end
                table.insert(bySeat[seats[i]], i)
                k = k + 1
            end
        end
        for _, seat in ipairs(order) do startDrop(p, bySeat[seat]) end
        if k > 0 then print("[mnb_coop] " .. k .. " teammate soldier(s) come by parachute") end
    end
end

-- ---------------------------------------------------------------- client: rosters
-- This player's roster goes to the host, in his order (the top four go on a mission; a Hold takes all
-- six). Sent on joining, after results, and whenever it changed (watchRoster).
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
    out[7] = tostring(ops.wonWar(p))
    out[8] = tostring(ops.landed(p)) .. "," .. ops.current(p)
    out[9] = table.concat(campaign.coopRibs(p), ",")
    out[10] = tostring(p.gsCampaign) .. tostring(p.gsUnit)
    local d = doctrineSheet(p) -- (steps learned or given back, points, what his last mission left behind)
    if d then
        local left = {}
        for k, v in pairs(d.flags) do left[#left + 1] = k .. tostring(v) end
        table.sort(left)
        out[11] = table.concat(d.has, ",") .. "/" .. tostring(d.earned) .. "/" .. tostring(d.day) .. "/" .. table.concat(left, ",")
    end
    out[#out + 1] = bring and bring.stamp(p) or "" -- (the abilities he takes along)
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
        for k = 1, 6 do -- (all six, in order: a Hold takes them all, a mission the top four)
            local pos = PRIORITY[k]
            local s = campaign.cardSoldier(p, pos)
            if type(s) == "table" then list[#list + 1] = { pos = pos, soldier = copyData(s, 0) } end
        end
        local w = warOf(p)
        net.sendToHost({ t = "roster", soldiers = list, finished = w.finished, landed = w.landed, at = w.at, ribs = campaign.coopRibs(p),
            command = command.ranks(p), cmdEarned = type(p.coopCommand) == "table" and tonumber(p.coopCommand.earned) or 0,
            doctrine = doctrineSheet(p), bring = bring and bring.marked(p) or nil,
            stats = { diffPoints = type(p.coopStats) == "table" and tonumber(p.coopStats.diffPoints) or 0 } })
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
    local recruit = campaign.recruitFor(p, newSoldier())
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
        if pos then
            local body = type(msg.soldier) == "table" and sanitize(msg.soldier) or nil
            letters.put(body, msg.letter, p)
            name = cardFell(p, pos, body, msg.day)
        end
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
                        if type(s.coopUid) ~= "string" or foreignUid(s.coopUid) then s.coopUid = newUid() end -- (now, not in the middle of a later battle)
                        list[k] = untag(s)
                    end
                end
            end
        end
        local tree = command.ranks(p)
        local sum = 0
        for _, g in ipairs(gains) do sum = sum + g end
        local half = #gains > 0 and math.floor(sum / #gains * command.homeShare(tree)) or 0 -- (Home Drill: more)
        if half >= 1 then
            -- (worked out from what the field earned, which already paid the battle's rate)
            campaign.plainXp = true
            for pos = 1, 6 do
                local s = campaign.cardSoldier(p, pos)
                if not fielded[pos] and isAlive(s) and not s.coopFor then pcall(giveXp, s, half) end
            end
            campaign.plainXp = false
        end
        for pos = 1, 6 do
            local s = campaign.cardSoldier(p, pos)
            if type(s) == "table" then s.coopFor = nil end
        end
        campaign.awardOriginals(p)
        campaign.fieldHospital(p, tree)
        -- the XP my soldiers earned in it: command points
        local points = command.credit(p, math.min(tonumber(msg.earned) or 0, 100000))
        if points > 0 and mnbCoop and mnbCoop.notice then
            pcall(mnbCoop.notice, ("+%d command point%s (COMMAND tab)"):format(points, points == 1 and "" or "s"))
        end
        print(string.format("[mnb_coop] mission results: %d soldiers back, home soldiers +%d XP, +%d command points", #gains, half, points))
    end)
    campaign.sendRoster()
end

-- ---------------------------------------------------------------- the command tree
-- (coop_command.lua) Bought and taken back on this player's own save, between missions: the host
-- applies a tree when a battle starts and as soldiers come in, so a change mid-battle would only
-- half count. A teammate's goes to the host with his roster.
function campaign.commandLocked()
    local battle = mnbCoop and mnbCoop.battle
    if battle and (battle.viewing or battle.hostActive) then return true end
    local p = campaign.own or campaign.profile
    return type(p) == "table" and (type(p.coopMission) == "table" or (not campaign.own and campaign.underWay(p) and true or false))
end

function campaign.commandBuy(id)
    if campaign.commandLocked() then return false, "Not while a mission is under way" end
    local ok, why = false, "No co-op save"
    campaign.withProfile(function(p) ok, why = command.buy(p, id) end)
    if ok then campaign.sendRoster() end
    return ok, why
end

function campaign.commandRespec()
    if campaign.commandLocked() then return false end
    local ok = false
    campaign.withProfile(function(p) ok = command.respec(p) end)
    if ok then campaign.sendRoster() end
    return ok
end

-- the profile whose tree the COMMAND screen shows: this player's own
function campaign.commandProfile()
    return campaign.own or campaign.profile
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
        gun = type(s.weapon) == "table" and tostring(s.weapon.tag or "") or "", unit = campaign.warSide == "german" and (s.gsGroup or "wehr") or nil, face = { tonumber(s.eyes) or 1, tonumber(s.nose) or 1, tonumber(s.mouth) or 1, tonumber(s.hair) or 1 } }
end

function campaign.cleanCard(c)
    if type(c) ~= "table" then return nil end
    local out = { name = tostring(c.name or "?"):gsub("%c", " "):sub(1, 24), level = math.max(1, math.min(11, math.floor(tonumber(c.level) or 1))) }
    out.spec = type(c.spec) == "string" and rawget(_G, "spec_" .. c.spec) and c.spec or ""
    out.gun = type(c.gun) == "string" and rawget(_G, "side_" .. c.gun) and c.gun or ""
    local g = germans()
    out.unit = g and g.isUnit(c.unit) and c.unit or nil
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
                    if isAlive(p.deployedTroops[i]) and p.deployedTroops[i].coopGrunt ~= 1 and p.deployedTroops[i].coopNpc ~= 1 and ((seat == 1 and mine) or ((seat ~= 1 or saved) and not mine and (p.coopSlotOwners or {})[i] == want)) then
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

-- Game 1.0's Squad panel (squadMenu.lua, layout) lists the six as rows instead: x 50, y 157 + 80
-- a row, 306x74.
local function newSquadPanel()
    local mm = rawget(_G, "MainMenu")
    return type(mm) == "table" and type(mm.active) == "function" and mm.active()
end

-- slot's card or row on the Squad screen: x, y, w, h
local function slotBox(slot)
    if newSquadPanel() then return 50, 157 + (slot - 1) * 80, 306, 74 end
    local c, r = math.floor((slot - 1) / 2) + 1, (slot - 1) % 2 + 1
    return CARD_X[c], CARD_Y[r], CARD_W, CARD_H
end

local function cardAt(x, y)
    for slot = 1, 6 do
        local bx, by, bw, bh = slotBox(slot)
        if x >= bx and x <= bx + bw and y >= by and y <= by + bh then return slot end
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
    if campaign.underWay() then -- (these six are the battle's squad, teammates' soldiers too)
        love.graphics.setColor(0.85, 0.85, 0.85, 1)
        love.graphics.print("A battle is under way: this is the squad that is in it.", 50, 655)
        love.graphics.setColor(1, 1, 1, 1)
        return
    end
    for slot = 1, 6 do
        local going = campaign.isGoing(slot)
        local bx, by, bw = slotBox(slot)
        -- (1.0's rows: under the name, between the role and the health; the old cards: top left)
        local x, y = bx + 6, by + 4
        if newSquadPanel() then x, y = bx + bw - 98, by + 43 end
        love.graphics.setColor(0, 0, 0, 1)
        love.graphics.print(going and "GOING" or "HOME", x + 1, y + 1)
        if going then love.graphics.setColor(0.45, 0.8, 0.35, 1) else love.graphics.setColor(0.75, 0.75, 0.75, 1) end
        love.graphics.print(going and "GOING" or "HOME", x, y)
    end
    local hint = "You bring " .. campaign.share() .. " soldiers (alone, two grunts come along): pick them in the ready room, or right-drag a card onto another here."
    love.graphics.setColor(0, 0, 0, 1)
    local hintY = newSquadPanel() and 649 or 655 -- (1.0: between its panels and its Back button)
    love.graphics.print(hint, 51, hintY + 1)
    love.graphics.setColor(0.85, 0.85, 0.85, 1)
    love.graphics.print(hint, 50, hintY)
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
-- All of a slot's records go with its soldier. (Until 1.21.2 the uids stayed behind: a teammate's roster that came in
-- while the host had page 2 of the report open had followSwaps move the seats back alone, and the host went home with
-- the men of slots 7-10, copies of his teammates', in the place of his own four; a player's report, 2026-12-30.)
function campaign.setPage(page)
    local p = campaign.profile
    if page == campaign.page or type(p) ~= "table" or type(p.deployedTroops) ~= "table" then return end
    local lists = { p.deployedTroops }
    for _, field in ipairs(SLOT_FIELDS) do
        if type(p[field]) == "table" then lists[#lists + 1] = p[field] end
    end
    local extra = math.min(6, coopSquadMax() - 6)
    for k = 1, extra do
        for _, list in ipairs(lists) do list[k], list[6 + k] = list[6 + k], list[k] end
    end
    campaign.page = page
end

local PAGE_BUTTON = { x = 38, y = 673, w = 208, h = 39 } -- (where 1.0 has its Back, which the tabs replace: coop_lobby.lua)

function campaign.onSquadPage()
    return SQUAD_PAGES[menuPage] == true
end

-- (on the mission report the game's small Back is at 32,686: this one lay on top of it until 1.19.1, and nobody could leave but by luck)
local REPORT_BUTTON = { x = 290, y = 683, w = 208, h = 30 }
local function onReport() return menuPage == 4 or menuPage == 5 end
local function pageButton() return onReport() and REPORT_BUTTON or PAGE_BUTTON end

function campaign.registerButtons()
    if not campaign.active or not SQUAD_PAGES[menuPage] or coopSquadMax() <= 6 then return end
    local b = pageButton()
    buttons[#buttons + 1] = Button.new(b.x, b.y, b.w, b.h, "coopSquadPage", "active", true,
        "Show the other soldiers of the co-op squad on this screen")
end

-- A teammate's window: the report there is the host's, with the first six men on it, and his own may be the seventh and eighth. A page of his own,
-- that only changes what is drawn (campaign.viewSwap round the game's drawState1, squad.reportHoverText).
campaign.viewPage = 1
local function viewing() return mnbCoop and mnbCoop.battle and mnbCoop.battle.viewing and onReport() end
function campaign.viewExtra() -- how many there are past the sixth
    local n = 0
    for k = 7, 12 do
        local t = type(player) == "table" and type(player.deployedTroops) == "table" and player.deployedTroops[k]
        if type(t) ~= "table" or t.playerControlled ~= 1 then break end
        n = n + 1
    end
    return n
end
local function viewLabel()
    if not viewing() then campaign.viewPage = 1 return nil end
    local n = campaign.viewExtra()
    if n == 0 then return nil end
    return campaign.viewPage == 1 and "SOLDIERS 7-" .. 6 + n .. " >" or "< SOLDIERS 1-6"
end
function campaign.viewClick(x, y)
    local b = REPORT_BUTTON
    if not viewLabel() or x < b.x or x > b.x + b.w or y < b.y or y > b.y + b.h then return false end
    campaign.viewPage = campaign.viewPage == 1 and 2 or 1
    return true
end
function campaign.viewSwap()
    if campaign.viewPage ~= 2 or not viewLabel() then return false end
    local troops = player.deployedTroops
    for k = 1, campaign.viewExtra() do troops[k], troops[6 + k] = troops[6 + k], troops[k] end
    return true
end
function campaign.viewUnswap()
    local troops = player.deployedTroops
    for k = 1, 6 do if type(troops[6 + k]) == "table" and troops[6 + k].playerControlled == 1 then troops[k], troops[6 + k] = troops[6 + k], troops[k] else break end end
end

-- since when the report is on the screen (Esc and Space leave it: mnb_coop_main.lua; not one still pressed when the battle ended)
local reportSince, reportSeen = 0, -99
function campaign.reportTime() return love.timer.getTime() - reportSeen < 1 and love.timer.getTime() - reportSince or 0 end

function campaign.drawSquadPage()
    if onReport() then
        local now = love.timer.getTime()
        if now - reportSeen > 1 then reportSince = now end
        reportSeen = now
    end
    local label = campaign.squadPageLabel() or viewLabel()
    local ui, b = require("includes/mods/mnb_coop/coop_ui"), pageButton()
    if label then ui.button(b.x, b.y, b.w, b.h, label, { size = { "mid", "small" } }) end
end

-- The medals for patrols. The game gives them to each man as he crosses the finish line (urb_engine.lua ~6636); a Hold and most missions of a German
-- war are won without one, and in co-op nobody's line is moved to him (a player's report, 2026-12-29: no medals as a teammate). Asked at every win,
-- just before the game settles it: who has one already gets no second.
local PATROL_MEDALS = { { 1, "Baptism by Fire", 1 }, { 10, "Combat Veteran", 4 }, { 25, "Combat Expert", 5 }, { 50, "Combat Mastery", 6 } }
function campaign.patrolMedals()
    for _, t in ipairs(player.deployedTroops) do
        if t.faction == "allied" and t.playerControlled == 1 and t.dead == 0 and (tonumber(t.health) or 0) > 0 and type(t.awards) == "table" then
            for _, medal in ipairs(PATROL_MEDALS) do
                if (tonumber(t.patrols) or 0) >= medal[1] and not hasAward(t, medal[2]) then
                    giveAward(t, medal[2], medal[3])
                    t.maxSave = (tonumber(t.maxSave) or 0) + 1
                end
            end
        end
    end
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
