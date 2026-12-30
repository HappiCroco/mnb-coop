-- Co-op Mazocore (coop_mazocore.lua) on the real game code, headless, with pretend teammates on seats 2 and 3 (their messages come
-- through net.onClientMessage as from the network): the ready room, four men each, whose recruit, a command aimed by each, the
-- shared stash, somebody new, somebody gone and back, the save, the end; and the same battle on a teammate's window.
-- The picture on his window over a long run is ../mazocoretest's.
local MOD = os.getenv("COOP_DIR")
local VANILLA = os.getenv("MNB_VANILLA_DIR") or (MOD .. "/../../../game-versions/current")
local HEADLESS = MOD .. "/../../workspace/mnb-tools/tools/vcBot/headless.lua"
local say = print
local fails, passes = 0, 0
local function check(c, w) if c then passes = passes + 1 else fails = fails + 1 say("FAIL: " .. w) end return c end
local function finish()
    say(("%d passed, %d failed"):format(passes, fails))
    os.exit(fails == 0 and 0 or 1)
end
local chunk = loadfile(HEADLESS)
if not chunk then
    say("mazteamtest skipped: no headless game")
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
-- the squad loops of qm.toml, put in as QuarterMaster does (the headless game runs no patches): their capture replaced by the payload
do
    local toml, put = H.readFile(MOD .. "/qm.toml"):gsub("\r", ""), 0
    local files = {}
    for target, pattern, payload in toml:gmatch('target = "includes/(mazocore%a*)%.lua"\npattern = \'([^\n]*)\'\nroot_capture = "n"\nposition = "at"\npayload = "([^\n]*)"') do
        files[target] = files[target] or H.readFile(VANILLA .. "/includes/" .. target .. ".lua"):gsub("\r", "")
        local before, number, after = pattern:match("^(.-)%(%?P<n>(%d)%)(.*)$")
        local function lua(re) -- (the few signs these patterns use)
            return (re:gsub("\\s%+", "\1"):gsub("\\(.)", "%1"):gsub("[%(%)%.%%%+%-%*%?%[%]%^%$]", "%%%0"):gsub("\1", "%%s+"))
        end
        local n
        files[target], n = files[target]:gsub("(" .. lua(before) .. ")" .. number .. "(" .. lua(after) .. ")", function(a, b) return a .. payload .. b end)
        if n > 0 then put = put + 1 end
    end
    check(put == 9, "the nine squad loops of qm.toml fit: " .. put)
    for target, text in pairs(files) do
        package.preload["includes/" .. target] = function() return assert(loadstring(text, "@includes/" .. target .. ".lua"))() end
    end
end
love.math.setRandomSeed(tonumber(os.getenv("SEED")) or 7)
do -- SNAFU=1: with the community's SNAFU mod's click_while_scrolling in the game's click (0.2.7), which makes the buttons anew there
    local text = H.readFile(VANILLA .. "/main.lua")
    if os.getenv("SNAFU") then
        local line, n = "local clickButtons,clickPage,clickPlayer,clickState=buttons,menuPage,player,player.gameState", 0
        text, n = text:gsub(line:gsub("%p", "%%%0"), function() return "if player.gameState == 0 then butCpt = 0.1; buttonEngine(0) end\n" .. line end)
        check(n == 1, "SNAFU's line is in")
    end
    assert(loadstring(text, "@main.lua"))()
end
for k, v in pairs(_G) do
    if type(k) == "string" and k:match("^steam") and type(v) == "function" then _G[k] = function() end end
