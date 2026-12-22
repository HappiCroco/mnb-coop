-- The real connection (coop_net over real enet) through a bad line, in real time. synctest pretends the
-- line, so it can't show what enet itself does; here every UDP packet between a host and a teammate goes
-- through a small relay that delays, shuffles and loses them.
--   RTT (ms), LOSS (%), JITTER (ms), KBPS (0 = no limit), SECONDS, PORT (two are used: run several at once
--   with different ones), SEED, HITCH (ms the host's game stands still, every 3 s)
--   CHECK=0 only measures (for comparing with an older copy of the mod: COOP_DIR)
local MOD = os.getenv("COOP_DIR")
local function env(name, default) return tonumber(os.getenv(name)) or default end
local RTT, LOSS, JITTER, KBPS = env("RTT", 150), env("LOSS", 2), env("JITTER", 20), env("KBPS", 0)
local SECONDS, PORT, HITCH = env("SECONDS", 25), env("PORT", 47960), env("HITCH", 0)

for _, name in ipairs({ "codec", "profile", "mods", "net" }) do
    package.preload["includes/mods/mnb_coop/coop_" .. name] = function() return assert(loadfile(MOD .. "/coop_" .. name .. ".lua"))() end
end
currentVersion = "test"
player = { rank = 1, mnb2Rank = 1, ribs = {}, eyes = 1, nose = 1, mouth = 1, hair = 1 }
rankTell = function(n) return "Rank" .. n end
mnb2RankTell = rankTell
modLibrary = { option = function() return nil end, debugLog = function() end }

local fails, passes = 0, 0
local function check(ok, what) if ok then passes = passes + 1 else fails = fails + 1 print("FAIL: " .. what) end end

local socket = require("socket")
local now = love.timer.getTime
local random = love.math.newRandomGenerator(env("SEED", 3))

-- ---------------------------------------------------------------- the line
local front, back = socket.udp(), socket.udp()
front:setsockname("127.0.0.1", PORT + 1)
back:setpeername("127.0.0.1", PORT)
front:settimeout(0)
back:settimeout(0)
local mate -- the teammate's port
local ways = { { list = {}, busy = 0, all = 0, lost = 0, bytes = 0 }, { list = {}, busy = 0, all = 0, lost = 0, bytes = 0 } } -- to the host, to the teammate
local bad = false -- (the line is a good one until everybody is in)

local function carry(way, data)
    local t = now()
    way.all, way.bytes = way.all + 1, way.bytes + #data + 28
    if bad and random:random() * 100 < LOSS then way.lost = way.lost + 1 return end
    if bad and KBPS > 0 then
        way.busy = math.max(way.busy, t) + (#data + 28) / 1024 / KBPS
        if way.busy - t > 0.6 then way.busy = way.busy - (#data + 28) / 1024 / KBPS way.lost = way.lost + 1 return end -- (its queue is full)
        t = way.busy
    end
    way.list[#way.list + 1] = { at = t + RTT / 2000 + (bad and random:random() * JITTER / 1000 or 0), data = data }
end

local function relay()
    while true do
        local data, ip, port = front:receivefrom()
        if not data then break end
        mate = port
        carry(ways[1], data)
    end
    while true do
        local data = back:receive()
        if not data then break end
        carry(ways[2], data)
    end
    local t = now()
    for k, way in ipairs(ways) do
        local left = {}
        for _, p in ipairs(way.list) do
            if p.at > t then left[#left + 1] = p
            elseif k == 1 then back:send(p.data)
            elseif mate then front:sendto(p.data, "127.0.0.1", mate) end
        end
        way.list = left
    end
end

-- ---------------------------------------------------------------- the two games
local codec = require("includes/mods/mnb_coop/coop_codec")
local function freshNet()
    package.loaded["includes/mods/mnb_coop/coop_net"] = nil
    return require("includes/mods/mnb_coop/coop_net")
end
local host, ann = freshNet(), freshNet()
for _, side in ipairs({ host, ann }) do
    if side.COPY then side.COPY.TIMES = env("COPIES", side.COPY.TIMES) end -- COPIES: at most so many of each packet
end
check(host.hostGame(PORT), "the host opens the port")
ann.join("127.0.0.1:" .. (PORT + 1) .. "#" .. host.joinCode)

local sent, trips, places, orders, orderTrips = {}, {}, 0, {}, {}
local lastN, disorder, twice, fullAt = 0, 0, 0, nil
ann.onHostMessage = function(m)
    if m.t == "full" then fullAt = now()
    elseif m.t == "snap" then
        if m.n == lastN then twice = twice + 1 elseif m.n ~= lastN + 1 then disorder = disorder + 1 end
        lastN = m.n
        trips[#trips + 1] = (now() - sent[m.n]) * 1000
    elseif m.t == "mv" then places = places + 1 end
end
local lastOrder, orderBad = 0, 0
host.onClientMessage = function(seat, m)
    if m.t == "lag" then host.noteLoss(seat, m.l) return true end -- (as coop_battle.lua does)
    if m.t ~= "order" then return false end
    if m.n ~= lastOrder + 1 then orderBad = orderBad + 1 end
    lastOrder = m.n
    orderTrips[#orderTrips + 1] = (now() - orders[m.n]) * 1000
    return true
end

local function noise(n)
    local t = {}
    for i = 1, n do t[i] = string.char(random:random(1, 255)) end
    return table.concat(t)
end
local FRAME = 1 / 60
local nextFrame, frame, frozen = now(), 0, 0
-- a few steps of the line for each frame of the two games
local function run(seconds, each)
    local stop = now() + seconds
    while now() < stop do
        relay()
        if now() >= nextFrame then
            nextFrame = math.max(nextFrame + FRAME, now() - 0.05)
            frame = frame + 1
            if now() >= frozen then
                host.update()
                if each then each() end
            end
            ann.update()
        end
        love.timer.sleep(0.001)
    end
end

run(1.5)
check(ann.role == "client", "the teammate is in (" .. tostring(ann.status) .. ")")
bad = true
local startUp, startAt = ways[2].bytes, now()
host.broadcastRaw(codec.encode({ t = "full", d = noise(100 * 1024) }), 1)
host.flush()
local fullSent, n, mv, sinceStart = now(), 0, 0, 0
run(SECONDS, function()
    sinceStart = sinceStart + 1
    if HITCH > 0 and sinceStart % 180 == 0 then frozen = now() + HITCH / 1000 end
    if frame % 2 == 0 then -- (30 a second, as in a battle: synctest's sizes)
        mv = mv + 1
        host.broadcastLoose(codec.encode({ t = "mv", ht = now(), d = noise(300) }))
        n = n + 1
        sent[n] = now()
        host.broadcastRaw(codec.encode({ t = "snap", n = n, d = noise(n % 30 == 0 and 2400 or n % 10 == 0 and 800 or random:random(80, 260)) }), 1)
        host.flush()
    end
    if frame % 15 == 0 and ann.lineLoss then ann.sendToHost({ t = "lag", l = ann.lineLoss() }) end
    if frame % 30 == 0 then
        orders[#orders + 1] = now()
        ann.sendToHost({ t = "order", n = #orders, x = 100, y = 200 })
    end
end)
local took, upBytes = now() - startAt, ways[2].bytes - startUp
run(math.max(2, RTT / 1000 * 6)) -- everything still on its way

-- ---------------------------------------------------------------- what came of it
local BUFFER = 83 -- ms: what the teammate's playout buffer hides at 30 updates a second
local function report(list, base)
    local late, sum = 0, 0
    for _, v in ipairs(list) do
        sum = sum + v
        if v > base + BUFFER then late = late + 1 end
    end
    table.sort(list)
    local function at(p) return list[math.max(1, math.ceil(#list * p))] or 0 end
    return sum / math.max(1, #list), at(0.95), at(0.99), list[#list] or 0, late / math.max(1, #list) * 100
end
local wait = {} -- the updates sent once the big first message was through
for i = 1, #trips do if not fullAt or sent[i] > fullAt then wait[#wait + 1] = trips[i] end end
local mean, p95, p99, worst, late = report(wait, RTT / 2)
local omean, _, o99, oworst = report(orderTrips, RTT / 2)
print(("%3d ms, %.1f%% lost, %d ms jitter%s%s:"):format(RTT, LOSS, JITTER, KBPS > 0 and (", " .. KBPS .. " KB/s") or "", HITCH > 0 and (", " .. HITCH .. " ms hitches") or ""))
print(("  updates: %.0f ms on average, 95%% %.0f, 99%% %.0f, worst %.0f; too late for the buffer %.1f%%; %d of %d, wrong order %d, twice %d")
    :format(mean, p95, p99, worst, late, #trips, n, disorder, twice))
print(("  positions through: %.1f%%   first full state: %s ms   orders: %.0f ms on average, 99%% %.0f, worst %.0f (%d of %d)")
    :format(places / mv * 100, fullAt and ("%.0f"):format((fullAt - fullSent) * 1000) or "never", omean, o99, oworst, #orderTrips, #orders))
print(("  the host sends %.1f KB/s; ping measured %d ms"):format((upBytes - 100 * 1024) / 1024 / took, host.pings()[2] and host.pings()[2].avg or -1))
if env("CHECK", 1) == 1 then
    check(#trips == n and disorder == 0 and twice == 0, "every update arrives, once, in order")
    check(#orderTrips == #orders and orderBad == 0, "and every order")
end
print(("%d passed, %d failed"):format(passes, fails))
os.exit(fails == 0 and 0 or 1)
