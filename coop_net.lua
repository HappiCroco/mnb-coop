-- =============================================================================
-- CO-OP NETWORK + LOBBY SESSION
-- LÖVE's built-in enet (UDP). The host owns the lobby: seats 1-4 (1 = host),
-- who is ready, and everyone's card data. Clients only ask; the host decides
-- and broadcasts the result.
--
-- Channels: 0 = the lobby and orders, 1 = the battle's updates, both reliable and in order;
-- 2 = loose: a packet may be lost and nothing waits for it. Positions (coop_motion.lua), and second
-- copies of the ordered packets, so that a lost one is made good at once (SECOND COPIES below).
--
-- The host guards itself (our own free "firewall", see GUARD below): a join code,
-- a short deadline to say hello, per-connection rate limits, strikes for junk,
-- and kicks. Anything that fails is dropped before it costs more than a check.
-- =============================================================================
local codec = require("includes/mods/mnb_coop/coop_codec")
local profile = require("includes/mods/mnb_coop/coop_profile")
local modcheck = require("includes/mods/mnb_coop/coop_mods")

local net = {}
-- Mod differences (coop_mods.lua): host: [seat] = that teammate's list of differences;
-- teammate: [1] = theirs against the host's. Swapped at hello / welcome.
net.modDiffs = {}

-- System messages: lines in the chat that nobody typed ("Ann joined the game"). kind: 1 news,
-- 2 worth a look, 3 serious. net.onSystem(text, kind) shows one (coop_comms.lua).
local function system(text, kind)
    if not net.onSystem then return end
    local ok, err = pcall(net.onSystem, text, kind or 1)
    if not ok then print("[mnb_coop] system message: " .. tostring(err)) end
end

-- which mods are missing, and on whose side (who: see modcheck.messages)
local function noteMods(diffs, who)
    for _, m in ipairs(modcheck.messages(diffs, who)) do system(m.text, m.sev) end
end

