-- The co-op campaign as the GERMANS (German Side next to this repo), on the real game code, headless, with a
-- pretend teammate on seat 2: see ../gametest for the stand-ins. The lobby's switch, a career a side, the
-- unit each player belongs to, a mission with two units in it, the roles, the saves. Says so and passes
-- without German Side or the headless game.
local MOD = os.getenv("COOP_DIR")
local VANILLA = os.getenv("MNB_VANILLA_DIR") or (MOD .. "/../../../game-versions/current")
local HEADLESS = MOD .. "/../../workspace/mnb-tools/tools/vcBot/headless.lua"
local GERMAN = MOD .. "/../german-side/"
local say = print
local fails, passes = 0, 0
local function check(c, w) if c then passes = passes + 1 else fails = fails + 1 say("FAIL: " .. w) end return c end
local function finish()
    say(("%d passed, %d failed"):format(passes, fails))
    os.exit(fails == 0 and 0 or 1)
end
local chunk = loadfile(HEADLESS)
if not chunk or not io.open(GERMAN .. "script_coopWar.lua", "rb") then
    say("germantest skipped: no headless game or no German Side")
    return finish()
end
-- The special missions are fought in processes of their own, all at once, while the rest is checked here (one after the other: a minute
-- and a half). MISSIONS=2,9: only those, here.
local HELPERS, only, helpers = 6, nil, {}
if os.getenv("MISSIONS") then
    only = {}
    for i in os.getenv("MISSIONS"):gmatch("%d+") do only[tonumber(i)] = true end
