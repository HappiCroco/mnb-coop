-- Co-op Mazocore, step 1 (2026-12-21): game 1.0's Mazocore run played headless by the host with the
-- co-op battle sync, every packet written down and played into a teammate's copy, like ../synctest.
-- Measured: the world recentring (worldOrigin.lua shifts everything 4200 px left as the squad
-- advances; DESIGN.md "Co-op Mazocore"), the terrain built ahead and dropped behind, the bandwidth.
-- Positions are compared in world x (x + the shift so far). Needs a 1.0 game in MNB_VANILLA_DIR.
--   SEED, SECONDS (of run, default 105, with FULL=1 240), RTT (ms, default 150), VERBOSE=1 names jumps and misplaced units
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

local chunk = loadfile(HEADLESS)
if not chunk then
    say("mazocoretest skipped: no " .. HEADLESS)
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

local realTime, clock = love.timer.getTime, 1000
love.timer.getTime = function() return clock end
local DT = 1 / 60

love.math.setRandomSeed(env("SEED", 7))
assert(loadstring(H.readFile(VANILLA .. "/main.lua"), "@main.lua"))()
if type(Mazocore) ~= "table" then
    say("mazocoretest skipped: no Mazocore in this game (needs game 1.0)")
    return finish()
end
for k, v in pairs(_G) do
    if type(k) == "string" and k:match("^steam") and type(v) == "function" then _G[k] = function() end end
