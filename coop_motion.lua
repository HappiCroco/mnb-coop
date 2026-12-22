-- =============================================================================
-- WHERE EVERYBODY IS, AND ORDERS YOU SEE AT ONCE (1.6.0)
-- The battle updates (coop_battle.lua) are ordered: one that is late or lost holds up all the
-- ones after it, and on a line that can't carry them they pile up. Positions waited in that same
-- queue, so a teammate saw soldiers where they had been seconds ago, until a resync.
--
-- Positions now have a lane of their own (net.broadcastLoose): small packets that nothing waits
-- for, each with where units ARE, not how far they moved. A lost one is made good by the next, a few
-- hundredths of a second later, and everyone who stands still is named once a second too, so a wrong
-- position can't last. The ordered updates carry a unit's place when it arrives on the field and
-- each time it comes to rest.
--
--   Host:     motion.hostUpdate   packs the movers (and a share of the rest)
--   Teammate: motion.onPacket     keeps the last places of each unit, with the host's time
--             motion.update       shows everyone a moment behind the host, gliding from place to
--                                 place, and carries a mover on a little when a packet is missing
--
-- ORDERS AT ONCE: a teammate's order takes a trip to the host and one back before the soldier is
-- seen to move: at 300 ms, half a second of nothing. Now your own soldiers set off on your screen
-- when you click, at the game's own walking speed, and are shown that much ahead of the host's news
-- until they stop. The host still decides: a soldier who is pinned, hit or held there eases back to
-- where he really is. Option instantOrders.
-- =============================================================================
local net = require("includes/mods/mnb_coop/coop_net")

local motion = {}

motion.LISTS = { "deployedTroops", "deployedVehicles", "neutrals", "planes" }
motion.FIELDS = { x = true, y = true, rotation = true }

local floor, sqrt, atan2, abs, pi = math.floor, math.sqrt, math.atan2, math.abs, math.pi
local min, max = math.min, math.max

-- ---------------------------------------------------------------- the packets
-- One unit: its network key, x and y in tenths of a pixel, its rotation in 1/256ths of a turn (the
-- exact one comes with the ordered update once it stands).
local ENTRY, ENTRY_SIZE = "<I3i3i2I1", 9
local PER_PACKET = 95      -- 855 bytes: one packet on any route (net.CHUNK)
local KEEP_SENDING = 0.35  -- seconds a unit stays in the packets after it last moved: its stop arrives too
local ALL_ONCE = 1         -- every unit at least this often, in seconds
-- More movers than this: they take turns, each in every second packet (three times as many: every
-- third). 113 men walking off the boats at Omaha took 28 KB/s, four times all the rest together; the
-- teammate's side glides from place to place anyway.
local CROWD = 40

local H = nil -- { units = { [key] = { x, y, r, till } }, tick }

-- Game 1.0's Mazocore moves the whole world 4200 px left now and then (worldOrigin.lua); its
-- shift so far is player.mazocore.offset. Packets carry it (the "o" of an "mv"), and the teammate
-- keeps every place as world x (x + offset), turned back into this screen's x with this copy's
-- own offset when shown: a place from before a shift and one from after it are the same world,
-- whichever arrives first. 0 outside Mazocore.
function motion.worldOffset(p)
    local m = type(p) == "table" and p.mazocore
    return type(m) == "table" and tonumber(m.offset) or 0
end

local function tenths(v, most) return max(-most, min(most, floor(v * 10 + 0.5))) end
local function turn(r) return floor(r / (2 * pi) * 256 + 0.5) % 256 end

function motion.hostStart() H = { units = {}, tick = 0 } end
function motion.hostStop() H = nil end

