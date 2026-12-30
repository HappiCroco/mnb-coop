-- German Side's doctrine in co-op (its script_doctrineCoop.lua) on the real game code, headless, with a pretend teammate on
-- seat 2: see ../germantest for the stand-ins. Every unit beside the next one, every step learned, every action of both
-- pressed, the mission won. Says so and passes without German Side or the headless game.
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
if not chunk or not io.open(GERMAN .. "script_doctrineCoop.lua", "rb") then
    say("doctrinetest skipped: no headless game or no German Side with doctrines")
    return finish()
end
-- Nine battles, each in a process of its own, all at once (one after the other they took three and a half minutes).
-- FIRST=3 LAST=3: only that one, here. FULL=1: the long waits after every action, before a release.
if not os.getenv("FIRST") and not os.getenv("LAST") then
    local runs, tents = {}, 0
    for i = 1, 9 do
        runs[i] = io.popen(('set "FIRST=%d"&& set "LAST=%d"&& "%s" "%s" 2>&1'):format(i, i, love.filesystem.getExecutablePath(), love.filesystem.getSource()))
    end
    for i, run in ipairs(runs) do
        local done, tail = false, {}
        for line in run:lines() do
            local p, f = line:match("^(%d+) passed, (%d+) failed")
            if p then
                passes, fails, done = passes + tonumber(p), fails + tonumber(f), true
            elseif line:match("^FAIL") or line:match("^  %w+ beside") then say(line) end
            tents = tents + (tonumber(line:match("battles with an HQ tent: (%d+)")) or 0)
            tail[#tail + 1] = line
        end
        run:close()
        if not check(done, "battle " .. i .. " ended without a result:") then say(table.concat(tail, "\n", math.max(1, #tail - 15))) end
    end
    say("  battles with an HQ tent: " .. tents)
    check(tents > 0, "a tent turned up somewhere")
    return finish()
end
local FULL = os.getenv("FULL") ~= nil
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
local net, campaign, lobby, ops, squad = M.net, M.campaign, M.lobby, M.ops, M.squad
M.steam.init = function() end
if not FULL then M.battle.hostUpdate = function() end end -- (the battle packed up for a teammate who isn't there: 40% of the time, and synctest's job)
love.load()
for _ = 1, 20 do love.update(1 / 60) end
local G = germanSide
local W, Doc, Co = G.war, G.doctrine, G.doctrine.co
G.makeGunPictures = function() return true end

local caught, quiet = {}, print
print = function(...)
    local first = tostring((...))
    if first:match("%.lua:%d+:") then caught[#caught + 1] = first end
    if os.getenv("VERBOSE") then say(...) end
    return quiet(...)
end
local where, tents = "the start", 0
local function errors()
    for _, e in ipairs(caught) do check(false, where .. ": caught error: " .. e) end
    caught = {}
end
local function frames(n) for _ = 1, n do love.update(1 / 60) end end
local function T() return player.deployedTroops end
local function menus() M.registerMenuButtons() end

for _, get in ipairs({ "getPage", "getHubPage", "getRoomPage", "getUnitPage", "getDoctrinePage" }) do lobby[get]() end
net.role, net.mySeat = "host", 1
net.seats = { { name = "Host", steamId = "111" }, { name = "Ann", steamId = "222" } }
net.sideMods = { [2] = "?" } -- (she has German Side)
local sent = {}
net.sendTo = function(seat, msg) sent[#sent + 1] = { seat = seat, msg = msg } end

-- a war's points don't pay for a whole map; here they do (what a sheet from the network may claim is checked first)
local cheat = G.coopWar.cleanDoctrine({ unit = "ss", earned = 999, day = 1, has = { "nonsense" }, flags = {} })
check(cheat and cheat.earned < 999 and next(cheat.has) == nil, "a teammate's sheet claims no more than a war gives: " .. tostring(cheat and cheat.earned))
Doc.most = function() return 999 end

local UNITS = { "wehr","volks", "vg", "jager", "feld", "fj", "luft", "brand", "ss" }
-- every step of a unit's map (of two that shut each other out, the first)
local function steps(unit)
    local map, has, shut, list = Doc.map(unit), {}, {}, {}
    for _, n in ipairs(map.nodes) do
        if n.kind ~= "trait" and n.built and not shut[n] then
            list[#list + 1] = n.name
            if n.other then shut[n.other] = true end
        end
    end
    return list, map
end

menuPage, player.gameState = 1, 1
frames(2)
menuPage = lobby.getPage()
coopSide_germanButton()
coopCampaignButton()
menus()
check(campaign.warSide == "german" and player.gsCampaign == "german", "the German career")

-- ---------------------------------------------------------------- the tab
local function labels()
    buttons = {}
    lobby.registerButtons()
    local out = {}
    for _, b in ipairs(buttons) do out[b.label] = b end
    return out
end
menuPage = lobby.getPage()
check(labels().coopTab_doctrine, "the DOCTRINE tab")
coopDoctrineButton()
local b = labels()
check(menuPage == lobby.getDoctrinePage() and b.coopDoctrineMap and b.coopDoctrineBack, "its page, with the map and the way back")
coopDoctrineBackButton()
check(menuPage ~= lobby.getDoctrinePage(), "and out again")
errors()

local function roster(unit)
    local list = {}
    for k = 1, 4 do
        local s = {}
        createAlliedSoldier(s)
        G.coopWar.enlist(s, unit)
        s.coopUid, s.name = "ann" .. k, "Ann " .. k
        list[k] = { pos = campaign.PRIORITY[k], soldier = s }
    end
    local has = steps(unit)
    campaign.onClientMessage(2, { t = "roster", soldiers = list, landed = true, at = 2,
        bring = { { slot = 2, id = 8, rarity = 2, use = 0, timer = 0 }, { slot = 5, id = 9, rarity = 1, use = 0, timer = 0 }, -- (a Storch at once, a shell where she clicks)
            { slot = 7, id = 4, rarity = 1, use = 0, timer = 800 }, { slot = 9, id = 5, rarity = 1 } }, -- (a Panther that isn't back; a fourth is one too many)
        doctrine = { unit = unit, earned = 999, men = 0, has = has, day = 100, front = 60, flags = {}, beaten = true } }) -- (she lost her last mission)
end

local function mine(seat)
    local list = {}
    for k = 1, tonumber(player.coopSquadTarget) or 6 do
        local t = T()[k]
        if t and t.playerControlled == 1 and t.dead ~= 1 and (not seat or t.coopSeat == seat) then list[#list + 1] = t end
    end
    return list
end

local function battle(hostUnit, annUnit)
    where = hostUnit .. " beside " .. annUnit
    if (player.gsUnit or "wehr") ~= hostUnit then
        menuPage = lobby.getUnitPage()
        _G["coopUnitPick_" .. hostUnit .. "Button"]()
        coopUnitJoinButton()
    end
    local war = ops.warOf(player)
    war.day, war.front, war.last = 100, 60, { won = true, front = 60 }
    local book = Doc.book(player)
    book.earned = 999
    local hostSteps = steps(hostUnit)
    for k in pairs(book.has) do book.has[k] = nil end
    for _, name in ipairs(hostSteps) do book.has[name] = true end
    roster(annUnit)
    net.seats[2].ready = false
    menuPage = lobby.getHubPage()
    war.offers[1] = W.offer("breakout", war)
    war.offers[1].level, war.bc = 2, { 10, 21, 22 }
    coopWarTake1Button()
    net.seats[2].ready = true
    coopRoomStartButton()
    if not check(player.gameState == 0 and type(player.gsSeats) == "table", where .. ": the battle starts") then return errors() end
    local one, two = player.gsSeats["1"], player.gsSeats["2"]
    check(one and two and one.unit == hostUnit and two.unit == annUnit, where .. ": both doctrines in it")
    if not (one and two) then return errors() end
    local n1, n2 = 0, 0
    for _ in pairs(one.war.doctrine.has) do n1 = n1 + 1 end
    for _ in pairs(two.war.doctrine.has) do n2 = n2 + 1 end
    check(n1 == #hostSteps and n2 == #steps(annUnit), ("%s: every step of both came along: %d/%d %d/%d"):format(where, n1, #hostSteps, n2, #steps(annUnit)))
    -- HARD LESSON: whose own last mission was lost digs in, his teammate doesn't
    local function dug(seat)
        local n = 0
        for _, t in ipairs(mine(seat)) do
            for _, d in ipairs(player.deco) do if d.name == "shellScrape" and math.abs(d.x - t.x) < 40 and math.abs(d.y - t.y) < 40 then n = n + 1 break end end
        end
        return n
    end
    if two.war.doctrine.has["HARD LESSON"] and one.war.doctrine.has["HARD LESSON"] then
        local holes = 0 -- (all there are: the men of both stand side by side)
        for _, d in ipairs(player.deco) do if d.name == "shellScrape" then holes = holes + 1 end end
        check(dug(2) == #mine(2) and holes == #mine(2), ("%s: HARD LESSON for Ann's men, %d of %d, and none for the host's: %d holes"):format(where, dug(2), #mine(2), holes))
    else check(false, where .. ": both know HARD LESSON") end
    -- each asks his own map
    local only1, only2
    for _, n in ipairs(Doc.map(hostUnit).nodes) do if n.own and n.kind ~= "trait" and hostUnit ~= annUnit and two.war.doctrine.has[n.name] == nil and one.war.doctrine.has[n.name] then only1 = n.name break end end
    for _, n in ipairs(Doc.map(annUnit).nodes) do if n.own and n.kind ~= "trait" and one.war.doctrine.has[n.name] == nil and two.war.doctrine.has[n.name] then only2 = n.name break end end
    local function knows(seat, name) return Co.with(seat, W.knows, name) end
    check(only1 and only2 and knows(1, only1) and not knows(2, only1) and knows(2, only2) and not knows(1, only2) and W.knows(only2),
        ("%s: each knows his own (%s, %s)"):format(where, tostring(only1), tostring(only2)))
    local function keep()
        for _, t in ipairs(mine()) do t.health, t.onFire, t.retreating, t.panic = t.maxHealth, 0, 0, 0 end
        showFaces = 1
    end
    local function run(seconds) for _ = 1, seconds do keep() frames(60) if player.gameState ~= 0 then break end end end
    local function settle() if FULL then run(2) else keep() frames(8) end end -- (after an action)
    run(FULL and 8 or 2)
    errors()
    do -- SQUAD LEADER: my officer leads her men too, though she hasn't learned it
        local me, hers = mine(1)[1], mine(2)[1]
        if me and hers then
            local spec, had, hx, hy = me.spec, two.war.doctrine.has, hers.x, hers.y
            two.war.doctrine.has, me.spec = {}, "officer" -- (no steps at all: with all of them her man may be at the most anyway)
            local function led(gap)
                hers.x, hers.y = me.x + gap, me.y
                Co.turns(function(own) Doc.second(own) end)
                for _, b in ipairs(hers.buff or {}) do if b.buffType == "gsDoctrine" then return tonumber(b.skillBonus) or 0 end end
                return 0
            end
            local near, away = led(80), led(900)
            check(near > away, where .. ": my officer leads her man beside him: " .. near .. ", far off " .. away)
            me.spec, two.war.doctrine.has, hers.x, hers.y = spec, had, hx, hy
        end
    end
    do -- the command abilities she took along (coop_bring.lua): hers in front in her own row, nobody else's
        local b = player.coopBrought and player.coopBrought["2"]
        local raw = player.skill
        if check(b and #b.skill == 3 and not player.coopBrought["1"], where .. ": her three came along") then
            local s, B = b.skill, M.bring
            local close = B.open(2)
            check(#player.skill == #raw + 3 and player.skill[1] == s[1] and player.skill[4] == raw[1], where .. ": hers first, then the war's")
            close()
            check(player.skill == raw and #raw == 12, where .. ": and out again")
            B.open(1)()
            check(player.skill == raw, where .. ": the war's own player has his alone")
            local man = mine(2)[1]
            local function press(n)
                keep()
                squad.onClientMessage(2, { t = "hud", label = "playerSkill_" .. n, x = 900, y = 690, cx = math.max(0, man.x - 400), cy = 0, menu = 0, ids = {}, keys = {} })
                frames(2)
            end
            local was = {}
            for i, k in ipairs(raw) do was[i] = k.timer end
            press(1)
            check(s[1].gsWait and s[1].timer == s[1].gsWait * G.waits.STEP and s[1].gsWait <= 3, where .. ": her Storch flies, and has its number: " .. tostring(s[1].gsWait))
            press(2)
            check(squad.promptOf(2) > 0 and s[2].timer == 0, where .. ": her shell waits for its spot: " .. squad.promptOf(2))
            playerSkillNbr = 7 -- (the host is aiming one of his own meanwhile)
            keep()
            squad.onClientMessage(2, { t = "move", x = man.x + 700, y = 300, ids = {}, keys = {} })
            frames(2)
            check(playerSkillNbr == 7, where .. ": his own aim stays: " .. tostring(playerSkillNbr))
            playerSkillNbr = 0
            check(squad.promptOf(2) == 0 and s[2].gsWait, where .. ": it is fired, and has its number: " .. tostring(s[2].gsWait))
            local before = s[3].gsWait
            press(3)
            check(before and s[3].gsWait == before, where .. ": one that isn't back does nothing: " .. tostring(before))
            local same = true
            for i, k in ipairs(raw) do same = same and k.timer == was[i] end
            check(same, where .. ": none of the war's own is used up")
        end
    end
    for seat = 1, 2 do -- an engineer keeps a gun better than the shotgun (German Side's script_warGuns.lua), a teammate's too
        local d = mine(seat)[1]
        if d and germanSide.war.UNIT[seat == 1 and hostUnit or annUnit].roles.engy then
            local spec, gun, id, mines = d.spec, d.weapon.tag, specID, d.mineDetectRange
            for _, tag in ipairs({ "mp40", "g43", "stg44", "vg15" }) do
                d.spec, specID = "", d.id
                weaponCreator(d.weapon, tag)
                specClick("engy")
                check(d.spec == "engy" and d.weapon.tag == tag, ("%s: player %d's engineer had a %s and has a %s"):format(where, seat, tag, d.weapon.tag))
            end
            d.spec, specID, d.mineDetectRange = spec, id, mines
            weaponCreator(d.weapon, gun)
        end
    end
    do -- the steps for "everybody" reach her man beside mine, once, and not one far off
        local K = germanSide.doctrineKit
        local function lift(d, key, field)
            for _, b in ipairs(d.buff or {}) do if b.buffType == key and b.buffTimer > 0 then return tonumber(b[field]) or 0 end end
            return 0
        end
        local STEPS = {
            wehr = { "SIDE BY SIDE", "beside the tank", "damageResist", 20 }, jager = { "PATHFINDERS", "pathfinders", "moveBonus", 25 },
            feld = { "WALL OF COATS", "wall of coats", "damageResist", 25 }, luft = { "STEADY MEN", "steady men", "skillBonus", 1 },
            vg = { nil, "hurrah", "moveBonus", 33 },
        }
        local s, me, hers = STEPS[hostUnit], mine(1)[1], mine(2)[1]
        if s and me and hers then
            local hx, hy, spec, nearTank = hers.x, hers.y, one.m.hurrah, K.nearTank
            local function measure(gap)
                hers.x, hers.y, hers.buff = me.x + gap, me.y, {}
                me.gsStill, me.gsAtX, me.gsAtY = 9, me.x, me.y
                if hostUnit == "wehr" then K.nearTank = function(d) return math.abs(d.x - me.x) < 100 and {} or nil end end -- (a tank where he stands)
                if hostUnit == "vg" then one.m.hurrah = player.missionTime + 5 end
                Co.with(1, function() Doc.second(W.ctx.m) end)
                return lift(hers, s[2], s[3])
            end
            if s[1] then check(knows(1, s[1]), where .. ": " .. s[1] .. " is learned") end
            local near = measure(-60)
            check(near >= s[4], where .. ": " .. s[2] .. " reaches her man: " .. near)
            if s[1] then
                check(measure(-1500) == 0, where .. ": " .. s[2] .. ": not far off")
                local unit, notes, doctrine = two.unit, two.m, two.war.doctrine
                two.unit, two.m, two.war.doctrine = hostUnit, {}, { earned = 999, has = { [s[1]] = true }, raised = true } -- (a new m: Co's context is made anew)
                check(measure(-60) == 0, where .. ": " .. s[2] .. ": not twice, if she has it herself")
                two.unit, two.m, two.war.doctrine = unit, notes, doctrine
            end
            measure(-60)
            germanSide.coopWar.homeward(hers)
            check(lift(hers, s[2], s[3]) == 0, where .. ": " .. s[2] .. " stays on the field")
            hers.x, hers.y, one.m.hurrah, K.nearTank, hers.buff = hx, hy, spec, nearTank, {}
        end
    end
    -- every action, by both (the teammate's click as the host carries it out)
    local pressed = {}
    for _, seat in ipairs({ 1, 2 }) do
        local count = Co.with(seat, function() return #Doc.actions() end)
        pressed[seat] = count
        for i = 1, count do
            if player.gameState ~= 0 then break end
            keep()
            squad.acting = seat
            local ok, err = pcall(_G["gsDoctrineAct" .. i .. "Button"])
            squad.acting = nil
            check(ok, ("%s: player %d's action %d: %s"):format(where, seat, i, tostring(err)))
            settle()
            -- one that waits for a spot on the map: his click, a little ahead of his men
            local man = mine(seat)[1]
            if man and player.gsSeats and player.gsSeats[tostring(seat)] then
                local ok2, err2 = pcall(Co.with, seat, function() if W.ctx.m.aim then Doc.placed(man.x + 250, man.y) end end)
                check(ok2, ("%s: player %d's action %d, the spot: %s"):format(where, seat, i, tostring(err2)))
            end
            settle()
        end
    end
    check(pressed[1] == Co.with(1, function() return #Doc.actions() end) or player.gameState ~= 0, where .. ": the buttons are still his")
    run(FULL and 30 or 4)
    errors()
    -- the HQ tent: each calls from their own window, a man of their own inside
    local tent
    for _, x in ipairs(player.buildings) do if x.name == "tent" then tent = x end end
    if tent and player.gameState == 0 then
        tents = tents + 1
        local function inside(man)
            for i = #T(), 1, -1 do if T()[i].faction == "axis" then table.remove(T(), i) end end
            man.x, man.y, man.targetx, man.targety, man.callID, man.pinned = tent.x, tent.y, tent.x, tent.y, 0, 0
        end
        local function click(msg)
            msg.cx, msg.cy, msg.menu, msg.ids, msg.keys = math.max(0, tent.x - 640), 0, 0, msg.ids or {}, {}
            squad.onClientMessage(2, msg)
            keep()
            frames(3)
        end
        local function last(seat) return #Co.with(seat, G.hqCalls.list) end
        local n = last(2)
        local hers = mine(2)[1]
        if hers then
            -- one that needs no spot (the last of the list), then one that does (the first)
            inside(hers)
            click({ t = "hud", label = "gsHqCall" .. n, x = 640, y = 300 })
            check((tonumber(hers.callID) or 0) > 0 and hers.gsHqCall, where .. ": Ann's man is on the line: " .. tostring(hers.callID))
            inside(hers)
            hers.gsHqCall = nil
            click({ t = "cancel" }) -- (an action of hers above may still wait for its spot)
            local heard, waited = #sent, Co.with(2, G.hqCalls.wait, 1)
            click({ t = "hud", label = "gsHqCall1", x = 640, y = 300 })
            click({ t = "move", x = tent.x + 500, y = 300, ids = { hers.id } })
            -- (looked at now: the game here has none of qm.toml's patches, so one that gets through never reaches G.radioCall, and is only gone.
            -- Found 2026-12-28, when the dice fell differently. What the patch does is done by hand below)
            check((tonumber(hers.callID) or 0) > 0 and hers.gsHqCall ~= nil or (tonumber(waited) or 0) > 0
                or (tonumber(Co.with(2, G.hqCalls.wait, 1)) or 0) > 0, where -- (through already, and counting down)
 .. ": and calls onto the spot she clicked: " .. (function()
                local out = {}
                for i = heard + 1, #sent do if sent[i].msg.t == "say" or sent[i].msg.t == "prompt" then out[#out + 1] = sent[i].msg.t .. " " .. tostring(sent[i].msg.text or sent[i].msg.p) end end
                return table.concat(out, "; ") .. " / wait " .. Co.with(2, G.hqCalls.wait, 1) .. ", call " .. tostring(hers.callID)
            end)())
            if hers.gsHqCall and (tonumber(hers.callID) or 0) > 0 then
                Co.with(2, G.radioCall, hers) -- (as in the game: it happens in soldierAI, which is his player's turn)
                hers.callID = 0
                local at = tonumber(Co.with(2, G.hqCalls.wait, 1)) or 0
                check(at > 0 or Co.with(2, W.knows, "SECOND TELEPHONE"), where .. ": it is through, and hers counts down: " .. at)
            end
            run(2)
        end
        local me = mine(1)[1]
        if me then
            inside(me)
            mousePrompt, mousePrompter, mousePromptLock = 0, 0, 0 -- (an action of mine above may still wait for its spot)
            n = last(1)
            local ok, err = pcall(Co.with, 1, function()
                local got = G.hqCalls.call(n, tent)
                local man, why = G.hqCalls.state(tent)
                return tostring(got) .. ", " .. tostring(why) .. ", wait " .. G.hqCalls.wait(n)
            end)
            check(ok and (tonumber(me.callID) or 0) > 0, where .. ": and so does mine: " .. tostring(err))
        end
        run(FULL and 20 or 2)
        errors()
    end
    -- won
    player.landed = 1
    for _ = 1, 20 do
        for _, t in ipairs(mine()) do t.x, t.targetx, t.stealth = player.endLine + 150, player.endLine + 150, t.stealth end
        run(1)
        if player.gameState ~= 0 then break end
    end
    check(player.gameState ~= 0 and menuPage == 4, where .. ": won, page " .. tostring(menuPage))
    local told
    for _, s in ipairs(sent) do if s.seat == 2 and s.msg.t == "front" then told = s.msg end end
    -- (a won breakout: 5 as a rule, none with WRONG ROAD after an HQ was taken)
    check(told and type(told.outcome) == "table" and told.outcome.move >= 0 and told.outcome.move < 14,where .. ": Ann is told how far her front moves: " .. tostring(told and told.outcome and told.outcome.move))
    check(player.gsSeats == nil and player.coopBrought == nil, where .. ": nothing of the battle's doctrines and abilities is left")
    check(player.gsWar.day == 101 and player.gsWar.front >= 60 and player.gsWar.front < 74 and player.gsWar.doctrine.has[hostSteps[1]], where .. ": my war moved, my steps stay: day " .. tostring(player.gsWar.day) .. ", front " .. tostring(player.gsWar.front))
    menu_backButton()
    menus()
    local worn = 0
    for _, d in ipairs(player.deployedTroops) do
        for _, f in ipairs(type(d.buff) == "table" and d.buff or {}) do if f.buffType == "gsDoctrine" then worn = worn + 1 end end
    end
    check(worn == 0, where .. ": no man goes home wearing the battle's bonus (" .. worn .. ")")
    local ann
    for _, s in ipairs(sent) do if s.seat == 2 and s.msg.t == "results" then ann = s.msg.soldiers[1].soldier end end
    for _, f in ipairs(ann and type(ann.buff) == "table" and ann.buff or {}) do check(f.buffType ~= "gsDoctrine", where .. ": nor do Ann's") end
    errors()
    say(("  %s: %d and %d actions"):format(where, pressed[1], pressed[2]))
end

local first, last = tonumber(os.getenv("FIRST")) or 1, tonumber(os.getenv("LAST")) or #UNITS
for i = first, last do battle(UNITS[i], UNITS[i % #UNITS + 1]) end
errors()
say("  battles with an HQ tent: " .. tents)
check(last < #UNITS or first > 1 or tents > 0, "a tent turned up somewhere")
finish()
