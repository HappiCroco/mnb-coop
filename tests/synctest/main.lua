-- What a teammate sees of a real battle over a bad line, measured. The real game code plays a
-- campaign battle headless as the host (like ../gametest), every packet it sends is written down, and
-- the same packets are then played into a teammate's copy through a pretend line.
--   SEED, SECONDS (of battle), DIFF (1-5); one line: RTT (ms), LOSS (%), JITTER (ms), KBPS (0 = no limit)
--   FIELDS=1 lists what the packets are made of (effects by kind)
--   COST=1 only times what the sync costs the host's game
--   READS=1 lists the unit fields that are sent but never read by the teammate's window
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
    say("synctest skipped: no " .. HEADLESS)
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

-- the clock is ours: a frame is 1/60 s however long it takes to work out
local realTime, clock = love.timer.getTime, 1000
love.timer.getTime = function() return clock end
local DT = 1 / 60

love.math.setRandomSeed(env("SEED", 7))
assert(loadstring(H.readFile(VANILLA .. "/main.lua"), "@main.lua"))()
for k, v in pairs(_G) do
    if type(k) == "string" and k:match("^steam") and type(v) == "function" then _G[k] = function() end end
end
local M = require("includes/mods/mnb_coop/mnb_coop_main")
local net, campaign, lobby, battle = M.net, M.campaign, M.lobby, M.battle
local codec = require("includes/mods/mnb_coop/coop_codec")
M.steam.init = function() end
love.load()
local function frames(n) for _ = 1, n do clock = clock + DT love.update(DT) end end
frames(20)

