-- The co-op campaign played on the REAL game code, headless: the unpacked game (game-versions/current) and
-- every file of this mod, with a pretend teammate on seat 2. Missions are started from the ready
-- room in every sector, won, lost, left and carried on; soldiers are killed and downed.
-- Uses the stand-ins for graphics and sound of ../../workspace/mnb-tools/tools/vcBot/headless.lua;
-- without that folder there the test says so and passes.
local MOD = os.getenv("COOP_DIR")
local VANILLA = os.getenv("MNB_VANILLA_DIR") or (MOD .. "/../../../game-versions/current")
local HEADLESS = MOD .. "/../../workspace/mnb-tools/tools/vcBot/headless.lua"
local say = print
local fails, passes = 0, 0
local function check(c, w) if c then passes = passes + 1 else fails = fails + 1 say("FAIL: " .. w) end end
local function finish()
    say(("%d passed, %d failed"):format(passes, fails))
    os.exit(fails == 0 and 0 or 1)
end

local chunk = loadfile(HEADLESS)
if not chunk then
    say("gametest skipped: no " .. HEADLESS)
    return finish()
end
local H = chunk()
H.VANILLA, H.MOD = VANILLA, "none"
H.install()
love.filesystem.read = function(name) return H.saves[name] end
love.filesystem.append = function(name, data) H.saves[name] = (H.saves[name] or "") .. data return true end

for f in io.popen('dir /b "' .. MOD:gsub("/", "\\") .. '\\*.lua"'):lines() do
    local name = f:match("^(.+)%.lua$")
    if name and name ~= "config" then
        package.preload["includes/mods/mnb_coop/" .. name] = function() return assert(loadfile(MOD .. "/" .. f))() end
    end
end

-- main.lua, then this mod at its end (qm.toml), then the game starts itself
love.math.setRandomSeed(tonumber(os.getenv("SEED")) or 7)
local text = H.readFile(VANILLA .. "/main.lua")
assert(loadstring(text, "@main.lua"))()
for k, v in pairs(_G) do
    if type(k) == "string" and k:match("^steam") and type(v) == "function" then _G[k] = function() end end
end
local plainFront = alliedFrontLine
local M = require("includes/mods/mnb_coop/mnb_coop_main")
local net, campaign, lobby, ops, squad = M.net, M.campaign, M.lobby, M.ops, M.squad
campaign.command.ENABLED = true -- (switched off in the release for now; tested on the real game anyway)
M.steam.init = function() end
M.battle.hostUpdate = function() end -- (the battle packed up for a teammate who isn't there: synctest's job)
love.load()
for _ = 1, 20 do love.update(1 / 60) end