end
local M = require("includes/mods/mnb_coop/mnb_coop_main")
local net, campaign, battle = M.net, M.campaign, M.battle
local codec = require("includes/mods/mnb_coop/coop_codec")
M.steam.init = function() end
love.load()
-- (errors the mod catches and prints, counted)
local caught = {}
local quiet = print
print = function(...)
    local first = tostring((...))
    if first:match("^%[mnb_coop%]") then caught[#caught + 1] = first end
    return quiet(...)
end
local function frames(n) for _ = 1, n do clock = clock + DT love.update(DT) end end
frames(20)

-- ---------------------------------------------------------------- the host's run
net.role, net.mySeat = "host", 1
net.seats = { { name = "Host", steamId = "111" }, { name = "Ann", steamId = "222", ping = env("RTT", 150) } }
net.update = function() end
local wire = {}
net.broadcastRaw = function(data) wire[#wire + 1] = { t = clock, data = data } end
net.broadcastLoose = function(data) wire[#wire + 1] = { t = clock, data = data, loose = true } end
net.sendRawTo = function(_, data) wire[#wire + 1] = { t = clock, data = data } end
net.sendTo = function() end

local okStart, errStart = pcall(Mazocore.start, false)
check(okStart and player.mazocore and player.gameState == 0, "a fresh Mazocore run starts (" .. tostring(errStart) .. ")")
if not okStart then return finish() end
local m = player.mazocore
-- the boat's intro, clicked through (the game's bgSlide: the landing craft heads for the beach)
frames(30)
bgSlide()

-- the run: the squad pushes east and stays alive; the landing plays out first
local truth, first = {}, clock
local shifts, lastOffset = {}, m.offset or 0
local LISTS = { "deployedTroops", "deployedVehicles" }
local function note()
    local at = {}
    for _, name in ipairs(LISTS) do
        for _, t in ipairs(player[name]) do
            if t.id then at[t.id] = { x = t.x, y = t.y, health = t.health } end
        end
    end
    truth[#truth + 1] = { t = clock, at = at, offset = player.mazocore and player.mazocore.offset or 0 }
end
local total = math.floor(env("SECONDS", os.getenv("FULL") and 240 or 105) / DT) -- (the first recentring comes at 97 s)
local work = realTime()
local hostErrors = 0
for f = 1, total do
    local p = player
    for i = 1, 6 do
        local s = p.deployedTroops[i]
        if s and s.health and s.dead == 0 then
            s.maxHealth, s.health = 5000, math.max(s.health, 4000)
            s.morale = 100
            if f % 120 == 1 then s.targetx, s.targety = s.x + 900, 200 + i * 60 end
        end
    end
    local ok, err = pcall(frames, 1)
    if not ok then
        hostErrors = hostErrors + 1
        if hostErrors <= 3 then say("host error: " .. tostring(err):sub(1, 200)) end
    end
    if player.mazocore and (player.mazocore.offset or 0) ~= lastOffset then
        shifts[#shifts + 1] = { f = f, by = (player.mazocore.offset or 0) - lastOffset }
        lastOffset = player.mazocore.offset or 0
    end
    note()
    if player.gameState ~= 0 then break end
end
-- the run stands still for the end: everything sent has time to arrive
local game = runTime0
runTime0 = function() end
for _ = 1, 150 do
    frames(1)
    note()
end
runTime0 = game
local hostEnd = player
local snapCount, bytes, loose, looseBytes, biggest = 0, 0, 0, 0, 0
for i, p in ipairs(wire) do
    if p.loose then loose, looseBytes = loose + 1, looseBytes + #p.data
    else
        snapCount, bytes = snapCount + 1, bytes + #p.data
        if i > 1 then biggest = math.max(biggest, #p.data) end
    end
end
local secs = #truth * DT
say(("host: %.0f s of Mazocore in %.0f s, landed %s, %.2f mi (distance %.0f), %d recentrings, %d troops at the end"):format(secs,
    realTime() - work, tostring(hostEnd.landed), (m.distance or 0) / 10000, m.distance or 0, #shifts, #hostEnd.deployedTroops))
say(("      ordered %.1f KB/s (%d packets, first %.0f KB, biggest after it %.0f KB), loose %.1f KB/s"):format(
    (bytes - #wire[1].data) / 1024 / secs, snapCount, #wire[1].data / 1024, biggest / 1024, looseBytes / 1024 / secs))
for i, s in ipairs(shifts) do if i <= 5 then say(("      recentred at %.1f s by %d px"):format(s.f * DT, s.by)) end end
check(hostErrors == 0, "the host's run has no errors (" .. hostErrors .. ")")
check(#shifts > 0, "the run gets far enough to recentre the world (else the test says little about it)")

-- ---------------------------------------------------------------- the teammate
local rtt = env("RTT", 150)
local packets = {}
for i, p in ipairs(wire) do packets[i] = { at = p.t + rtt / 2000, data = p.data, i = i } end
net.isOn = function(_, default) return default end
net.pings = function() return { { avg = rtt, last = rtt } } end
love.math.setRandomSeed(5)
player = { gameState = 1, deployedTroops = {}, option_maxParticles = 1 }
battle._test.setHost(nil)
campaign.active, campaign.classic.active = false, false
net.role, net.mySeat = "client", 2
net.sendToHost = function() end
clock = first
local nextOne, before = 1, {}
local off, jumps, bigJumps, clientErrors = {}, 0, 0, 0
local aroundShift = {}
camera = { shifts = 0, wrong = 0 }
for f = 1, #truth + 240 do
    clock = clock + DT
    while packets[nextOne] and packets[nextOne].at <= clock do
        local ok, err = pcall(net.onHostMessage, codec.decode(packets[nextOne].data, codec.HOST_LIMITS))
        if not ok then clientErrors = clientErrors + 1 if clientErrors <= 3 then say("teammate error: " .. tostring(err):sub(1, 200)) end end
        nextOne = nextOne + 1
    end
    if battle.viewing then
        local ok, err = pcall(love.update, DT)
        if not ok then clientErrors = clientErrors + 1 if clientErrors <= 3 then say("teammate frame error: " .. tostring(err):sub(1, 200)) end end
        -- (updates are put in during the frame: the world's shift is read after it)
        -- the teammate's camera goes with the world when it recentres
        local worldOff = type(player.mazocore) == "table" and player.mazocore.offset
        if worldOff and camera.off and worldOff ~= camera.off then
            camera.shifts = camera.shifts + 1
            if math.abs((player.screenx - camera.x) + (worldOff - camera.off)) > 1 then camera.wrong = camera.wrong + 1 end
        end
        camera.off, camera.x = worldOff, player.screenx
        -- (compared in world x, x + the world's shift so far, on each side: a recentring moves
        -- everything and the camera together, which is no jump on the screen)
        local nowTruth = truth[math.min(f, #truth)]
        local now, hostOff, hereOff = nowTruth.at, nowTruth.offset, worldOff or 0
        for _, name in ipairs(LISTS) do
            for _, t in ipairs(player[name] or {}) do
                local h = t.id and now[t.id]
                local wx = t.x and t.x + hereOff
                if h and wx and f > 180 and f <= #truth then
                    local d = math.sqrt((h.x + hostOff - wx) ^ 2 + (h.y - t.y) ^ 2)
                    off[#off + 1] = d
                    for _, s in ipairs(shifts) do
                        if f >= s.f and f < s.f + 120 then aroundShift[#aroundShift + 1] = d end
                    end
                    local b = before[t.id]
                    if b then
                        local step = math.sqrt((b.x - wx) ^ 2 + (b.y - t.y) ^ 2)
                        if step > 12 then jumps = jumps + 1 end
                        -- (not one the host made itself: the game parks men off the field at times)
                        local hb = f > 1 and truth[f - 1] and truth[f - 1].at[t.id]
                        local hostStep = hb and math.abs((h.x + hostOff) - (hb.x + truth[f - 1].offset)) + math.abs(h.y - hb.y) or 0
                        -- (nor the host's own, shown a moment later: it lands where the host has him)
                        local landsOnHost = math.abs(wx - (h.x + hostOff)) + math.abs(t.y - h.y) < 500
                        if step > 1000 and hostStep < 1000 and not landsOnHost then
                            bigJumps = bigJumps + 1
                            if os.getenv("VERBOSE") and bigJumps <= 6 then
                                say(("    jump at %.1f s: %s %s %s from %.0f to %.0f (world), host %.0f, offset here %s host %s"):format(f * DT,
                                    name, tostring(t.tag), tostring(t.faction), b.x, wx, h.x + hostOff, tostring(hereOff), tostring(hostOff)))
                            end
                        end
                    end
                end
                if t.id and wx then before[t.id] = { x = wx, y = t.y } end
            end
        end
    end
end
table.sort(off)
table.sort(aroundShift)
local function mean(list) local s = 0 for _, v in ipairs(list) do s = s + v end return #list > 0 and s / #list or 0 end
local wrong = 0
local byId = {}
for _, name in ipairs(LISTS) do for _, t in ipairs(hostEnd[name]) do byId[t.id] = t end end
for _, name in ipairs(LISTS) do
    for _, t in ipairs(player[name] or {}) do
        local h = byId[t.id]
        if not h or math.max(math.abs(h.x - t.x), math.abs(h.y - t.y)) > 0.5 then
            wrong = wrong + 1
            if os.getenv("VERBOSE") then
                say(("    %s %s %s: host %s %s, here %.1f %.1f"):format(name, tostring(t.tag), tostring(t.faction), tostring(h and h.x), tostring(h and h.y), t.x, t.y))
            end
        end
    end
end
say(("teammate (%d ms): off by %.1f px (95%%: %.0f, 99%%: %.0f), in the 2 s after a recentring %.0f px (95%%: %.0f); jumps %d (%d over 1000 px)"):format(rtt,
    mean(off), off[math.ceil(#off * 0.95)] or 0, off[math.ceil(#off * 0.99)] or 0, mean(aroundShift), aroundShift[math.ceil(#aroundShift * 0.95)] or 0, jumps, bigJumps))
say(("          wrong at the end %d of %d; the teammate's copy has mazocore: %s (offset %s, host %s)"):format(wrong, #(player.deployedTroops or {}) + #(player.deployedVehicles or {}),
    tostring(player.mazocore ~= nil), tostring(player.mazocore and player.mazocore.offset), tostring(hostEnd.mazocore and hostEnd.mazocore.offset)))
if #caught > 0 then say(#caught .. " co-op messages, e.g. " .. caught[1]:sub(1, 200)) end
check(clientErrors == 0, "the teammate's copy has no errors (" .. clientErrors .. ")")
check(camera.shifts == #shifts and camera.wrong == 0, ("the teammate's camera moves with each recentring (%d of %d seen, %d wrong)"):format(camera.shifts, #shifts, camera.wrong))
check(bigJumps == 0, "nobody glides across the map when the world recentres")
check(wrong == 0, "nobody is in the wrong place once it stands still")
finish()