-- ---------------------------------------------------------------- the host's battle
for _, get in ipairs({ "getPage", "getHubPage", "getRoomPage" }) do lobby[get]() end
net.role, net.mySeat = "host", 1
net.seats = { { name = "Host", steamId = "111" }, { name = "Ann", steamId = "222", ping = env("RTT", 300) } }
net.update = function() end
local wire = {} -- every packet: { t, data, loose = may be lost }
net.broadcastRaw = function(data) wire[#wire + 1] = { t = clock, data = data } end
net.broadcastLoose = function(data) wire[#wire + 1] = { t = clock, data = data, loose = true } end
net.sendRawTo = function(_, data) wire[#wire + 1] = { t = clock, data = data } end
net.sendTo = function() end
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
M.ops.record(campaign.profile, 1, 2)
M.ops.record(campaign.profile, 2, 2)
lobby.sector, lobby.diffPick = 3, env("DIFF", 4)
coopDeployButton()
net.seats[2].ready = true
coopRoomStartButton()
check(player.gameState == 0, "the battle starts")

local truth, first = {}, clock
local LISTS = { "deployedTroops", "deployedVehicles" }
local function note()
    local at = {}
    for _, name in ipairs(LISTS) do
        for _, t in ipairs(player[name]) do
            if t.id then at[t.id] = { x = t.x, y = t.y, axis = t.faction == "axis", health = t.health } end
        end
    end
    truth[#truth + 1] = { t = clock, at = at }
end
local hostTroops = player.deployedTroops
for i = 1, 8 do hostTroops[i].maxHealth, hostTroops[i].health = 4000, 4000 end -- (the fight goes on; the host's four, then Ann's)
local total = math.floor(env("SECONDS", 60) / DT)
local work = realTime()
-- Ann clicks every 5 s. Her orders get to the host half a trip of ORDER_RTT later; the places around
-- the click are the ones her own window will pick again below (same seed).
local ORDER_RTT = env("RTT", 300) / 1000
local clicks, orders = {}, {}
local function spotsFor(seed, y)
    love.math.setRandomSeed(seed)
    local spots = {}
    for k = 1, 3 do
        spots[k] = { k == 1 and 0 or love.math.random(-100, 100), k == 1 and 0 or math.max(10 - y, math.min(710 - y, love.math.random(-100, 100))) }
    end
    return spots
end
-- COST=1: what the sync costs the host's game, by part (real time, while the battle runs)
local cost = os.getenv("COST") and { sync = 0, encode = 0, zlib = 0, worst = 0 } or nil
if cost then
    local function timed(t, name, part)
        local orig = t[name]
        t[name] = function(...)
            local t0 = realTime()
            local a, b = orig(...)
            local d = (realTime() - t0) * 1000
            cost[part] = cost[part] + d
            if part == "sync" then cost.worst = math.max(cost.worst, d) end
            return a, b
        end
    end
    timed(battle, "hostUpdate", "sync")
    timed(codec, "encode", "encode")
    timed(love.data, "compress", "zlib")
end
for f = 1, total do
    if f % 240 == 1 then -- the host's squad moves up, a few seconds at a time
        for i = 1, 4 do
            local t = hostTroops[i]
            t.targetx, t.targety = t.x + 250 + i * 10, 120 + (i * 97 + f) % 480
        end
    end
    if f % 300 == 200 and f < total - 300 then
        local c = { f = f, seed = 1000 + f, x = math.floor(hostTroops[5].x + 200), y = 200 + f % 350 }
        clicks[#clicks + 1] = c
        local keep = { love.math.getRandomState() }
        c.spots = spotsFor(c.seed, c.y)
        love.math.setRandomState(keep[1])
        orders[#orders + 1] = { at = clock + ORDER_RTT / 2, msg = { t = "move", ids = { hostTroops[5].id, hostTroops[6].id, hostTroops[7].id },
            x = c.x, y = c.y, spots = c.spots } }
    end
    local o = orders[1] and clock >= orders[1].at and table.remove(orders, 1).msg
    if o then
        -- (Wayfinder's goal from an earlier walk, still on them: it must not keep the game's own places)
        for k = 1, 3 do hostTroops[4 + k]._pfGoalX, hostTroops[4 + k]._pfGoalY = 5, 5 end
        M.squad.onClientMessage(2, o)
    end
    frames(1)
    if o and battle.motion then
        for k = 1, 3 do
            local t = hostTroops[4 + k]
            check(math.abs(t.targetx - o.x - o.spots[k][1]) < 1 and math.abs(t.targety - o.y - o.spots[k][2]) < 1 and t._pfGoalX == nil,
                "the host sends soldier " .. k .. " to the place she picked (a Wayfinder goal left on him is cleared)")
        end
    end
    note()
end
if cost then
    say(("cost for each frame of the host's game: sync %.2f ms in all (worst %.1f), of it writing the messages %.2f, packing them (zlib) %.2f; the whole frame %.2f ms")
        :format(cost.sync / total, cost.worst, cost.encode / total, cost.zlib / total, (realTime() - work) * 1000 / total))
    finish()
end
-- the battle stands still for the end: everything sent has time to arrive
local game = runTime0
runTime0 = function() end
for _ = 1, 150 do
    frames(1)
    note()
end
runTime0 = game
local hostEnd = player
local snapCount, bytes, loose, looseBytes = 0, 0, 0, 0
for _, p in ipairs(wire) do
    if p.loose then loose, looseBytes = loose + 1, looseBytes + #p.data else snapCount, bytes = snapCount + 1, bytes + #p.data end
end
local secs = total * DT
say(("host: %.0f s of battle in %.0f s, %d troops; ordered %.1f KB/s (%d packets, first %.0f KB), loose %.1f KB/s (%d packets)"):format(secs,
    realTime() - work, #hostTroops, (bytes - #wire[1].data) / 1024 / secs, snapCount, #wire[1].data / 1024, looseBytes / 1024 / secs, loose))

local function open(data)
    local m = codec.decode(data, codec.HOST_LIMITS)
    if m and m.t == "z" then m = codec.decode(battle.unpackZ(m.z), codec.HOST_LIMITS) end
    return m
end
if os.getenv("FIELDS") then
    local sum = {}
    local function add(k, v) sum[k] = (sum[k] or 0) + #codec.encode(v) end
    for i = 2, #wire do
        local m = open(wire[i].data)
        for k, v in pairs(m or {}) do
            if k == "l" then
                for list, d in pairs(v) do
                    for part, w in pairs(d) do
                        if part == "e" then
                            for _, e in pairs(w) do for field, x in pairs(e) do add(list .. "." .. tostring(field), x) end end
                        else add(list .. ":" .. part, w) end
                    end
                end
            elseif k == "s" then
                for field, x in pairs(v) do add("player." .. tostring(field), x) end
            elseif k == "sp" then -- effects, by list and kind
                for list, items in pairs(v) do
                    for _, it in ipairs(items) do
                        add("sp." .. list .. "." .. tostring(it.typez or it.tag or it.sprite or "?"), it)
                    end
                end
            else add(k, v) end
        end
    end
    local names = {}
    for k in pairs(sum) do names[#names + 1] = k end
    table.sort(names, function(a, b) return sum[a] > sum[b] end)
    for i = 1, math.min(40, #names) do say(("  %6.1f KB/s raw  %s"):format(sum[names[i]] / 1024 / secs, names[i])) end
end

-- ---------------------------------------------------------------- the line
-- Ordered packets wait for the ones before them (a lost one is sent again a round trip later); loose
-- ones just arrive, or not.
local function line(rtt, loss, jitter, kbps)
    love.math.setRandomSeed(99)
    local out, last, busy = {}, 0, 0
    for _, p in ipairs(wire) do
        local sent = p.t
        if kbps > 0 then
            busy = math.max(busy, sent) + #p.data / 1024 / kbps
            sent = busy
        end
        local at = sent + rtt / 2000 + love.math.random() * jitter / 1000
        local pieces = math.ceil(#p.data / 1000)
        local lost = false
        for _ = 1, pieces do lost = lost or love.math.random() * 100 < loss end
        if p.loose then
            if not lost then out[#out + 1] = { at = at, data = p.data } end
        else
            if lost then at = at + rtt / 1000 * 1.3 end
            last = math.max(last, at)
            out[#out + 1] = { at = last, data = p.data }
        end
    end
    for i, p in ipairs(out) do p.i = i end
    table.sort(out, function(a, b) if a.at ~= b.at then return a.at < b.at end return a.i < b.i end)
    return out
end

-- ---------------------------------------------------------------- what a teammate's window reads
-- READS=1: every half second, the teammate's frame (update and draw, the mouse on one soldier after
-- another, the camera on him) runs with every soldier's and vehicle's fields behind a watcher; the
-- fields it reads are noted. A field the host sends that is never read here is only for the host's
-- own simulation (coop_battle.lua, ELEM_HOSTONLY).
local reads = os.getenv("READS") and {} or nil
local function watched(fn)
    local hidden = {}
    for _, name in ipairs(LISTS) do
        for _, t in ipairs(player[name] or {}) do
            local h = {}
            for k, v in pairs(t) do h[k] = v end
            for k in pairs(h) do t[k] = nil end
            hidden[t] = { h = h, name = name }
            setmetatable(t, {
                __index = function(_, k) reads[name .. "." .. tostring(k)] = true return h[k] end,
                __newindex = function(_, k, v) h[k] = v end,
            })
        end
    end
    local ok, err = pcall(fn)
    for t, w in pairs(hidden) do
        setmetatable(t, nil)
        for k, v in pairs(w.h) do rawset(t, k, v) end
    end
    if not ok then say("READS: " .. tostring(err)) end
end

-- ---------------------------------------------------------------- the teammate
local function watch(rtt, loss, jitter, kbps, instant)
    local packets = line(rtt, loss, jitter, kbps)
    net.isOn = function(id, default) if id == "instantOrders" then return instant == true end return default end
    net.pings = function() return { { avg = rtt, last = rtt } } end
    love.math.setRandomSeed(5)
    player = { gameState = 1, deployedTroops = {}, option_maxParticles = 1 }
    battle._test.setHost(nil)
    campaign.active, campaign.classic.active = false, false
    net.role, net.mySeat = "client", 2
    local out = { asked = 0, off = {}, jumps = 0, frames = 0, stills = 0 }
    net.sendToHost = function(m)
        if m.t == "resync" then out.asked = out.asked + 1 end
        if m.t == "move" then out.sent = m end
    end
    clock = first
    local nextOne, before = 1, {}
    local clicked, reactions, ownOff = 1, {}, {}
    local lastClick
    for f = 1, #truth + 240 do
        clock = clock + DT
        local c = clicks[clicked]
        -- (on a slow line the first full state can still be on its way at her click's frame:
        -- she clicks once she sees her men, as a player would)
        if c and f >= c.f and battle.viewing and #player.deployedTroops >= 8 then
            -- her click, through her own window's code
            clicked = clicked + 1
            local mine = player.deployedTroops
            for i = 1, 8 do mine[i].selected = (i >= 5 and i <= 7) or nil end -- (three of her four)
            player.screenx, player.masterScreenx, player.screeny = c.x - 640, c.x - 640, 0
            love.math.setRandomSeed(c.seed)
            M.squad.clientMousepressed(640, c.y, 1)
            M.squad.clientMousereleased(640, c.y, 1)
            check(out.sent and out.sent.t == "move" and #out.sent.ids == 3, "her click is an order for three")
            if instant and out.sent.spots then
                for k = 1, 3 do check(out.sent.spots[k][1] == c.spots[k][1] and out.sent.spots[k][2] == c.spots[k][2], "with the places her soldiers head for") end
            end
            lastClick = { t = clock, x = mine[5].x, y = mine[5].y }
        end
        if lastClick and battle.viewing then
            local t = player.deployedTroops[5]
            if math.abs(t.x - lastClick.x) + math.abs(t.y - lastClick.y) > 2 then
                reactions[#reactions + 1] = clock - lastClick.t
                lastClick = nil
            end
        end
        while packets[nextOne] and packets[nextOne].at <= clock do
            net.onHostMessage(codec.decode(packets[nextOne].data, codec.HOST_LIMITS))
            nextOne = nextOne + 1
        end
        if battle.viewing and reads and f % 30 == 0 and #player.deployedTroops > 0 then
            local list = player.deployedTroops
            local t = list[(f / 30) % #list + 1]
            if t.x and t.y and t.x < 9000 then
                player.screenx, player.masterScreenx = t.x - 640, t.x - 640
                player.screeny, player.masterScreeny = 0, 0
                H.mouse.x, H.mouse.y = 640, math.max(0, math.min(719, t.y))
            end
            watched(function()
                love.update(DT)
                love.draw()
            end)
        elseif battle.viewing then
            love.update(DT)
        end
        if battle.viewing then
            local now = truth[math.min(f, #truth)].at
            local moved = 0
            for _, name in ipairs(LISTS) do
                for i, t in ipairs(player[name] or {}) do
                    local h = t.id and now[t.id]
                    if h and name == "deployedTroops" and i >= 4 and i <= 6 and f > 180 and f <= #truth then
                        ownOff[#ownOff + 1] = math.sqrt((h.x - t.x) ^ 2 + (h.y - t.y) ^ 2)
                    end
                    if h and h.x and t.x and f > 180 and f <= #truth then
                        out.off[#out.off + 1] = math.sqrt((h.x - t.x) ^ 2 + (h.y - t.y) ^ 2)
                        local b = before[t.id]
                        if b then
                            local step = math.sqrt((b.x - t.x) ^ 2 + (b.y - t.y) ^ 2)
                            moved = moved + step
                            if step > 12 and step < 2000 then out.jumps = out.jumps + 1 end -- (a run is about 1 px a frame)
                        end
                    end
                    if t.id then before[t.id] = { x = t.x, y = t.y } end
                end
            end
            if f > 180 and f <= #truth then
                out.frames = out.frames + 1
                if moved < 0.01 then out.stills = out.stills + 1 end
            end
        end
    end
    -- everything has arrived and settled: what is still wrong then is wrong for good
    out.wrong, out.worst = 0, 0
    local byId, count = {}, 0
    for _, name in ipairs(LISTS) do for _, t in ipairs(hostEnd[name]) do byId[t.id] = t end end
    for _, name in ipairs(LISTS) do
        for _, t in ipairs(player[name] or {}) do
            count = count + 1
            local h = byId[t.id]
            local d = h and math.max(math.abs(h.x - t.x), math.abs(h.y - t.y)) or 9999
            out.worst = math.max(out.worst, d)
            if d > 0.5 or h.health ~= h.health or math.abs(h.health - t.health) > 0.5 then
                out.wrong = out.wrong + 1
                if os.getenv("VERBOSE") then
                    local C = battle._test.getClient()
                    say(("    %s %s: host %.2f %.2f, here %.2f %.2f, health %s / %s, state %s, gliding %s, %d updates waiting"):format(tostring(t.faction), tostring(t.name),
                        h and h.x or 0, h and h.y or 0, t.x, t.y, tostring(h and h.health), tostring(t.health), tostring(t.state), tostring(C.interp[t] ~= nil), #C.queue))
                end
            end
        end
        check(#(player[name] or {}) == #hostEnd[name], name .. ": as many as the host has")
    end
    table.sort(out.off)
    local sum = 0
    for _, v in ipairs(out.off) do sum = sum + v end
    out.mean, out.p95, out.p99 = sum / #out.off, out.off[math.ceil(#out.off * 0.95)], out.off[math.ceil(#out.off * 0.99)]
    battle.stopView("test")
    say(("  %3d ms, %.1f%% lost, %3d ms jitter, %s: off by %.1f px (95%%: %.0f, 99%%: %.0f), jumps %d, frozen %.1f%% of the time, resyncs %d, wrong at the end %d of %d (%.1f px)")
        :format(rtt, loss, jitter, kbps > 0 and (kbps .. " KB/s") or "no limit", out.mean, out.p95, out.p99, out.jumps, out.stills / out.frames * 100, out.asked, out.wrong,
            count, out.worst))
    local total, n = 0, 0
    for _, v in ipairs(reactions) do total = total + v end
    table.sort(ownOff)
    out.reaction = total / math.max(1, #reactions)
    for _, v in ipairs(ownOff) do n = n + v end
    say(("       orders%s: %d of %d seen, after %.0f ms; her soldiers off by %.1f px (95%%: %.0f, most %.0f)"):format(instant and " at once" or "", #reactions, #clicks,
        out.reaction * 1000, n / #ownOff, ownOff[math.ceil(#ownOff * 0.95)], ownOff[#ownOff]))
    return out
end

if reads then
    -- what is sent but never read on the teammate's side
    watch(150, 0.5, 15, 0)
    local sent = {}
    for i = 2, #wire do
        local m = open(wire[i].data)
        for list, d in pairs(m and m.l or {}) do
            for _, e in pairs(d.e or {}) do for field in pairs(e) do sent[list .. "." .. tostring(field)] = true end end
        end
    end
    local names = {}
    for k in pairs(sent) do if not reads[k] and (k:find("^deployedTroops%.") or k:find("^deployedVehicles%.")) then names[#names + 1] = k end end
    table.sort(names)
    say("sent, never read by the teammate's window: " .. table.concat(names, ", "))
    local read = {}
    for k in pairs(reads) do read[#read + 1] = k end
    table.sort(read)
    say("read: " .. table.concat(read, ", "))
    finish()
end

if os.getenv("RTT") then
    for _, instant in ipairs({ false, true }) do watch(env("RTT", 300), env("LOSS", 0), env("JITTER", 10), env("KBPS", 0), instant) end
else
    for _, l in ipairs({ { 30, 0, 2, 0 }, { 150, 0.5, 15, 0 }, { 300, 1, 30, 0 }, { 300, 3, 60, 0 }, { 150, 0.5, 15, 60 }, { 150, 0.5, 15, 30 } }) do
        local r = watch(unpack(l))
        if battle.motion then
            check(r.wrong == 0, "nobody is in the wrong place once the battle stands still")
            check(l[4] > 0 or r.p99 < 40, "and nobody far from it before")
        end
    end
    for _, l in ipairs({ { 300, 1, 30, 0, true }, { 300, 3, 60, 0, true } }) do
        local r = watch(unpack(l))
        if battle.motion then check(r.wrong == 0 and r.reaction < 0.1 and r.jumps == 0, "an order is seen at once, and ends where the host has it") end
    end
end
finish()