-- true while this unit moves, and a moment after (its place is the packets' business then)
function motion.isMoving(key, now)
    local u = H and H.units[key]
    return u ~= nil and now < u.till
end

-- Host, `rate` times a second: the packets to send, as texts. keyOf: element -> network key.
function motion.pack(p, keyOf, now, rate)
    if not H then return {} end
    H.tick = H.tick + 1
    local share = max(1, floor(rate * ALL_ONCE))
    local many = H.movers or 0
    local turns = many > CROWD * 3 and 3 or many > CROWD and 2 or 1
    H.movers = 0
    local out, parts, seen = {}, {}, {}
    for _, name in ipairs(motion.LISTS) do
        for _, el in ipairs(type(p[name]) == "table" and p[name] or {}) do
            local key = type(el) == "table" and keyOf[el]
            local x, y, r = key and tonumber(el.x), key and tonumber(el.y), key and (tonumber(el.rotation) or 0)
            -- (a packet holds y to +-3276 px: game 1.0 parks some men at y 10000, off the field;
            -- those go by the ordered updates alone, which carry any number)
            if key and x and y and x == x and y == y and r == r and abs(r) < 1e6 and abs(y) < 3200 then
                local u = H.units[key]
                if not u then
                    u = { till = -1 }
                    H.units[key] = u
                end
                if u.x and (abs(u.x - x) > 0.02 or abs(u.y - y) > 0.02 or abs(u.r - r) > 0.002) then u.till = now + KEEP_SENDING end
                u.x, u.y, u.r = x, y, r
                seen[key] = true
                local moving = now < u.till
                if moving then H.movers = H.movers + 1 end
                if (moving and (key + H.tick) % turns == 0) or (key + H.tick) % share == 0 then
                    parts[#parts + 1] = love.data.pack("string", ENTRY, key % 16777216, tenths(x, 8e6), tenths(y, 32000), turn(r))
                    if #parts == PER_PACKET then
                        out[#out + 1] = table.concat(parts)
                        parts = {}
                    end
                end
            end
        end
    end
    if #parts > 0 then out[#out + 1] = table.concat(parts) end
    for key in pairs(H.units) do if not seen[key] then H.units[key] = nil end end
    return out
end

-- ---------------------------------------------------------------- the teammate's side
local HOLD = 0.12        -- a unit that stood still starts moving this long (at most) before its next place
local CARRY_ON = 0.25    -- seconds a mover goes on without news
local TELEPORT = 400     -- px: not a walk, a jump
local DELAY_MIN, DELAY_MAX = 0.03, 0.25
local KEEP = 8           -- places kept per unit

local C = nil
local function reset()
    C = { units = {}, own = {}, dots = {}, heard = -1e9 }
end
motion.clientReset = reset
reset()

-- A place of unit `key` at the host's time `ht`. Only news counts.
local function place(key, ht, x, y, r)
    local u = C.units[key]
    if not u then
        u = { n = 0 }
        C.units[key] = u
    end
    local last = u[u.n]
    if last and ht <= last.ht then return end
    if u.n == KEEP then table.remove(u, 1) else u.n = u.n + 1 end
    u[u.n] = { ht = ht, x = x, y = y, r = r }
end

-- The clock of the packets: the host's time as it should show now. The shortest trip of the last
-- few seconds, plus room for the unevenness of the line (as the playout buffer, coop_battle.lua;
-- these packets never wait for a lost one, so it is shorter).
local function noteTrip(now, ht)
    local trip = now - ht
    if not C.winAt or now - C.winAt > 3 then
        C.minA, C.minB, C.winAt = C.minB or trip, trip, now
    elseif trip < C.minB then
        C.minB = trip
    end
    C.offset = min(C.minA, C.minB)
    C.spread = (C.spread or 0) * 0.95 + (trip - C.offset) * 0.05
    if C.lastHt and ht > C.lastHt then
        local gap = ht - C.lastHt
        if gap < 1 then C.gap = (C.gap or gap) * 0.9 + gap * 0.1 end
    end
    C.lastHt = max(C.lastHt or ht, ht)
    C.delay = max(DELAY_MIN, min(DELAY_MAX, 1.3 * (C.gap or 0.033) + 2.5 * C.spread))
end

function motion.onPacket(msg)
    local ht, d = tonumber(msg.ht), msg.d
    if not ht or ht ~= ht or type(d) ~= "string" or #d % ENTRY_SIZE ~= 0 then return end
    local now = love.timer.getTime()
    noteTrip(now, ht)
    C.heard = now
    local o = tonumber(msg.o) or 0
    if o ~= o or abs(o) > 1e8 then o = 0 end
    for at = 1, #d, ENTRY_SIZE do
        local key, x, y, r = love.data.unpack(ENTRY, d, at)
        place(key, ht, x / 10 + o, y / 10, r / 256 * 2 * pi)
    end
end

-- The world moved `delta` px left on this screen (coop_battle.lua, shiftWorld): this player's own
-- soldiers' guesses move with it (the places from the packets are world x already).
function motion.shift(delta)
    for _, o in pairs(C.own) do
        o.x = o.x - delta
        if o.gx then o.gx = o.gx - delta end
        if type(o.wasx) == "number" then o.wasx = o.wasx - delta end
    end
end

-- are the packets getting through? (the host is told; without them positions go in the ordered
-- updates again, as before 1.6)
function motion.alive() return love.timer.getTime() - C.heard < 2 end

-- An ordered update has a place for unit `key`: one that stands now. True if it is ours to show (the caller
-- leaves x, y and rotation alone then).
function motion.fromUpdate(key, ht, el, d)
    if not ht or not (motion.alive() or C.units[key]) then return false end
    local u = C.units[key]
    local last = u and u[u.n] or el
    -- (the update's x is this screen's, its offset applied already: world x = x + offset; a kept
    -- place is world x already, el.x is this screen's)
    local o = motion.worldOffset(player)
    local x = tonumber(d.x) and (tonumber(d.x) + o) or (u and last.x) or (tonumber(el.x) and el.x + o)
    local y = tonumber(d.y) or last.y
    if not tonumber(x) or not tonumber(y) then return false end
    place(key, ht, x, y, tonumber(d.rotation) or last.r or tonumber(el.rotation) or 0)
    return true
end

local function between(a, b, k)
    local d = b - a
    d = d - 2 * pi * floor(d / (2 * pi) + 0.5) -- the short way round
    return a + d * k
end

-- where unit u is at the host's time t: x, y, rotation, moving (px a second)
local function at(u, t)
    local n = u.n
    local b = u[n]
    if t >= b.ht then
        local a = u[n - 1]
        local gap = a and b.ht - a.ht
        if not a or gap > HOLD * 2 or gap <= 0 then return b.x, b.y, b.r, 0 end
        local dx, dy = b.x - a.x, b.y - a.y
        local far = sqrt(dx * dx + dy * dy)
        if far < 0.05 or far > TELEPORT then return b.x, b.y, b.r, 0 end
        local on = min(t - b.ht, CARRY_ON) / gap
        return b.x + dx * on, b.y + dy * on, b.r, far / gap
    end
    local i = n
    while i > 1 and u[i - 1].ht > t do i = i - 1 end
    local a
    a, b = u[i - 1], u[i]
    if not a then return b.x, b.y, b.r, 0 end
    local dx, dy = b.x - a.x, b.y - a.y
    local far = sqrt(dx * dx + dy * dy)
    if far > TELEPORT then return a.x, a.y, a.r, 0 end
    local from = max(a.ht, b.ht - HOLD) -- (long still, then off: not a slow drift before it)
    if t <= from then return a.x, a.y, a.r, 0 end
    local k = (t - from) / (b.ht - from)
    return a.x + dx * k, a.y + dy * k, between(a.r, b.r, k), far / (b.ht - from)
end

-- ---------------------------------------------------------------- orders at once
local function lead()
    local p = net.pings()[1]
    return min(0.7, (p and tonumber(p.avg) or 0) / 1000 + (C.delay or 0.05))
end

-- the game's walking speed (ai.lua:975-999)
local function speedOf(el)
    local v = (tonumber(el.speed) or 40) - (type(el.weapon) == "table" and tonumber(el.weapon.bulk) or 0) + (tonumber(player.bcModAlliesSpeed) or 0)
    local ok, slow = pcall(function() return slowedDown(el) == true and stepOnRock(el) == false end)
    if ok and slow then v = v / 2 end
    if (tonumber(el.shrek) or 0) > 0 then v = v * 0.8 end
    return max(0, v)
end

local function canWalk(el)
    return el.dead == 0 and (tonumber(el.health) or 0) > 10 and (tonumber(el.pinned) or 0) == 0 and (tonumber(el.onFire) or 0) <= 0
        and (tonumber(el.retreating) or 0) <= 0 and (tonumber(player.landed) or 0) == 1
end

-- This player ordered soldier `el` to (x, y), or to stop where he is (no x).
function motion.ordered(el, x, y)
    if not net.isOn("instantOrders", true) or not canWalk(el) or not motion.alive() then return end
    local o = C.own[el] or { x = el.x, y = el.y }
    C.own[el] = o
    o.gx, o.gy = x or o.x, y or o.y
    o.wasx, o.wasy = el.targetx, el.targety
    o.waiting, o.since = true, love.timer.getTime()
end

-- The mark where he is going, at once; the host's own (the same order, a round trip later) is
-- then left out (motion.knownDot).
function motion.dot(el, kind, x, y)
    if type(addParticle) ~= "function" or type(player.particles) ~= "table" then return end
    for i = #player.particles, 1, -1 do
        if player.particles[i].faction == el.id then table.remove(player.particles, i) end
    end
    local p = {}
    if not pcall(addParticle, p, kind, x, y, tonumber(el.rotation) or 0) then return end
    p.faction = el.id
    player.particles[#player.particles + 1] = p
    C.dots[el.id] = love.timer.getTime()
end

function motion.knownDot(p)
    if p.typez ~= "moveDot" and p.typez ~= "moveDot2" then return false end
    local when = C.dots[p.faction]
    if not when then return false end
    C.dots[p.faction] = nil
    return love.timer.getTime() - when < lead() + 1.5
end

-- One frame of a soldier who was ordered: the host has him at (hx, hy), moving or not. Returns where he
-- shows, or nil once he is back with the host's.
local function ownFrame(el, o, hx, hy, moving, dt, now)
    local ahead = lead()
    local gx, gy = o.gx, o.gy
    if o.waiting then
        -- the host's answer: his target changed
        if el.targetx ~= o.wasx or el.targety ~= o.wasy then
            o.waiting, o.answered = false, now
        elseif now - o.since > ahead + 1.5 then
            o.waiting = false -- refused, or lost: he didn't go
        end
    end
    if not o.waiting and o.answered then gx, gy = tonumber(el.targetx) or gx, tonumber(el.targety) or gy end
    local going = canWalk(el) and (o.waiting or (o.answered and (moving > 4 or now - o.answered < 0.5)))
    if going then
        local dx, dy = gx - o.x, gy - o.y
        local far = sqrt(dx * dx + dy * dy)
        if far >= 10 then -- (the game stops him 10 px short)
            local step = min(far, speedOf(el) * dt)
            o.x, o.y = o.x + dx / far * step, o.y + dy / far * step
            o.r = atan2(o.y - gy, o.x - gx) + 1.5707
        end
        if not o.waiting and moving > 4 then
            -- where the host will have him by the time our own news would get there
            local tx, ty = gx - hx, gy - hy
            local left = sqrt(tx * tx + ty * ty)
            local on = left > 1 and min(max(0, left - 10), moving * ahead) / left or 0
            local k = min(1, dt * 4)
            o.x, o.y = o.x + (hx + tx * on - o.x) * k, o.y + (hy + ty * on - o.y) * k
        end
        return o.x, o.y, o.r
    end
    -- he stands at the host's: ease over to him
    local k = min(1, dt * 7)
    o.x, o.y = o.x + (hx - o.x) * k, o.y + (hy - o.y) * k
    if abs(hx - o.x) + abs(hy - o.y) < 0.5 then return nil end
    return o.x, o.y, nil
end

-- Teammate, every frame. find(key): the unit on this screen, or nil.
function motion.update(dt, find)
    if not C.offset then return end
    local now = love.timer.getTime()
    local t = now - C.offset - C.delay
    if C.clock then
        -- (the delay changes with the line: the clock follows gently, never back)
        local want = C.clock + dt
        t = t > want + 0.5 and t or max(C.clock, want + max(-dt * 0.3, min(dt * 0.3, t - want)))
    end
    C.clock = t
    local shifted = motion.worldOffset(player)
    for key, u in pairs(C.units) do
        local el = find(key)
        if not el then
            if t - u[u.n].ht > 5 then C.units[key] = nil end
        else
            local x, y, r, moving = at(u, t)
            x = x - shifted -- (world x, shown on this screen)
            local o = C.own[el]
            if o then
                local ox, oy, rot = ownFrame(el, o, x, y, moving, dt, now)
                if ox then x, y, r = ox, oy, rot or r else C.own[el] = nil end
            elseif type(el.x) == "number" and type(el.y) == "number" then
                -- news that corrects a guess: over a few frames, not in one hop
                local dx, dy = x - el.x, y - el.y
                local far = abs(dx) + abs(dy)
                if far > 8 + moving * dt * 2 and far < TELEPORT then x, y = el.x + dx * 0.35, el.y + dy * 0.35 end
            end
            el.x, el.y = x, y
            if el.rotation ~= nil then el.rotation = r end
        end
    end
    for el in pairs(C.own) do if el.dead ~= 0 then C.own[el] = nil end end
end

-- how far behind the host positions show (ms), or nil
function motion.delayMs() return C.offset and floor(C.delay * 1000 + 0.5) or nil end

motion._test = { client = function() return C end, host = function() return H end }

return motion