-- errors this mod catches and prints count as failures
local caught = {}
local quiet = print
print = function(...)
    local first = tostring((...))
    if first:match("^%[mnb_coop%] [^:]+: .*%.lua:%d+:") then caught[#caught + 1] = first end
    if os.getenv("VERBOSE") then say(...) end
    return quiet(...)
end

local function frames(n) for _ = 1, n do love.update(1 / 60) end end

-- ---------------------------------------------------------------- a host with one teammate
for _, get in ipairs({ "getPage", "getHubPage", "getRoomPage" }) do lobby[get]() end
net.role, net.mySeat = "host", 1
net.seats = { { name = "Host", steamId = "111" }, { name = "Ann", steamId = "222" } }
local sent = {}
net.sendTo = function(seat, msg) sent[#sent + 1] = { seat = seat, msg = msg } end
local function sentOf(t)
    local out = {}
    for _, s in ipairs(sent) do if s.msg.t == t then out[#out + 1] = s.msg end end
    return out
end
menuPage = lobby.getPage()
coopCampaignButton()
check(campaign.active and menuPage == lobby.getHubPage(), "the map opens")
check(ops.open(player, 1) and not ops.open(player, 2) and lobby.sector == 1, "a new war: only Omaha Beach is open")

-- Ann's roster: four soldiers the game made (what she brings since 1.7.0)
local function roster(tag)
    local list = {}
    for k = 1, 4 do
        local s = {}
        createAlliedSoldier(s)
        s.perks, s.coopUid, s.name = { 3 }, tag .. k, "Ann " .. tag .. k
        list[k] = { pos = campaign.PRIORITY[k], soldier = s }
    end
    -- (her command tree: Steady Nerves 2, coop_command.lua)
    -- (and two abilities she takes along, coop_bring.lua: a scout plane, and mortars that have 900 seconds to go; a reroll can't come)
    campaign.onClientMessage(2, { t = "roster", soldiers = list, command = { radio = 2, steady = 2 }, cmdEarned = 4,
        bring = { { slot = 1, id = 10, rarity = 1 }, { slot = 3, id = 8, rarity = 1, use = 0, timer = 0 }, { slot = 4, id = 5, rarity = 9, use = 0, timer = 900 } } })
end

local function T() return player.deployedTroops end
local function SQ() return tonumber(player.coopSquadTarget) or 6 end -- the battle's squad slots
local function mine(seat)
    local out = {}
    for i = 1, SQ() do if T()[i].coopSeat == seat then out[#out + 1] = T()[i] end end
    return out
end

-- Whoever comes by parachute (Ann, in a war ahead of hers) is down at once: the drop itself is
-- tried in the encircled battle below.
local function landDrops()
    for i = 1, tonumber(player.coopSquadTarget) or 6 do
        local d = type(player.deployedTroops[i]) == "table" and player.deployedTroops[i].coopDrop
        if type(d) == "table" then d.t, d.chute = 99, true end
    end
    frames(1)
end

local function start(sector, diff, keepDrops)
    menuPage = lobby.getHubPage()
    lobby.sector, lobby.diffPick = sector, diff
    sent = {}
    coopDeployButton()
    check(menuPage == lobby.getRoomPage() and lobby.room and lobby.room.op.sector == sector, "sector " .. sector .. ": the ready room")
    coopRoomStartButton()
    check(player.gameState ~= 0, "waits for Ann's READY")
    net.seats[2].ready = true
    coopRoomStartButton()
    if player.gameState == 0 and not keepDrops then landDrops() end
end

-- The war of profile p, put at sector i (the ones before secured, it and the ones after not;
-- past the last: all secured). The campaign only goes forward (1.7.0), so a test that fights a
-- sector again puts the war back there first.
local function warAt(p, i)
    local f = ops.progress(p)
    for k, s in ipairs(ops.SECTORS) do f.w[k] = k < i and s.need or 0 end
    p.coopOp = nil
end

-- everyone standing walks off the far end: the game's win
local function win()
    player.landed = 1
    for i = 1, SQ() do
        if T()[i].health > 10 and T()[i].coopNpc ~= 1 then T()[i].x, T()[i].targetx = player.endLine + 150, player.endLine + 150 end
    end
    frames(150)
end

-- ---------------------------------------------------------------- every sector, won once on each difficulty in turn
local counts = {} -- [difficulty] = { Germans met, missions }
for i, s in ipairs(ops.SECTORS) do
    local D = (i - 1) % 4 + 1
    local tries = 0
    while not ops.secured(player, i) and tries < 5 do
        tries = tries + 1
        roster("s" .. i .. "t" .. tries .. "_")
        local hostUids = {}
        for k = 1, 4 do hostUids[k] = campaign.cardSoldier(player, campaign.PRIORITY[k]).coopUid end
        local function set(d) return table.concat(ops.conditions(player, i, d), ",") end
        local before = { set(1), set(2), set(3), set(4) }
        start(i, D)
        check(table.concat({ player.bc[1].id, player.bc[2].id, player.bc[3].id }, ",") == before[D], s.name .. ": " .. ops.DIFFS[D].name .. "'s own conditions")
        for k = 1, 3 do check(checkBc(tonumber((before[D] .. ","):match(("%d+,"):rep(k - 1) .. "(%d+)"))), s.name .. ": the game has condition " .. k) end
        check(player.gameState == 0, s.name .. ": the battle starts")
        check(zoneNbrTell() == s.zone, s.name .. ": the game is in that sector (" .. zoneNbrTell() .. ")")
        check(player.diff == ops.DIFFS[D].tough and (player.landed == 0) == (i == 1), s.name .. ": difficulty and landing")
        check(#mine(1) == 4 and #mine(2) == 4 and mine(1)[1].coopUid == hostUids[1] and SQ() == 8, s.name .. ": four soldiers each")
        if i == 1 then
            -- a boat for each: the host's men in the game's, Ann's in her own beside it
            local inOwn = true
            for _, t in ipairs(mine(1)) do if t.coopBoat or t.x < 600 or t.x > 870 or math.abs(t.y - 360) > 50 then inOwn = false end end
            local boats, hers = 0, nil
            for _, pl in ipairs(player.placeables) do if pl.coopBoat and pl.name == "lvcpSprite" and pl.y > 450 then boats, hers = boats + 1, pl end end
            for _, t in ipairs(mine(2)) do
                if not t.coopBoat or not hers or t.x < hers.x - 40 or t.x > hers.x + 230 or math.abs(t.y - hers.y) > 50 then inOwn = false end
            end
            check(inOwn and boats == 1, "Omaha Beach: the host's four in the game's boat, Ann's in her own below it")
            -- (the boat ride, skipped)
            player.landed, player.beachFade, player.keyboardBypass, player.ui_squadLostFade = 1, -12, 0, 0
        end
        -- the Germans: the game's 30 (45 in an assault) times the difficulty, give or take the
        -- conditions (5 more or fewer, a rear echelon's deletions, special squads on top)
        local goal, n = ((player.bcModAssault > 0) and 45 or 30) * ops.DIFFS[D].men, totalAxis()
        if player.bcModBrandies <= 0 then -- (The Crucible: six elites and nobody else, the game's own rule)
            check(n >= goal - 12, ("%s: Germans on %s: %d, wanted about %d"):format(s.name, ops.DIFFS[D].name, n, goal))
            counts[D] = counts[D] or { 0, 0 }
            counts[D] = { counts[D][1] + n, counts[D][2] + 1 }
        end
        -- HARD and BRUTAL: our own small step on each German, not the game's (1.8.2)
        local aim, hp = ops.bump(D)
        local bumped, axis, plainOk = 0, 0, true
        for _, t in ipairs(T()) do
            if t.faction == "axis" then
                axis = axis + 1
                if t.coopBumped then bumped = bumped + 1 end
                if t.tag == "axis" and t.maxHealth < 50 + hp then plainOk = false end
            end
        end
        check((aim > 0) == (bumped == axis) and (aim > 0 or bumped == 0) and plainOk,
            ("%s: %s's step on its Germans (%d of %d)"):format(s.name, ops.DIFFS[D].name, bumped, axis))
        if i == 1 then
            -- the game's creep counts each player's own men: the Germans get the highest
            local function counted()
                local c = 0
                for k = 1, SQ() do if T()[k].playerControlled == 1 and T()[k].faction == "allied" then c = c + 1 end end
                return c
            end
            local all = counted()
            check(all == 8 and campaign._perPlayerCreep(counted) == 4 and counted() == 8, "the creep: each player's four, not all eight")
            -- the command tree on the real game: Ann's Steady Nerves is a buff the game adds up once a
            -- second (buffUpdate, urb_engine.lua:28142); the host's soldiers earn him points with real XP
            buffUpdate() -- (the game's once-a-second pass, urb_engine.lua:6453)
            local annPin, hostPin, annBuff = mine(2)[1].pinResist or 0, 0, 0
            for _, b in ipairs(mine(1)[1].buff or {}) do if b.coopCommand then hostPin = 1 end end
            for _, b in ipairs(mine(2)[1].buff or {}) do if b.coopCommand then annBuff = annBuff + 1 end end
            check(annPin >= 20 and annBuff == 1 and hostPin == 0,
                ("Ann's Steady Nerves on her men (pin resist %s, %d buff), nothing on the host's"):format(annPin, annBuff))
            -- (EASY pays half: 150 XP given is 75 earned)
            player.coopCommand = { earned = 0, bank = 0, ranks = {} }
            giveXp(mine(1)[1], 150)
            giveXp(mine(2)[1], 150)
        end
        frames(120)
        if i == 2 then
            local b = player.coopBrought and player.coopBrought["2"]
            check(b and #b.skill == 2 and b.skill[1].id == 8 and b.skill[2].rarity == 5, "Ann's two abilities came along")
            check(b.skill[2].timer < 900 and b.skill[2].timer >= 890, "their clocks go down with the battle's: " .. b.skill[2].timer)
            local man = mine(2)[1]
            squad.onClientMessage(2, { t = "hud", label = "playerSkill_1", x = 900, y = 690, cx = math.max(0, man.x - 400), cy = 0, menu = 0, ids = {}, keys = {} })
            frames(70)
            check(b.skill[1].timer > 1700 and b.skill[1].timer < 1800, "hers is used, and its clock runs: " .. b.skill[1].timer)
            check(#player.skill == 12, "the war's own list is as it was")
        end
        win()
        check(menuPage == 4, s.name .. ": won (page " .. tostring(menuPage) .. ")")
        if menuPage ~= 4 then
            for k = 1, 6 do say("   ", T()[k].name, T()[k].health, T()[k].x, T()[k].y, player.endLine, squadSize(), pause, player.ui_squadLostFade) end
            return finish()
        end
        check(#sentOf("front") == 1 and sentOf("front")[1].sector == i, s.name .. ": the win counts on Ann's map too, once (" .. #sentOf("front") .. ")")
        check(#sentOf("results") == 1 and #sentOf("results")[1].soldiers == 4, s.name .. ": Ann's soldiers are sent at once")
        if i == 1 then
            local res = sentOf("results")[1]
            local clean = true
            for _, e in ipairs(res.soldiers) do
                for _, b in ipairs(e.soldier.buff or {}) do if b.coopCommand then clean = false end end
            end
            check((tonumber(res.earned) or 0) >= 30 and clean, ("Ann's results: her soldiers' XP for her points (%s), without the tree's buff"):format(tostring(res.earned)))
        end
        menu_backButton()
        if menuPage ~= lobby.getHubPage() then
            check(i == #ops.SECTORS and menuPage == 14, "only the last sector ends the war (page " .. tostring(menuPage) .. ")")
            menu_backButton()
        end
        mnbCoop.registerMenuButtons()
        check(menuPage == lobby.getHubPage(), s.name .. ": Back lands on the map (page " .. tostring(menuPage) .. ")")
        check(player.coopMission == nil and #T() >= 6, s.name .. ": settled")
        if i == 1 then
            local c = player.coopCommand
            check(c and c.earned >= 1, ("the host's own soldiers' XP: command points (%s earned, %.1f in the bank)"):format(tostring(c and c.earned), c and c.bank or -1))
        end
        for d = 1, 4 do
            -- (encircled since this win: a set with a condition that brings friendlies overland is rolled again)
            local overland = false
            for id in (before[d] .. ","):gmatch("(%d+),") do if ops.OVERLAND[tonumber(id)] and ops.encircled(player) then overland = true end end
            check((set(d) ~= before[d]) == (d == D) or overland, s.name .. ": after the win " .. ops.DIFFS[d].name .. (d == D and " has new conditions" or " keeps its own"))
        end
    end
    check(ops.secured(player, i) and tries == s.need, s.name .. ": secured after " .. tries .. " missions")
    check(i == #ops.SECTORS or ops.open(player, i + 1), s.name .. ": the next one opens")
end
check(ops.securedCount(player) == #ops.SECTORS, "the whole front is secured")
for D, c in ipairs(counts) do say(("  %s: %.0f Germans a mission (%d missions)"):format(ops.DIFFS[D].name, c[1] / c[2], c[2])) end
check(not ops.playable(player, 10) and ops.wonWar(player), "the war won: no sector to pick until a new war")
-- MASTER: only with everyone having won the war (a second war, at Aachen)
player.coopWars = 1
warAt(player, 10)
local notices = {}
local realNotice = mnbCoop.notice
mnbCoop.notice = function(t) notices[#notices + 1] = t end
roster("newbie")
menuPage, lobby.sector, lobby.diffPick = lobby.getHubPage(), 10, 5
coopDeployButton()
check(lobby.room == nil and notices[#notices]:find("Ann", 1, true), "MASTER stays closed while Ann hasn't secured the map")
campaign.friendRosters[2].finished = true
coopDeployButton()
check(lobby.room and lobby.room.op.diff == 5, "everyone has: it opens")
net.seats[2].ready = true
roster("newbie") -- (a newcomer took the seat meanwhile)
coopRoomStartButton()
check(player.gameState ~= 0 and lobby.room ~= nil, "checked again at START")
campaign.friendRosters[2].finished = true
coopRoomStartButton()
check(player.gameState == 0 and player.diff == 4, "a MASTER battle, the game's masters mode")
local hp, men = 0, 0
for _, t in ipairs(T()) do
    if t.faction == "axis" and t.tag == "axis" and t.health > 10 then hp, men = hp + t.maxHealth, men + 1 end
end
if player.bcModBrandies <= 0 then check(hp / men >= 150, ("Germans with 150 health (%.0f)"):format(hp / men)) end
win()
check(menuPage == 4 and ops.progress(player).b[10] == 5, "won on MASTER")
menu_backButton()
mnbCoop.registerMenuButtons()
mnbCoop.notice = realNotice
local ribs = {}
for _, r in ipairs(player.ribs) do
    check(not ribs[r], "ribbon " .. r .. " only once")
    ribs[r] = true
end

-- ---------------------------------------------------------------- deaths
roster("dead")
local homeBefore = campaign.cardSoldier(player, campaign.PRIORITY[5]).coopUid
warAt(player, 3)
start(3, 1)
frames(30)
local hostMan, annMan = mine(1)[1], mine(2)[1]
local hostUid, annUid = hostMan.coopUid, annMan.coopUid
player.bcModReplacement = 0
player.ribs = {}
annMan.health = 0
frames(3)
check(#sentOf("kia") == 1 and sentOf("kia")[1].uid == annUid, "Ann hears at once that her soldier died")
check(sentOf("kia")[1].soldier and type(sentOf("kia")[1].soldier.locationOfDeath) == "string", "with where it was")
hostMan.health = 0
frames(3)
check(#sentOf("kia") == 1, "once, and not for the host's own")
-- carried on later: nobody comes back
local names, squadN = {}, SQ()
for i = 1, squadN do names[i] = T()[i].name .. T()[i].health end
pause = 1
pause_optionButton()
check(player.gameState == 1 and campaign.underWay(), "Back to lobby: the battle is saved under way")
frames(5)
coopBackButton() -- and out of co-op altogether
check(not campaign.active, "out of co-op")
menuPage = lobby.getPage()
coopCampaignButton()
check(campaign.underWay() and T()[4].coopUid ~= nil, "the save still has the battle")
check(campaign.cardSoldier(campaign.profile, campaign.PRIORITY[5]).coopUid == homeBefore, "and the soldiers who stayed home")
check(lobby.sector == 3, "the map shows where")
sent = {}
net.seats[2].ready = false
coopDeployButton()
check(lobby.room and lobby.room.op.resume, "the ready room, to carry on")
lobby.updateRoom()
check(#lobby.squads[1] == 3 and #lobby.squads[2] == 3, "shows who is left standing")
net.seats[2].ready = true
coopRoomStartButton()
local same = true
for i = 1, squadN do if names[i] ~= T()[i].name .. T()[i].health then same = false end end
check(player.gameState == 0 and same and SQ() == squadN, "carried on with the same soldiers, the dead still dead")
frames(30)
check(#mine(2) == 4 and squad.ownerOf(mine(2)[2]) == 2, "Ann commands hers again")
-- a loot crate another mod made, which isn't loaded here (German Side's loot_Beute, 2026-12-20):
-- drawn as nothing, nothing left behind
do
    player.lootables[#player.lootables + 1] = { name = "loot_NotLoadedHere", x = 4000, y = 400, flagged = 1, size = 10, rotation = 0 }
    local before = getmetatable(_G)
    local ok, err = pcall(love.draw)
    check(ok, "a crate with no picture doesn't stop the draw: " .. tostring(err))
    check(rawget(_G, "loot_NotLoadedHere") == nil and getmetatable(_G) == before, "and leaves no global or metatable behind")
    table.remove(player.lootables)
end
win()
check(menuPage == 4, "won")
local res = sentOf("results")[1]
local annBack = {}
for _, e in ipairs(res and res.soldiers or {}) do annBack[e.soldier.coopUid] = e.soldier.health end
check(res and annBack[annUid] and annBack[annUid] <= 0, "Ann's results say who fell")
check(res.cap == nil, "no level cap any more (1.7.0)")
-- the letters home (coop_letters.lua): Ann's man's as he died, and again once the game has finished it
do
    local letters = require("includes/mods/mnb_coop/coop_letters")
    local early, late = sentOf("kia")[1].letter, sentOf("letters")
    check(type(early) == "table" and #early.home > 300, "his letter goes with him, whole: " .. tostring(early and #early.home))
    check(#late == 1 and #late[1].list == 1 and late[1].list[1].uid == annUid, "one finished letter to Ann, her man's and not the host's")
    local done = late[1] and late[1].list[1] or { home = "" }
    check(not early.home:find("lost on that patrol", 1, true) and done.home:find("lost on that patrol", 1, true) ~= nil
        and #done.home > #early.home, "with how many fell on the patrol")
    -- on her side: a soldier from the network has none of his own; the letter goes on her headstone, on her war's number
    local cut = campaign.sanitize({ name = "J. Doe", letterHome = done.home, letterMission = 7, letterService = "x" })
    check(cut.letterHome == nil and cut.letterMission == nil, "none cut short at 64 characters")
    local p = { missionCounter = 41, cimetery = { { coopUid = "x" }, { coopUid = annUid, name = "J. Doe" } } }
    check(letters.put(p.cimetery[2], early, p) and p.cimetery[2].letterHome == early.home and p.cimetery[2].letterMission == 41, "on his cross")
    check(letters.receive(p, late[1].list) == 1 and p.cimetery[2].letterHome == done.home and p.cimetery[1].letterHome == nil, "then the finished one")
    check(letters.receive(p, { { uid = "nobody", home = done.home }, 5, { uid = annUid, home = ("a"):rep(9000) }, { uid = annUid, home = "bad \255 text" } }) == 0
        and p.cimetery[2].letterHome == done.home, "a stranger's, a giant and broken text are refused")
    letters.put(p.cimetery[2], { home = "Dear\n\nsir\27[0m\0" }, p)
    check(p.cimetery[2].letterHome == "Dear\n\nsir[0m", "no control characters")
    local old = { { letterHome = done.home:sub(1, 64), letterMission = 3, name = "Cut" }, { letterHome = done.home, name = "Whole" } }
    letters.mend(old)
    check(old[1].letterHome == nil and old[1].name == "Cut" and old[2].letterHome == done.home, "the ones cut by older versions are taken off")
    -- the report on a teammate's window: click, turn, close
    local mine2 = CampaignMemorial.missionCount()
    check(mine2 == 2 and not letters.reading(), "two letters on this report: " .. mine2)
    check(not letters.click(100, 300) and letters.click(600, 700) and letters.reading(), "a click on LETTERS HOME opens one")
    local ok, err = pcall(love.draw)
    check(ok, "it draws: " .. tostring(err))
    check(letters.key("left") and letters.reading() and letters.key("l") and letters.reading(), "the arrows turn them")
    check(letters.key("space") and not letters.reading() and not letters.key("space"), "Esc (Space with QuarterMaster) closes it")
    check(letters.click(600, 700) and letters.click(10, 10) and not letters.reading(), "so does a click")
end
menu_backButton()
mnbCoop.registerMenuButtons()
local found, dead = false, 0
for i = 1, 6 do
    if T()[i].coopUid == hostUid then found = true end
    if not campaign.isAlive(T()[i]) then dead = dead + 1 end
end
check(not found and dead == 0, "the host's dead soldier is off his roster, a recruit in his place")
local stone = 0
for _, g in ipairs(player.cimetery) do if g.coopUid == hostUid then stone = stone + 1 end end
check(stone == 1, "and on the memorial, once (" .. stone .. ")")

-- ---------------------------------------------------------------- a lost mission is fought again on the same field
roster("lost")
warAt(player, 4)
start(4, 3)
frames(30)
local field = player.buildings
player.ribs, player.bcModReplacement = {}, 0
for i = 1, SQ() do T()[i].health = 0 end
local f = 0
while menuPage ~= 5 and f < 3000 do frames(10) f = f + 10 end
check(menuPage == 5 and #sentOf("kia") == 4, "all dead: lost, and Ann knows about her four")
menu_backButton()
mnbCoop.registerMenuButtons()
check(menuPage == lobby.getHubPage() and ops.progress(player).b[4] ~= 3, "nothing won")
local alive = 0
for i = 1, 6 do if campaign.isAlive(T()[i]) then alive = alive + 1 end end
check(alive == 6, "six alive on the roster: four recruits")
roster("again")
start(4, 3)
check(player.gameState == 0 and player.buildings == field and player.ui_tries == 2, "again: the same battlefield, second try")
frames(60)

-- ---------------------------------------------------------------- the Germans and the second squad
-- the host's men lie wounded far ahead, Ann's stand further back with Germans around them
local function lay()
    for _, t in ipairs(T()) do if t.faction == "axis" then t.x, t.targetx = 12000, 12000 end end
    for _, t in ipairs(mine(1)) do t.health, t.x, t.y, t.flagged, t.noBleed = 5, 9000, 300, 15, 1 end
    for k, t in ipairs(mine(2)) do t.health, t.dead, t.x, t.y, t.targetx, t.targety, t.flagged = 100, 0, 3000, 200 + k * 80, 3000, 200 + k * 80, 15 end
end
lay()
local german
for _, t in ipairs(T()) do if t.faction == "axis" and t.health > 10 and not german then german = t end end
german.x, german.y, german.tag, german.spec = 3700, 300, "axis", ""
check(plainFront() == 9000, "the game's rule: the wounded far ahead are the front line")
check(alliedFrontLine() == 3000, "ours: Ann's standing soldiers are (" .. alliedFrontLine() .. ")")
check(isInFightBubble(german), "a German near Ann is in the fight")
local function settled(front1, front2)
    -- one decision of the game's own AI, with the front line it is told
    local a, b, c = alliedFrontLine, alliedFrontLine2, isInFightBubble
    if front1 then alliedFrontLine, alliedFrontLine2 = front1, front2 end
    german.x, german.targetx, german.patrolTimer, german.state, german.weapon.ammo = 3700, 3700, 0, "idle", german.weapon.maxAmmo
    axisAI2(german)
    alliedFrontLine, alliedFrontLine2, isInFightBubble = a, b, c
    return german.targetx
end
local away = settled(plainFront, function() return 9000 end)
check(away == 8700, "the game's rule sends him past Ann's squad, to the wounded (" .. away .. ")")
local ours = settled()
check(ours < 5500, "ours leaves him in Ann's fight (" .. ours .. ")")
-- both squads standing, far apart: each German goes by the nearer one
for _, t in ipairs(mine(1)) do t.health = 100 end
local seen
local probe = M.frontline.wrapAI(function() seen = { alliedFrontLine(), alliedFrontLine2() } end)
probe({ faction = "axis", x = 3600, y = 300 })
check(seen[1] == 3000 and seen[2] == 3000, "a German near Ann's squad: her front line")
probe({ faction = "axis", x = 9400, y = 300 })
check(seen[1] == 9000 and alliedFrontLine() == 9000, "one near the host's: his; strikes and drops: the furthest")
net.seats[2] = nil
check(alliedFrontLine() == plainFront(), "alone: the game's own rule")
net.seats[2] = { name = "Ann", steamId = "222" }

-- ---------------------------------------------------------------- assist XP, with the game's own shots and close combat
do
    local shooter, mate, friend = mine(1)[1], mine(2)[1], mine(1)[2]
    local function hits(attack)
        for _, t in ipairs({ shooter, mate, friend }) do
            t.x, t.y, t.health, t.dead, t.level, t.xp, t.perks, t.awards = 3000, 300, 100, 0, 11, 100, {}, {}
        end
        local s0, m0, f0 = shooter.xp, mate.xp, friend.xp
        for _ = 1, 200 do
            german.health, german.dead, german.x, german.y, german.save, german.ironCrossSave = 100, 0, 3050, 300, 0, 0
            shooter.x, shooter.y, shooter.skill, shooter.state = 3000, 300, 100, "idle"
            attack()
        end
        return shooter.xp - s0, mate.xp - m0, friend.xp - f0
    end
    local a, b, c = hits(function() soldierHit(shooter.id, german.id, 0, 0, 0) end)
    check(a > 0 and math.abs(b - a / 10) < 0.001 and c == 0, ("shots: %.2f XP for the shooter, %.2f for Ann's, %.2f for his own squad's"):format(a, b, c))
    a, b, c = hits(function() cqc(shooter, german) end)
    check(a > 0 and math.abs(b - a / 10) < 0.001 and c == 0, ("close combat: %.2f, %.2f, %.2f"):format(a, b, c))
end

-- ---------------------------------------------------------------- giving up a battle
campaign.track()
pause = 1
pause_optionButton()
menuPage = lobby.getHubPage()
check(campaign.underWay(), "under way again")
coopAbandonButton()
check(campaign.underWay(), "one click doesn't give it up")
coopAbandonButton()
check(not campaign.underWay() and player.coopMission == nil and #sentOf("results") == 1, "two do, and Ann gets her soldiers back")
warAt(player, 2)
start(2, 1)
check(player.gameState == 0 and zoneNbrTell() == 2, "and another mission can start")
win()
menu_backButton()
mnbCoop.registerMenuButtons()

-- ---------------------------------------------------------------- alone with two grunts; Ann comes in during the battle, then pulls back alone
do
    net.seats[2], campaign.friendRosters[2] = nil, nil
    warAt(player, 5)
    menuPage = lobby.getHubPage()
    lobby.sector, lobby.diffPick = 5, 2
    sent = {}
    coopDeployButton()
    coopRoomStartButton()
    check(player.gameState == 0 and SQ() == 6, "alone: a squad of six")
    local g = 0
    for i = 1, SQ() do if T()[i].coopGrunt == 1 then g = g + 1 end end
    check(g == 2 and #mine(1) == 6 and campaign.fightingCount(player) == 1, "four of the roster and two grunts, the host's to command")
    frames(60)
    local before = totalAxis()
    net.seats[2] = { name = "Ann", steamId = "222" }
    roster("late")
    frames(5)
    check(#mine(2) == 0, "Ann's roster alone brings nobody in")
    campaign.onClientMessage(2, { t = "joinFight", n = 4 })
    frames(5)
    landDrops()
    check(#mine(2) == 4 and SQ() == 10, "her DEPLOY: her four come in, the squad grows to ten")
    check(totalAxis() >= before + campaign.menShare(player) - 2, ("a quarter more Germans come in (%d to %d)"):format(before, totalAxis()))
    local out = 0
    for i = 1, SQ() do if T()[i].coopGrunt == 1 and T()[i].coopLeaving == 1 then out = out + 1 end end
    check(out == 2, "the grunts pull out")
    frames(60)
    check(squad.ownerOf(mine(2)[1]) == 2 and #caught == 0, "she commands hers, and the game runs on")
    -- she pulls back alone: her men behind the start line for a second, the host's further on
    local clock, ahead = love.timer.getTime, 0
    love.timer.getTime = function() return clock() + ahead end
    for _, t in ipairs(mine(1)) do if t.coopNpc ~= 1 then t.x, t.targetx, t.health, t.dead = 1500, 1500, 100, 0 end end
    for _, t in ipairs(mine(2)) do t.x, t.targetx, t.health, t.dead = 600, 600, 100, 0 end
    frames(2)
    for _, t in ipairs(mine(2)) do t.x, t.targetx = 150, 150 end
    sent = {}
    frames(2)
    ahead = 2
    frames(2)
    love.timer.getTime = clock
    check(mine(2)[1].coopLeaving == 1 and #sentOf("results") == 1 and #sentOf("results")[1].soldiers == 4 and #sentOf("pulledBack") == 1,
        "she pulls back alone: her soldiers go home with their results at once")
    check(player.gameState == 0 and menuPage ~= 5, "the battle goes on for the host: no retreat, no day lost")
    for _, t in ipairs(mine(2)) do t.x = -100 end
    frames(5)
    local back = 0
    for i = 1, SQ() do if T()[i].coopGrunt == 1 and T()[i].coopNpc ~= 1 then back = back + 1 end end
    check(back == 2 and campaign.fightingCount(player) == 1, "alone again: two grunts come back")
    sent = {}
    win()
    check(menuPage == 4 and #sentOf("results") == 0, "won; Ann had her results already")
    menu_backButton()
    mnbCoop.registerMenuButtons()
    local grunts = 0
    for _, t in ipairs(T()) do if t.coopGrunt == 1 then grunts = grunts + 1 end end
    check(player.coopMission == nil and grunts == 0, "settled: no grunts left")
    net.seats[2] = { name = "Ann", steamId = "222" }
end

-- ---------------------------------------------------------------- Omaha Beach: boats catching up, and a late one
do
    net.seats[2], net.seats[3], campaign.friendRosters[2], campaign.friendRosters[3] = nil, nil, nil, nil
    warAt(player, 1)
    menuPage = lobby.getHubPage()
    lobby.sector, lobby.diffPick = 1, 2
    sent = {}
    coopDeployButton()
    coopRoomStartButton()
    check(player.gameState == 0 and player.landed == 0 and SQ() == 6, "Omaha alone: six in the game's boat")
    local function boatOf(row)
        for _, pl in ipairs(player.placeables) do
            if pl.coopBoat and math.abs(pl.y - campaign.BOAT_ROWS[row]) < 80 then return pl end
        end
    end
    -- (on the way in the boats sail about: her men against her boat)
    local function rowOf(list, row)
        local b = row > 1 and boatOf(row) or { x = 640, y = 360 }
        for _, t in ipairs(list) do
            if not b or t.x < b.x - 90 or t.x > b.x + 360 or math.abs(t.y - b.y) > 65 then -- (the hull: 78)
 return false end
        end
        return #list > 0
    end
    check(boatOf(2) == nil and rowOf(mine(1), 1), "no other boat while he's alone")
    -- (the battle's clock is the wall clock: here it runs a 60th of a second a frame)
    local clock, ahead = love.timer.getTime, 0
    love.timer.getTime = function() return clock() + ahead end
    local function frames(n) for _ = 1, n do ahead = ahead + 1 / 60 love.update(1 / 60) end end
    frames(30)
    -- Ann joins on the way in: her boat comes from behind the screen
    net.seats[2] = { name = "Ann", steamId = "222" }
    roster("beach")
    campaign.onClientMessage(2, { t = "joinFight", n = 4 })
    frames(2)
    local hers = boatOf(2)
    check(#mine(2) == 4 and hers and hers.x < 0 and mine(2)[1].coopBoat and mine(2)[1].x < 300, "Ann joins on the way in: her boat comes from behind")
    local near = 0
    for _, t in ipairs(T()) do
        if t.faction == "axis" and t.health > 10 and t.x < 2900 then near = near + 1 end
    end
    check(near == 0, "the Germans she brings wait behind the bunkers")
    local leaving = 0
    for i = 1, SQ() do if T()[i].coopGrunt == 1 and T()[i].coopLeaving == 1 then leaving = leaving + 1 end end
    check(leaving == 0, "the grunts stay aboard while the boats come in")
    -- an order while it catches up: they stay put
    local ids = {}
    for _, t in ipairs(mine(2)) do ids[#ids + 1] = t.id end
    squad.onClientMessage(2, { t = "move", ids = ids, x = 850, y = campaign.BOAT_ROWS[2] })
    frames(400)
    local sea = M.landing
    local wantX, wantY = sea.course(1, 640, campaign.BOAT_ROWS[2])
    check(math.abs(hers.x - wantX) < 1 and math.abs(hers.y - wantY) < 1 and hers.x > 300 and hers.x < 640 and rowOf(mine(2), 2) and mine(2)[1].coopBoat
        and math.abs(mine(2)[1].x - hers.x - 25) < 0.01, "it catches up and sails the lower escort's course, her men with it (" .. math.floor(hers.x) .. ")")
    check(sea.boatOn(1) == hers and sea.boatOn(-1) == nil and require("includes/landingStrike").distance == 280,
        "two players: hers is the lower escort, the upper one is the game's and the shell gets it")
    do -- (what the game's cutscene draws there: her boat; and no crew of its own)
        local water, drawn = require("includes/landingSequence").water, nil
        for i = 1, 60 do
            local name, f = debug.getupvalue(water, i)
            if name == "position" then drawn = { f(1, 20, 1300) } end
        end
        check(drawn and drawn[1] == hers.x and drawn[2] == hers.y and drawn[4] == 1, "the game's wake and spray follow her boat")
    end
    -- her order in her boat: her men go to the bow of their own boat
    squad.onClientMessage(2, { t = "move", ids = ids, x = hers.x + 210, y = hers.y - 10 })
    frames(2)
    local atBow = true
    for _, t in ipairs(mine(2)) do
        if t.targetx < hers.x - 40 or t.targetx > hers.x + 230 or math.abs(t.targety - hers.y) > 60 then atBow = false end
    end
    check(atBow and math.abs(mine(2)[1].targetx - hers.x - 210) < 3, "her order in her boat: to the bow of her own boat")
    local from = mine(2)[1].x - hers.x
    frames(200)
    local walked = mine(2)[1].x - hers.x - from
    frames(400)
    local at = mine(2)[1].x - hers.x
    check(walked > 40 and math.abs(at - 210) < 15 and rowOf(mine(2), 2), ("and they walk there while it sails (%.0f px in 3 s, then at %.0f; %s, slowed %s)")
        :format(walked, at, tostring(mine(2)[1].state), tostring(slowedDown(mine(2)[1]))))
    -- she crashes in her boat: it backs out with her men, and is gone off the screen
    local gone4 = mine(2)
    net.seats[2] = nil
    campaign.onSeatLeft(2)
    frames(30)
    local backing = boatOf(2)
    local aboard = true
    for _, t in ipairs(gone4) do if math.abs(t.y - campaign.BOAT_ROWS[2]) > 60 or t.x > 640 or t.coopGone == 1 then aboard = false end end
    check(backing and backing.x < 640 and aboard, "she drops out in her boat: it backs out with her men aboard (" .. tostring(backing and backing.x) .. ")")
    frames(120)
    local off = true
    for _, t in ipairs(gone4) do if t.coopGone ~= 1 then off = false end end
    local deck = false
    for _, g in ipairs(player.groundType) do if g.coopBoat then deck = true end end
    check(boatOf(2) == nil and off and not deck, ("off the screen: the boat, its deck and her men are gone (boat at %s, men gone %s, deck %s)"):format(
        tostring(boatOf(2) and boatOf(2).x), tostring(off), tostring(deck)))
    -- she comes back: JOIN again, a new boat from behind, which catches up
    net.seats[2] = { name = "Ann", steamId = "222" }
    roster("beachAgain")
    campaign.onClientMessage(2, { t = "joinFight", n = 4 })
    frames(2)
    hers = boatOf(2)
    check(#mine(2) == 4 and hers and hers.x < 0 and mine(2)[1].coopBoat, "back again: her new boat comes from behind")
    frames(400)
    check(hers.x > 300 and rowOf(mine(2), 2), "and catches up")
    -- the landing: once six stand at the front, each in his own boat (hers sails further back), the boats go in
    player.beachFade = -9
    for k, t in ipairs(mine(1)) do -- (his four; the two grunts stay back, or they'd be six)
        t.x = k <= 4 and 850 or 640
        t.targetx = t.x
    end
    for _, t in ipairs(mine(2)) do t.x, t.targetx = hers.x - 20, hers.x - 20 end
    frames(90)
    check(player.beachFade == -9 and player.beaching ~= 1, "the host's four at the front, hers at the back: the boats wait")
    for _, t in ipairs(mine(2)) do t.x, t.targetx = hers.x + 170, hers.x + 170 end
    frames(150)
    check(player.beachFade <= -10 and player.beaching == 1 and hers.x < 640, "hers at the front of their boat too: in they go")
    -- her ramp drops with the host's
    for _ = 1, 40 do
        frames(30)
        if player.landed == 1 then break end
    end
    frames(2)
    check(player.landed == 1 and hers.name == "lvcpSprite_open" and hers.x == 683 and mine(2)[1].coopBoat == nil,
        "the landing: her ramp drops with the host's")
    leaving = 0
    for i = 1, SQ() do -- (standing at the stern, they may be off already)
        if T()[i].coopGrunt == 1 and (T()[i].coopLeaving == 1 or T()[i].coopGone == 1) then leaving = leaving + 1 end
    end
    check(leaving == 2, "ashore, the grunts pull out (" .. leaving .. ")")
    -- Bob joins with the fight still on the sand: a boat of his own lands after the others
    net.seats[3] = { name = "Bob", steamId = "333" }
    local list = {}
    for k = 1, 2 do
        local s = {}
        createAlliedSoldier(s)
        s.perks, s.coopUid, s.name = { 3 }, "bob" .. k, "Bob " .. k
        list[k] = { pos = campaign.PRIORITY[k], soldier = s }
    end
    campaign.onClientMessage(3, { t = "roster", soldiers = list })
    campaign.onClientMessage(3, { t = "joinFight", n = 2 })
    frames(2)
    local his = boatOf(3)
    check(#mine(3) == 2 and his and his.name == "lvcpSprite" and his.x < 0, "Bob joins with the fight on the sand: his boat comes in")
    frames(400)
    check(his.name == "lvcpSprite_open" and his.x == 683 and mine(3)[1].coopBoat == nil and rowOf(mine(3), 3),
        "it lands after the others, and opens on the beach")
    check(#caught == 0, "no errors")
    love.timer.getTime = clock
    sent = {}
    win()
    check(menuPage == 4, "won")
    menu_backButton()
    mnbCoop.registerMenuButtons()
    net.seats[3], campaign.friendRosters[3] = nil, nil
    net.seats[2] = { name = "Ann", steamId = "222" }
end

-- ---------------------------------------------------------------- encircled: flank attacks, then the Hold
do
    warAt(player, 6)
    player.coopAhead, player.coopEncircled, player.coopGrace = 8, 1, nil
    roster("pocket")
    start(6, 2, true)
    check(player.gameState == 0 and player.coopMission.encircled, "8 days ahead: an encircled battle")
    local overland = false
    for _, b in ipairs(player.bc) do if M.ops.OVERLAND[b.id] then overland = true end end
    check(not overland, "no condition bringing friendlies overland")
    check(player.gainz - player.dayz == 8, "the game's days ahead are the war's (its sector ribbons go by them)")
    -- into a pocket a teammate comes by parachute: off the field until he lands
    do
        local hers = mine(2)
        local parked = #hers > 0
        for _, t in ipairs(hers) do
            if not (t.coopDrop and t.x == -9999 and t.playerControlled == 0) then parked = false end
        end
        check(parked and #mine(1) > 0 and mine(1)[1].coopDrop == nil, "Ann's squad drops into the pocket: off the field until they land; the host's men stand")
        local clock, ahead = love.timer.getTime, 0
        love.timer.getTime = function() return clock() + ahead end
        frames(1)
        local plane
        for _, pl in ipairs(player.planes or {}) do if pl.typez == "alliedCargoSprite" then plane = pl end end
        check(plane and plane.x < hers[1].coopDrop.x - 1280, "a C-47 comes in from behind, off the screen")
        for _ = 1, 4 do ahead = ahead + 0.5 frames(1) end
        local chutes = 0
        for _, part in ipairs(player.topParticles or {}) do if part.typez == "coopChute" then chutes = chutes + 1 end end
        check(chutes == #hers and hers[1].x == -9999, ("their parachutes open as it passes over (%d), nobody down yet"):format(chutes))
        for _ = 1, 12 do ahead = ahead + 0.5 frames(1) end
        love.timer.getTime = clock
        local down = true
        for _, t in ipairs(hers) do
            if t.coopDrop or t.playerControlled ~= 1 or t.x < 0 or t.y < 0 then down = false end
        end
        check(down and menuPage ~= 5, "down: in the battle where they landed, theirs to command")
    end
    frames(30)
    local before, n0 = totalAxis(), #T()
    local realRandom = love.math.random
    love.math.random = function(a, b) if a == nil then return 0 end return realRandom(a, b) end
    campaign._flankAttacks(player, player.coopMission, 100)
    love.math.random = realRandom
    local edge = true
    for i = n0 + 1, #T() do if T()[i].faction ~= "axis" or (T()[i].y > 60 and T()[i].y < 660) then edge = false end end
    check(totalAxis() - before >= 2 and totalAxis() - before <= 4 and edge, ("a flank attack: %d Germans from the top or the bottom"):format(totalAxis() - before))
    sent = {}
    win()
    check(menuPage == 4 and M.ops.ahead(player) == 9 and sentOf("front")[1].kind == "first", "won on the first try: 9 days ahead, Ann told it was a first try")
    menu_backButton()
    mnbCoop.registerMenuButtons()

    -- HOLD: the way out
    menuPage = lobby.getHubPage()
    lobby.sector, lobby.diffPick = M.ops.current(player), 2
    check(lobby.holdShown(player), "the map offers HOLD")
    roster("relief")
    coopHoldButton()
    check(lobby.room and lobby.room.op.hold and menuPage == lobby.getRoomPage(), "HOLD: the ready room, for a Hold")
    lobby.updateRoom()
    check(campaign.share() == 6, "everyone brings all six")
    net.seats[2].ready = true
    sent = {}
    coopRoomStartButton()
    check(player.gameState == 0 and player.coopMission.hold and SQ() == 12 and #mine(1) == 6 and #mine(2) == 6, "a Hold: six each, no grunts (" .. SQ() .. ")")
    check(campaign.germansLeft() == 0, "an empty field at the start, no German vehicle left either")
    local tent, trench = false, 0
    for _, b in ipairs(player.buildings) do if b.name == "tent" and b.x == campaign.HOLD_X then tent = true end end
    for _, d in ipairs(player.deco) do if d.name == "trench" then trench = trench + 1 end end
    check(tent and trench >= 2, "the camp: the HQ tent in the middle, the trench on the right")
    local inCamp = true
    for i = 1, SQ() do
        local x = T()[i].coopDrop and T()[i].coopDrop.x or T()[i].x -- (the relief comes down by parachute)
        if math.abs(x - campaign.HOLD_X) > 300 then inCamp = false end
    end
    check(inCamp and mine(2)[1].coopDrop, "everyone in the camp, the relief by parachute")
    local clock, ahead = love.timer.getTime, 0
    love.timer.getTime = function() return clock() + ahead end
    local function pass(seconds) for _ = 1, seconds * 2 do ahead = ahead + 0.5 frames(1) end end
    for i = 1, SQ() do T()[i].maxHealth, T()[i].health = 4000, 4000 end
    for w = 1, 3 do
        pass(w == 1 and 16 or 1)
        local m = player.coopMission
        check(m and m.wave == w and campaign.germansLeft() > 0, ("wave %d of 3: %d Germans"):format(w, campaign.germansLeft()))
        for _, t in ipairs(T()) do if t.faction == "axis" then t.health, t.dead = 0, 1 end end
        for _, v in ipairs(player.deployedVehicles) do if v.faction == "axis" then v.health = 0 end end
        check(menuPage ~= 4, "not won before the last wave is beaten")
    end
    pass(4)
    love.timer.getTime = clock
    check(menuPage == 4, "the last wave beaten: the Hold is won (page " .. tostring(menuPage) .. ")")
    check(not M.ops.encircled(player) and player.coopGrace == 5 and M.ops.ahead(player) == 9, "out of the pocket, the days kept")
    check(sentOf("front")[1] and sentOf("front")[1].kind == "hold" and not sentOf("front")[1].own, "Ann hears it was a Hold (no win on her map), not hers: the relief")
    check(M.ribbons.hasOn(player, 208), "the host's own Hold won: Pocket Survivor")
    menu_backButton()
    mnbCoop.registerMenuButtons()
    check(player.coopMission == nil and menuPage == lobby.getHubPage(), "settled, back on the map")
end

-- ---------------------------------------------------------------- Ann is the game host: her campaign, on this machine
local own = player
warAt(own, #ops.SECTORS + 1) -- (our war won: a win in hers changes nothing on our map)
local front = ops.progress(own)
local ownRoster = {}
for i = 1, 6 do
    local s = own.deployedTroops[i]
    ownRoster[i], s.xp, s.level = s.coopUid, 10, 2 -- (far from the game's top of 100 XP and NORMAL's cap)
end
menuPage = lobby.getPage()
net.seats[2].ready, net.seats[1].ready = false, false
coopLead2Button()
check(net.leader == 2, "the server host makes Ann the game host")
-- her campaign: two sectors won, a ribbon, an ability used once, conditions of her own
local hers = { coopFront = ops.cleanProgress({ w = { 1, 1 }, b = { 2, 2 } }), coopBc = { { 2, 3, 4 }, { 5, 6, 7 }, { 8, 9, 11 }, { 12, 13, 14 }, { 15, 16, 17 } },
    rank = 5, experience = 120000, winStreak = 2, noCasWin = 1, ribs = { 28, 31 },
    skill = { { name = "x", id = 3, rarity = 2, use = 1, timer = 0 } } }
local function ask(t, sector, diff)
    sent = {}
    return lobby.onClientMessage(2, { t = t, sector = sector, diff = diff, sheet = t == "deploy" and campaign.sheet(hers) or nil })
end
local function note() return sentOf("note")[1] and sentOf("note")[1].text or "" end
local function annStarts(sector, diff)
    roster("lead" .. sector .. "_")
    check(ask("deploy", sector, diff), "a message the host knows")
    check(lobby.room and net.op and menuPage == lobby.getRoomPage(), "her DEPLOY opens the ready room here: " .. note())
    lobby.updateRoom()
    ask("start")
    check(player.gameState ~= 0 and note():find("Host", 1, true), "START waits for this player's READY")
    coopRoomStartButton()
    check(player.gameState ~= 0, "which isn't ours to press")
    coopRoomReadyButton()
    ask("start")
    check(player.gameState == 0, "Ann's START starts it")
end
coopCampaignButton()
coopDeployButton()
check(lobby.room == nil, "the server host doesn't pick missions then")
ask("deploy", 4, 2)
check(not lobby.room and note():find("First secure", 1, true), "a sector she hasn't reached stays closed: " .. note())
ask("deploy", 2, 2)
check(not lobby.room and note():find("only goes forward", 1, true), "nor one she has secured: " .. note())
ask("deploy", 3, 5)
check(not lobby.room and note():find("won the war", 1, true), "and MASTER: " .. note())
local taken = own.skill[5] -- (the server host is the guest now: one of his own comes along, coop_bring.lua)
taken.id, taken.name, taken.rarity, taken.use, taken.timer = 8, skillText_8, 1, 0, 0
check(M.bring.toggle(own, 5) and M.bring.count(own) == 1, "marked on our career")
annStarts(3, 2)
frames(2)
do
    local b = player.coopBrought and player.coopBrought["1"]
    check(b and #b.skill == 1 and not player.coopBrought["2"], "ours came along, and Ann has all of hers")
    local landed = player.landed
    player.landed = 1
    local close = M.bring.openMine()
    check(player.skill[1] == b.skill[1] and player.skill[2].id == 3, "first in our row")
    playerSkillClick(1)
    close()
    player.landed = landed
    frames(3)
    check(taken.timer > 1700, "used, and at once on our own career: " .. taken.timer)
end
check(campaign.guest and campaign.own == own and player ~= own, "played on her campaign, ours waits")
check(zoneNbrTell() == 3 and player.rank == 5 and player.skill[1].id == 3 and hasRib(31), "her sector, rank, abilities and ribbons")
check(player.bc[1].id == 5 and player.bc[2].id == 6 and player.bc[3].id == 7, "her conditions")
check(#mine(1) == 4 and #mine(2) == 4 and mine(1)[1].coopUid == ownRoster[1] and mine(2)[1].name == "Ann lead3_1", "four soldiers each, from both rosters")
local placed = true
for i = 1, SQ() do if T()[i].x > 1500 then placed = false end end
check(placed, "everybody at the start")
frames(60)
local savedOwn = campaign.store.get("campaign")
-- one of ours falls: off our own roster, not hers
local ourMan = mine(1)[1]
player.ribs, player.bcModReplacement = { 28, 31 }, 0
ourMan.health = 0
frames(3)
local gone = true
for i = 1, 6 do if own.deployedTroops[i].coopUid == ownRoster[1] then gone = false end end
check(gone and #sentOf("kia") == 0, "one of ours falls: gone from our own roster")
check(campaign.store.get("campaign") ~= savedOwn, "saved at once")
-- left half way, kept here for her
pause = 1
pause_optionButton()
mnbCoop.registerMenuButtons()
check(player == own and not campaign.guest and campaign.profile == own, "back to the lobby: our own campaign again")
check(not campaign.underWay() and own.coopMission == nil, "with no battle of ours in it")
lobby.resumeAt = nil
lobby.updateRoom()
check(net.resume and net.resume.sector == 3 and net.resume.resume, "her map offers the battle that is kept here")
annStarts(3, 2)
check(campaign.guest and #mine(1) == 4 and squad.ownerOf(mine(2)[1]) == 2 and T()[1].health <= 0, "carried on, the dead still dead")
for i = 2, SQ() do T()[i].health, T()[i].xp = 100, T()[i].xp + 6 end
player.skill[1].use = 2
local xpBefore, ownXp = {}, own.experience
for i = 1, 6 do xpBefore[i] = own.deployedTroops[i].xp end
win()
check(menuPage == 4, "won")
local back = sentOf("campaign")
check(#back == 1 and back[1].won and back[1].skill[1].use == 2 and #back[1].grades == 4, "Ann gets what it gave her campaign, once")
check(#sentOf("front") == 1 and #sentOf("results") == 1 and #sentOf("career") == 1, "and the sector, her soldiers and the XP like any teammate")
check(table.concat(back[1].bc[2], ",") ~= "5,6,7" and table.concat(back[1].bc[3], ",") == "8,9,11", "new conditions for the difficulty she won on")
check(own.experience > ownXp, "our own career got its XP")
check(own.deployedTroops[3].xp >= xpBefore[3] + 6 and own.deployedTroops[2].xp > xpBefore[2], ("our soldiers theirs (%.1f to %.1f), half of it at home (%.1f to %.1f)")
    :format(xpBefore[3], own.deployedTroops[3].xp, xpBefore[2], own.deployedTroops[2].xp))
menu_backButton()
mnbCoop.registerMenuButtons()
check(player == own and menuPage == lobby.getPage() and own.coopMission == nil, "Back: our own campaign, in the lobby")
check(not campaign.store.has("guest"), "nothing of hers is kept after a win")
check(front == ops.progress(own) and ops.securedCount(own) == #ops.SECTORS, "our map is ours")
-- lost: the field waits for her
annStarts(3, 1)
local lostField = player.buildings
player.ribs, player.bcModReplacement = {}, 0
for i = 1, SQ() do T()[i].health = 0 end
f = 0
while menuPage ~= 5 and f < 3000 do frames(10) f = f + 10 end
check(menuPage == 5 and sentOf("campaign")[1] and not sentOf("campaign")[1].won, "a lost one")
hers.coopBc = sentOf("campaign")[1].bc
menu_backButton()
mnbCoop.registerMenuButtons()
check(campaign.store.has("guest") and player == own, "its field is kept")
local n = #lostField
annStarts(3, 1)
check(player.ui_tries == 2 and #player.buildings == n, "again: the same field, second try")
-- she leaves in the middle: we play it to the end, and our soldiers come home
net.seats[2] = nil
net.leader = 1
campaign.onSeatLeft(2)
frames(30)
win()
check(menuPage == 4, "won without her")
menu_backButton()
mnbCoop.registerMenuButtons()
check(player == own and not campaign.guest, "and it's our campaign again")
local stand = 0
for i = 1, 6 do if campaign.isAlive(own.deployedTroops[i]) then stand = stand + 1 end end
check(stand == 6, "with six on the roster")
net.seats[2] = { name = "Ann", steamId = "222" }
-- what she does with it on her own machine
campaign.applyCampaign({ won = true, ribs = { 34, 34, 99999, "x" }, grades = { 50, 60, 70, 1e9 }, winStreak = 3, noCasWin = 0 / 0, diff = 2,
    bc = { [2] = { 20, 21, 23 } }, skill = {} })
check(own.coopBc[2][1] == 20 and own.winStreak == 3 and own.noCasWin == 0 and own.tacticCareer[#own.tacticCareer] == 100, "a game host takes it over, junk left out")
-- cooldowns: a battle on someone else's campaign counts them down too (Westpointer stood at 60:00)
do
    local seat, leader, was = net.mySeat, net.leader, own.skill[1].timer
    net.mySeat, net.leader, own.skill[1].timer = 2, 1, 3600
    campaign.coolDown(600)
    check(own.skill[1].timer == 3000, "a teammate's ability recovers during the battle: " .. tostring(own.skill[1].timer))
    campaign.coolDown(9999)
    check(own.skill[1].timer == 0, "and is ready, never below 0")
    net.leader, own.skill[1].timer = 2, 3600
    campaign.coolDown(600)
    check(own.skill[1].timer == 3600, "the game host's come with his campaign, not twice")
    net.mySeat, net.leader, own.skill[1].timer = seat, leader, was
end
local dirty = campaign.cleanSheet({ rank = 99, ribs = { 28, 28, "print" }, skill = { { id = 3, rarity = 1e9, name = "os" } }, front = { w = { 50, -1 } }, deployedTroops = {}, delayedAction = { { action = "dofile" } } })
check(dirty.rank == 13 and #dirty.ribs == 1 and dirty.skill[1].rarity == 10 and #dirty.skill == 12 and dirty.coopFront.w[1] == 1 and dirty.coopFront.w[2] == 0
    and dirty.delayedAction == nil and dirty.deployedTroops == nil, "a crafted sheet: only known values, in range")

for _, e in ipairs(caught) do check(false, "caught error: " .. e) end
finish()
