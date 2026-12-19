-- The co-op campaign played on the REAL game code, headless: the unpacked game (vanilla-src) and
-- every file of this mod, with a pretend teammate on seat 2. Missions are started from the ready
-- room in every sector, won, lost, left and carried on; soldiers are killed and downed.
-- Uses the stand-ins for graphics and sound of ../mnb-qm-mods/tools/vcBot/headless.lua; without
-- that repo next to this one the test says so and passes.
local MOD = os.getenv("COOP_DIR")
local VANILLA = os.getenv("MNB_VANILLA_DIR") or (MOD .. "/../../vanilla-src")
local HEADLESS = MOD .. "/../mnb-qm-mods/tools/vcBot/headless.lua"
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
M.steam.init = function() end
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

-- Ann's roster: three soldiers the game made
local function roster(tag)
    local list = {}
    for k = 1, 3 do
        local s = {}
        createAlliedSoldier(s)
        s.perks, s.coopUid, s.name = { 3 }, tag .. k, "Ann " .. tag .. k
        list[k] = { pos = campaign.PRIORITY[k], soldier = s }
    end
    campaign.onClientMessage(2, { t = "roster", soldiers = list })
end

local function T() return player.deployedTroops end
local function mine(seat)
    local out = {}
    for i = 1, 6 do if T()[i].coopSeat == seat then out[#out + 1] = T()[i] end end
    return out
end

local function start(sector, diff)
    menuPage = lobby.getHubPage()
    lobby.sector, lobby.diffPick = sector, diff
    sent = {}
    coopDeployButton()
    check(menuPage == lobby.getRoomPage() and lobby.room and lobby.room.op.sector == sector, "sector " .. sector .. ": the ready room")
    coopRoomStartButton()
    check(player.gameState ~= 0, "waits for Ann's READY")
    net.seats[2].ready = true
    coopRoomStartButton()
end

-- everyone standing walks off the far end: the game's win
local function win()
    player.landed = 1
    for i = 1, 6 do
        if T()[i].health > 10 then T()[i].x, T()[i].targetx = player.endLine + 150, player.endLine + 150 end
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
        for k = 1, 3 do hostUids[k] = campaign.cardSoldier(player, campaign.PRIORITY[k]).coopUid end
        local function set(d) return table.concat(ops.conditions(player, i, d), ",") end
        local before = { set(1), set(2), set(3), set(4) }
        start(i, D)
        check(table.concat({ player.bc[1].id, player.bc[2].id, player.bc[3].id }, ",") == before[D], s.name .. ": " .. ops.DIFFS[D].name .. "'s own conditions")
        for k = 1, 3 do check(checkBc(tonumber((before[D] .. ","):match(("%d+,"):rep(k - 1) .. "(%d+)"))), s.name .. ": the game has condition " .. k) end
        check(player.gameState == 0, s.name .. ": the battle starts")
        check(zoneNbrTell() == s.zone, s.name .. ": the game is in that sector (" .. zoneNbrTell() .. ")")
        check(player.diff == ops.DIFFS[D].tough and (player.landed == 0) == (i == 1), s.name .. ": difficulty and landing")
        check(#mine(1) == 3 and #mine(2) == 3 and mine(1)[1].coopUid == hostUids[1], s.name .. ": three soldiers each")
        if i == 1 then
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
        frames(120)
        win()
        check(menuPage == 4, s.name .. ": won (page " .. tostring(menuPage) .. ")")
        if menuPage ~= 4 then
            for k = 1, 6 do say("   ", T()[k].name, T()[k].health, T()[k].x, T()[k].y, player.endLine, squadSize(), pause, player.ui_squadLostFade) end
            return finish()
        end
        check(#sentOf("front") == 1 and sentOf("front")[1].sector == i, s.name .. ": the win counts on Ann's map too, once (" .. #sentOf("front") .. ")")
        check(#sentOf("results") == 1 and #sentOf("results")[1].soldiers == 3, s.name .. ": Ann's soldiers are sent at once")
        menu_backButton()
        if menuPage ~= lobby.getHubPage() then
            check(i == #ops.SECTORS and menuPage == 14, "only the last sector ends the war (page " .. tostring(menuPage) .. ")")
            menu_backButton()
        end
        mnbCoop.registerMenuButtons()
        check(menuPage == lobby.getHubPage(), s.name .. ": Back lands on the map (page " .. tostring(menuPage) .. ")")
        check(player.coopMission == nil and #T() >= 6, s.name .. ": settled")
        for d = 1, 4 do
            check((set(d) ~= before[d]) == (d == D), s.name .. ": after the win " .. ops.DIFFS[d].name .. (d == D and " has new conditions" or " keeps its own"))
        end
    end
    check(ops.secured(player, i) and tries == s.need, s.name .. ": secured after " .. tries .. " missions")
    check(i == #ops.SECTORS or ops.open(player, i + 1), s.name .. ": the next one opens")
end
check(ops.securedCount(player) == #ops.SECTORS, "the whole front is secured")
for D, c in ipairs(counts) do say(("  %s: %.0f Germans a mission (%d missions)"):format(ops.DIFFS[D].name, c[1] / c[2], c[2])) end
-- MASTER: only with everyone's map secured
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
pause_optionButton = pause_optionButton -- (the mod's: refuses with teammates in)
local names = {}
for i = 1, 6 do names[i] = T()[i].name .. T()[i].health end
pause = 1
coopPauseLobbyButton()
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
check(#lobby.squads[1] == 2 and #lobby.squads[2] == 2, "shows who is left standing")
net.seats[2].ready = true
coopRoomStartButton()
local same = true
for i = 1, 6 do if names[i] ~= T()[i].name .. T()[i].health then same = false end end
check(player.gameState == 0 and same, "carried on with the same soldiers, the dead still dead")
frames(30)
check(#mine(2) == 3 and squad.ownerOf(mine(2)[2]) == 2, "Ann commands hers again")
win()
check(menuPage == 4, "won")
local res = sentOf("results")[1]
local annBack = {}
for _, e in ipairs(res and res.soldiers or {}) do annBack[e.soldier.coopUid] = e.soldier.health end
check(res and annBack[annUid] and annBack[annUid] <= 0, "Ann's results say who fell")
check(res.cap == 2, "with EASY's level cap")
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
start(4, 3)
frames(30)
local field = player.buildings
player.ribs, player.bcModReplacement = {}, 0
for i = 1, 6 do T()[i].health = 0 end
local f = 0
while menuPage ~= 5 and f < 3000 do frames(10) f = f + 10 end
check(menuPage == 5 and #sentOf("kia") == 3, "all dead: lost, and Ann knows about her three")
menu_backButton()
mnbCoop.registerMenuButtons()
check(menuPage == lobby.getHubPage() and ops.progress(player).b[4] ~= 3, "nothing won")
local alive = 0
for i = 1, 6 do if campaign.isAlive(T()[i]) then alive = alive + 1 end end
check(alive == 6, "six alive on the roster: three recruits")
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
    player.coopMission.cap = 11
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
coopPauseLobbyButton()
menuPage = lobby.getHubPage()
check(campaign.underWay(), "under way again")
coopAbandonButton()
check(campaign.underWay(), "one click doesn't give it up")
coopAbandonButton()
check(not campaign.underWay() and player.coopMission == nil and #sentOf("results") == 1, "two do, and Ann gets her soldiers back")
start(2, 1)
check(player.gameState == 0 and zoneNbrTell() == 2, "and another mission can start")
win()
menu_backButton()
mnbCoop.registerMenuButtons()

-- ---------------------------------------------------------------- Ann is the game host: her campaign, on this machine
local own = player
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
check(not lobby.room and note():find("open", 1, true), "a sector she hasn't reached stays closed: " .. note())
ask("deploy", 2, 5)
check(not lobby.room and note():find("secured", 1, true), "and MASTER: " .. note())
annStarts(3, 2)
check(campaign.guest and campaign.own == own and player ~= own, "played on her campaign, ours waits")
check(zoneNbrTell() == 3 and player.rank == 5 and player.skill[1].id == 3 and hasRib(31), "her sector, rank, abilities and ribbons")
check(player.bc[1].id == 5 and player.bc[2].id == 6 and player.bc[3].id == 7, "her conditions")
check(#mine(1) == 3 and #mine(2) == 3 and mine(1)[1].coopUid == ownRoster[1] and mine(2)[1].name == "Ann lead3_1", "three soldiers each, from both rosters")
local placed = true
for i = 1, 6 do if T()[i].x > 1500 then placed = false end end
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
coopPauseLobbyButton()
mnbCoop.registerMenuButtons()
check(player == own and not campaign.guest and campaign.profile == own, "back to the lobby: our own campaign again")
check(not campaign.underWay() and own.coopMission == nil, "with no battle of ours in it")
lobby.resumeAt = nil
lobby.updateRoom()
check(net.resume and net.resume.sector == 3 and net.resume.resume, "her map offers the battle that is kept here")
annStarts(3, 2)
check(campaign.guest and #mine(1) == 3 and squad.ownerOf(mine(2)[1]) == 2 and T()[1].health <= 0, "carried on, the dead still dead")
for i = 2, 6 do T()[i].health, T()[i].xp = 100, T()[i].xp + 6 end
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
check(front == ops.progress(own) and ops.securedCount(own) == 18, "our map is ours")
-- lost: the field waits for her
annStarts(3, 1)
local lostField = player.buildings
player.ribs, player.bcModReplacement = {}, 0
for i = 1, 6 do T()[i].health = 0 end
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
local dirty = campaign.cleanSheet({ rank = 99, ribs = { 28, 28, "print" }, skill = { { id = 3, rarity = 1e9, name = "os" } }, front = { w = { 50, -1 } }, deployedTroops = {}, delayedAction = { { action = "dofile" } } })
check(dirty.rank == 13 and #dirty.ribs == 1 and dirty.skill[1].rarity == 10 and #dirty.skill == 12 and dirty.coopFront.w[1] == 1 and dirty.coopFront.w[2] == 0
    and dirty.delayedAction == nil and dirty.deployedTroops == nil, "a crafted sheet: only known values, in range")

for _, e in ipairs(caught) do check(false, "caught error: " .. e) end
finish()