net.VERSION = "1.18.2" -- co-op protocol; must match on both sides
net.DEFAULT_PORT = 47913
-- enet peer timeout (ms): give up on a peer after `min` once its unanswered packets have
-- been resent the limit, and after `max` in any case. Was 3000/8000 (a crashed game noticed
-- fast), but a slow college line or a VPN stalls for longer and the teammate was dropped
-- after a few seconds of play. 8 s / 20 s rides that out; a crash is
-- still noticed within ~20 s instead of enet's 30.
net.TIMEOUT = { 8000, 20000 }
net.MAX_SEATS = 3     -- up to 3 players for now; 4 players with 3 soldiers each comes later
-- A mod with a battle of its own for more players raises it: mnbCoopExtensions.seats = 48 (hostGame reads it;
-- everybody has that mod, so the teammates' side allows as many).
net.SEATS_MOST = 64
net.SEAT_COLORS = { { 101, 24, 24 }, { 40, 90, 160 }, { 70, 130, 50 }, { 190, 140, 30 } }
-- seats past those four: a colour each, as far from its neighbours' as a turn by the golden angle gets
for i = 5, net.SEATS_MOST do
    local h, c = (i * 0.381966) % 1 * 6, {}
    for k, from in ipairs({ 0, 4, 2 }) do c[k] = math.floor(50 + 140 * math.max(0, math.min(1, math.abs((h + from) % 6 - 3) - 1))) end
    net.SEAT_COLORS[i] = c
end
local OWN_SEATS = net.MAX_SEATS
local function seatLimit()
    local ext = rawget(_G, "mnbCoopExtensions")
    local n = math.max(type(ext) == "table" and tonumber(ext.seats) or 0, tonumber(net.option("seats", OWN_SEATS)) or 0)
    return math.max(net.MAX_SEATS, OWN_SEATS, math.min(net.SEATS_MOST, math.floor(n)))
end

net.role = "offline" -- "offline" | "host" | "client" | "connecting"
net.status = "Offline"
net.mySeat = nil
net.seats = {} -- [seat] = { name, steamId, show, face, ready, ping, avatar (Image) }
net.port = net.DEFAULT_PORT

local enet = nil
local host = nil        -- enet host (a client joining over Steam: the Steam transport)
local shost = nil       -- host: the Steam transport, next to the enet host (coop_steam.lua)
local server = nil      -- client: the peer we connected to
net.steam = nil         -- coop_steam (set by mnb_coop_main): connections over Steam's relays
local peerSeat = {}     -- host: peer -> seat
local seatPeer = {}     -- host: seat -> peer
local avatarBytes = {}  -- host: seat -> png bytes, to forward to late joiners
local avatarImages = {} -- client: seat -> Image (avatars can arrive before the lobby list)
local lastLobbySent = 0
local myJoinCode = nil  -- client: the code we join with

net.joinCode = nil      -- host: code joiners must give (nil = open lobby)
net.blocked = 0         -- host: connections the guard has thrown out

-- A co-op option: modLibrary if it's installed, else the menu's saved value (QuarterMaster 1.8's
-- QM.settings, or the old standalone GMenu's), else `default` (the same default as config.lua).
-- Co-op works without modLibrary and without a menu.
function net.option(id, default)
    local v
    if modLibrary and modLibrary.option then
        v = modLibrary.option("mnb_coop", id)
    else
        local qm = rawget(_G, "QM")
        local qs = type(qm) == "table" and type(rawget(qm, "settings")) == "table" and qm.settings.mnb_coop
        if type(qs) == "table" then v = qs[id] end
        if v == nil then
            local gm = rawget(_G, "GMenu")
            local saved = gm and gm.savedSettings and gm.savedSettings.mnb_coop
            if saved then v = saved[id] end
        end
    end
    if v == nil then return default end
    return v
end

function net.isOn(id, default)
    local v = net.option(id, default)
    return v == true or v == 1
end

local function log(fmt, ...)
    if net.isOn("debug", false) then print("[mnb_coop] " .. string.format(fmt, ...)) end
end

local function loadEnet()
    if enet then return true end
    local ok, mod = pcall(require, "enet")
    if ok then
        enet = mod
        return true
    end
    net.status = "Networking (enet) is not available in this game build"
    return false
end

-- ---------------------------------------------------------------- stats
-- Shown by the network stats panel (coop_hud.lua). Rates are per second, measured
-- over the last full second; byte counts come from enet and include its overhead.
net.stats = { upRate = 0, downRate = 0, totalUp = 0, totalDown = 0, msgsOutRate = 0, msgsInRate = 0 }
local statWindow = { at = 0, up = 0, down = 0, msgsOut = 0, msgsIn = 0 }

local function countIn() statWindow.msgsIn = statWindow.msgsIn + 1 end

local function updateStats(...)
    local now = love.timer.getTime()
    local s = net.stats
    s.totalUp, s.totalDown = 0, 0
    for _, h in pairs({ ... }) do
        s.totalUp, s.totalDown = s.totalUp + h:total_sent_data(), s.totalDown + h:total_received_data()
    end
    local dt = now - statWindow.at
    if dt >= 1 then
        s.upRate = (s.totalUp - statWindow.up) / dt
        s.downRate = (s.totalDown - statWindow.down) / dt
        s.msgsOutRate = statWindow.msgsOut / dt
        s.msgsInRate = statWindow.msgsIn / dt
        statWindow.at, statWindow.up, statWindow.down, statWindow.msgsOut, statWindow.msgsIn = now, s.totalUp, s.totalDown, 0, 0
    end
end

-- Ping (round trip, ms) per seat as this machine sees it: the host measures every
-- player, a client only measures the host (seat 1).
function net.pings()
    local out = {}
    if net.role == "host" then
        for seat, peer in pairs(seatPeer) do out[seat] = { avg = peer:round_trip_time(), last = peer:last_round_trip_time() } end
    elseif server and net.role == "client" then
        out[1] = { avg = server:round_trip_time(), last = server:last_round_trip_time() }
    end
    local sim = net.simLag() -- (a simulated ping counts, testing)
    if sim > 0 then
        for _, p in pairs(out) do p.avg, p.last = p.avg + sim, p.last + sim end
    end
    return out
end

-- ---------------------------------------------------------------- sending
-- Every packet on the wire stays under CHUNK bytes. enet splits a bigger one into
-- fragments of its own MTU (1400 + headers), and on some routes (a playit.gg tunnel,
-- PPPoE, a VPN) packets that size never arrive: small ones get through, so the join
-- works, but the first big message (an avatar) never completes, and since channel 0 is
-- reliable and ordered, nothing after it arrives either (a teammate on another PC sat
-- "Connected" with 0/3 players). So we split big messages ourselves:
--   "\0<total>:<first piece>" then "\0<piece>"..., in order on the same channel,
-- reassembled before decoding. A codec message never starts with "\0".
local CHUNK = 1000
net.CHUNK = CHUNK
local CHANNELS, LOOSE = 3, 2

-- SECOND COPIES (2026-12-22). An ordered packet that gets lost is sent again only a round trip or more
-- later, and everything behind it waits: on a 150 ms line losing 2%, one update in eight came too
-- late for the smoothing (tests/linetest). So each ordered packet goes out again a few hundredths of a
-- second later, in the lane where packets may be lost. Whichever comes first counts; the others are
-- dropped. The ordered one stays the guarantee. Not for big messages (a whole battle, an avatar), and
-- not to someone whose line is full (net.restCopies). The host sends one copy, and a second one to a
-- teammate whose window reports losses (net.lineLoss, in its "lag" message); a teammate's few orders
-- always get two.
--   Nothing is added to the ordered packets: both sides count them, channel by channel, from the
--   connection on. A packet of copies: "\1", then for each: channel, its number there, length, itself.
local COPY = { TIMES = 2, GAP = 0.02, BIGGEST = 4, AHEAD = 64, HEAD = "<I1I4I2", HEAD_SIZE = 7, REST = 60, REST_MAX = 600 }
COPY.FULL = 120                    -- ms: a round trip this much above the line's best means packets are queueing on it
COPY.LATE = 0.1                    -- seconds after its copy: the ordered packet was lost, or waited for a lost one
COPY.SLOW = 40 * 1024              -- bytes a second: how fast a big message is taken to get through
COPY.LOSSY, COPY.FINE = 0.06, 0.01 -- share of such packets: a second copy above the first, one again below the other
-- On a line that has lost nothing for CLEAN_FOR seconds the copies are half of all that goes out, for nothing:
-- then only every SPARE-th packet gets one, enough to notice a loss. The first one brings them all back.
COPY.CLEAN, COPY.CLEAN_FOR, COPY.SPARE = 0.002, 20, 4
net.COPY = COPY
local lanes = setmetatable({}, { __mode = "k" }) -- peer -> { sent, got, came, held, at (by channel), out, loss, theirs }

local function laneOf(peer)
    local l = lanes[peer]
    if not l then
        l = { sent = { [0] = 0, 0 }, got = { [0] = 0, 0 }, came = { [0] = 0, 0 }, held = { [0] = {}, {} }, at = { [0] = {}, {} }, out = {},
            loss = 0, times = 1 }
        lanes[peer] = l
    end
    return l
end

-- Are packets queueing up on this line? (the round trip against the best of the last minute or two)
local function lineFull(peer, l, now)
    if now < (l.askAt or 0) then return l.full end
    l.askAt = now + 0.1
    local ok, rtt = pcall(function() return peer:round_trip_time() end)
    if not ok or type(rtt) ~= "number" then return false end
    if not l.bestAt or now - l.bestAt > 60 then l.best, l.bestB, l.bestAt = l.bestB or rtt, rtt, now end
    l.bestB = math.min(l.bestB, rtt)
    l.full = rtt > math.min(l.best, l.bestB) + COPY.FULL
    return l.full
end

local function sendOrdered(peer, data, channel, copies)
    peer:send(data, channel, "reliable")
    local l = laneOf(peer)
    if not l.sent[channel] then return end
    l.sent[channel] = l.sent[channel] + 1
    local now = love.timer.getTime()
    if copies and l.clean and net.role == "host" and l.sent[channel] % COPY.SPARE ~= 0 then copies = false end
    if copies and now >= (l.restUntil or 0) and not lineFull(peer, l, now) then
        l.out[#l.out + 1] = { ch = channel, n = l.sent[channel], data = data,
            left = net.role == "host" and math.min(l.times, COPY.TIMES) or COPY.TIMES, due = now + COPY.GAP }
    end
end

-- The copies whose time has come, as few packets as they fit in. True if any went out.
local function sendCopies()
    local now, any = love.timer.getTime(), false
    for peer, l in pairs(lanes) do
        if #l.out > 0 then
            local keep, parts, size = {}, {}, 0
            local function out()
                if #parts > 0 then
                    pcall(peer.send, peer, "\1" .. table.concat(parts), LOOSE, "unsequenced")
                    parts, size, any = {}, 0, true
                end
            end
            for _, c in ipairs(l.out) do
                if now >= c.due then
                    if size + #c.data > CHUNK then out() end
                    parts[#parts + 1] = love.data.pack("string", COPY.HEAD, c.ch, c.n, #c.data) .. c.data
                    size = size + #c.data + COPY.HEAD_SIZE
                    c.left, c.due = c.left - 1, now + COPY.GAP
                end
                if c.left > 0 then keep[#keep + 1] = c end
            end
            out()
            l.out = keep
        end
    end
    return any
end

-- the next packets in line, if their copies are here already
local function giveHeld(peer, l, ch, take)
    while lanes[peer] == l do -- (a message can end the session)
        local data = l.held[ch][l.got[ch] + 1]
        if not data then return end
        l.got[ch] = l.got[ch] + 1
        l.held[ch][l.got[ch]] = nil
        l.at[ch][l.got[ch]] = love.timer.getTime()
        take(data, ch)
    end
end

-- An ordered packet came: take(data, channel), unless its copy was here first.
local function orderedCame(peer, ch, data, take)
    local l = laneOf(peer)
    if not l.came[ch] then return take(data, ch) end
    local n = l.came[ch] + 1
    l.came[ch] = n
    local copyAt = l.at[ch][n]
    l.at[ch][n] = nil
    l.loss = l.loss * 0.99 + (copyAt and love.timer.getTime() - copyAt > COPY.LATE and 0.01 or 0)
    if n <= l.got[ch] then return end
    l.got[ch] = l.came[ch]
    l.held[ch][l.got[ch]] = nil
    take(data, ch)
    giveHeld(peer, l, ch, take)
end

-- A packet of copies came. False if it isn't one.
local function copiesCame(peer, packet, take)
    local l, at = laneOf(peer), 2
    while at <= #packet do
        if at + COPY.HEAD_SIZE - 1 > #packet then return false end
        local ch, n, size = love.data.unpack(COPY.HEAD, packet, at)
        at = at + COPY.HEAD_SIZE
        if not l.got[ch] or size == 0 or size > CHUNK or at + size - 1 > #packet then return false end
        if n > l.got[ch] and n <= l.got[ch] + COPY.AHEAD then l.held[ch][n] = packet:sub(at, at + size - 1) end
        at = at + size
    end
    for ch = 0, 1 do giveHeld(peer, l, ch, take) end
    return true
end

local function put(peer, data, channel)
    channel = channel or 0
    if #data <= CHUNK then
        sendOrdered(peer, data, channel, true)
    else
        local head = "\0" .. #data .. ":"
        local first = CHUNK - #head
        -- (on a line that carries 60 KB/s, copying the bursts too made twice as many updates late: only
        -- where packets do get lost. And none at all while a whole battle is on its way.)
        local l, copies = laneOf(peer), #data <= COPY.BIGGEST * CHUNK
        if not copies then l.restUntil = math.max(l.restUntil or 0, love.timer.getTime() + math.min(10, #data / COPY.SLOW)) end
        copies = copies and (l.times > 1 or net.role ~= "host")
        sendOrdered(peer, head .. data:sub(1, first), channel, copies)
        for i = first + 1, #data, CHUNK - 1 do
            sendOrdered(peer, "\0" .. data:sub(i, i + CHUNK - 2), channel, copies)
        end
    end
    statWindow.msgsOut = statWindow.msgsOut + 1
end
net._put = put

-- Receiving: returns the whole message once its last piece is in (nil before), or
-- nil, "bad" for a malformed or too-big one. `pending` is per peer and channel.
local pending = setmetatable({}, { __mode = "k" })
local function reassemble(peer, channel, data, maxTotal)
    if data:byte(1) ~= 0 then return data end
    local byPeer = pending[peer]
    if not byPeer then byPeer = {} pending[peer] = byPeer end
    local p = byPeer[channel]
    if not p then
        local total, rest = data:match("^%z(%d+):(.*)$")
        total = tonumber(total)
        if not total or total <= CHUNK or total > maxTotal then return nil, "bad" end
        p = { total = total, got = #rest, parts = { rest } }
        byPeer[channel] = p
    else
        local piece = data:sub(2)
        p.parts[#p.parts + 1] = piece
        p.got = p.got + #piece
    end
    if p.got > p.total then
        byPeer[channel] = nil
        return nil, "bad"
    end
    if p.got == p.total then
        byPeer[channel] = nil
        return table.concat(p.parts)
    end
    return nil
end
net._reassemble = reassemble
net._lanes = { ordered = orderedCame, copies = copiesCame, send = sendCopies, of = laneOf } -- (tests)

-- A connection begins or ends: nothing of an earlier one in the same slot stays.
local function clearLanes(peer) lanes[peer], pending[peer] = nil, nil end

local function send(peer, msg, channel)
    if not peer then return end
    local ok, data = pcall(codec.encode, msg)
    if ok then put(peer, data, channel) end
end

local function broadcast(msg, except)
    if next(seatPeer) == nil then return end
    local ok, data = pcall(codec.encode, msg) -- (written once, whoever it is for)
    if not ok then return end
    for _, peer in pairs(seatPeer) do
        if peer ~= except then put(peer, data) end
    end
end

-- Battle sync (coop_battle.lua) sends data it has already encoded and packed.
function net.sendRawTo(seat, data, channel)
    local peer = seatPeer[seat]
    if not peer then return end
    put(peer, data, channel)
end

-- skipSeats: optional set of seats that don't get this one
function net.broadcastRaw(data, channel, skipSeats)
    for seat, peer in pairs(seatPeer) do
        if not (skipSeats and skipSeats[seat]) then put(peer, data, channel) end
    end
end

-- Host: a small packet for everyone that may get lost, and holds nothing up (a channel of its own:
-- enet makes a loose packet wait for the ordered ones sent before it on the same channel).
function net.broadcastLoose(data)
    if #data > CHUNK then return end
    -- ("unsequenced": enet throws away an "unreliable" one that a later one overtook, 10% of them on an
    -- uneven line; coop_motion.lua sorts them out unit by unit)
    for _, peer in pairs(seatPeer) do pcall(peer.send, peer, data, LOOSE, "unsequenced") end
    statWindow.msgsOut = statWindow.msgsOut + 1
end

-- Host: the same for one teammate.
function net.sendLooseTo(seat, data)
    local peer = seatPeer[seat]
    if not peer or #data > CHUNK then return end
    pcall(peer.send, peer, data, LOOSE, "unsequenced")
    statWindow.msgsOut = statWindow.msgsOut + 1
end

-- Send what's queued now instead of at the next frame's service call.
function net.flush()
    sendCopies()
    if host then pcall(host.flush, host) end
    if shost then pcall(shost.flush, shost) end
end

-- Host: this teammate's line can't carry it all (the automatic rate just went down for them): no second
-- copies for a minute, and twice as long each time it happens again. (Behind because packets get lost,
-- on a line that isn't full: then the copies are what helps.)
function net.restCopies(seat)
    local peer = seatPeer[seat]
    if not peer then return end
    local l = laneOf(peer)
    if l.times > 1 and not l.full then return end
    l.rest = math.min(COPY.REST_MAX, (l.rest or COPY.REST / 2) * 2)
    l.restUntil, l.out = love.timer.getTime() + l.rest, {}
end

-- Teammate: the share of the host's ordered packets that came late, their copy long here (0 to 1).
function net.lineLoss()
    local l = server and lanes[server]
    return l and l.loss or 0
end

-- Host: what a teammate's window reports of it.
function net.noteLoss(seat, share)
    local peer = seatPeer[seat]
    share = tonumber(share)
    if not peer or not share then return end
    local l = laneOf(peer)
    if share > COPY.LOSSY then l.times = 2 elseif share < COPY.FINE then l.times = 1 end
    local now = love.timer.getTime()
    if share > COPY.CLEAN then l.cleanSince = nil else l.cleanSince = l.cleanSince or now end
    l.clean = l.cleanSince ~= nil and now - l.cleanSince >= COPY.CLEAN_FOR
end



-- Client: an order or a roster for the host (coop_squad.lua, coop_campaign.lua).
function net.sendToHost(msg)
    if net.role == "client" and server then send(server, msg) end
end

-- Host: a message for one seat (mission results).
function net.sendTo(seat, msg)
    if net.role == "host" then send(seatPeer[seat], msg) end
end

-- Hooks set by coop_battle.lua / coop_squad.lua:
--   net.onHostMessage(msg)            client: a message from the host that the lobby doesn't handle
--   net.onSeatJoined(seat)            host: a player got a seat
--   net.onReset()                     the session closed (left, kicked, disconnected, new lobby)
--   net.onClientMessage(seat, msg)    host: an order from a seated player; returns true if understood
--   net.onSeatLeft(seat)              host: a seated player left or was removed
--   net.onSeatWhere(seat, from, to)   host: a player went somewhere else (net.WHERE)
--   net.onSystem(text, kind)          a system message for this screen
--   net.onWelcome()                   client: the host gave us a seat

-- ---------------------------------------------------------------- GUARD
-- What a stranger who finds the address can do: open a connection and send data.
-- Every connection gets a few seconds to prove it's a co-op player (right version,
-- right join code). Until then, and afterwards too, each one is limited in how
-- much it may send; junk earns strikes; too much of either and it's cut off.
local GUARD = {
    MAX_PEERS = 16,          -- enet slots: room for players plus a few strangers being turned away
    HELLO_TIMEOUT = 5,       -- seconds to send a valid hello
    MAX_PACKET = 200 * 1024, -- an avatar is ~50 KB; nothing legit is bigger
    MAX_MSGS = 60,           -- per second per connection
    MAX_BYTES = 400 * 1024,  -- per second per connection
    MAX_STRIKES = 5,         -- malformed or unexpected messages
}
net.GUARD = GUARD
local guard = {}                               -- host: peer -> { joinedAt, strikes, msgs, bytes, window }
local kickedIds = {}                           -- host: steamId -> true, refused for the rest of this lobby
local CODE_CHARS = "ACDEFGHJKMNPQRTUVWXY34679" -- no look-alikes (0/O, 1/I, 5/S, 8/B)

local hostDisconnect                           -- defined below

local function drop(peer, why)
    if peerSeat[peer] then hostDisconnect(peer, "was disconnected (bad messages)") end
    guard[peer] = nil
    clearLanes(peer)
    pcall(peer.disconnect_now, peer)
    net.blocked = net.blocked + 1
    log("dropped a connection: %s", why)
end

local function strike(peer, why)
    local g = guard[peer]
    if not g then return end
    g.strikes = g.strikes + 1
    if g.strikes >= GUARD.MAX_STRIKES then drop(peer, "too much junk (" .. why .. ")") end
end

-- true if this packet may be looked at. kind "piece": a piece of a split message, counts
-- its bytes; kind "whole": that message once it's reassembled, counts once as a message
-- (its bytes were counted piece by piece); otherwise a plain packet counts both.
local function admit(peer, size, kind)
    local g = guard[peer]
    if not g then return false end
    local now = love.timer.getTime()
    if now - g.window >= 1 then g.window, g.msgs, g.bytes = now, 0, 0 end
    if kind == "piece" then
        g.bytes = g.bytes + size
        if g.bytes > GUARD.MAX_BYTES then
            drop(peer, "flooding")
            return false
        end
        return true
    end
    g.msgs = g.msgs + 1
    if kind ~= "whole" then g.bytes = g.bytes + size end
    if g.msgs > GUARD.MAX_MSGS or g.bytes > GUARD.MAX_BYTES then
        drop(peer, "flooding")
        return false
    end
    if size > GUARD.MAX_PACKET then
        strike(peer, "oversized packet")
        return false
    end
    return true
end

function net.newJoinCode()
    local code = {}
    for i = 1, 5 do
        local n = love.math.random(1, #CODE_CHARS)
        code[i] = CODE_CHARS:sub(n, n)
    end
    net.joinCode = table.concat(code)
    return net.joinCode
end

-- ---------------------------------------------------------------- my card
local function myCard()
    return {
        name = profile.name(),
        steamId = profile.steamId(),
        show = profile.showcase(),
        face = profile.face(),
        ready = false,
    }
end

local function cleanCard(c)
    -- a remote card: keep only the fields we know, with the types we expect
    if type(c) ~= "table" then return nil end
    local out = {}
    out.name = type(c.name) == "string" and c.name:sub(1, 32) or "Soldier"
    out.steamId = type(c.steamId) == "string" and c.steamId:match("^%d+$") and c.steamId or nil
    out.show = type(c.show) == "table" and { kind = tostring(c.show.kind or "none"):sub(1, 10), n = tonumber(c.show.n) } or { kind = "none" }
    local f = type(c.face) == "table" and c.face or {}
    out.face = { eyes = tonumber(f.eyes) or 1, nose = tonumber(f.nose) or 1, mouth = tonumber(f.mouth) or 1, hair = tonumber(f.hair) or 1 }
    out.ready = c.ready == true
    local ping = tonumber(c.ping)
    out.ping = ping and ping == ping and math.max(0, math.min(99999, ping)) or nil
    out.where = net.WHERE[c.where] and c.where or nil
    -- (set by the host, never by the player: the host overwrites both for what joiners send)
    if c.verified == false then out.verified = false end -- joined by address: the Steam id is only his word
    if c.mod == true then out.mod = true end -- a moderator (net.setModerator)
    if c.muted == true then out.muted = true end -- his chat isn't passed on (net.modAction)
    if type(c.flags) == "table" then
        out.flags = {}
        for k = 1, math.min(6, #c.flags) do
            if type(c.flags[k]) == "string" then out.flags[#out.flags + 1] = c.flags[k]:gsub("%c", " "):sub(1, 80) end
        end
        if #out.flags == 0 then out.flags = nil end
    end
    return out
end

-- Host: the card a joiner sent, with what only the host knows put on it. Over Steam the
-- connection itself says who he is (Steam checked it): his card can't claim another Steam id
-- (security pass 2026-12-21: the id is the key for kicks and for a teammate's war kept here).
-- By address nothing checks it: "verified = false" says so on his card.
local function hostCard(card, peer, old)
    card.verified, card.flags = nil, old and old.flags or nil
    card.mod, card.muted = old and old.mod or nil, old and old.muted or nil -- (the host's to give, never claimed)
    if peer and peer.sid then
        card.steamId = peer.sid
    else
        card.verified = false
    end
    return card
end
net._hostCard = hostCard -- (tests)

-- Host: what the fair-play checks found on a player's save (coop_integrity.lua), for his card.
function net.setFlags(seat, flags)
    local s = net.seats[seat]
    if not s or seat == 1 then return end
    s.flags = (type(flags) == "table" and #flags > 0) and flags or nil
    lastLobbySent = 0
end

-- ---------------------------------------------------------------- moderators (1.9.0)
-- For games with strangers (the owner's event with Urb): the host makes a player a moderator by
-- clicking his card, or lists Steam ids beforehand (co-op settings, `moderators`): whoever joins
-- through Steam with a listed id is one at once. A moderator can mute a player's chat and send him
-- out of the lobby, like the host; nobody but the host acts on the host or on another moderator.
-- Joined by address, a Steam id is only the joiner's word: the list never counts for him.
function net.isModerator(seat)
    if seat == 1 then return true end
    local s = net.seats[seat]
    return s ~= nil and s.mod == true
end

-- the moderators setting: "id,id,..." (coop_profile.lua)
local function moderatorIds()
    local ids, text = {}, type(profile.settings) == "table" and tostring(profile.settings.moderators or "") or ""
    for id in text:gmatch("%d+") do ids[#ids + 1] = id end
    return ids
end

local function listedModerator(steamId)
    if type(steamId) ~= "string" then return false end
    for _, id in ipairs(moderatorIds()) do if id == steamId then return true end end
    return false
end

-- Host: seat becomes (or stops being) a moderator. One who joined through Steam is remembered (or
-- forgotten) in the moderators setting, so next time he is one as he joins.
function net.setModerator(seat, on)
    local s = net.seats[seat]
    if net.role ~= "host" or not s or seat == 1 then return false end
    s.mod = on == true or nil
    net.status = s.name .. (s.mod and " is a moderator" or " is no longer a moderator")
    lastLobbySent = 0
    if s.steamId and s.verified ~= false then
        local keep = {}
        for _, id in ipairs(moderatorIds()) do if id ~= s.steamId then keep[#keep + 1] = id end end
        if s.mod then keep[#keep + 1] = s.steamId end
        profile.settings.moderators = table.concat(keep, ",")
        pcall(profile.saveSettings)
    end
    return true
end

-- Host: what moderator `by` (or the host, 1) does to `target`: "kick", "mute", "unmute".
-- False with why when it isn't allowed.
function net.modAction(by, act, target)
    if net.role ~= "host" then return false, "only the host" end
    target = tonumber(target)
    local s = target and net.seats[target]
    if not net.isModerator(by) then return false, "not a moderator" end
    if not s or target == 1 or target == by then return false, "not someone you can do that to" end
    if by ~= 1 and s.mod then return false, "only the host can do that to a moderator" end
    local who = by == 1 and "the host" or ("moderator " .. tostring(net.seats[by] and net.seats[by].name))
    if act == "kick" then
        net.kick(target, "Removed from the lobby by " .. who, who)
    elseif act == "mute" or act == "unmute" then
        s.muted = act == "mute" or nil
        net.status = s.name .. (s.muted and " was muted by " or " was unmuted by ") .. who
        lastLobbySent = 0
    else
        return false, "unknown"
    end
    log("%s: %s on seat %d", who, act, target)
    return true
end

-- Teammate who is a moderator: ask the host to do it.
function net.sendModAction(act, target)
    if net.role == "host" then return net.modAction(1, act, target) end
    net.sendToHost({ t = "mod", act = act, seat = target })
    return true
end

-- lobby view sent to clients: cards without the avatar images
local function lobbyView()
    local seats = {}
    for i = 1, net.MAX_SEATS do
        local s = net.seats[i]
        if s then
            seats[i] = { name = s.name, steamId = s.steamId, show = s.show, face = s.face, ready = s.ready, ping = s.ping,
                where = s.where, verified = s.verified, flags = s.flags, mod = s.mod, muted = s.muted }
        else
            seats[i] = false
        end
    end
    return seats
end

local function freeSeat()
    for i = 2, net.MAX_SEATS do
        if not net.seats[i] then return i end
    end
    return nil
end

local function setAvatar(seat, data)
    local s = net.seats[seat]
    if s and data then s.avatar = profile.imageFromBytes(data, "seat" .. seat) end
end

-- The lobby list goes out when something in it is new (lastLobbySent = 0: now), and every LOBBY.AGAIN seconds
-- in any case. The pings on the cards, which are new all the time, go by themselves: small, and
-- less often the more players there are. (The whole list went to everybody every second: with 48 players
-- that alone was 2.5 Mbit/s of upload.)
local LOBBY = { AGAIN = 30, PING = 1, PING_MOST = 5 }
net.LOBBY = LOBBY
local lobbyKey, lastPings = nil, 0

local function lobbyMessage()
    local squads = net.op and {} or nil
    for i = 1, squads and net.MAX_SEATS or 0 do squads[i] = net.squads[i] or false end
    return { t = "lobby", seats = lobbyView(), stage = net.stage, op = net.op, squads = squads, side = net.side,
        classic = net.classic, leader = net.leader, resume = net.resume }
end

local function sendLobby(now)
    if now - lastPings >= math.min(LOBBY.PING_MOST, math.max(LOBBY.PING, net.playerCount() / 8)) then
        lastPings = now
        local pings = {}
        for seat, peer in pairs(seatPeer) do
            local s = net.seats[seat]
            if s then
                s.ping = math.floor(peer:round_trip_time() + net.simLag() + 0.5)
                pings[seat] = s.ping
            end
        end
        if next(pings) then broadcast({ t = "pings", p = pings }) end
    end
    if lastLobbySent ~= 0 and now - lastLobbySent <= 1 then return end
    local asked = lastLobbySent == 0
    local msg = lobbyMessage()
    local pings = {}
    for i, s in ipairs(msg.seats) do if s then pings[i], s.ping = s.ping, nil end end
    local key = codec.encode(msg)
    for i, p in pairs(pings) do msg.seats[i].ping = p end
    if asked or key ~= lobbyKey or now - (net.lobbyAt or 0) > LOBBY.AGAIN then
        broadcast(msg)
        lobbyKey, net.lobbyAt = key, now
    end
    lastLobbySent = now
end

-- ---------------------------------------------------------------- host side
local function hostReceive(peer, msg)
    local seat = peerSeat[peer]
    if msg.t == "hello" then
        if seat then
            strike(peer, "second hello")
            return
        end
        if net.joinCode and tostring(msg.code or ""):upper() ~= net.joinCode then
            send(peer, { t = "refuse", why = "Wrong or missing join code (ask the host to COPY ADDRESS again)" })
            peer:disconnect_later()
            net.blocked = net.blocked + 1
            return
        end
        if msg.v ~= net.VERSION then
            send(peer, { t = "refuse", why = "Co-op version mismatch: host has " .. net.VERSION .. ", you have " .. tostring(msg.v) })
            peer:disconnect_later()
            return
        end
        if msg.game ~= currentVersion then
            send(peer, { t = "refuse", why = "Game version mismatch: host runs " .. tostring(currentVersion) })
            peer:disconnect_later()
            return
        end
        if msg.samePC == true then net.friendOnSamePC = true end -- the windows get stacked (mnb_coop_main)
        local free = freeSeat()
        if not free then
            send(peer, { t = "refuse", why = "Lobby is full" })
            peer:disconnect_later()
            return
        end
        local card = hostCard(cleanCard(msg.card) or myCard(), peer, nil)
        if card.steamId and kickedIds[card.steamId] then
            send(peer, { t = "refuse", why = "The host removed you from this lobby" })
            peer:disconnect_later()
            return
        end
        card.ready = false
        if card.verified ~= false and listedModerator(card.steamId) then card.mod = true end
        net.seats[free] = card
        peerSeat[peer], seatPeer[free] = free, peer
        -- the mod check: their list against ours (an older co-op sends none: no check)
        local mine, theirs = modcheck.mine(), modcheck.clean(msg.mods)
        net.modDiffs[free] = (mine and theirs) and modcheck.compare(mine, theirs, card.name) or nil
        send(peer, { t = "welcome", seat = free, seats = net.MAX_SEATS, mods = mine or nil })
        system(card.name .. " joined your game")
        broadcast({ t = "sys", text = card.name .. " joined the game" }, peer)
        if net.modDiffs[free] then noteMods(net.modDiffs[free], card.name) end
        -- everyone's avatar to the newcomer
        for s, bytes in pairs(avatarBytes) do send(peer, { t = "avatar", seat = s, data = bytes }) end
        net.status = card.name .. " joined"
        log("seat %d: %s joined", free, card.name)
        lastLobbySent = 0
        if net.onSeatJoined then
            local ok, err = pcall(net.onSeatJoined, free)
            if not ok then print("[mnb_coop] seat joined: " .. tostring(err)) end
        end
    elseif not seat then
        strike(peer, "message before hello") -- nothing else is accepted before hello
    elseif msg.t == "ready" then
        net.seats[seat].ready = msg.on == true
        lastLobbySent = 0
    elseif msg.t == "where" then
        -- where this player is (lobby, campaign, battle report...), shown on their card
        local from = net.seats[seat].where
        if net.WHERE[msg.w] and from ~= msg.w then
            net.seats[seat].where = msg.w
            lastLobbySent = 0
            if net.onSeatWhere then pcall(net.onSeatWhere, seat, from, msg.w) end
        end
    elseif msg.t == "card" then
        local card = cleanCard(msg.card)
        if card then
            hostCard(card, peer, net.seats[seat])
            card.ready, card.avatar, card.where = net.seats[seat].ready, net.seats[seat].avatar, net.seats[seat].where
            net.seats[seat] = card
            lastLobbySent = 0
        end
    elseif msg.t == "mod" then
        -- (a moderator's action; from anyone else it is refused, not punished: an old card)
        local ok, why = net.modAction(seat, msg.act, msg.seat)
        if not ok then send(peer, { t = "note", text = "Not done: " .. tostring(why) }) end
    elseif msg.t == "avatar" then
        if profile.isPng(msg.data) then
            avatarBytes[seat] = msg.data
            setAvatar(seat, msg.data)
            broadcast({ t = "avatar", seat = seat, data = msg.data }, peer)
        else
            strike(peer, "bad avatar")
        end
    else
        -- battle orders (coop_squad.lua) say whether they understood the message
        local ok, handled = false, false
        if net.onClientMessage then ok, handled = pcall(net.onClientMessage, seat, msg) end
        if not (ok and handled) then strike(peer, "unknown message") end
    end
end

-- Host: a system message for everyone here.
function net.announce(text, kind)
    if net.role ~= "host" then return end
    system(text, kind)
    broadcast({ t = "sys", text = text })
end

-- how: what everyone reads after his name
function hostDisconnect(peer, how)
    local seat = peerSeat[peer]
    if not seat then return end
    local name = net.seats[seat] and net.seats[seat].name or "A player"
    net.seats[seat], peerSeat[peer], seatPeer[seat], avatarBytes[seat] = nil, nil, nil, nil
    net.modDiffs[seat] = nil
    if net.leader == seat then net.leader, net.resume = 1, nil end -- the game host left: the campaign is ours again
    broadcast({ t = "gone", seat = seat })
    net.status = name .. " left"
    net.announce(name .. " " .. (how or "left the game"))
    lastLobbySent = 0
    if net.onSeatLeft then
        local ok, err = pcall(net.onSeatLeft, seat)
        if not ok then print("[mnb_coop] seat left: " .. tostring(err)) end
    end
end

-- ---------------------------------------------------------------- client side
local function clientReceive(msg)
    if msg.t == "welcome" then
        local seat = tonumber(msg.seat)
        local seats = tonumber(msg.seats)
        if seats and seats == math.floor(seats) and seats >= 2 and seats <= net.SEATS_MOST then net.MAX_SEATS = seats end
        if not seat or seat ~= math.floor(seat) or seat < 2 or seat > net.MAX_SEATS then return end
        net.role, net.mySeat = "client", seat
        net.status = "Connected"
        local mine, hostMods = modcheck.mine(), modcheck.clean(msg.mods)
        net.modDiffs = { [1] = (mine and hostMods) and modcheck.compare(hostMods, mine, "you") or nil }
        if net.modDiffs[1] then noteMods(net.modDiffs[1]) end
        local bytes = profile.avatarBytes()
        if bytes then
            send(server, { t = "avatar", data = bytes })
            -- our own card: the host forwards our avatar to everyone but us, so set it here
            -- (without this a teammate saw a default soldier's face on their own card)
            if net.mySeat then
                avatarImages[net.mySeat] = profile.imageFromBytes(bytes, "seat" .. net.mySeat)
                if net.seats[net.mySeat] then net.seats[net.mySeat].avatar = avatarImages[net.mySeat] end
            end
        end
        if net.onWelcome then
            local ok, err = pcall(net.onWelcome)
            if not ok then print("[mnb_coop] welcome: " .. tostring(err)) end
        end
    elseif msg.t == "refuse" then
        net.status = "Refused: " .. tostring(msg.why):gsub("%c", " "):sub(1, 200)
    elseif msg.t == "lobby" and type(msg.seats) == "table" then
        -- what the host is getting ready to start (the ready room), or nil
        net.stage = type(msg.stage) == "string" and (msg.stage:gsub("[%c]", " "):sub(1, 40)) or nil
        net.op = net.stage and net.cleanOp and net.cleanOp(msg.op) or nil
        net.classic = type(msg.classic) == "table" and net.cleanClassic and net.cleanClassic(msg.classic) or nil
        if net.classic then net.classic.room = msg.classic.room == true end
        net.squads = {}
        for i = 1, net.MAX_SEATS do
            local cards = net.op and type(msg.squads) == "table" and msg.squads[i]
            if type(cards) == "table" then
                net.squads[i] = {}
                for k = 1, math.min(6, #cards) do net.squads[i][k] = net.cleanCard and net.cleanCard(cards[k]) or nil end
            end
        end
        net.side = (msg.side == "us" or msg.side == "german") and msg.side or nil
        for i = 1, net.MAX_SEATS do
            local card = msg.seats[i] and cleanCard(msg.seats[i]) or nil
            if card then card.avatar = avatarImages[i] end
            net.seats[i] = card
        end
        local leader = tonumber(msg.leader)
        net.leader = leader and net.seats[leader] and leader or 1
        net.resume = net.cleanOp and net.cleanOp(msg.resume) or nil
        -- my READY click is on its way to the host: show it until the host's lobby agrees
        -- (or 3 s pass), so a lobby update sent before the click doesn't flip it back
        local mine = net.mySeat and net.seats[net.mySeat]
        if net.pendingReady ~= nil and mine then
            if mine.ready == net.pendingReady or love.timer.getTime() - (net.pendingReadyAt or 0) > 3 then
                net.pendingReady = nil
            else
                mine.ready = net.pendingReady
            end
        end
    elseif msg.t == "pings" then
        for i = 1, type(msg.p) == "table" and net.MAX_SEATS or 0 do
            local ping = tonumber(msg.p[i])
            if ping and ping == ping and net.seats[i] then net.seats[i].ping = math.max(0, math.min(99999, ping)) end
        end
    elseif msg.t == "avatar" then
        local seat = tonumber(msg.seat)
        if seat and seat >= 1 and seat <= net.MAX_SEATS then
            avatarImages[seat] = profile.imageFromBytes(msg.data, "seat" .. seat)
            if net.seats[seat] then net.seats[seat].avatar = avatarImages[seat] end
        end
    elseif msg.t == "sys" then
        if type(msg.text) == "string" then system(msg.text, 1) end
    elseif msg.t == "gone" then
        local seat = tonumber(msg.seat)
        if seat and net.seats[seat] ~= nil then net.seats[seat], avatarImages[seat] = nil, nil end
    elseif net.onHostMessage and net.role == "client" then
        local ok, err = pcall(net.onHostMessage, msg)
        if not ok then print("[mnb_coop] battle message: " .. tostring(err)) end
    end
end

-- ---------------------------------------------------------------- public
local function reset(status)
    if host or shost then
        for _, peer in pairs(seatPeer) do pcall(peer.disconnect_now, peer) end
        if server then pcall(server.disconnect_now, server, 1) end -- (1: left; a lost line says 0)
        if host then
            pcall(host.flush, host)
            pcall(host.destroy, host)
        end
        if shost then pcall(shost.destroy, shost) end
    end
    host, shost, server = nil, nil, nil
    net.viaSteam = false
    peerSeat, seatPeer, avatarBytes, avatarImages = {}, {}, {}, {}
    guard, kickedIds, myJoinCode = {}, {}, nil
    for peer in pairs(lanes) do lanes[peer] = nil end
    statWindow = { at = love.timer.getTime(), up = 0, down = 0, msgsOut = 0, msgsIn = 0 }
    net.stats = { upRate = 0, downRate = 0, totalUp = 0, totalDown = 0, msgsOutRate = 0, msgsInRate = 0 }
    net.joinCode, net.blocked = nil, 0
    net.pendingReady, net.pendingReadyAt = nil, nil
    net.modDiffs = {}
    net.stage, net.side, net.op, net.squads, net.classic = nil, nil, nil, {}, nil
    net.leader, net.resume = 1, nil
    net.role, net.mySeat, net.seats = "offline", nil, {}
    net.MAX_SEATS = OWN_SEATS
    lobbyKey, lastPings, net.troubleAt = nil, 0, nil
    net.status = status or "Offline"
    if net.onReset then
        local ok, err = pcall(net.onReset)
        if not ok then print("[mnb_coop] reset: " .. tostring(err)) end
    end
end

-- requireCode: joiners must give the join code (shared inside the copied address).
function net.hostGame(port, requireCode)
    reset()
    net.port = tonumber(port) or net.DEFAULT_PORT
    net.MAX_SEATS = seatLimit()
    -- two ways in: Steam (friends join through Steam's relays, no address needed) and the
    -- UDP port (same house, or a playit.gg tunnel). Either one is enough.
    local okS, s = pcall(function() return net.steam and net.steam.newTransport("host") end)
    shost = okS and s or nil
    local portOk = false
    if loadEnet() then
        local ok, h = pcall(enet.host_create, "*:" .. net.port, math.max(GUARD.MAX_PEERS, net.MAX_SEATS + 16), CHANNELS)
        if ok and h then
            host = h
            portOk = true
        end
    end
    if not host and not shost then
        net.status = "Could not open port " .. net.port .. " (already in use?)"
        return false
    end
    net.role, net.mySeat = "host", 1
    net.seats[1] = myCard()
    local bytes = profile.avatarBytes()
    if bytes then
        avatarBytes[1] = bytes
        setAvatar(1, bytes)
    end
    if requireCode ~= false then net.newJoinCode() end
    net.status = (shost and "Hosting through Steam" or "Hosting") ..
        (portOk and (shost and " and on UDP port " or " on UDP port ") .. net.port or "")
    return true
end

-- Host: the address that reaches this lobby through Steam ("steam:<my id>"), or nil.
function net.steamAddress()
    if not shost or not net.steam then return nil end
    local id = net.steam.mySteamId()
    return id and ("steam:" .. id) or nil
end

-- "1.2.3.4", "1.2.3.4:5000" or "name.playit.gg:5000", optionally followed by "#CODE".
-- Returns address, port, code (code may be nil).
function net.parseAddress(text)
    text = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", "")
    local rest, code = text:match("^(.-)#(%w+)$")
    if rest then text = rest end
    if text == "" then return nil end
    local addr, port = text:match("^([^:]+):(%d+)$")
    if addr then return addr, tonumber(port), code and code:upper() end
    -- "1.2.3.4:47913ABCDE": the "#" got lost somewhere, the code still follows the port
    local addr2, port2, code2 = text:match("^([^:]+):(%d+)(%a%w*)$")
    if addr2 and not code then return addr2, tonumber(port2), code2:upper() end
    if text:find(":") then return nil end
    return text, net.DEFAULT_PORT, code and code:upper()
end

-- Host: throw a player out; they can't come back into this lobby. `why`: what they are told;
-- `by`: who did it, for the others.
function net.kick(seat, why, by)
    if net.role ~= "host" or seat == 1 then return end
    local peer, s = seatPeer[seat], net.seats[seat]
    if not peer then return end
    if s and s.steamId then kickedIds[s.steamId] = true end
    send(peer, { t = "refuse", why = type(why) == "string" and why:sub(1, 200) or "The host removed you from this lobby" })
    pcall(host.flush, host)
    hostDisconnect(peer, "was removed by " .. (by or "the host"))
    guard[peer] = nil
    peer:disconnect_later()
    net.status = (s and s.name or "Player") .. " was removed"
end

function net.join(text)
    -- "steam:<host's Steam id>#CODE": through Steam's relays (coop_steam.lua)
    local sid, scode = tostring(text or ""):match("^%s*steam:(%d+)#?(%w*)%s*$")
    if sid then
        if not (net.steam and net.steam.ok and net.steam.p2p) then
            net.status = "Steam connections aren't available here (is Steam running?)"
            return false
        end
        if not net.steam.validId(sid) then
            net.status = "That Steam address isn't right"
            return false
        end
        if sid == net.steam.mySteamId() then
            -- two copies on one PC share one Steam account, and Steam can't connect an account to itself
            net.status = "That's your own Steam address: on one PC, join 127.0.0.1 instead"
            return false
        end
        reset()
        myJoinCode = scode ~= "" and scode:upper() or nil
        net.samePC = false
        local T = net.steam.newTransport("client")
        if not T then
            reset("Could not start Steam networking")
            return false
        end
        host = T
        server = T:connect(sid)
        net.viaSteam = true
        net.role = "connecting"
        net.status = "Connecting through Steam..."
        net.connectStarted = love.timer.getTime()
        return true
    end
    local addr, port, code = net.parseAddress(text)
    if not addr then
        net.status = "Type an address, like 192.168.0.10 or name.playit.gg:12345"
        return false
    end
    reset()
    myJoinCode = code
    -- 127.0.0.1 / localhost: both game copies run on this PC (the two-window test setup).
    -- (A host can't tell this from its side: behind playit.gg every teammate comes from 127.0.0.1.)
    net.samePC = addr == "127.0.0.1" or addr:lower() == "localhost"
    if not loadEnet() then return false end
    local ok, h = pcall(enet.host_create, nil, 1, CHANNELS)
    if not ok or not h then
        net.status = "Could not start networking"
        return false
    end
    host = h
    local ok2, peer = pcall(host.connect, host, addr .. ":" .. port, CHANNELS)
    if not ok2 or not peer then
        reset("Could not find " .. addr)
        return false
    end
    server = peer
    pcall(peer.timeout, peer, 32, net.TIMEOUT[1], net.TIMEOUT[2]) -- same for a host that vanished
    net.role = "connecting"
    net.status = "Connecting to " .. addr .. ":" .. port .. "..."
    net.connectStarted = love.timer.getTime()
    return true
end

function net.leave()
    reset("Left the lobby")
end

function net.setReady(on)
    on = on == true
    if net.role == "host" then
        if net.seats[1] then net.seats[1].ready = on end
        lastLobbySent = 0
    elseif net.role == "client" then
        send(server, { t = "ready", on = on })
        -- shown at once; the next click flips from this, not from the host's older view
        net.pendingReady, net.pendingReadyAt = on, love.timer.getTime()
        local mine = net.mySeat and net.seats[net.mySeat]
        if mine then mine.ready = on end
    end
end

-- Where a player is, shown on their lobby card (in the battle report, the main menu, the
-- campaign...). [code] = { card label, tooltip }
net.WHERE = {
    lobby = { "LOBBY", "In the lobby" },
    campaign = { "CAMPAIGN", "In the co-op campaign menus" },
    classic = { "CLASSIC", "In Classic" },
    battle = { "IN BATTLE", "In the battle" },
    report = { "REPORT", "Reading the battle report" },
    menu = { "MENU", "In the game's menus" },
    room = { "READY UP", "In the ready room" },
}

-- This machine's place: mine on my card (the host's at once; a teammate's goes to the host).
function net.setWhere(w)
    if not net.WHERE[w] then return end
    local mine = net.mySeat and net.seats[net.mySeat]
    if net.role == "host" then
        if mine and mine.where ~= w then
            mine.where = w
            lastLobbySent = 0
        end
    elseif net.role == "client" then
        if mine then mine.where = w end
        send(server, { t = "where", w = w })
    end
end

-- The ready room: the host picked a mode and waits for every teammate's READY.
-- net.stage is its title ("CO-OP CLASSIC"); it rides on the lobby update, so a teammate who joins
-- late is pulled in too. nil = no ready room. Host only sets it.
-- net.op: the campaign mission it is for (coop_operations.brief), or nil for Classic.
-- net.squads: [seat] = the cards of the soldiers that player brings (coop_campaign.goingCards).
net.stage, net.op, net.squads = nil, nil, {}
net.cleanOp, net.cleanCard = nil, nil -- the checks of those two on arrival (coop_operations, coop_campaign; set by mnb_coop_main)
function net.setStage(title, op)
    if net.role ~= "host" then return end
    if net.stage ~= title or net.op ~= op then
        net.stage, net.op, net.squads = title, op, {}
        lastLobbySent = 0
    end
end

-- Host, while the ready room is open: who everyone brings (sent with the next lobby update).
function net.setSquads(squads)
    if net.role == "host" then net.squads = squads or {} end
end

-- The side the host's co-op Classic plays (German Side: "us" or "german"; nil without it). Rides on
-- the lobby update too, for the teammates' Multiplayer page. Host only sets it.
net.side = nil
function net.setSide(side)
    if net.role ~= "host" or net.side == side then return end
    net.side = side
    lastLobbySent = 0
end

-- The host's settings for a Classic battle (coop_defense.lua SETTINGS): { type, map, diff }, and room = the ready
-- room is open for a battle they are for. They ride on the lobby update as well. Host only sets them.
net.classic = nil
net.cleanClassic = nil -- the check of them on arrival (coop_defense.cleanPick; set by mnb_coop_main)
function net.setClassic(pick, room)
    if net.role ~= "host" then return end
    local a = net.classic
    if a and a.type == pick.type and a.map == pick.map and a.diff == pick.diff and a.room == room then return end
    net.classic = { type = pick.type, map = pick.map, diff = pick.diff, room = room }
    lastLobbySent = 0
end

-- The game host: the seat whose campaign is played (their map, picks and START), 1 = the server host
-- himself. The battle runs on the server host's machine either way (coop_campaign.lua, THE GAME HOST).
-- net.resume: the battle of theirs saved here, as a brief (coop_operations.brief), or nil.
-- Both ride on the lobby update. Server host only sets them.
net.leader, net.resume = 1, nil
function net.setLeader(seat)
    if net.role ~= "host" or not net.seats[seat] or net.leader == seat then return false end
    net.leader, net.resume = seat, nil
    lastLobbySent = 0
    return true
end

function net.setResume(op)
    if net.role ~= "host" then return end
    local a, b = net.resume, op
    if (a and a.sector) == (b and b.sector) and (a and a.diff) == (b and b.diff) then return end
    net.resume = op
    lastLobbySent = 0
end

-- The seat that presses START for what the ready room is open for; everybody else presses READY.
function net.starter() return net.op and net.leader or 1 end

-- Host: everyone back to "not ready" (a battle just started: the next one needs a new ready).
function net.resetReady()
    if net.role ~= "host" then return end
    for i = 1, net.MAX_SEATS do
        if net.seats[i] then net.seats[i].ready = false end
    end
    lastLobbySent = 0
end

-- The players (not the one who starts it: starting is their "ready") who haven't pressed READY.
function net.notReady()
    local names = {}
    for i = 1, net.MAX_SEATS do
        local s = net.seats[i]
        if s and not s.ready and i ~= net.starter() then names[#names + 1] = s.name or ("Player " .. i) end
    end
    return names
end

function net.myReady()
    local s = net.mySeat and net.seats[net.mySeat]
    return s and s.ready or false
end

-- Re-send our card (after changing showcase).
function net.refreshCard()
    local card = myCard()
    if net.role == "host" and net.seats[1] then
        card.ready, card.avatar, card.where = net.seats[1].ready, net.seats[1].avatar, net.seats[1].where
        net.seats[1] = card
        lastLobbySent = 0
    elseif net.role == "client" then
        send(server, { t = "card", card = card })
    end
end

function net.playerCount()
    local n = 0
    for i = 1, net.MAX_SEATS do if net.seats[i] then n = n + 1 end end
    return n
end

-- Every teammate is ready (true with no teammates: the host plays alone).
function net.allReady()
    return #net.notReady() == 0
end

-- Host about to start a battle: true if it may. Otherwise it names who isn't ready (a pop-up)
-- and returns false. Always true offline, as a client (who can't start anyway) or alone.
function net.readyToStart()
    if net.role ~= "host" then return true end
    local missing = net.notReady()
    if #missing == 0 then return true end
    local who = table.concat(missing, ", ")
    if mnbCoop and mnbCoop.notice then
        mnbCoop.notice("Waiting for " .. who .. " to press READY")
    end
    net.status = "Waiting for " .. who .. " to press READY"
    return false
end

local serviceAll -- (below)

-- ---------------------------------------------------------------- simulated ping (testing)
-- (a ping simulator: testing against yourself, it simulates what a teammate on a real line
-- gets) Option simLag = a round trip in ms. Everything this machine
-- receives is held back by half of it (the other copy holds back the other half), plus a
-- little jitter, plus now and then a stall the length of a whole round trip (what a lost
-- packet costs on a reliable line). Order is kept, so held messages arrive in a bunch, as
-- they do over a real long line. Pings shown and used by the automatic rate include it.
local simQ = setmetatable({}, { __mode = "k" })    -- transport -> { { t, ev }, ... }
local simLast = setmetatable({}, { __mode = "k" }) -- transport -> release time of the last held one

function net.simLag()
    local v = tonumber(net.option("simLag", 0)) or 0
    return math.max(0, math.min(2000, v))
end

-- the next event from a transport (pcall-style: ok, event or nil)
local function pull(h)
    local lag = net.simLag()
    local q = simQ[h]
    if lag <= 0 and not (q and #q > 0) then return pcall(h.service, h, 0) end
    if not q then
        q = {}
        simQ[h] = q
    end
    local now = love.timer.getTime()
    if lag > 0 then
        for _ = 1, 64 do
            local ok, ev = pcall(h.service, h, 0)
            if not ok then return ok, ev end
            if not ev then break end
            local d = lag / 2000 + love.math.random() * lag * 0.15 / 1000
            if love.math.random() < 0.004 then d = d + lag / 1000 end -- a lost packet, resent
            local t = math.max(simLast[h] or 0, now + d)
            simLast[h] = t
            q[#q + 1] = { t = t, ev = ev }
        end
    end
    if q[1] and q[1].t <= now then return true, table.remove(q, 1).ev end
    return true, nil
end

-- Called every frame from love.update.
function net.update()
    if not host and not shost then return end
    if (shost or net.viaSteam) and net.steam then net.steam.runCallbacks() end -- (Steam's session requests)
    for _, h in ipairs({ host or false, shost or false }) do
        if h and not serviceAll(h) then return end -- (false: the session was reset)
    end
    -- (in a battle its own flush comes a moment later, in the same frame: one packet on the line, not two)
    if not net.battleFlushes then net.flush() end
    if host or shost then updateStats(host, shost) end
    if net.role == "connecting" and net.connectStarted and love.timer.getTime() - net.connectStarted > (net.viaSteam and 15 or 10) then
        reset(net.viaSteam and "No answer from the host through Steam (is their lobby open?)"
            or "No answer from the host (wrong address, or the port is not reachable)")
        return
    end
    if net.role == "host" then
        local now = love.timer.getTime()
        -- connections that never proved they're players
        for peer, g in pairs(guard) do
            if not peerSeat[peer] and now - g.joinedAt > GUARD.HELLO_TIMEOUT then drop(peer, "no hello in time") end
        end
        sendLobby(now)
    end
end

-- One packet, in its turn: from a joiner (through the guard), or from the host.
local function hostTake(peer, data, channel)
    local bad, kind
    if data:byte(1) == 0 then
        kind = "whole"
        if not admit(peer, #data, "piece") then return end
        data, bad = reassemble(peer, channel, data, GUARD.MAX_PACKET)
        if bad then strike(peer, "bad piece") end
    end
    if data and admit(peer, #data, kind) then
        local msg = codec.decode(data)
        if type(msg) == "table" and type(msg.t) == "string" then
            hostReceive(peer, msg)
        else
            strike(peer, "not a co-op message")
        end
    end
end

local function clientTake(peer, data, channel)
    -- (16 MB: a whole battle comes to about 100 KB packed; 64 MB were buffered before)
    data = reassemble(peer, channel, data, math.min(codec.HOST_LIMITS.string, 16 * 1024 * 1024))
    if not data then return end
    local msg = codec.decode(data, codec.HOST_LIMITS) -- battle state is big
    if type(msg) == "table" and type(msg.t) == "string" then clientReceive(msg) end
end

-- One transport's events (the enet host, or the Steam one). False if the session was reset.
-- (a host's socket whose send buffer is full for a moment is an error too, to enet: with many players and a
-- whole battle on its way to each, that ended the lobby for everybody. Only one that lasts ends it now.)
net.TROUBLE = 5 -- seconds
function serviceAll(h)
    for _ = 1, 64 + 8 * net.MAX_SEATS do
        local ok, ev = pull(h)
        if not ok then
            local now = love.timer.getTime()
            net.troubleAt = net.troubleAt or now
            if net.role == "host" and now - net.troubleAt < net.TROUBLE then return true end
            reset("Network error: " .. tostring(ev))
            return false
        end
        net.troubleAt = nil
        if not ev then break end
        if ev.type == "connect" then
            clearLanes(ev.peer)
            if net.role == "connecting" and ev.peer == server then
                send(server, { t = "hello", v = net.VERSION, game = currentVersion, card = myCard(), code = myJoinCode,
                    samePC = net.samePC or nil, mods = modcheck.mine() or nil })
                net.status = "Joining lobby..."
            elseif net.role == "host" then
                local now = love.timer.getTime()
                guard[ev.peer] = { joinedAt = now, strikes = 0, msgs = 0, bytes = 0, window = now }
                -- notice a player whose game closed or crashed sooner than enet's ~30 s,
                -- but ride out a bad patch on a slow or lossy line (net.TIMEOUT)
                pcall(ev.peer.timeout, ev.peer, 32, net.TIMEOUT[1], net.TIMEOUT[2])
            end
        elseif ev.type == "receive" then
            countIn()
            local peer, channel = ev.peer, ev.channel or 0
            local take = net.role == "host" and function(data, ch) hostTake(peer, data, ch) end
                or peer == server and function(data, ch) clientTake(peer, data, ch) end
            if take and channel ~= LOOSE then
                orderedCame(peer, channel, ev.data, take)
            elseif take and ev.data:byte(1) == 1 then
                -- second copies (from a joiner their bytes count twice: here and when one is taken)
                if net.role ~= "host" or admit(peer, #ev.data, "piece") then
                    if not copiesCame(peer, ev.data, take) and net.role == "host" then strike(peer, "bad copies") end
                end
            elseif take then
                take(ev.data, channel)
            end
            if not host and not shost then return false end -- (a message ended the session)
        elseif ev.type == "disconnect" then
            clearLanes(ev.peer)
            if net.role == "host" then
                guard[ev.peer] = nil
                hostDisconnect(ev.peer, ev.data == 1 and "left the game" or "lost connection")
            else
                local why = net.status:find("^Refused") and net.status or
                    (net.role == "connecting" and "Could not reach the host" or "Disconnected from the host")
                reset(why)
                return false
            end
        end
    end
    return true
end

function net.shutdown()
    reset()
end

-- Our address on the local network (no packet is sent: a UDP "connect" only picks a route).
function net.lanAddress()
    local ok, socket = pcall(require, "socket")
    if not ok then return nil end
    local u = socket.udp()
    if not u then return nil end
    u:setpeername("8.8.8.8", 9)
    local ip = u:getsockname()
    u:close()
    if ip and ip ~= "0.0.0.0" then return ip end
    return nil
end

return net
