-- =============================================================================
-- STEAM JOIN: "Join Game" in the Steam friends list, and Steam's invite window
-- (nothing is needed from the game's developer)
-- The game ships Steam's own steam_api64.dll (a recent SDK: Friends v017, Apps v008,
-- NetworkingMessages v002...). Its flat C functions are called here through LuaJIT's FFI;
-- the game's luasteam is not changed and no file in the game folder is touched.
--   * Host: Steam rich presence key "connect" = "+mnb_coop <address>". Steam shows friends a
--     Join Game button; the overlay's invite window sends the same string.
--   * Friend, game closed: Steam starts the game with that string on the command line (`arg`).
--   * Friend, game running: Steam posts GameRichPresenceJoinRequested_t (callback 337). The
--     game's luasteam already runs Steam's callbacks (steamz, every second, external.lua:27);
--     ours is registered next to its own with SteamAPI_RegisterCallback, as a hand-built
--     callback object (a vtable of LuaJIT callbacks).
--   * Either way the address is joined the usual way (coop_net). The game data itself can
--     go over Steam's relays (ISteamNetworkingMessages, below).
--   * OPEN GAMES (below): hosted lobbies listed on Steam, joined without a friend request.
-- Anything missing (no Steam, an older DLL, tests) and this module just reports unavailable.
-- =============================================================================
local net = require("includes/mods/mnb_coop/coop_net")

local steam = {}

steam.PREFIX = "+mnb_coop"     -- the connect string: "+mnb_coop <address#code>"
steam.JOIN_REQUESTED = 337      -- k_iSteamFriendsCallbacks (300) + 37
local JOIN_SIZE = 8 + 256       -- GameRichPresenceJoinRequested_t: CSteamID, char[256] (pack 8)

local ffi, lib = nil, nil
local friends, apps, user = nil, nil, nil
local msgs = nil               -- ISteamNetworkingMessages
local nutils = nil             -- ISteamNetworkingUtils (ping locations)
local mm, sutils = nil, nil    -- ISteamMatchmaking, ISteamUtils (OPEN GAMES)
steam.p2p = false              -- the game data can go over Steam
steam.lobbies = false          -- OPEN GAMES can list and be listed
steam.SESSION_REQUEST = 1251   -- SteamNetworkingMessagesSessionRequest_t (k_iSteamNetworkingMessagesCallbacks + 1)
local SNI_SIZE = 136           -- SteamNetworkingIdentity
steam.ok = false
steam.why = "not started"
steam.pending = nil            -- an address a Steam join asked for, waiting for the menus
local anchors = {}             -- the callback object, its vtable and the LuaJIT callbacks (kept alive)
local presence = nil           -- the "connect" value Steam has now

local function log(fmt, ...)
    if net.isOn("debug", false) then print("[mnb_coop] steam: " .. string.format(fmt, ...)) end
end

-- the address inside a connect string (or a command line), or nil
function steam.parseConnect(s)
    if type(s) ~= "string" then return nil end
    local a = s:match("%+mnb_coop%s+([%w%.%-:_#]+)")
    if a and #a >= 3 and #a <= 64 then return a end
    return nil
end

-- Called when a join came in (callback or command line): kept until the menus can take it.
function steam.requestJoin(address, from)
    if type(address) ~= "string" then return end
    local a = steam.parseConnect(steam.PREFIX .. " " .. address)
    if not a then return end
    steam.pending = a
    print("[mnb_coop] steam: join requested (" .. tostring(from) .. ")")
end

