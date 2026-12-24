-- Who do the Germans aim at once the host's whole squad is down? (owner, 2026-12-22: "germans just having
-- issues with targetting some times, specially when the host's entire squad dies"). The real game code
-- plays a campaign battle headless as the host, with Ann's four among the Germans; the host's four stand
-- (CASE=alive), are dead (dead) or lie wounded (down). Every half second, for each German who could see
-- one of Ann's men within reach: is he aiming at somebody who stands, at somebody who doesn't, or at nobody?
--   CASE (also "away": the host's four alive, far from the fight), SECTOR (3), SEED, SECONDS (40), VERBOSE=1, TRACE=1
-- What it found: a teammate's soldier with id 0, the game's "no target" (coop_campaign.lua, goodId).
local MOD = os.getenv("COOP_DIR")
local VANILLA = os.getenv("MNB_VANILLA_DIR") or (MOD .. "/../../../game-versions/current")
local HEADLESS = os.getenv("MNB_HEADLESS") or (MOD .. "/../../workspace/mnb-tools/tools/vcBot/headless.lua")
local say = print
local fails, passes = 0, 0
local function check(c, w) if c then passes = passes + 1 else fails = fails + 1 say("FAIL: " .. w) end end
local function finish()
    say(("%d passed, %d failed"):format(passes, fails))
    os.exit(fails == 0 and 0 or 1)
end
local function env(name, default) return tonumber(os.getenv(name)) or default end
local CASE = os.getenv("CASE") or "dead"

local chunk = loadfile(HEADLESS)
if not chunk then
    say("aimtest skipped: no " .. HEADLESS)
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
local clock = 1000
love.timer.getTime = function() return clock end
local DT = 1 / 60
love.math.setRandomSeed(env("SEED", 7))
assert(loadstring(H.readFile(VANILLA .. "/main.lua"), "@main.lua"))()
for k, v in pairs(_G) do
    if type(k) == "string" and k:match("^steam") and type(v) == "function" then _G[k] = function() end end
end
local M = require("includes/mods/mnb_coop/mnb_coop_main")
local net, campaign, lobby = M.net, M.campaign, M.lobby
M.steam.init = function() end
love.load()
local function frames(n) for _ = 1, n do clock = clock + DT love.update(DT) end end
frames(20)

for _, get in ipairs({ "getPage", "getHubPage", "getRoomPage" }) do lobby[get]() end
net.role, net.mySeat = "host", 1
net.seats = { { name = "Host", steamId = "111" }, { name = "Ann", steamId = "222", ping = 50 } }
net.update = function() end
for _, f in ipairs({ "broadcastRaw", "broadcastLoose", "sendRawTo", "sendTo" }) do net[f] = function() end end
menuPage = lobby.getPage()
coopCampaignButton()
local soldiers = {}
for k = 1, 4 do
    local s = {}
    createAlliedSoldier(s)
    s.perks, s.coopUid = { 3 }, "ann" .. k
    soldiers[k] = { pos = campaign.PRIORITY[k], soldier = s }
end
campaign.onClientMessage(2, { t = "roster", soldiers = soldiers })
for s = 1, env("SECTOR", 3) - 1 do M.ops.record(campaign.profile, s, 2) end
lobby.sector, lobby.diffPick = env("SECTOR", 3), 2
coopDeployButton()
net.seats[2].ready = true
coopRoomStartButton()
check(player.gameState == 0, "the battle starts")
frames(60)
for _ = 1, 100 do if player.landed ~= 1 then frames(60) end end -- (Omaha: the boats)
check(player.landed == 1, "ashore")

local mine, hers = {}, {}
for _, t in ipairs(player.deployedTroops) do
    if t.playerControlled == 1 then
        local list = M.squad.ownerOf(t) == 2 and hers or mine
        list[#list + 1] = t
    end
end
check(#mine == 4 and #hers == 4, "four each (" .. #mine .. ", " .. #hers .. ")")
local ids, badIds = {}, 0
for _, t in ipairs(player.deployedTroops) do
    if not t.id or t.id < 1 or ids[t.id] then badIds = badIds + 1 end
    ids[t.id or 0] = true
end
check(badIds == 0, "everyone on the field has an id of his own, never 0 (the game's \"no target\"): " .. badIds .. " without")
local big = createAlliedSoldier
do
    local s = {}
    big(s)
    s.id = 9876543210
    check(campaign.sanitize(s).id == 9876543210, "an id past a billion comes through from a teammate as it is")
    for _, bad in ipairs({ 0, -5, 1.5, 1e12, "x" }) do
        s.id = bad
        local id = campaign.sanitize(s).id
        check(id >= 1 and id <= 9999999999 and id == math.floor(id), "a bad id becomes a good one")
    end
end
-- both squads go in where the Germans are thickest
local axis = {}
for _, t in ipairs(player.deployedTroops) do if t.faction == "axis" and t.health > 10 and t.x < 9000 then axis[#axis + 1] = t end end
table.sort(axis, function(a, b) return a.x < b.x end)
local mid = axis[math.ceil(#axis / 3)]
check(mid ~= nil, "there are Germans on the field")
if not mid then finish() end
local function put(list, x)
    for k, t in ipairs(list) do
        t.x, t.y = x, 90 + k * 110
        t.targetx, t.targety = t.x, t.y
        t.maxHealth, t.health = 6000, 6000
    end
end
put(mine, mid.x - 500)
put(hers, mid.x - 620)
frames(60 * 8) -- (the fight is on, the Germans have their targets)
local target = {}
for _, t in ipairs(mine) do target[t.id] = true end
local onHost = 0
for _, g in ipairs(axis) do if g.vehicleTarget == 0 and target[g.targetPointer] then onHost = onHost + 1 end end
if CASE == "away" then -- (as many targets as in "dead", but nobody died)
    for k, t in ipairs(mine) do
        t.x, t.y = 400, 90 + k * 110
        t.targetx, t.targety = t.x, t.y
    end
elseif CASE ~= "alive" then
    for _, t in ipairs(mine) do
        t.health = CASE == "down" and 5 or 0
        t.dead = CASE == "down" and 0 or 1
    end
end

local count = { standing = 0, fallen = 0, nobody = 0, busy = 0 }
local shots = { standing = 0, fallen = 0 }
-- a German with a fair target who has done nothing for STUCK seconds (no shot, blow, throw, reload or step)
local STUCK, stuck, chances, stuckWhy, fairSince = 6, 0, 0, {}, {}
acted = {}
local fire = weaponFiring
function weaponFiring(i)
    local g = player.deployedTroops[i]
    local at = g and g.faction == "axis" and player.deployedTroops[convertedId(g.targetPointer)]
    if g then acted[g] = clock end
    if at then
        local k = at.health > 10 and at.dead == 0 and "standing" or "fallen"
        shots[k] = shots[k] + 1
    end
    return fire(i)
end
-- TRACE=1: the calls a stuck German makes when he thinks, and how it leaves him
local calls, tracing, traces, traced = {}, nil, {}, 0
if os.getenv("TRACE") then
    for _, name in ipairs({ "infantryVsInfantry", "combatDecision", "infantryVsVehicle", "axisAI2", "axisAI", "tacticalReposition", "gotoClosestCover", "convertedId",
        "weaponFiring", "observerSpot", "los2", "friendliesCloseToTarget", "adjustedDetect", "enemyCqc", "cqc", "visibleVehicle", "unstealth", "shrekBoxReload",
        "normalizeMorale", "stepInTree", "readyPanzerfaust", "smokeOut" }) do
        local orig = _G[name]
        if type(orig) == "function" then
            _G[name] = function(...)
                local a, b, c = orig(...)
                if tracing then
                    local r = type(a) ~= "table" and a ~= nil and "=" .. tostring(a) or ""
                    local whom = select(2, ...)
                    if name == "los2" then r = r .. "[" .. (M.squad.ownerOf(whom) or "npc") .. " hp" .. math.floor(whom.health) .. " " .. math.floor(distanceCheck2(...)) .. "px]" end
                    calls[#calls + 1] = name .. r .. "{" .. tracing.state .. "," .. tostring(tracing.targetPointer == 0 and 0 or tracing.targetPointer % 1000) .. "}"
                end
                return a, b, c
            end
        end
    end
    local think = soldierAI
    function soldierAI(g, i)
        if g.faction ~= "axis" or not fairSince[g] or clock - math.max(acted[g] or 0, fairSince[g]) <= STUCK then return think(g, i) end
        tracing, calls = g, {}
        local before = g.state .. "/" .. g.aim .. "/" .. (g.targetPointer == 0 and 0 or 1)
        think(g, i)
        tracing = nil
        local t = before .. " > " .. table.concat(calls, " "):gsub("{idle,0}", ""):sub(1, 900) .. (" > %s/%s/%s cover %.0f"):format(g.state, g.aim, g.targetPointer == 0 and 0 or 1, g.seeksCover)
        traced = traced + 1
        if traced <= 7 then say("    TRACE " .. t) end
    end
end
local states, longest, since = {}, 0, {}
for f = 1, env("SECONDS", 40) * 60 do
    frames(1)
    for _, t in ipairs(hers) do if t.health > 10 then t.health, t.morale = 6000, 100 end end
    if CASE == "down" then for _, t in ipairs(mine) do if t.dead == 0 then t.health = 5 end end end
    if CASE == "alive" then for _, t in ipairs(mine) do t.health, t.morale = 6000, 100 end end
    for _, g in ipairs(player.deployedTroops) do
        if g.faction == "axis" then
            local s = tostring(g.state)
            if g.moving == 1 or s:find("attack") or s:find("reload") or s:find("throw") or s:find("jam") or s:find("[fF]ire") or (g.flaming or 0) > 0 then acted[g] = clock end
        end
    end
    if f % 30 == 0 then
        for _, g in ipairs(player.deployedTroops) do
            if g.faction == "axis" and g.health > 10 and g.dead == 0 and g.onFire <= 0 and g.pinned == 0 and g.retreating <= 0 then
                local reach = (bcDetectBonus(g) + adjustedDetect(g)) / (player.bcModNight > 0 and 2 or 1)
                local fair, near
                for _, t in ipairs(player.deployedTroops) do
                    if t.faction == "allied" and t.playerControlled == 1 and t.health > 10 and t.dead == 0 and t.stealth <= 0 then
                        local d = distanceCheck2(g, t)
                        if (d < reach or t.flagged > 0 and d < 1280) and (t.state ~= "pinCover" or d < 200) and (not near or d < near) and friendliesCloseToTarget(t) <= 0
                            and los2(g, t) then fair, near = t, d end
                    end
                end
                if fair then
                    chances = chances + 1
                    fairSince[g] = fairSince[g] or clock
                    if clock - math.max(acted[g] or 0, fairSince[g]) > STUCK then
                        stuck = stuck + 1
                        local at = g.vehicleTarget == 0 and player.deployedTroops[convertedId(g.targetPointer)]
                        local why = ("%s/%s, %s, aim %s, target %s (at %s), stealth %s, observing %s, seeks cover %s, timer %.0f, rof %s, #%d"):format(tostring(g.tag), tostring(g.spec), tostring(g.state),
                            tostring(g.aim), g.targetPointer == 0 and "none" or at and (at.health > 10 and "standing" or "fallen") or "GONE", tostring(at and at.state),
                            tostring(hasBuffByTag("stealth", g)), tostring(g.observing), tostring(g.seeksCover), g.actionTimer, tostring(g.currentROF), g.id % 1000)
                        stuckWhy[why] = (stuckWhy[why] or 0) + 1
                    end
                else
                    fairSince[g] = nil
                end
            end
        end
        for _, g in ipairs(player.deployedTroops) do
            if g.faction == "axis" and g.health > 10 and g.dead == 0 and g.onFire <= 0 and g.pinned == 0 and g.retreating <= 0 then
                local sees = false
                for _, t in ipairs(hers) do
                    if not sees and distanceCheck2(g, t) < 900 and los2(g, t) then sees = true end
                end
                local at = g.targetPointer > 0 and g.vehicleTarget == 0 and player.deployedTroops[convertedId(g.targetPointer)] or nil
                if sees then
                    local k = not at and (g.moving == 1 and "busy" or "nobody") or at.health > 10 and at.dead == 0 and "standing" or "fallen"
                    if at == nil and tostring(g.state):find("reload") then k = "busy" end
                    count[k] = count[k] + 1
                    if k == "nobody" then
                        -- what the game's own rule (ai.lua:6964) says about the nearest of hers he sees
                        local best, d
                        for _, t in ipairs(hers) do
                            local dt = distanceCheck2(g, t)
                            if (not d or dt < d) and los2(g, t) then best, d = t, dt end
                        end
                        local reach = bcDetectBonus(g) + adjustedDetect(g)
                        local rule = d >= reach and best.flagged <= 0 and "too far and not spotted" or friendliesCloseToTarget(best) > 0 and "a German beside him"
                            or best.state == "pinCover" and d >= 200 and "in cover" or best.stealth > 50 and "hidden" or "A FAIR TARGET"
                        local why = ("%s; %s, spec %s, stop %s, seeks cover %s, confused %s, ammo %s, jammed %s, cycled %s, moving %s, night %s, spotted %s, he is %s, stealth %d, d/reach %.1f"):format(rule,
                            tostring(g.state), tostring(g.spec), g.temporaryStop > 0 and "on" or "0", tostring((g.seeksCover or 0) > 0), tostring((g.confused or 0) > 0),
                            g.weapon.ammo > 0 and "yes" or "NO", tostring(g.weapon.jammed), tostring(g.weapon.cycled), tostring(g.moving), tostring(player.bcModNight),
                            tostring(best.flagged > 0), tostring(best.state), best.stealth, math.floor(d / reach * 5) / 5)
                        states[why] = (states[why] or 0) + 1
                    end
                end
                if at and (at.health <= 10 or at.dead ~= 0) then
                    since[g] = since[g] or f
                    longest = math.max(longest, (f - since[g]) / 60)
                else
                    since[g] = nil
                end
            end
        end
    end
end
local all = math.max(1, count.standing + count.fallen + count.nobody + count.busy)
say(("%s, sector %d, seed %d: %d Germans had a host's man in their sights at the start; of those who can see Ann's men, aiming at someone standing %.0f%%, at someone fallen %.0f%%, at nobody %.0f%%, moving or reloading %.0f%% (%d looks)")
    :format(CASE, env("SECTOR", 3), env("SEED", 7), onHost, count.standing / all * 100, count.fallen / all * 100, count.nobody / all * 100, count.busy / all * 100, all))
say(("  shots at the standing %d, at the fallen %d; longest on a fallen man %.0f s"):format(shots.standing, shots.fallen, longest))
if os.getenv("VERBOSE") then
    local names = {}
    for k in pairs(stuckWhy) do names[#names + 1] = k end
    table.sort(names, function(a, b) return stuckWhy[a] > stuckWhy[b] end)
    for i = 1, math.min(5, #names) do say(("    %4d  %s"):format(stuckWhy[names[i]], names[i])) end
end
say(("  STUCK: %d of %d looks at Germans with a fair target (%.0f%%)"):format(stuck, chances, stuck / math.max(1, chances) * 100))
check(shots.standing > 0, "the Germans shoot")
check(stuck <= chances * 0.1, "a German with a fair target doesn't stand idle")
-- a man who came with id 0 (a battle from before the fix) gets one of his own as the battle runs
hers[1].id = 0
frames(2)
check(hers[1].id >= 1, "a man with id 0 in a battle under way is mended (" .. tostring(hers[1].id) .. ")")
finish()