end
local C = require("includes/mods/mnb_coop/mnb_coop_main")
local net, campaign, lobby, squad, battle, maz = C.net, C.campaign, C.lobby, C.squad, C.battle, C.mazocore
local codec = require("includes/mods/mnb_coop/coop_codec")
local store = require("includes/mods/mnb_coop/coop_store")
C.steam.init = function() end
love.load()
local realTime, clock = love.timer.getTime, 1000
love.timer.getTime = function() return clock end
local caught, quiet = {}, print
print = function(...)
    local first = tostring((...))
    if first:match("%.lua:%d+:") then caught[#caught + 1] = first end
    return quiet(...)
end
local function frames(n) for _ = 1, n do clock = clock + 1 / 60 love.update(1 / 60) end end
local function T() return player.deployedTroops end
frames(20)

for _, get in ipairs({ "getPage", "getHubPage", "getRoomPage", "getUnitPage" }) do lobby[get]() end
net.role, net.mySeat = "host", 1
net.seats = { { name = "Host", steamId = "111" }, { name = "Ann", steamId = "222", where = "lobby" } }
net.update = function() end
local wire, sent = {}, {}
net.broadcastRaw = function(data) wire[#wire + 1] = data end
net.broadcastLoose = function(data) wire[#wire + 1] = data end
net.sendRawTo = function() end
net.sendTo = function(seat, msg) sent[#sent + 1] = { seat = seat, msg = msg } end
local function toldTo(seat, what)
    for _, s in ipairs(sent) do if s.seat == seat and s.msg.t == "say" and tostring(s.msg.text):find(what, 1, true) then return true end end
    return false
end
local function last(seat, t) for i = #sent, 1, -1 do if sent[i].seat == seat and sent[i].msg.t == t then return sent[i].msg end end end

-- ---------------------------------------------------------------- the lobby, the game's page, the ready room
menuPage, player.gameState = lobby.getPage(), 1
local mine = player
H.saves["saveMazocore.lua"] = nil
check(maz.ready() and maz.saved() == nil, "a game with Mazocore, no run yet")
coopMazocoreButton()
check(menuPage == Mazocore.page and campaign.mazocoreOn, "the tile opens the game's own page")
Mazocore.start(false)
check(menuPage == lobby.getRoomPage() and player == mine and lobby.room.title == "MAZOCORE", "NEW RUN waits in the ready room for Ann")
net.seats[2].ready = true
lobby.startRoom()
check(player ~= mine and maz.active() and player.gameState == 0, "START: the run begins")
local function count(seat, living)
    local n = 0
    for _, i in ipairs(maz.slotsOf(seat)) do local t = T()[i] if not living or t.dead ~= 1 and t.health > 0 then n = n + 1 end end
    return n
end
frames(2)
check(player.coopMaz.target == 8 and count(1, true) == 4 and count(2, true) == 4 and coopSquadMax() == 8, "eight men, four each")
check(squad.ownerOf(T()[1]) == 1 and squad.ownerOf(T()[5]) == 2 and T()[8].playerControlled == 1, "and each knows whose he is")
check(squad.active(), "orders go by who owns a man")
check(store.has("mazocore") and H.saves["saveMazocore.lua"] == nil, "saved in the co-op save, not over a run of your own")
frames(30)
bgSlide()
local function live() -- the run goes on whatever the Germans do
    for i = 1, player.coopMaz.target do local t = T()[i] if t.dead ~= 1 and not t.fallen then t.maxHealth, t.health, t.morale = 5000, 5000, 100 end end
end
for _ = 1, 60 * 60 do
    live()
    frames(1)
    if player.landed == 1 then break end
end
check(player.landed == 1, "landed")
for i = 1, 8 do T()[i].targetx = 2600 + i * 20 end
for _ = 1, 60 * 20 do live() frames(1) end
check(Mazocore.lootRules.takeCharge.chance == 10, "Take Charge turns up twice as often for two: " .. Mazocore.lootRules.takeCharge.chance .. "%")

-- ---------------------------------------------------------------- more Germans for more players
do
    local seat = net.seats[2]
    local function germans(two)
        net.seats[2] = two and seat or nil
        local before = {}
        for _, t in ipairs(T()) do before[t] = true end
        local all, allies = 0, 0
        love.math.setRandomSeed(3)
        for _, t in ipairs(T()) do if t.faction == "axis" then t.wasUp, t.dead = t.dead, 1 end end -- (the game stops at 65 alive)
        for k = 1, 40 do
            local n = #T()
            Mazocore.Stream.chunk(player, 4200 * 2)
            for i = #T(), n + 1, -1 do
                if T()[i].faction == "axis" then all = all + 1 else allies = allies + 1 end
                table.remove(T(), i)
            end
            table.remove(player.mazocore.chunks)
        end
        for _, t in ipairs(T()) do if t.wasUp then t.dead, t.wasUp = t.wasUp, nil end end
        return all, allies
    end
    local kept, generated = {}, player.mazocore.generated
    for _, k in ipairs({ "forest", "deco", "buildings", "lootables", "groundType", "losBlockers", "placeables", "mineField", "deployedVehicles" }) do kept[k] = #player[k] end
    local one, a1 = germans(false)
    local two, a2 = germans(true)
    for k, n in pairs(kept) do for i = #player[k], n + 1, -1 do player[k][i] = nil end end
    player.mazocore.generated = generated
    check(two > one * 1.1 and two < one * 1.5 and a2 > a1, ("a quarter more for the second player: %d, %d alone; allies to recruit %d, %d alone"):format(two, one, a2, a1))
end

-- ---------------------------------------------------------------- the stash and the recruits
local function ann(msg) check(net.onClientMessage(2, msg), "understood: " .. msg.t .. " " .. tostring(msg.k)) frames(1) end
local cmds = player.mazocore.commands
for k in pairs(cmds) do cmds[k] = nil end
Mazocore.addCommand(player, 29, 3)
for i = 1, 8 do T()[i].dead, T()[i].health, T()[i].maxHealth, T()[i].playerControlled = 0, 5000, 5000, 1 end -- (whoever fell on the beach)
ann({ t = "maz", k = "use", id = 29 })
check(cmds[29] == 3 and toldTo(2, "Your squad is full") and not (last(2, "maz") or {}).rec, "Ann's four stand: she can't recruit, and only she is told")
local fallen = T()[6]
fallen.fallen, fallen.health, fallen.dead = true, 0, 1
-- an ally beside Ann's men, far from the host's
for i = 1, 4 do T()[i].x, T()[i].targetx = 2000, 2000 end
for i = 5, 8 do T()[i].x, T()[i].y, T()[i].targetx, T()[i].targety = 3200, 300 + i * 10, 3200, 300 + i * 10 end
createGI(3260, 340, "")
local gi = T()[#T()]
local giIndex = #T()
check(Mazocore.recruitSlot(player, giIndex) == nil, "nobody is recruiting")
ann({ t = "maz", k = "use", id = 29 })
check(last(2, "maz").rec == true and not player.mazocore.recruiting, "Ann aims Take Charge; the host's own hand is empty")
Mazocore.use(player, 29)
check(not player.mazocore.recruiting, "the host has nobody to replace")
ann({ t = "maz", k = "rec", id = gi.id })
check(T()[6] == gi and gi.playerControlled == 1 and gi.coopSeat == 2 and cmds[29] == 2 and last(2, "maz").rec == false, "he takes the place of her man: slot 6, " .. tostring(cmds[29]) .. " left")
check(count(2, true) == 4 and count(1, true) == 4, "four each again")

-- a command that wants a spot: Ann aims hers while the host aims his
Mazocore.addCommand(player, 5, 2)
Mazocore.addCommand(player, 9, 1)
ann({ t = "maz", k = "use", id = 5 })
local armed = last(2, "prompt")
check(armed and armed.p > 0 and (tonumber(mousePrompt) or 0) == 0 and cmds[5] == 2, "her cursor aims the mortars, not the host's")
Mazocore.use(player, 9)
check((tonumber(mousePrompt) or 0) > 0 and mousePrompt ~= armed.p and player.mazocore.pendingCommand == 9, "the host aims a howitzer meanwhile")
local shells = #player.delayedAction
ann({ t = "move", ids = {}, x = 3900, y = 300 })
frames(3)
check(cmds[5] == 1 and #player.delayedAction > shells and last(2, "prompt").p == 0, "her click fires it: one less in the stash")
check(player.mazocore.pendingCommand == 9 and cmds[9] == 1 and (tonumber(mousePrompt) or 0) > 0, "and the host's is still in his hand")
Mazocore.cancel(player)
ann({ t = "maz", k = "use", id = 5 })
ann({ t = "maz", k = "cancel" })
check(last(2, "prompt").p == 0 and cmds[5] == 1, "put away: nothing used")

-- Scrounger: a gun on the ground becomes one to pick up. The game puts it down before it asks which ability it was: with none, a gun without a
-- size stayed there and the host's next picture was a crash (a player's report, 2026-12-29)
do
    local function gun() player.deco[#player.deco + 1] = { name = "side_k98", x = 3400, y = 300, size = 5.5, rotation = 0 } return player.deco[#player.deco] end
    local function lying(list, what) for _, l in ipairs(list) do if l == what or l.name == what then return l end end end
    local function broken() for _, l in ipairs(player.lootables) do if not l.size then return true end end return false end
    Mazocore.addCommand(player, 34, 2)
    local first = gun()
    ann({ t = "maz", k = "use", id = 34 })
    ann({ t = "move", ids = {}, x = 3400, y = 300 })
    local l = lying(player.lootables, "side_k98")
    check(l and l.size == 8 and not lying(player.deco, first) and cmds[34] == 1 and last(2, "prompt").p == 0, "Ann's Scrounger: the gun is there to pick up, one less in the stash")
    for i = #player.lootables, 1, -1 do if player.lootables[i] == l then table.remove(player.lootables, i) end end
    local second, errors = gun(), #caught
    ann({ t = "maz", k = "use", id = 34 })
    check(last(2, "prompt").p == 102, "she aims the second")
    maz.bags[2].nbr = 0
    ann({ t = "move", ids = {}, x = 3400, y = 300 })
    check(#caught == errors + 1, "a click that fails in the game's code is in the log")
    while #caught > errors do table.remove(caught) end
    check(not broken() and lying(player.deco, second), "and leaves no half-made gun: it lies there as before")
    check(last(2, "prompt").p == 0 and cmds[34] == 1, "her cursor is free again, nothing used")
    for i = #player.deco, 1, -1 do if player.deco[i] == second then table.remove(player.deco, i) end end
    for i = #player.lootables, 1, -1 do if not player.lootables[i].size then table.remove(player.lootables, i) end end
    cmds[34] = nil
end

-- an order far away reaches the host (a player's report, 2026-12-28: with SNAFU her men set off on her screen and slid back)
do
    local t = T()[5]
    t.pinned, t.onFire, t.retreating = 0, 0, 0
    local host = T()[1]
    local was = host.targetx
    ann({ t = "move", ids = { t.id }, x = t.x + 900, y = 420, spots = { { 0, 0 } } })
    check(math.abs(t.targetx - (t.x + 900)) < 60 and math.abs(t.targety - 420) < 20, ("900 px: her man is sent to %d, he stands at %d"):format(t.targetx, t.x))
    check(host.targetx == was, "and nobody of the host's")
    t.targetx, t.targety = t.x, t.y
end

-- a pick-up by one of Ann's (slots past six count)
Mazocore.commandLoot(player, T()[8].x, T()[8].y, 8)
frames(2)
check(cmds[8] == 1, "her man in slot 8 picks a command up for everybody")

-- ---------------------------------------------------------------- giving a man, somebody new, somebody gone
T()[2].fallen, T()[2].health, T()[2].dead = true, 0, 1
frames(1)
T()[7].health, T()[7].onFire, T()[7].retreating = 100, 0, 0
check(squad.hostGive(2, T()[7].id, 1), "Ann gives the host a man for the one he lost")
frames(1)
check(count(1, true) == 4 and count(2, true) == 3 and count(2) == 4 and squad.ownerOf(T()[7]) == 1, "and has a place to fill herself")
check(not squad.hostGive(1, T()[7].id, 2) or count(2, true) == 4, "back into her gap")
frames(1)

net.seats[3] = { name = "Bob", steamId = "333", where = "lobby" }
frames(2)
check(count(3) == 0, "Bob sits in the lobby")
net.seats[3].where = "battle"
frames(2)
check(player.coopMaz.target == 12 and count(3, true) == 4 and squad.ownerOf(T()[12]) == 3 and T()[9].x < T()[1].x, "in the battle: four recruits of his own, from behind")
check(Mazocore.lootRules.takeCharge.chance == 15, "15% for three")

local annsMan = T()[5]
local away = net.seats[2]
net.seats[2] = nil
net.onSeatLeft(2)
frames(2)
check(count(2) == 0 and squad.ownerOf(annsMan) == 1 and annsMan.playerControlled == 1, "Ann is gone: her men stay, the host commands them")
net.seats[2] = { name = "Carl", steamId = "444", where = "battle" }
frames(2)
check(player.coopMaz.target == 16 and count(2, true) == 4 and squad.ownerOf(annsMan) == 1, "Carl on her chair: recruits, not her men")
net.seats[2] = nil
net.onSeatLeft(2)
frames(2)
net.seats[2] = away
away.where = "battle"
frames(2)
check(player.coopMaz.target == 16 and squad.ownerOf(annsMan) == 2 and count(2) == 4, "Ann is back: her own men again")
for _ = 1, 60 * 5 do live() frames(1) end

-- ---------------------------------------------------------------- a teammate's window
do
    local host, state = player, { net.role, net.mySeat, net.onIt }
    local packets = wire
    wire = {}
    local out = {}
    local toHost = net.sendToHost
    battle._test.setHost(nil)
    local keepBags = maz.bags
    player = { gameState = 1, deployedTroops = {}, option_maxParticles = 1 }
    net.role, net.mySeat = "client", 3
    net.sendToHost = function(msg) out[#out + 1] = msg end
    local errors = 0
    for i, data in ipairs(packets) do
        local ok, err = pcall(net.onHostMessage, codec.decode(data, codec.HOST_LIMITS))
        if not ok then errors = errors + 1 say("  " .. tostring(err)) end
        if i % 40 == 0 then frames(1) end
        if not battle.viewing and i > 5 then break end
    end
    for _ = 1, 60 do frames(1) end
    check(errors == 0 and battle.viewing and maz.active() and player.mazocore.commands[9] == 1, "Bob sees the run and the stash")
    check(not campaign.active and not lobby.joinShown(), "without a co-op save opened, nor a question whom to bring")
    check(#maz.slotsOf(3) == 4 and #squad.slotsOf(3) == 4, "his four are his")
    check(not player.mazocore.recruiting and player.mazocore.pendingCommand == nil, "nothing in his hand")
    out = {}
    showFaces = 1
    -- the tray: the first command's place, as the game lays it out
    local n = 0
    for _, amount in pairs(player.mazocore.commands) do if amount > 0 then n = n + 1 end end
    local x = 1190 - math.min(8, n) * 52 + 10
    squad.clientMousepressed(x, 695, 1)
    squad.clientMousereleased(x, 695, 1)
    check(#out == 1 and out[1].t == "maz" and out[1].k == "use" and out[1].id == 5, "a click on the tray asks the host for it: " .. tostring(out[1] and out[1].id))
    check(player.mazocore.commands[5] == 1, "and uses nothing here")
    net.onHostMessage({ t = "maz", rec = true })
    frames(1)
    check(player.mazocore.recruiting == true, "Take Charge in his hand")
    out = {}
    check(maz.clientKey("escape") and out[1].k == "cancel", "Esc puts it away")
    frames(1)
    check(not player.mazocore.recruiting, "gone here too")
    local seen = player
    battle.stopView("test")
    check(player ~= seen, "back in the lobby")
    net.role, net.mySeat, net.sendToHost = state[1], state[2], toHost
    player = host
    maz.bags = keepBags
end

-- ---------------------------------------------------------------- saved, left, carried on
frames(2)
local names = {}
for i = 1, 16 do names[i] = tostring(T()[i].name) .. player.coopMaz.owners[i] end
local miles = player.mazocore.distance
pause = 1
check(pause_optionButton() == true and menuPage == Mazocore.page and player.gameState == 1, "SAVE & RETURN: the game's Mazocore page")
Mazocore.leave()
check(menuPage == lobby.getPage() and player == mine and not campaign.mazocoreOn, ("the lobby, your own profile: page %s of %s, on %s, mazocore %s"):format(
    tostring(menuPage), tostring(lobby.getPage()), tostring(campaign.mazocoreOn), tostring(player.mazocore ~= nil)))
check(maz.saved() and not maz.saved().finished and math.abs(maz.saved().miles - miles / 10000) < 0.01, "a run is under way: " .. tostring(maz.saved() and maz.saved().miles))
check(H.saves["saveMazocore.lua"] == nil, "still nothing over your own")
coopMazocoreButton()
for _, s in pairs(net.seats) do s.ready = true end
Mazocore.start(true)
if menuPage == lobby.getRoomPage() then lobby.startRoom() end
frames(2)
local same = maz.active()
for i = 1, 16 do same = same and tostring(T()[i].name) .. player.coopMaz.owners[i] == names[i] end
check(same and player.mazocore.distance == miles and squad.ownerOf(T()[5]) == 2 and squad.ownerOf(T()[9]) == 3, "carried on: everybody has his men")

-- ---------------------------------------------------------------- the end
for _ = 1, 60 * 20 do
    for i = 1, player.coopMaz and player.coopMaz.target or 0 do local t = T()[i] if t.faction == "allied" then t.health, t.dead = 0, 1 end end
    frames(1)
    if player.gameState ~= 0 then break end
end
check(player.gameState ~= 0 and player.mazocore and player.mazocore.finished and menuPage == Mazocore.page, "everybody down: the squad's war is over")
Mazocore.leave()
check(menuPage == lobby.getPage() and player == mine and maz.saved().finished, "and back in the lobby")

-- your own run, without co-op, is the game's as ever
net.role, net.seats = "offline", {}
menuPage = 1
Mazocore.open()
Mazocore.start(false)
check(player.mazocore and not player.coopMaz and coopSquadMax() == 6 and H.saves["saveMazocore.lua"] ~= nil, "alone, from the main menu: the game's own run and file")
frames(5)
check(Mazocore.lootRules.takeCharge.chance == 5, "with its own odds")
for i, text in ipairs(caught) do if i <= 8 then say("  caught: " .. text:sub(1, 240)) end end
check(#caught == 0, "no errors caught: " .. #caught)
finish()