function steam.init()
    if steam.ok then return true end
    if not net.isOn("steamJoin", true) then steam.why = "turned off in the co-op options" return false end
    local okf, f = pcall(require, "ffi")
    if not okf then steam.why = "no ffi" return false end
    ffi = f
    local okd, err = pcall(ffi.cdef, [[
        void *SteamAPI_SteamFriends_v017(void);
        void *SteamAPI_SteamApps_v008(void);
        void *SteamAPI_SteamUser_v021(void);
        uint64_t SteamAPI_ISteamUser_GetSteamID(void *self);
        bool SteamAPI_ISteamFriends_SetRichPresence(void *self, const char *key, const char *value);
        void SteamAPI_ISteamFriends_ActivateGameOverlayInviteDialogConnectString(void *self, const char *connect);
        int SteamAPI_ISteamApps_GetLaunchCommandLine(void *self, char *buf, int size);
        void SteamAPI_RegisterCallback(void *cb, int icallback);
        void SteamAPI_UnregisterCallback(void *cb);
        typedef struct { void **vtbl; uint8_t flags; int32_t icallback; } coop_steam_cb;
        typedef struct { uint64_t friendId; char connect[256]; } coop_steam_join;
        typedef struct { int32_t eType; int32_t cbSize; union { uint64_t steamID64; char buf[128]; } u; } coop_sni;
        typedef struct {
            void *data; int32_t size; uint32_t conn; coop_sni peer; int64_t connUserData;
            int64_t usecTime; int64_t msgNum; void *freeData; void *release; int32_t channel;
            int32_t flags; int64_t userData; uint16_t lane; uint16_t pad;
        } coop_snm;
        void *SteamAPI_SteamNetworkingMessages_SteamAPI_v002(void);
        void *SteamAPI_SteamNetworkingUtils_SteamAPI_v004(void);
        void SteamAPI_ISteamNetworkingUtils_InitRelayNetworkAccess(void *self);
        int SteamAPI_ISteamNetworkingMessages_SendMessageToUser(void *self, const coop_sni *id, const void *data,
            uint32_t size, int flags, int channel);
        int SteamAPI_ISteamNetworkingMessages_ReceiveMessagesOnChannel(void *self, int channel, coop_snm **out, int max);
        bool SteamAPI_ISteamNetworkingMessages_AcceptSessionWithUser(void *self, const coop_sni *id);
        bool SteamAPI_ISteamNetworkingMessages_CloseSessionWithUser(void *self, const coop_sni *id);
        void SteamAPI_SteamNetworkingMessage_t_Release(coop_snm *self);
        void SteamAPI_SteamNetworkingIdentity_SetSteamID64(coop_sni *self, uint64_t id);
        uint64_t SteamAPI_SteamNetworkingIdentity_GetSteamID64(coop_sni *self);
        void SteamAPI_RunCallbacks(void);
        typedef struct { int32_t result; uint64_t lobby; } coop_lobby_made;
        typedef struct { uint32_t count; } coop_lobby_list;
        typedef struct { uint8_t data[512]; } coop_pingloc;
        void *SteamAPI_SteamMatchmaking_v009(void);
        void *SteamAPI_SteamUtils_v010(void);
        uint64_t SteamAPI_ISteamMatchmaking_CreateLobby(void *self, int lobbyType, int maxMembers);
        bool SteamAPI_ISteamMatchmaking_SetLobbyData(void *self, uint64_t lobby, const char *key, const char *value);
        void SteamAPI_ISteamMatchmaking_LeaveLobby(void *self, uint64_t lobby);
        void SteamAPI_ISteamMatchmaking_AddRequestLobbyListStringFilter(void *self, const char *key, const char *value, int cmp);
        void SteamAPI_ISteamMatchmaking_AddRequestLobbyListDistanceFilter(void *self, int distance);
        void SteamAPI_ISteamMatchmaking_AddRequestLobbyListResultCountFilter(void *self, int max);
        uint64_t SteamAPI_ISteamMatchmaking_RequestLobbyList(void *self);
        uint64_t SteamAPI_ISteamMatchmaking_GetLobbyByIndex(void *self, int i);
        const char *SteamAPI_ISteamMatchmaking_GetLobbyData(void *self, uint64_t lobby, const char *key);
        bool SteamAPI_ISteamUtils_IsAPICallCompleted(void *self, uint64_t call, bool *failed);
        bool SteamAPI_ISteamUtils_GetAPICallResult(void *self, uint64_t call, void *out, int size, int expected, bool *failed);
        void SteamAPI_RegisterCallResult(void *cb, uint64_t call);
        void SteamAPI_UnregisterCallResult(void *cb, uint64_t call);
        float SteamAPI_ISteamNetworkingUtils_GetLocalPingLocation(void *self, coop_pingloc *out);
        int SteamAPI_ISteamNetworkingUtils_EstimatePingTimeFromLocalHost(void *self, const coop_pingloc *loc);
        void SteamAPI_ISteamNetworkingUtils_ConvertPingLocationToString(void *self, const coop_pingloc *loc, char *buf, int size);
        bool SteamAPI_ISteamNetworkingUtils_ParsePingLocationString(void *self, const char *s, coop_pingloc *out);
    ]])
    if not okd then steam.why = "cdef: " .. tostring(err) return false end
    local okl, l = pcall(ffi.load, "steam_api64")
    if not okl then steam.why = "no steam_api64.dll" return false end
    lib = l
    local oki = pcall(function()
        friends, apps, user = lib.SteamAPI_SteamFriends_v017(), lib.SteamAPI_SteamApps_v008(), lib.SteamAPI_SteamUser_v021()
    end)
    if not oki or friends == nil or friends == ffi.NULL or apps == nil or apps == ffi.NULL then
        steam.why = "Steam isn't running for this game"
        return false
    end
    steam.ok = true
    steam.why = nil
    steam.hookJoinRequests()
    steam.readCommandLine()
    -- Steam's peer-to-peer messages (the game data over Steam's relays: no address, no port)
    pcall(function()
        msgs = lib.SteamAPI_SteamNetworkingMessages_SteamAPI_v002()
        local utils = lib.SteamAPI_SteamNetworkingUtils_SteamAPI_v004()
        if utils ~= nil and utils ~= ffi.NULL then
            lib.SteamAPI_ISteamNetworkingUtils_InitRelayNetworkAccess(utils)
            nutils = utils
        end
    end)
    steam.p2p = msgs ~= nil and msgs ~= ffi.NULL
    if steam.p2p then steam.hookSessionRequests() end
    -- Steam's lobbies, for OPEN GAMES (below)
    pcall(function()
        mm, sutils = lib.SteamAPI_SteamMatchmaking_v009(), lib.SteamAPI_SteamUtils_v010()
    end)
    steam.lobbies = steam.p2p and mm ~= nil and mm ~= ffi.NULL and sutils ~= nil and sutils ~= ffi.NULL
    print("[mnb_coop] steam: ready (Join Game and invites" .. (steam.p2p and ", connections over Steam" or "") ..
        (steam.lobbies and ", open games)" or ")"))
    return true
