-- =============================================================================
-- WHERE EVERYBODY IS, AND ORDERS YOU SEE AT ONCE (1.6.0)
-- The battle updates (coop_battle.lua) are ordered: one that is late or lost holds up all the
-- ones after it, and on a line that can't carry them they pile up. Positions waited in that same
-- queue, so a teammate saw soldiers where they had been seconds ago, until a resync.
--
-- Positions now have a lane of their own (net.broadcastLoose): small packets that nothing waits
-- for, each with where units ARE and how fast they go, not how far they moved. A lost one is made good
-- by the next, and everyone who stands still is named every few seconds too, so a wrong
-- position can't last. The ordered updates carry a unit's place when it arrives on the field and
-- each time it comes to rest.
--
--   Host:     motion.look         finds the units a teammate's side would guess wrong by now
--             motion.packetsFor   the packets for one teammate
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
-- Each says where a unit is and how fast it goes which way, and the teammate's side carries it on from there.
-- The host does the same sum, and names a unit again only when that comes out wrong: a man who walks
-- straight on is one entry a second instead of thirty. (113 men walking off the boats at Omaha took 28 KB/s
-- when each was named in every packet.)
-- One unit: its network key, x in tenths and y in fifths of a pixel, its rotation in 1/256ths of a turn (the
-- exact one comes with the ordered update once it stands), its speed along x and y in quarters of a pixel
-- a second (12 bits each).
local ENTRY, ENTRY_SIZE = "<I3i3i2I1I3", 12
local PER_PACKET = 75      -- 900 bytes: one packet on any route (net.CHUNK)
local KEEP_SENDING = 0.35  -- seconds a unit counts as moving after it last moved: its stop arrives too
local CARRY = 1.6          -- seconds a unit is carried on without news
local MOVER_AGAIN, STILL_AGAIN = 1, 3 -- seconds after which one is named again though the guess is right
local FAR_AGAIN = 2        -- the same for the units far from a teammate's screen
local REPEAT = 0.1         -- a start, a stop and a turn are said twice, this far apart: a packet can get lost
local ALIVE = 0.25         -- seconds without a packet before an empty one goes (motion.alive, the clock)
-- how far off (px) a guess may be, and in 1/256ths of a turn, by how many move at once
local TIGHT, LOOSER, LOOSEST = { 1.5, 2 }, { 2.5, 3 }, { 4, 4 }

local H = nil -- { units = { [key] = { x, y, r, vx, vy, till, at, sent } }, tick, viewers = { [seat] = { at, near } } }

-- Game 1.0's Mazocore moves the whole world 4200 px left now and then (worldOrigin.lua); its
-- shift so far is player.mazocore.offset. Packets carry it (the "o" of an "mv"), and the teammate
-- keeps every place as world x (x + offset), turned back into this screen's x with this copy's
-- own offset when shown: a place from before a shift and one from after it are the same world,
-- whichever arrives first. 0 outside Mazocore.
function motion.worldOffset(p)
    local m = type(p) == "table" and p.mazocore
    return type(m) == "table" and tonumber(m.offset) or 0
end

local function clamp(v, most) return max(-most, min(most, floor(v + 0.5))) end
local function turn(r) return floor(r / (2 * pi) * 256 + 0.5) % 256 end

function motion.hostStart() H = { units = {}, tick = 0, viewers = {} } end
function motion.hostStop() H = nil end