else
    for k = 1, HELPERS do
        local list = {}
        for i = k, 20, HELPERS do list[#list + 1] = i end
        helpers[k] = io.popen(('set "MISSIONS=%s"&& "%s" "%s" 2>&1'):format(table.concat(list, ","), love.filesystem.getExecutablePath(), love.filesystem.getSource()))
    end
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
love.math.setRandomSeed(tonumber(os.getenv("SEED")) or 7)
assert(loadstring(H.readFile(VANILLA .. "/main.lua"), "@main.lua"))()
for k, v in pairs(_G) do
    if type(k) == "string" and k:match("^steam") and type(v) == "function" then _G[k] = function() end end
end
for name in H.readFile(GERMAN .. "qm.toml"):gmatch('require%("includes/mods/germanSide/(%w+)"%)') do
    assert(loadfile(GERMAN .. "script_" .. name .. ".lua"), "script_" .. name)()
end
local M = require("includes/mods/mnb_coop/mnb_coop_main")
local net, campaign, lobby, ops = M.net, M.campaign, M.lobby, M.ops
M.steam.init = function() end
M.battle.hostUpdate = function() end -- (the battle packed up for a teammate who isn't there: synctest's job)
love.load()
for _ = 1, 20 do love.update(1 / 60) end
local G = germanSide
G.makeGunPictures = function() return true end

local caught, quiet = {}, print
print = function(...)
    local first = tostring((...))
    if first:match("%.lua:%d+:") then caught[#caught + 1] = first end
    if os.getenv("VERBOSE") then say(...) end
    return quiet(...)
end
local function frames(n) for _ = 1, n do love.update(1 / 60) end end
local function T() return player.deployedTroops end
local function menus() M.registerMenuButtons() end -- (every menu frame: campaign.update)

for _, get in ipairs({ "getPage", "getHubPage", "getRoomPage", "getUnitPage" }) do lobby[get]() end
net.role, net.mySeat = "host", 1
net.seats = { { name = "Host", steamId = "111" }, { name = "Ann", steamId = "222" } }
net.sideMods = { [2] = "?" } -- (she has German Side)
local sent = {}
net.sendTo = function(seat, msg) sent[#sent + 1] = { seat = seat, msg = msg } end

-- ---------------------------------------------------------------- the American career first
menuPage, player.gameState = 1, 1
frames(2)
menuPage = lobby.getPage()
coopCampaignButton()
check(campaign.active and campaign.warSide == "us" and player.gsCampaign == nil, "the U.S. career opens")
player.experience = 777
local usMan = player.deployedTroops[1].coopUid
menuPage = lobby.getPage()

-- ---------------------------------------------------------------- the switch
coopSide_germanButton()
menus()
check(campaign.warSide == "german" and player.gsCampaign == "german" and campaign.profile == player, "GERMANS: the German career")
check(player.experience ~= 777 and player.deployedTroops[1].coopUid ~= usMan, "a career and a squad of its own")
check(ops.secured(player, 1) and ops.current(player) == 2 and player.gainz == 2 and ops.landed(player), "it begins after Omaha")
check(conditionTitle_56 == "THE CRUCIBLE" or conditionTitle_56 == "THE RED BERETS", "the conditions have titles")
for d = 1, #ops.DIFFS do
    for _, id in ipairs(player.coopBc[d]) do check(not G.coopWar.NOT_HERE[id], "condition " .. id .. " isn't rolled here") end
end
local tabs = {}
buttons = {}
lobby.registerButtons()
for _, b in ipairs(buttons) do tabs[b.label] = true end
check(tabs.coopTab_unit and tabs.coopSide_us, "the UNIT tab, and the switch")

-- ---------------------------------------------------------------- the unit
coopTab_unitButton()
check(menuPage == lobby.getUnitPage(), "the UNIT page")
local wehrMan = player.deployedTroops[1].coopUid
player.deployedTroops[1].xp = 20
coopUnitPick_ssButton()
check(player.gsUnit == "wehr", "looking at a unit doesn't join it")
coopUnitJoinButton()
check(player.gsUnit == "ss", "joined the SS")
for i = 1, 6 do check(player.deployedTroops[i].gsGroup == "ss" and player.deployedTroops[i].maxHealth >= 140, "SS man " .. i) end
coopUnitPick_wehrButton()
coopUnitJoinButton()
check(player.deployedTroops[1].coopUid == wehrMan and player.deployedTroops[1].xp == 20 and not player.deployedTroops[1].gsGroup, "back: the Wehrmacht's own men were waiting")
coopUnitPick_ssButton()
coopUnitJoinButton()
local ssMan = player.deployedTroops[1].coopUid

-- ---------------------------------------------------------------- a mission: the host's SS, Ann's Jäger
local function roster()
    local list = {}
    for k = 1, 4 do
        local s = {}
        createAlliedSoldier(s)
        G.coopWar.enlist(s, "jager")
        s.perks, s.coopUid, s.name = { 3 }, "ann" .. k, "Ann " .. k
        if k == 4 then s.gsGroup = "os.execute" end
        list[k] = { pos = campaign.PRIORITY[k], soldier = s }
    end
    campaign.onClientMessage(2, { t = "roster", soldiers = list, landed = true, at = 2 })
end
roster()
-- (the first of today's three becomes that kind; the rest is the page's own)
local function offered(kind, level)
    local war = ops.warOf(player)
    war.offers[1] = G.war.offer(kind, war)
    if level then war.offers[1].level = level end
    war.bc = { 10, 21, 22 } -- (ones that change nothing counted here)
    return war
end
local function labels()
    buttons = {}
    lobby.registerButtons()
    local out = {}
    for _, b in ipairs(buttons) do out[b.label] = b end
    return out
end
local function start()
    menuPage = lobby.getHubPage()
    local war = ops.warOf(player)
    check(#war.offers == 3 and #war.bc == 3 and war.day == 1 and war.front == 10, "a war of its own: day 1, three missions")
    local kinds = {}
    for _, o in ipairs(war.offers) do kinds[o.type] = true end
    check(kinds.bunker and kinds.command and not kinds.blitz, "the SS's own two among them")
    local b = labels()
    check(b.coopWarTake1 and b.coopWarTake3 and b.coopWarWait and b.coopStartOver and not b.coopDeploy and not b.coopArea1, "the page: three cards, no map")
    coopStartOverButton()
    b = labels()
    check(b.coopRestart_war and b.coopRestart_fresh and not b.coopWarTake1, "START OVER opens the four, over the cards")
    coopStartOverButton()
    coopDeployButton()
    check(menuPage == lobby.getHubPage(), "no mission without a card")
    -- another unit: its own three, and back to the same ones
    local first = war.offers[1]
    check(campaign.chooseUnit("fj") == nil and player.gsWar.offers[1] ~= first, "the Fallschirmjäger are offered others")
    check(campaign.chooseUnit("ss") == nil and player.gsWar.offers[1] == first, "back with the SS: the same three, no free roll")
    -- three others: a day, and ground
    local xp = player.deployedTroops[1].xp
    coopWarWaitButton()
    local days = war.day - 1
    check(days >= 1 and days <= 3 and war.front == 10 + 5 * days and war.offers[1] ~= first and #war.bc == 3, "ASK FOR OTHERS: " .. days .. " days later, 5 closer for each")
    check(player.deployedTroops[1].xp == xp + 3 * days, "and his men drilled: " .. xp .. " to " .. player.deployedTroops[1].xp)
    -- a command ability given back: five days
    local d0, f0 = war.day, war.front
    player.skill[1] = { id = 10, name = "Tactical Advantage", rarity = 1, use = 0, timer = 0 }
    check(G.abilityBack.give(1) and war.day == d0 + 5 and war.front == f0 + 25 and player.skill[1].id == 0, "a command ability given back: " .. war.day - d0 .. " days, " .. war.front - f0 .. " of ground")
    player.skillCredit = 0
    war.day, war.front = 1, 60
    offered("breakout", 2)
    coopWarTake1Button()
    check(menuPage == lobby.getRoomPage(), "the ready room")
    local cards = campaign.goingCards()
    check(cards[1][1].unit == "ss" and cards[2][1].unit == "jager", "the cards say whose they are")
    check(campaign.cleanCard(cards[2][1]).unit == "jager" and campaign.cleanCard({ unit = "x" }).unit == nil, "and only units travel")
    net.seats[2].ready = true
    coopRoomStartButton()
end
start()
check(player.gameState == 0 and G.active() and player.gsCampaign == "german", "a German battle")
local ss, jager, plain, foes = 0, 0, 0, 0
for _, t in ipairs(T()) do
    if t.coopSeat == 1 and t.gsGroup == "ss" then ss = ss + 1 end
    if t.coopSeat == 2 and t.gsGroup == "jager" then jager = jager + 1 end
    if t.coopSeat == 2 and t.gsGroup == nil then plain = plain + 1 end
    if t.faction == "axis" and t.dead ~= 1 then foes = foes + 1 end
end
check(ss == 4 and jager == 3 and plain == 1, ("four SS, three Jäger, a unit nobody knows left out: %d %d %d"):format(ss, jager, plain))
local card = G.coopWar.scaled(player.coopOp.war, 2) -- (30% more for Ann, then by who they are: German Side's script_warForces.lua)
foes = foes + (player.gsSpecial.later or 0) + (player.gsSpecial.long.drop or 0) + (player.gsSpecial.long.scouts or 0) + (player.gsSpecial.long.ride or 0) -- (who comes later)
check(foes == card.us, ("the card's Americans: %d of %d"):format(foes, card.us))
check(player.gainz == player.coopOp.war.map and player.endLine < 13000, "on the card's ground")
local tent = false
for _, b in ipairs(player.buildings) do if b.name == "tent" then tent = true end end
check(tent, "an American HQ tent for the SS")
check(player.coopUnits and next(player.coopUnits) ~= nil, "the other units' men are on the save, not in the battle")
frames(120)
check(conditionTitle_56 == "THE RED BERETS", "German conditions in the battle")

-- the roles: by the man, not by who hosts
local function learn(seat, spec)
    for _, t in ipairs(T()) do
        if t.coopSeat == seat and t.gsGroup and t.spec == "" and t.health > 10 then
            t.promo, specID = 1, t.id
            specClick(spec)
            local got = t.spec
            t.spec = ""
            return got
        end
    end
end
check(learn(1, "sniper") == "" and learn(2, "sniper") == "sniper" and learn(1, "medic") == "medic", "an SS man can't be a sniper, Ann's Jäger can")

-- half way: saved, and carried on
campaign.save()
local kept = campaign.store.table("german")
check(kept and kept.gsCampaign == "german" and campaign.underWay(kept), "the battle is in the German part of the save")
check(campaign.store.table("campaign").experience == 777, "the American career untouched")

-- won
player.landed = 1
for i = 1, tonumber(player.coopSquadTarget) or 6 do
    local t = T()[i]
    if t.health > 10 and t.coopNpc ~= 1 then t.x, t.targetx = player.endLine + 150, player.endLine + 150 end
end
frames(150)
check(player.gameState ~= 0 and menuPage == 4, "won: page " .. tostring(menuPage))
menu_backButton()
menus()
check(player.gsWar.day == 2 and player.gsWar.front == 65 and #player.gsWar.offers == 3, "breakout won: day 2, the front at " .. player.gsWar.front)
local told
for _, s in ipairs(sent) do if s.seat == 2 and s.msg.t == "front" then told = s.msg end end
check(told and told.war == "breakout" and told.won == true, "Ann is told")
local home = 0
for i = 1, 6 do if player.deployedTroops[i].gsGroup == "ss" then home = home + 1 end end
check(home == 6, "six SS men at home: " .. home)
local back
for _, s in ipairs(sent) do if s.seat == 2 and s.msg.t == "results" then back = s.msg end end
check(back and back.soldiers[1].soldier.gsGroup == "jager", "Ann's soldiers go home as Jäger")

-- ---------------------------------------------------------------- every unit's special mission, with Ann beside you
local function mine(i) -- (everyone's men who stand)
    local list = {}
    for k = 1, tonumber(player.coopSquadTarget) or 6 do
        local t = T()[k]
        if t and t.playerControlled == 1 and t.dead ~= 1 then list[#list + 1] = t end
    end
    return i and list[i] or list
end
local function put(x, y) for i, t in ipairs(mine()) do t.x, t.targetx = x, x if y then t.y, t.targety = y + i, y + i end end end
local function noAmericans()
    for i = #T(), 1, -1 do if T()[i].faction == "axis" then table.remove(T(), i) end end
end
local function vehiclesDie(tag)
    for _, v in ipairs(player.deployedVehicles) do if v.faction == "axis" and v.tag == tag then v.health, v.dead = 0, 1 end end
end
-- every second of the battle, and what it is won by
local SOLVE = {
    blitz = function() put(player.endLine + 100) end,
    bunker = function() put(player.endLine + 100) end,
    counter = function() put(player.endLine + 100) end,
    rearguard = function() noAmericans() end, -- (won when the last group is gone)
    drop = noAmericans,
    command = function(m) noAmericans() put(m.tent, 330) end,
    hunt = function() vehiclesDie("panzer4") noAmericans() end,
    ambush = function() vehiclesDie("opel") noAmericans() end,
    houses = function(m) noAmericans() for _, h in ipairs(germanSide.war.HOUSES) do if not m.houses[_].taken then put(h[2], h[3]) break end end end,
    relief = function() noAmericans() put(germanSide.war.RELIEF.x, 300) end,
    guns = function() vehiclesDie("germHowitzer") noAmericans() end,
    raid = function(m)
        noAmericans()
        for _, c in ipairs(m.crates) do if not c.taken and m.got < 4 then return put(c.x, c.y) end end
        put(700, 300)
    end,
    points = function(m) -- (its three trenches, then every attack as it comes)
        noAmericans()
        local P = germanSide.war.POINTS
        for k = 1, 3 do if m.points[k] ~= "ours" then return put(P[k][1], 330) end end
        put(P[2][1], 330)
    end,
    demo = function(m)
        noAmericans()
        for i, p in ipairs(germanSide.war.DEMO) do if not m.dumps[i].fuse then return put(p[1], p[2]) end end
        put(600, 300)
    end,
    escort = function(m)
        noAmericans()
        local E = germanSide.war.ESCORT
        for _, v in ipairs(player.deployedVehicles) do
            if v.id == m.lorry then for k, b in ipairs(m.barriers) do if not b.gone and v.x > E.blocks[k] - 300 then return put(E.blocks[k], 360) end end end
        end
        for _, v in ipairs(player.deployedVehicles) do if v.id == m.lorry then v.x = v.x + 150 put(v.x, 300) end end
    end,
    fallback = function(m) noAmericans() local B = germanSide.war.FALLBACK put(m.stay < B.stay and B.stop or 700, 300) end,
    hold = function() noAmericans() put(germanSide.war.TAKEHOLD.x, 300) end,
    road = function(m) if m.clock > 25 then m.saved = 15 end end,
    pilot = function(m)
        for _, t in ipairs(T()) do
            if t.id == m.pilot then
                if not m.found then put(t.x, t.y) else t.x = 660 put(640) end
            end
        end
    end,
}
local MOVES = { breakout = 5, rearguard = 0, counter = -8, blitz = -12, drop = -12, bunker = -15, command = -10, hunt = -8, ambush = -8, road = -5, pilot = -5, houses = -8, relief = -8, guns = -10,
    raid = -6, points = -8, demo = -9, escort = -7, fallback = 4, hold = -9 }
G.war.PUSH = { 1, 1, 1, 1, 1, 1 } -- (a harder win pushes them back further: German Side's tests/warLongGame)
local function special(unit, kind, solve, level)
    if (player.gsUnit or "wehr") ~= unit then
        menuPage = lobby.getUnitPage()
        _G["coopUnitPick_" .. unit .. "Button"]()
        coopUnitJoinButton()
    end
    roster()
    net.seats[2].ready = false
    menuPage = lobby.getHubPage()
    ops.warOf(player).front = 60
    local war = offered(kind, level or 2)
    local day = war.day
    coopWarTake1Button()
    if not check(menuPage == lobby.getRoomPage(), kind .. ": the ready room") then return end
    local seen = ops.cleanBrief(lobby.room.op).war
    check(seen.type == kind and seen.us == war.offers[1].us and seen.day == day and #seen.bc == 3, kind .. ": teammates see which")
    local room = G.coopWar.brief(seen, 2)
    check(#room.name > 3 and #room.place > 2 and #room.rows == 4, kind .. ": and its card")
    net.seats[2].ready = true
    coopRoomStartButton()
    local m = player.gsSpecial
    if not check(player.gameState == 0 and type(m) == "table" and m.type == kind, kind .. ": it starts") then return end
    local americans, chutes, near = 0, 0, 0
    for _, t in ipairs(T()) do if t.faction == "axis" and t.dead ~= 1 then americans = americans + 1 end end
    for _, t in ipairs(mine()) do
        if t.coopDrop then chutes = chutes + 1 end
        if math.abs(t.x - ((m.look or {})[t.coopSeat] or 0) - 640) < 900 then near = near + 1 end
    end
    check(#mine() == 8 and chutes == 0 and (kind == "drop" or near == 8), ("%s: eight men on the field, each window at its own: %d %d %d"):format(kind, #mine(), chutes, near))
    if kind == "drop" then for _ = 1, 24 do frames(60) if not m.air then break end end end
    for _ = 1, 400 do
        for _, t in ipairs(mine()) do t.health, t.onFire, t.retreating, t.panic = t.maxHealth, 0, 0, 0 end
        solve(m)
        frames(60)
        if player.gameState ~= 0 then break end
    end
    local page, op = menuPage, player.coopOp
    say(("  %s: page %s, %d Americans at the start, clock %s, the front at %s"):format(kind, tostring(page), americans, tostring(m.clock),
        tostring(player.gsWar.front)))
    check(player.gameState ~= 0, kind .. ": it ends")
    local loses = G.war.ground and G.war.ground(G.war.LOST, { day = day }) or 14 -- (more, the longer the war)
    check(player.gsWar.day == day + 1 and player.gsWar.front == 60 + (page == 4 and MOVES[kind] or loses) and op.field == 0,
        kind .. ": a day, and the front moved to " .. tostring(player.gsWar.front))
    menu_backButton()
    menus()
    return page
end
local MISSIONS = { { "wehr", "blitz" }, { "wehr", "counter" }, { "wehr", "rearguard" }, { "volks", "hunt" }, { "feld", "road" }, { "fj", "drop" },
    { "luft", "pilot" }, { "brand", "command" }, { "ss", "bunker" }, { "wehr", "houses" }, { "volks", "relief" }, { "fj", "guns" },
    { "wehr", "raid" }, { "ss", "points" }, { "brand", "demo" }, { "luft", "escort" }, { "feld", "fallback" }, { "vg", "hold" },
    { "jager", "ambush", 5, function() -- nobody there to stop them
        for _, t in ipairs(mine()) do t.stealth, t.y, t.targety = 100, 5000, 5000 end
        for i = #T(), 1, -1 do if T()[i].faction == "axis" then table.remove(T(), i) end end
    end }, { "jager", "ambush" } }
if only then
    if fails == 0 then passes = 0 end -- (what came before is counted by the one that started this)
    for i, m in ipairs(MISSIONS) do
        if only[i] then
            check(special(m[1], m[2], m[4] or SOLVE[m[2]]) == (m[3] or 4), m[2] .. (m[3] == 5 and ": two lorries got through, lost" or ": won"))
        end
    end
    for _, e in ipairs(caught) do check(false, "caught error: " .. e) end
    finish()
end
check(#MISSIONS == 20, "every mission has a helper (the 20 at the top)")

-- a very hard one won counts as three patrols for everyone's men (German Side 0.23.5): the one from its start, two more
if G.war.PATROLS then
    local set, yours
    check(special("ss", "bunker", function(m)
        if not set then
            set, yours = true, mine(1)
            for _, t in ipairs(mine()) do t.patrols, t.awards = 8, {} end
        end
        SOLVE.bunker(m)
    end, 4) == 4, "a very hard bunker line: won")
    local hers
    for _, s in ipairs(sent) do if s.seat == 2 and s.msg.t == "results" then hers = s.msg.soldiers[1].soldier end end
    check(yours.patrols == 10 and hasAward(yours, "Combat Veteran"), "yours: 8 and 2 more, and the medal for ten: " .. yours.patrols)
    check(hers and hers.patrols == 10 and hasAward(hers, "Combat Veteran"), "Ann's go home with them too: " .. tostring(hers and hers.patrols))
end

-- a NORMAL one without a finish line: the game's medals for patrols all the same, yours and hers (campaign.patrolMedals, 1.19.1)
do
    local set, yours
    check(special("wehr", "houses", function(m)
        if not set then
            set, yours = true, mine(1)
            for _, t in ipairs(mine()) do check(t.patrols >= 1, "this patrol counts") t.patrols, t.awards = 10, {} end
        end
        SOLVE.houses(m)
    end, 2) == 4, "a NORMAL House to House: won")
    local hers
    for _, s in ipairs(sent) do if s.seat == 2 and s.msg.t == "results" then hers = s.msg.soldiers[1].soldier end end
    for who, s in pairs({ yours = yours, hers = hers }) do
        check(hasAward(s, "Baptism by Fire") and hasAward(s, "Combat Veteran") and not hasAward(s, "Combat Expert") and #s.awards >= 2, who .. ": the medals for one and for ten patrols")
    end
end

-- what a hard card pays, and how tough it is
local pays = {}
for level = 1, 4 do
    menuPage = lobby.getHubPage()
    ops.warOf(player).front = 60
    offered("counter", level)
    net.seats[2].ready = false
    coopWarTake1Button()
    net.seats[2].ready = true
    coopRoomStartButton()
    local best = 0
    for _, t in ipairs(T()) do if t.faction == "axis" then best = math.max(best, t.skill) end end
    pays[level] = campaign.xpFactor(mine(1))
    check(best >= G.war.LEVELS[level].skill, "level " .. level .. ": skill " .. best)
    local before, loses = player.gsWar.front, G.war.ground and G.war.ground(G.war.LOST, player.gsWar) or 14 -- (more, the longer the war)
    check(campaign.abandon() and player.gsWar.front == before + loses, "given up: a lost day")
    menus()
end
check(math.abs(pays[1] / pays[2] - 0.5) < 0.01 and math.abs(pays[3] / pays[2] - 1.5) < 0.01 and math.abs(pays[4] / pays[2] - 2) < 0.01,
    ("the harder card pays more: %.2f %.2f %.2f %.2f"):format(unpack(pays)))

-- wins in a row: on the war, on the cards, over the network, and in the men
do
    local war, W = player.gsWar, G.war
    check(war.wins == 0, "a battle given up ends them: " .. tostring(war.wins))
    for _ = 1, 6 do campaign.onFront({ t = "front", war = "rearguard", won = true, diff = 2 }) end
    check(player.gsWar.wins == 6 and ops.offer(player, 1).wins == 6 and ops.cleanOffer(ops.offer(player, 1)).wins == 6, "six in a row, on the card")
    local o = { type = "counter", map = 60, level = 2, us = 16, friend = "wehr", day = 1 }
    -- (a card of the plain 29th: of better men fewer come, and how many fewer goes by how many there are)
    for map = 60, 200 do
        o.map = map
        local f = W.force(o)
        if f.main == "29th" and #f.units == 0 and not f.french then break end
    end
    local before = G.coopWar.scaled(o, 1).us
    o.wins = 6
    check(G.coopWar.scaled(o, 1).us == before + 2, ("two more of them on it: %d, %d (map %d, %s)"):format(before, G.coopWar.scaled(o, 1).us, o.map, W.force(o).main))
    campaign.onFront({ t = "front", war = "rearguard", won = false, diff = 2 })
    check(player.gsWar.wins == 0, "one lost, and it starts again")
end

-- what more players bring: on the card first, and the same on every PC
do
    local C, o = G.coopWar, { type = "relief", map = 60, level = 2, us = 20, friend = "wehr", day = 1 }
    local seen = {}
    check(#G.war.TEAM.vehicles == net.MAX_SEATS and #G.war.TEAM.tanks == net.MAX_SEATS, "as many columns as there can be players: " .. net.MAX_SEATS)
    for n = 1, net.MAX_SEATS do
        local force = G.war.force(C.scaled(o, n))
        seen[n] = #force.vehicles
        check(seen[n] == G.war.TEAM.vehicles[n], n .. " players on day 1: " .. seen[n] .. " vehicles of theirs")
        check(C.brief(o, n).rows[2][2] == C.brief(ops.cleanOffer(o), n).rows[2][2], n .. " players: the ready room says the same")
    end
    -- no crowds: whatever the card, a ceiling; and always something special
    for n = 2, 3 do
        local most, men, plain = 0, 0, 0
        for _, kind in ipairs({ "blitz", "points", "counter", "relief", "demo", "guns", "raid", "rearguard", "breakout" }) do
            for k = 1, 60 do
                local offer = G.war.offer(kind, { front = 60, day = k })
                offer.map, offer.wins = 60 + k, k % 9
                local card = C.scaled(offer, n)
                local force = G.war.force(card)
                most, men = math.max(most, card.us), math.max(men, card.us + G.war.friendsFor(card) + 4 * n)
                if #force.units == 0 and force.main ~= "ranger" or not (force.drop or force.scouts) and kind ~= "points" and kind ~= "rearguard" then plain = plain + 1 end
            end
        end
        check(most <= C.MOST[n] and men <= 64 and plain == 0, ("%d players: at most %d Americans, %d men at the start in all, %d without anything special"):format(n, most, men, plain))
    end
    local s1, h1 = G.war.teamMen({ players = 1 })
    local s3, h3 = G.war.teamMen({ players = 3, tough = 0.5 })
    check(s1 == 0 and h1 == 0 and s3 == 10 and h3 > 16, "alone as ever, with three each is better: " .. s3 .. ", " .. h3)
    check(C.brief(o, 1).rows[3][2]:find("Panzer") == nil and C.brief(o, 2).rows[3][2]:find("1 Panzer IV") and C.brief(o, 3).rows[3][2]:find("2 tanks"), "our own tanks: " .. C.brief(o, 3).rows[3][2])
end

-- a teammate's own war moves too, and what comes over the network is checked
local war = player.gsWar
war.front = 100
campaign.onFront({ t = "front", war = "blitz", won = true, diff = 3 })
check(player.gsWar.front == 88, "Ann's war after a Blitz won with a friend: " .. player.gsWar.front)
campaign.onFront({ t = "front", war = "os.execute", won = true })
campaign.onFront({ t = "front", war = "alliance", won = true })
check(player.gsWar.front == 88, "no such mission: nothing")
local o = ops.cleanOffer({ type = "hunt", map = 1e9, level = 0 / 0, us = -5, friend = "x", bc = { 10, 21, 22 } })
check(o.map == 332 and o.level == 1 and o.us == 6 and o.friend == "wehr" and ops.cleanOffer({ type = "alliance" }) == nil and ops.cleanOffer("x") == nil,
    "an offer from the network, only what the game makes")

-- Ann is the game host: her card, her unit, her day, played here
do
    local sheet = campaign.sheet(player)
    sheet.unit, sheet.day = "volks", 7
    local clean = campaign.cleanSheet(sheet)
    check(clean.gsUnit == "volks" and clean.gsWar.day == 7, "her sheet says whose war it is")
    local mineFront, offer = player.gsWar.front, ops.offer(player, 1)
    offer.type, offer.friend, offer.day = "hunt", "volks", 7
    net.leader = 2
    net.seats[2].ready = false
    menuPage = lobby.getPage()
    campaign.exit()
    local why = lobby.onClientMessage(2, { t = "deploy", sheet = sheet, war = offer })
    check(lobby.room and lobby.room.op.war and lobby.room.op.war.type == "hunt", "her Tank Hunt in the ready room: " .. tostring(why))
    if lobby.room then
        net.seats[1].ready, net.seats[2].ready = true, true
        lobby.room.start()
        check(player.gameState == 0 and player.gsSpecial and player.gsSpecial.type == "hunt" and player.gsUnit == "volks", "fought here, as hers")
        for _ = 1, 400 do
            for _, t in ipairs(mine()) do t.health, t.onFire, t.retreating, t.panic = t.maxHealth, 0, 0, 0 end
            vehiclesDie("panzer4")
            noAmericans()
            frames(60)
            if player.gameState ~= 0 then break end
        end
        check(menuPage == 4, "won: page " .. tostring(menuPage))
        local last
        for _, s in ipairs(sent) do if s.seat == 2 and s.msg.t == "front" then last = s.msg end end
        check(last and last.war == "hunt" and last.won, "she is told, for her own war")
        menu_backButton()
        campaign.closeGuest()
        check(player.gsWar.front == mineFront - 8 and player.gsUnit ~= "volks", "and mine moved by the same: " .. tostring(player.gsWar.front))
    end
    net.leader = 1
    campaign.enter()
    menus()
end
menuPage = lobby.getUnitPage()
coopUnitPick_ssButton()
coopUnitJoinButton()

-- ---------------------------------------------------------------- the switch back, and out
local dayNow = player.gsWar.day
check(dayNow > 1, "the war has gone on: day " .. dayNow)
menuPage = lobby.getPage()
coopSide_usButton()
menus()
check(campaign.warSide == "us" and player.gsCampaign == nil and player.experience == 777, "U.S.: the American career as it was")
check(player.deployedTroops[1].coopUid == usMan, "with its men")
coopSide_germanButton()
menus()
check(player.gsUnit == "ss" and player.gsWar.day == dayNow, "and the German one again")
local found = false
for i = 1, 6 do if player.deployedTroops[i].coopUid == ssMan then found = true end end
check(found, "with its SS men")
coopBackButton()
frames(3)
check(not campaign.active, "out of co-op")
menuPage = 1 -- (the start screen may ask first: coop_gate.lua)
MainMenu.buttons(0.016)
check(G.campaignSide() == "german" and G.chosenSide() == "german", "the main menu's switch shows the same side")
check(player.coopCampaign == nil, "on your own save")
check(not (H.saves["saveMNB3.lua"] or ""):find("coopCampaign", 1, true), "which the co-op never wrote into")

-- a fresh start keeps the side
menuPage = lobby.getPage()
coopCampaignButton()
check(campaign.warSide == "german" and player.gsCampaign == "german", "opened again as the Germans")
check(campaign.restart("fresh") and player.gsCampaign == "german" and player.gsWar.day == 1 and player.gsWar.front == 10, "a fresh start is a German one")
for _, e in ipairs(caught) do check(false, "caught error: " .. e) end
for k, run in ipairs(helpers) do
    local done = false
    for line in run:lines() do
        local p, f = line:match("^(%d+) passed, (%d+) failed")
        if p then passes, fails, done = passes + tonumber(p), fails + tonumber(f), true
        elseif line:match("^FAIL") or line:match("^ERROR") or line:match("^  %w+: page") then say(line) end
    end
    run:close()
    check(done, "helper " .. k .. " ended with a result")
end
finish()