end

-- A Steam callback, registered next to the game's own: Steam calls an object
-- { vtable, flags, callback id } whose vtable has Run(param), Run(param, ioFailure, call)
-- (MSVC puts overloads in reverse order, so both slots get the same function: the
-- extra arguments are ignored) and GetCallbackSizeBytes. `fn(param)` runs inside Steam's
-- callback run: it must be quick and must not fail (it is wrapped).
local function hookCallback(id, size, fn)
    local run = ffi.cast("void (*)(void *, void *, bool, uint64_t)", function(_, param)
        local ok, err = pcall(fn, param)
        if not ok then print("[mnb_coop] steam callback " .. id .. ": " .. tostring(err)) end
    end)
    local sizeFn = ffi.cast("int (*)(void *)", function() return size end)
    local vtbl = ffi.new("void *[3]")
    vtbl[0], vtbl[1], vtbl[2] = ffi.cast("void *", run), ffi.cast("void *", run), ffi.cast("void *", sizeFn)
    local cb = ffi.new("coop_steam_cb")
    cb.vtbl, cb.flags, cb.icallback = vtbl, 0, id
    lib.SteamAPI_RegisterCallback(cb, id)
    anchors[#anchors + 1] = { cb, vtbl, run, sizeFn }
end

-- GameRichPresenceJoinRequested_t, while the game runs
function steam.hookJoinRequests()
    if anchors.join then return end
    local ok, err = pcall(hookCallback, steam.JOIN_REQUESTED, JOIN_SIZE, function(param)
        local j = ffi.cast("coop_steam_join *", param)
        local s = ffi.string(j.connect, 255):match("^[^%z]*")
        steam.requestJoin(steam.parseConnect(s), "invite or Join Game")
    end)
    anchors.join = ok
    if not ok then print("[mnb_coop] steam: join requests while running not available: " .. tostring(err)) end
end

-- The game was started by Steam for a join: the connect string is on the command line.
function steam.readCommandLine()
    local parts = {}
    if type(arg) == "table" then
        for _, v in pairs(arg) do if type(v) == "string" then parts[#parts + 1] = v end end
    end
    pcall(function()
        local buf = ffi.new("char[1024]")
        local n = lib.SteamAPI_ISteamApps_GetLaunchCommandLine(apps, buf, 1024)
        if n and n > 0 then parts[#parts + 1] = ffi.string(buf) end
    end)
    local a = steam.parseConnect(table.concat(parts, " "))
    if a then steam.requestJoin(a, "game started from Steam") end
end

function steam.mySteamId()
    if not steam.ok then return nil end
    local ok, id = pcall(function() return lib.SteamAPI_ISteamUser_GetSteamID(user) end)
    if ok and id then return (tostring(id):gsub("ULL$", "")) end
    return nil
end

local function setPresence(value)
    if not steam.ok or presence == value then return end
    local ok = pcall(function() return lib.SteamAPI_ISteamFriends_SetRichPresence(friends, "connect", value or "") end)
    if ok then
        presence = value
        log("Join Game %s", value and value ~= "" and "on" or "off")
    end
end

-- Host: the overlay's invite window, with our connect string.
function steam.openInvite(address)
    if not steam.ok then return false, steam.why end
    local ok, err = pcall(function()
        return lib.SteamAPI_ISteamFriends_ActivateGameOverlayInviteDialogConnectString(friends, steam.PREFIX .. " " .. tostring(address))
    end)
    if not ok then return false, tostring(err) end
    return true
end

-- Every frame. `address` = what friends would type to reach this host (nil when not hosting);
-- `canJoin(a)` = this machine may join `a` now (in the menus, not connected): then it does.
function steam.update(address, room, joinNow)
    if not steam.ok then return end
    -- host: Join Game while there's a free seat
    if net.role == "host" and address and room then
        setPresence(steam.PREFIX .. " " .. address)
    else
        setPresence("")
    end
    -- a join that came in: once the menus can take it
    if steam.pending and joinNow then
        local a = steam.pending
        if joinNow(a) then steam.pending = nil end
    end
end

function steam.shutdown()
    if steam.ok then setPresence("") end
    pcall(steam.updateGames, nil, false) -- (our listing comes down at once)
end

-- =============================================================================
-- CONNECTIONS OVER STEAM (ISteamNetworkingMessages: Steam's relays, no address, no port)
-- (no playit.gg tunnel needed)
-- coop_net talks to an enet host and enet peers; this is a stand-in with the same calls:
--   transport:service(0) -> { type = "connect"|"receive"|"disconnect", peer, data, channel } or nil
--   transport:flush(), :destroy(), :total_sent_data(), :total_received_data(), :connect(steamId)
--   peer:send(data, channel), :round_trip_time(), :last_round_trip_time(), :disconnect_now(),
--   :disconnect_later(), :timeout() (no-op)
-- Steam's messages have no connections, so a small handshake on channel 2 makes them:
--   "\1hi" (joiner, repeated until answered) -> "\1ok" (host) = connected;
--   "\1p<t>" / "\1q<t>" every second = keep-alive and round trip; "\1by" = leaving;
--   nothing heard for net.TIMEOUT[2] = gone.
-- Data (channels 0 and 1) is sent reliable and in order, as with enet; positions (LOOSE) are not. A host only takes
-- data from a Steam id that said hi; a joiner only from the host it called. The co-op's
-- own guard (join code, rate limits, strikes) works on top, as with enet.
-- =============================================================================
local SEND_RELIABLE = 8 + 32       -- reliable, restart a broken session
local SEND_UNRELIABLE = 32
local SEND_NOW = 1                 -- no waiting for more to put in the same packet (Steam waits 5 ms otherwise)
local SENT, NO_CONNECTION = 1, 3   -- EResult
local CTRL = 2                     -- the handshake channel
local LOOSE = 3                    -- packets that may be lost (coop_net's channel 2)
local MAX_PER_PUMP = 64

local acceptFrom = {}              -- steam id -> true: sessions this machine accepts (callback 1251)
steam.acceptAll = false            -- hosting over Steam: anyone may knock (the guard decides)

-- SteamNetworkingMessagesSessionRequest_t: someone wants to talk. Accepted when hosting
-- over Steam, or when it's the host this machine is joining.
function steam.hookSessionRequests()
    if anchors.session then return end
    local ok, err = pcall(hookCallback, steam.SESSION_REQUEST, SNI_SIZE, function(param)
        local id = ffi.cast("coop_sni *", param)
        local sid = (tostring(id.u.steamID64):gsub("ULL$", ""))
        if steam.acceptAll or acceptFrom[sid] then
            lib.SteamAPI_ISteamNetworkingMessages_AcceptSessionWithUser(msgs, id)
        end
    end)
    anchors.session = ok
    if not ok then print("[mnb_coop] steam: session requests: " .. tostring(err)) end
end

local function identity(sid)
    local id = ffi.new("coop_sni")
    -- (a 17-digit id doesn't fit a double: build the uint64 from its text)
    local v = ffi.new("uint64_t", 0)
    for d in tostring(sid):gmatch("%d") do v = v * 10 + (d:byte() - 48) end
    lib.SteamAPI_SteamNetworkingIdentity_SetSteamID64(id, v)
    return id
end

function steam.validId(s)
    return type(s) == "string" and s:match("^%d+$") ~= nil and #s >= 15 and #s <= 20
end

local Peer = {}
Peer.__index = Peer

-- flag "unreliable" / "unsequenced": coop_net's loose channel (2), which is CTRL here, so it goes on
-- Steam's LOOSE
function Peer:send(data, channel, flag)
    if self.closed then return end
    if flag == "unreliable" or flag == "unsequenced" then return self.T:sendRaw(self, data, LOOSE, false) end
    self.T:sendRaw(self, data, channel or 0, true)
end
function Peer:round_trip_time() return self.rtt end
function Peer:last_round_trip_time() return self.lastRtt end
function Peer:timeout() end
function Peer:disconnect_now()
    if self.closed then return end
    self.T:sendRaw(self, "\1by", CTRL, true)
    self.T:push(self)
    self.T:forget(self)
end
Peer.disconnect_later = Peer.disconnect_now

local Transport = {}
Transport.__index = Transport

-- role "host": anyone may say hi; role "client": only the host called with :connect.
function steam.newTransport(role)
    if not (steam.ok and steam.p2p) then return nil end
    local T = setmetatable({ role = role, peers = {}, queue = {}, sent = 0, recv = 0, lastPing = 0 }, Transport)
    if role == "host" then steam.acceptAll = true end
    return T
end

function Transport:newPeer(sid)
    local now = love.timer.getTime()
    local p = setmetatable({ T = self, sid = sid, id = identity(sid), heard = now, rtt = 100, lastRtt = 100, waiting = { first = 1, last = 0 },
        connected = false, closed = false }, Peer)
    self.peers[sid] = p
    acceptFrom[sid] = true
    return p
end

function Transport:forget(p)
    p.closed = true
    if self.peers[p.sid] == p then self.peers[p.sid] = nil end
    acceptFrom[p.sid] = nil
    pcall(function() lib.SteamAPI_ISteamNetworkingMessages_CloseSessionWithUser(msgs, p.id) end)
end

-- What goes to one player in the same frame shares a packet: each message waits until the next one to him is
-- here or the frame ends (:flush), and only the last tells Steam to send at once.
-- Steam takes no more than 512 KB waiting for one player (k_ESteamNetworkingConfig_SendBufferSize) and
-- refuses what comes after: a whole battle can be more than that, and one lost piece of it left the
-- joiner's stream broken for good. What is refused waits here, in order, and goes when there is room.
function Transport:give(p, m, now)
    local r = lib.SteamAPI_ISteamNetworkingMessages_SendMessageToUser(msgs, p.id, m[1], #m[1],
        (m[3] and SEND_RELIABLE or SEND_UNRELIABLE) + (now and SEND_NOW or 0), m[2])
    r = tonumber(r)
    if r == SENT or not m[3] then
        self.sent = self.sent + #m[1]
        return true
    end
    return r == NO_CONNECTION -- (nobody there: the silence ends it)
end

function Transport:pass(p, m, now)
    local w = p.waiting
    if m[3] and w.first <= w.last or not self:give(p, m, now) then
        w.last = w.last + 1
        w[w.last] = m
    end
end

-- everything that waits for this player, now
function Transport:push(p)
    local w = p.waiting
    while w.first <= w.last do
        if not self:give(p, w[w.first], true) then break end
        w[w.first] = nil
        w.first = w.first + 1
    end
    local m = p.held
    p.held = nil
    if m then self:pass(p, m, true) end
end

function Transport:sendRaw(p, data, channel, reliable)
    local before = p.held
    p.held = { data, channel, reliable }
    if before then self:pass(p, before, false) end
end

-- client: call the host (its Steam id). The connect event comes when it answers.
function Transport:connect(sid)
    local p = self:newPeer(sid)
    self.server = p
    self:sendRaw(p, "\1hi", CTRL, true)
    self:push(p)
    p.hiAt = love.timer.getTime()
    return p
end

local function ms(t) return math.floor(t * 1000 + 0.5) end

-- read what Steam has for us, turn it into enet-like events
function Transport:pump()
    local now = love.timer.getTime()
    self.out = self.out or ffi.new("coop_snm *[?]", MAX_PER_PUMP)
    local out = self.out
    local byes = {}
    for _, ch in ipairs({ CTRL, 0, 1, LOOSE }) do
        local n = lib.SteamAPI_ISteamNetworkingMessages_ReceiveMessagesOnChannel(msgs, ch, out, MAX_PER_PUMP)
        for i = 0, n - 1 do
            local m = out[i]
            local sid = (tostring(m.peer.u.steamID64):gsub("ULL$", "")) -- (SteamNetworkingIdentity: type, size, id)
            local data = ffi.string(m.data, m.size)
            lib.SteamAPI_SteamNetworkingMessage_t_Release(m)
            self.recv = self.recv + #data
            local p = self.peers[sid]
            if ch == CTRL then
                local kind = data:sub(1, 3)
                if kind == "\1hi" and self.role == "host" then
                    if not p then
                        p = self:newPeer(sid)
                        p.connected = true
                        self.queue[#self.queue + 1] = { type = "connect", peer = p }
                    end
                    p.heard = now
                    self:sendRaw(p, "\1ok", CTRL, true)
                elseif p then
                    p.heard = now
                    if kind == "\1ok" and self.role == "client" and p == self.server and not p.connected then
                        p.connected = true
                        self.queue[#self.queue + 1] = { type = "connect", peer = p }
                    elseif data:sub(1, 2) == "\1p" then
                        self:sendRaw(p, "\1q" .. data:sub(3, 40), CTRL, false)
                    elseif data:sub(1, 2) == "\1q" then
                        local t = tonumber(data:sub(3, 40))
                        if t then
                            p.lastRtt = math.max(0, ms(now) - t)
                            p.rtt = math.floor(p.rtt * 0.8 + p.lastRtt * 0.2)
                        end
                    elseif kind == "\1by" then
                        -- after this pump's data: a "refuse" sent just before the bye comes first
                        byes[#byes + 1] = p
                    end
                end
            elseif p and p.connected then
                p.heard = now
                self.queue[#self.queue + 1] = { type = "receive", peer = p, data = data, channel = ch == LOOSE and 2 or ch }
            end
        end
    end
    for _, p in ipairs(byes) do
        if not p.closed then
            self:forget(p)
            self.queue[#self.queue + 1] = { type = "disconnect", peer = p, data = 1 } -- (he left; no data: gone quiet)
        end
    end
    -- keep-alive, round trip, the joiner's repeated hi, and peers gone quiet
    local quiet = ((net.TIMEOUT and net.TIMEOUT[2]) or 20000) / 1000
    for _, p in pairs(self.peers) do
        if not p.connected and self.role == "client" and now - (p.hiAt or 0) > 0.5 then
            p.hiAt = now
            self:sendRaw(p, "\1hi", CTRL, true)
        end
        if p.connected and now - self.lastPing >= 1 then self:sendRaw(p, "\1p" .. ms(now), CTRL, false) end
        if p.connected and now - p.heard > quiet then
            self:forget(p)
            self.queue[#self.queue + 1] = { type = "disconnect", peer = p }
        end
    end
    if now - self.lastPing >= 1 then self.lastPing = now end
    self:flush()
end

function Transport:service()
    if #self.queue == 0 then
        local ok, err = pcall(self.pump, self)
        if not ok then error("Steam: " .. tostring(err), 0) end
    end
    return table.remove(self.queue, 1)
end

function Transport:flush()
    for _, p in pairs(self.peers) do if p.held or p.waiting.first <= p.waiting.last then self:push(p) end end
end
function Transport:total_sent_data() return self.sent end
function Transport:total_received_data() return self.recv end

function Transport:destroy()
    for _, p in pairs(self.peers) do
        pcall(function() self:sendRaw(p, "\1by", CTRL, true) self:push(p) end)
        self:forget(p)
    end
    self.peers, self.queue = {}, {}
    if self.role == "host" then steam.acceptAll = false end
end

-- =============================================================================
-- OPEN GAMES: lobbies listed on Steam, so anyone can join without a friend request
-- A host who hosts through Steam makes a public Steam lobby and writes its card on it, as
-- text keys: mnb_coop = "1" (what the list asks for), v (co-op version), host (its Steam id),
-- name, n / max (players), where (net.WHERE), ping (its Steam ping location), and code
-- when it is open to anyone (a locked one says locked = "1" and keeps its code).
-- Anyone can ask Steam for those lobbies, worldwide, and join the host through Steam's relays
-- with "steam:<host>#<code>", the usual way (coop_net). Nobody enters the Steam lobby itself:
-- it is only a notice board, and Steam takes it down when the host's game closes.
-- Steam answers later (call results). Each answer is asked for every frame, and our object
-- is also registered with Steam in case its own callback run takes the answer first.
-- =============================================================================
steam.LOBBY_MADE = 513         -- LobbyCreated_t (k_iSteamMatchmakingCallbacks 500 + 13)
steam.LOBBY_LIST = 510         -- LobbyMatchList_t (+ 10)
steam.REFRESH = 15             -- seconds between two looks while OPEN GAMES shows
local PUBLIC, WORLDWIDE, EQUAL = 2, 3, 0 -- ELobbyType, ELobbyDistanceFilter, ELobbyComparison
local ANSWER_WAIT = 20         -- seconds before an unanswered request is given up

steam.games = {}               -- the last list (steam.readCard entries, best first)
steam.gamesAt = nil            -- when it came
steam.looking = false          -- a request is out
steam.gamesWhy = nil           -- why the last look failed
local listing = { lobby = nil, want = false, making = false, retryAt = 0, data = {}, pingAt = -100 }
local slots = {}               -- call results: kind -> { cb, vtbl, run, sizeFn, buf, size, id, call, got, done, at }

local function slot(kind, id, ctype)
    if slots[kind] then return slots[kind] end
    local s = { id = id, buf = ffi.new(ctype), size = ffi.sizeof(ctype) }
    s.run = ffi.cast("void (*)(void *, void *, bool, uint64_t)", function(_, param)
        if s.call and not s.got then
            ffi.copy(s.buf, param, s.size)
            s.got = true
        end
    end)
    s.sizeFn = ffi.cast("int (*)(void *)", function() return s.size end)
    s.vtbl = ffi.new("void *[3]")
    s.vtbl[0], s.vtbl[1], s.vtbl[2] = ffi.cast("void *", s.run), ffi.cast("void *", s.run), ffi.cast("void *", s.sizeFn)
    s.cb = ffi.new("coop_steam_cb")
    s.cb.vtbl, s.cb.flags, s.cb.icallback = s.vtbl, 0, id
    slots[kind] = s
    return s
end

-- `call` = what Steam returned for a request; `done(result or nil)` runs when it answers
local function ask(kind, id, ctype, call, done)
    local s = slot(kind, id, ctype)
    if call == nil or call == 0 then return done(nil) end
    s.call, s.got, s.done, s.at = call, false, done, love.timer.getTime()
    pcall(function() lib.SteamAPI_RegisterCallResult(s.cb, call) end)
end

local function pumpCalls()
    local now = love.timer.getTime()
    for kind, s in pairs(slots) do
        if s.call then
            local gaveUp = now - s.at > ANSWER_WAIT
            if not s.got then
                pcall(function()
                    local failed = ffi.new("bool[1]")
                    if lib.SteamAPI_ISteamUtils_IsAPICallCompleted(sutils, s.call, failed) then
                        if failed[0] then gaveUp = true
                        elseif lib.SteamAPI_ISteamUtils_GetAPICallResult(sutils, s.call, s.buf, s.size, s.id, failed)
                            and not failed[0] then s.got = true end
                    end
                end)
            end
            if s.got or gaveUp then
                local call, done = s.call, s.done
                s.call, s.done = nil, nil
                pcall(function() lib.SteamAPI_UnregisterCallResult(s.cb, call) end)
                local ok, err = pcall(done, s.got and s.buf or nil)
                if not ok then print("[mnb_coop] steam " .. kind .. ": " .. tostring(err)) end
            end
        end
    end
end

-- Steam's text for where this PC sits on its network, or nil until it has measured it
local function myPingLocation()
    if not nutils then return nil end
    local ok, text = pcall(function()
        local loc = ffi.new("coop_pingloc")
        if lib.SteamAPI_ISteamNetworkingUtils_GetLocalPingLocation(nutils, loc) < 0 then return nil end
        local buf = ffi.new("char[1024]")
        lib.SteamAPI_ISteamNetworkingUtils_ConvertPingLocationToString(nutils, loc, buf, 1024)
        return ffi.string(buf)
    end)
    return ok and text ~= "" and text or nil
end

-- the ping (ms, round trip) from here to a host's ping location, or nil
local function estimatePing(text)
    if not nutils or type(text) ~= "string" or text == "" or #text > 1024 then return nil end
    local ok, rtt = pcall(function()
        local loc = ffi.new("coop_pingloc")
        if not lib.SteamAPI_ISteamNetworkingUtils_ParsePingLocationString(nutils, text, loc) then return nil end
        return lib.SteamAPI_ISteamNetworkingUtils_EstimatePingTimeFromLocalHost(nutils, loc)
    end)
    rtt = ok and tonumber(rtt) or nil
    return rtt and rtt >= 0 and rtt or nil
end

-- text from a stranger's lobby: no control characters, valid UTF-8 (the font refuses
-- anything else), at most `max` letters
local okUtf8, utf8 = pcall(require, "utf8")
local function clean(s, max)
    s = tostring(s or ""):gsub("%c", "")
    if not (okUtf8 and utf8.len(s)) then s = s:gsub("[\128-\255]", "") end
    if okUtf8 then
        local n = utf8.len(s)
        if n and n > max then s = s:sub(1, utf8.offset(s, max + 1) - 1) end
    else
        s = s:sub(1, max)
    end
    return s
end

-- One lobby's card, from `get(key) -> text` ("" when missing), checked; nil if it isn't ours.
function steam.readCard(get)
    if get("mnb_coop") ~= "1" then return nil end
    local host = get("host")
    if not steam.validId(host) then return nil end
    local code, where = get("code"), get("where")
    local g = {
        host = host,
        name = clean(get("name"), 24),
        v = get("v"):match("^%d+%.%d+%.%d+$") or "?",
        n = math.max(1, math.min(math.floor(tonumber(get("n")) or 1), net.SEATS_MOST)),
        max = math.max(1, math.min(math.floor(tonumber(get("max")) or 3), net.SEATS_MOST)),
        where = net.WHERE[where] and where or "lobby",
        code = (#code <= 12 and code:match("^%w+$")) and code:upper() or nil,
        locked = get("locked") == "1",
        pingText = get("ping"),
    }
    if g.name == "" then g.name = "A player" end
    g.full = g.n >= g.max
    g.same = g.v == net.VERSION
    return g
end

-- best first: games you can join (same version, a free seat), then the nearest
function steam.sortGames(list)
    table.sort(list, function(a, b)
        if a.same ~= b.same then return a.same end
        if a.full ~= b.full then return b.full end
        local pa, pb = a.ping or 9999, b.ping or 9999
        if pa ~= pb then return pa < pb end
        if a.name:lower() ~= b.name:lower() then return a.name:lower() < b.name:lower() end
        return a.host < b.host
    end)
    return list
end

-- Ask Steam for the open games now (the answer lands in steam.games). False if it can't.
function steam.findGames()
    if not steam.lobbies or steam.looking then return false end
    local ok, call = pcall(function()
        lib.SteamAPI_ISteamMatchmaking_AddRequestLobbyListStringFilter(mm, "mnb_coop", "1", EQUAL)
        lib.SteamAPI_ISteamMatchmaking_AddRequestLobbyListDistanceFilter(mm, WORLDWIDE)
        lib.SteamAPI_ISteamMatchmaking_AddRequestLobbyListResultCountFilter(mm, 50)
        return lib.SteamAPI_ISteamMatchmaking_RequestLobbyList(mm)
    end)
    if not ok then
        steam.gamesWhy = "Steam refused: " .. tostring(call)
        return false
    end
    steam.looking = true
    ask("list", steam.LOBBY_LIST, "coop_lobby_list", call, function(res)
        steam.looking, steam.gamesAt = false, love.timer.getTime()
        if not res then
            steam.gamesWhy = "Steam didn't answer"
            return
        end
        steam.gamesWhy = nil
        local me, seen, list = steam.mySteamId(), {}, {}
        for i = 0, math.min(tonumber(res.count) or 0, 50) - 1 do
            local id = lib.SteamAPI_ISteamMatchmaking_GetLobbyByIndex(mm, i)
            local g = steam.readCard(function(k)
                local p = lib.SteamAPI_ISteamMatchmaking_GetLobbyData(mm, id, k)
                return (p ~= nil and p ~= ffi.NULL) and ffi.string(p) or ""
            end)
            if g and g.host ~= me and not seen[g.host] then
                seen[g.host] = true
                g.ping, g.pingText = estimatePing(g.pingText), nil
                list[#list + 1] = g
            end
        end
        steam.games = steam.sortGames(list)
        log("open games: %d", #list)
    end)
    return true
end

-- Every frame. `card` = our lobby's keys while it should be listed (nil: not listed);
-- `browsing` = OPEN GAMES shows: the list is refreshed every steam.REFRESH seconds.
function steam.updateGames(card, browsing)
    if not steam.lobbies then return end
    pumpCalls()
    local now = love.timer.getTime()
    listing.want = card ~= nil
    if not card then
        if listing.lobby then
            local id = listing.lobby
            listing.lobby, listing.data = nil, {}
            pcall(function() lib.SteamAPI_ISteamMatchmaking_LeaveLobby(mm, id) end)
            print("[mnb_coop] steam: no longer in open games")
        end
    elseif listing.lobby then
        if now - listing.pingAt > 60 then
            listing.pingAt = now
            listing.ping = myPingLocation() or listing.ping
            if not listing.ping then listing.pingAt = now - 55 end -- (not measured yet: again in 5 s)
        end
        card.ping = listing.ping
        for k, v in pairs(card) do
            v = tostring(v)
            if listing.data[k] ~= v then
                local ok = pcall(function() return lib.SteamAPI_ISteamMatchmaking_SetLobbyData(mm, listing.lobby, k, v) end)
                if ok then listing.data[k] = v end
            end
        end
    elseif not listing.making and now >= listing.retryAt then
        local ok, call = pcall(function() return lib.SteamAPI_ISteamMatchmaking_CreateLobby(mm, PUBLIC, 4) end)
        if ok then
            listing.making = true
            ask("made", steam.LOBBY_MADE, "coop_lobby_made", call, function(res)
                listing.making = false
                if not res or res.result ~= 1 then
                    listing.retryAt = love.timer.getTime() + 30
                    print("[mnb_coop] steam: couldn't list the lobby in open games (" .. (res and ("result " .. res.result) or "no answer") .. ")")
                    return
                end
                local id = ffi.new("uint64_t", res.lobby)
                if not listing.want then -- (closed while Steam was making it)
                    pcall(function() lib.SteamAPI_ISteamMatchmaking_LeaveLobby(mm, id) end)
                    return
                end
                listing.lobby, listing.data, listing.pingAt = id, {}, -100
                print("[mnb_coop] steam: listed in open games")
            end)
        else
            listing.retryAt = now + 30
        end
    end
    if browsing and not steam.looking and (not steam.gamesAt or now - steam.gamesAt >= steam.REFRESH) then
        steam.findGames()
    end
end

function steam.listed() return listing.lobby ~= nil end

-- tests: a stand-in for Steam's DLL (after init has declared the types)
function steam._install(fakeLib, fakeMsgs, fakeMm, fakeUtils, fakeNetUtils)
    lib, msgs = fakeLib, fakeMsgs
    mm, sutils, nutils = fakeMm, fakeUtils, fakeNetUtils
    ffi = ffi or require("ffi")
    steam.ok, steam.p2p = fakeLib ~= nil, fakeLib ~= nil
    steam.lobbies = fakeMm ~= nil
    listing = { lobby = nil, want = false, making = false, retryAt = 0, data = {}, pingAt = -100 }
    steam.games, steam.gamesAt, steam.looking, steam.gamesWhy = {}, nil, false, nil
    for _, s in pairs(slots) do s.call, s.done = nil, nil end
end

-- Steam callbacks (session requests, join requests) also run here every frame while a
-- Steam connection is up, not only once a second when the game itself asks.
function steam.runCallbacks()
    if steam.ok then pcall(function() lib.SteamAPI_RunCallbacks() end) end
end

return steam