-- true while this unit moves, and a moment after (its place is the packets' business then)
function motion.isMoving(key, now)
    local u = H and H.units[key]
    return u ~= nil and now < u.till
end

-- the entry for a unit as it is now; `u.sent`: what the teammates will make of it
local function entryOf(key, u, now)
    if u.entryAt == now then return u.entry end
    local vx, vy = clamp(u.vx * 4, 2047), clamp(u.vy * 4, 2047)
    u.entry, u.entryAt = love.data.pack("string", ENTRY, key % 16777216, clamp(u.x * 10, 8e6), clamp(u.y * 5, 32700), turn(u.r),
        (vx + 2048) * 4096 + vy + 2048), now
    return u.entry
end

-- Host, `rate` times a second: how everybody moves, and whom to name. Then motion.packetsFor, for each teammate.
-- keyOf: element -> network key.
function motion.look(p, keyOf, now, rate)
    if not H then return end
    H.tick = H.tick + 1
    local allowed = (H.movers or 0) > 120 and LOOSEST or (H.movers or 0) > 40 and LOOSER or TIGHT
    local farTurn = max(1, floor(rate * FAR_AGAIN))
    local offset = motion.worldOffset(p)
    H.movers = 0
    local due, far, seen = {}, {}, {}
    for _, name in ipairs(motion.LISTS) do
        for _, el in ipairs(type(p[name]) == "table" and p[name] or {}) do
            local key = type(el) == "table" and keyOf[el]
            local x, y, r = key and tonumber(el.x), key and tonumber(el.y), key and (tonumber(el.rotation) or 0)
            -- (a packet holds y to +-6500 px: game 1.0 parks some men at y 10000, off the field;
            -- those go by the ordered updates alone, which carry any number)
            if key and x and y and x == x and y == y and r == r and abs(r) < 1e6 and abs(y) < 6500 then
                local wx = x + offset -- (the world's shift isn't a move)
                local u = H.units[key]
                if not u then
                    u = { till = -1, vx = 0, vy = 0 }
                    H.units[key] = u
                end
                if u.wx then
                    local gone, dx, dy = now - u.at, wx - u.wx, y - u.y
                    if abs(dx) > 0.02 or abs(dy) > 0.02 or abs(u.r - r) > 0.002 then u.till = now + KEEP_SENDING end
                    if gone > 0 then
                        local vx, vy = dx / gone, dy / gone
                        if gone > 0.5 or abs(dx) + abs(dy) > 200 then vx, vy = 0, 0 end -- (a jump, no walk)
                        -- frames differ a little in length, so the speed seems to: smoothed, unless it really changed
                        local other = abs(vx - u.vx) + abs(vy - u.vy)
                        if other > 3 + 0.25 * (abs(u.vx) + abs(u.vy)) then
                            u.vx, u.vy = vx, vy
                        else
                            u.vx, u.vy = u.vx + (vx - u.vx) * 0.3, u.vy + (vy - u.vy) * 0.3
                        end
                    end
                end
                u.x, u.y, u.r, u.wx, u.at = x, y, r, wx, now
                seen[key] = true
                local moving = now < u.till
                if moving then H.movers = H.movers + 1 end
                local s, name_it, new = u.sent, true, true
                if s then
                    local age = min(now - s.at, CARRY)
                    local off = max(abs(s.wx + s.vx * age - wx), abs(s.y + s.vy * age - y))
                    local turned = abs((turn(r) - s.turn + 128) % 256 - 128)
                    new = off > allowed[1] or turned >= allowed[2]
                    name_it = new or now - s.at >= (moving and MOVER_AGAIN or STILL_AGAIN) or (s.again and now >= s.again)
                end
                if name_it then
                    local entry = entryOf(key, u, now)
                    due[#due + 1] = key
                    local again = new and s and abs(u.vx - s.vx) + abs(u.vy - s.vy) > max(4, 0.25 * (abs(s.vx) + abs(s.vy)))
                    s = s or {}
                    s.wx, s.y, s.vx, s.vy, s.turn, s.at, s.again = wx, y, clamp(u.vx * 4, 2047) / 4, clamp(u.vy * 4, 2047) / 4,
                        turn(r), now, again and now + REPEAT or nil
                    u.sent, u.entry = s, entry
                end
                if (key + H.tick) % farTurn == 0 then far[#far + 1] = key end
            end
        end
    end
    for key in pairs(H.units) do if not seen[key] then H.units[key] = nil end end
    H.due, H.far, H.now = due, far, now
end

-- What this teammate gets of it, as texts. near: key -> false for the units far from their screen (nil: none is).
-- A unit that comes near is named at once.
function motion.packetsFor(seat, near)
    if not H or not H.due then return {} end
    local v = H.viewers[seat]
    if not v then
        v = { at = -1, away = {} }
        H.viewers[seat] = v
    end
    local out, parts, named = {}, {}, {}
    local function name_it(key)
        local u = H.units[key]
        if named[key] or not u then return end
        named[key] = true
        parts[#parts + 1] = entryOf(key, u, H.now)
        if #parts == PER_PACKET then
            out[#out + 1] = table.concat(parts)
            parts = {}
        end
    end
    for _, key in ipairs(H.due) do if not near or near[key] ~= false then name_it(key) end end
    for key in pairs(v.away) do
        if not near or near[key] ~= false then
            v.away[key] = nil
            name_it(key)
        end
    end
    if near then
        for _, key in ipairs(H.far) do if near[key] == false then name_it(key) end end
        if v.near ~= near then -- (a new table each time somebody looked who is near)
            v.near = near
            for key, is in pairs(near) do if is == false then v.away[key] = true end end
        end
    end
    if #parts > 0 then out[#out + 1] = table.concat(parts) end
    if #out == 0 and H.now - v.at >= ALIVE then out[1] = "" end
    if #out > 0 then v.at = H.now end
    return out
end

-- ---------------------------------------------------------------- the teammate's side
local HOLD = 0.12        -- the longest a correction is spread over
local TELEPORT = 400     -- px: not a walk, a jump
local DELAY_MIN, DELAY_MAX = 0.03, 0.25
local KEEP = 8           -- places kept per unit

local C = nil
local function reset()
    C = { units = {}, own = {}, dots = {}, heard = -1e9 }
end
motion.clientReset = reset
reset()

-- where place `p` has its unit at the host's time t
local function carried(p, t)
    local on = max(0, min(CARRY, t - p.ht))
    return p.x + p.vx * on, p.y + p.vy * on
end

-- A place of unit `key` at the host's time `ht`, and its speed. Only news counts.
local function place(key, ht, x, y, r, vx, vy)
    local u = C.units[key]
    if not u then
        u = { n = 0 }
        C.units[key] = u
    end
    local last = u[u.n]
    if last and ht <= last.ht then return end
    if u.n == KEEP then table.remove(u, 1) else u.n = u.n + 1 end
    u[u.n] = { ht = ht, x = x, y = y, r = r, vx = vx or 0, vy = vy or 0, from = C.clock }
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
        if gap < 0.07 then C.gap = (C.gap or gap) * 0.9 + gap * 0.1 end -- (a longer one: nothing to say)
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
        local key, x, y, r, v = love.data.unpack(ENTRY, d, at)
        place(key, ht, x / 10 + o, y / 5, r / 256 * 2 * pi, (floor(v / 4096) - 2048) / 4, (v % 4096 - 2048) / 4)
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
    local wasx, wasy = last.x, last.y
    if u then wasx, wasy = carried(last, ht) end
    local x = tonumber(d.x) and (tonumber(d.x) + o) or (u and wasx) or (tonumber(el.x) and el.x + o)
    local y = tonumber(d.y) or wasy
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
    local i = u.n
    while i > 1 and u[i].ht > t do i = i - 1 end
    local a, b = u[i], u[i + 1]
    if a.ht > t then return a.x, a.y, a.r, 0 end -- (all its news are still to come)
    local x, y = carried(a, t)
    local moving = t - a.ht < CARRY and sqrt(a.vx * a.vx + a.vy * a.vy) or 0
    if not b then return x, y, a.r, moving end
    -- the next place is known: what the guess is off by there, spread over the time until then
    local gx, gy = carried(a, b.ht)
    local dx, dy = b.x - gx, b.y - gy
    if abs(dx) + abs(dy) > TELEPORT then return x, y, a.r, 0 end
    local from = max(a.ht, b.ht - HOLD, min(b.from or a.ht, b.ht - 0.001))
    if t <= from then return x, y, a.r, moving end
    local k = (t - from) / (b.ht - from)
    return x + dx * k, y + dy * k, between(a.r, b.r, k), max(moving, sqrt(b.vx * b.vx + b.vy * b.vy))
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
