-- Headless test of coop_steam (Steam Join Game and invites): the connect string, a join that
-- comes in waits for the menus, and no Steam at all is harmless.
local MOD = os.getenv("COOP_DIR")
for _, n in ipairs({ "coop_codec", "coop_profile", "coop_mods", "coop_net", "coop_steam" }) do
  package.preload["includes/mods/mnb_coop/" .. n] = function() return assert(loadfile(MOD .. "/" .. n .. ".lua"))() end
end
local fails, passes = 0, 0
local function check(c, w) if c then passes = passes + 1 else fails = fails + 1 print("FAIL: " .. w) end end

local steam = require("includes/mods/mnb_coop/coop_steam")
check(steam.parseConnect("+mnb_coop name.playit.gg:12345#K7QXA") == "name.playit.gg:12345#K7QXA", "connect string parsed")
check(steam.parseConnect("mnb.exe -foo +mnb_coop 192.168.0.10:47913 -bar") == "192.168.0.10:47913", "found on a command line")
check(steam.parseConnect("+mnb_coop ;rm -rf") == nil and steam.parseConnect("+connect 1.2.3.4") == nil and steam.parseConnect(nil) == nil,
  "anything else is refused")

-- no Steam here (tests): init says so, nothing breaks
check(not steam.init() and not steam.ok and type(steam.why) == "string", "no Steam: off, with a reason (" .. tostring(steam.why) .. ")")
steam.update("1.2.3.4:5", true, function() return true end)
check(steam.pending == nil, "update without Steam does nothing")
check(select(1, steam.openInvite("x")) == false, "invite without Steam: false")

-- a join request waits until the menus can take it
steam.requestJoin(nil, "test")
check(steam.pending == nil, "an empty join is ignored")
steam.requestJoin("host.example:47913#ABCDE", "test")
check(steam.pending == "host.example:47913#ABCDE", "a join is kept")
steam.ok = true -- (pretend: the presence call fails quietly without the DLL)
local tries, joined = 0, nil
local function joinNow(a) tries = tries + 1 if tries < 3 then return false end joined = a return true end
steam.update(nil, false, joinNow)
steam.update(nil, false, joinNow)
check(steam.pending ~= nil and joined == nil, "kept while the menus can't take it")
steam.update(nil, false, joinNow)
check(steam.pending == nil and joined == "host.example:47913#ABCDE", "joined once they can")
steam.ok = false

-- ---- connections over Steam, with a fake Steam that delivers between two ids in this process
local ffi = require("ffi")
local H, C, X = "76561198000000001", "76561198000000002", "76561198000000003"
local me = nil                -- who is sending right now
local inbox = {}              -- [receiver][channel] = { { from, data } ... }
local keep = {}               -- cdata kept alive while Steam would own it
local function idOf(sni) return (tostring(sni.u.steamID64):gsub("ULL$", "")) end
local fake = {
  SteamAPI_SteamNetworkingIdentity_SetSteamID64 = function(sni, v) sni.u.steamID64 = v end,
  SteamAPI_SteamNetworkingIdentity_GetSteamID64 = function(sni) return sni.u.steamID64 end,
  SteamAPI_ISteamNetworkingMessages_SendMessageToUser = function(_, sni, data, size, flags, ch)
    local to = idOf(sni)
    inbox[to] = inbox[to] or {}
    inbox[to][ch] = inbox[to][ch] or {}
    table.insert(inbox[to][ch], { from = me, data = data:sub(1, size) })
    return 1
  end,
  SteamAPI_ISteamNetworkingMessages_ReceiveMessagesOnChannel = function(_, ch, out, max)
    local q = inbox[me] and inbox[me][ch]
    if not q then return 0 end
    local n = 0
    while #q > 0 and n < max do
      local e = table.remove(q, 1)
      local m = ffi.new("coop_snm")
      local buf = ffi.new("char[?]", #e.data + 1, e.data)
      m.data, m.size = buf, #e.data
      local v = ffi.new("uint64_t", 0)
      for d in e.from:gmatch("%d") do v = v * 10 + (d:byte() - 48) end
      m.peer.u.steamID64 = v
      keep[#keep + 1] = m keep[#keep + 1] = buf
      out[n] = m
      n = n + 1
    end
    return n
  end,
  SteamAPI_SteamNetworkingMessage_t_Release = function() end,
  SteamAPI_ISteamNetworkingMessages_CloseSessionWithUser = function() return true end,
  SteamAPI_RunCallbacks = function() end,
}
steam._install(fake, ffi.cast("void *", 1))
-- Steam's own layouts (steamnetworkingtypes.h, x64): SteamNetworkingIdentity is 136 bytes;
-- in SteamNetworkingMessage_t the identity is at 16 and the channel at 192
check(ffi.sizeof("coop_sni") == 136 and ffi.offsetof("coop_sni", "u") == 8, "SteamNetworkingIdentity layout")
check(ffi.offsetof("coop_snm", "peer") == 16 and ffi.offsetof("coop_snm", "connUserData") == 152
  and ffi.offsetof("coop_snm", "release") == 184 and ffi.offsetof("coop_snm", "channel") == 192
  and ffi.offsetof("coop_snm", "lane") == 208, "SteamNetworkingMessage_t layout")
check(ffi.offsetof("coop_steam_cb", "flags") == 8 and ffi.offsetof("coop_steam_cb", "icallback") == 12, "callback object layout")
local realTime = love.timer.getTime
local clock = 1000
love.timer.getTime = function() return clock end

me = H
local TH = steam.newTransport("host")
me = C
local TC = steam.newTransport("client")
local toHost = TC:connect(H)
check(TC:service() == nil, "joiner: not connected before the host answers")
me = H
local ev = TH:service()
check(ev and ev.type == "connect" and ev.peer.sid == C, "host: a Steam id said hi -> connect")
local hp = ev.peer
me = C
ev = TC:service()
check(ev and ev.type == "connect" and ev.peer == toHost, "joiner: the host answered -> connect")
toHost:send("hello", 0)
TC:flush()
me = H
ev = TH:service()
check(ev and ev.type == "receive" and ev.data == "hello" and ev.peer == hp and ev.channel == 0, "data arrives, in order, on its channel")
hp:send("snap1", 1) hp:send("snap2", 1)
TH:flush()
me = C
local a, b = TC:service(), TC:service()
check(a and b and a.data == "snap1" and b.data == "snap2" and a.channel == 1, "two in a row, in order")
me = H
hp:send("places", 2, "unreliable")
TH:flush()
me = C
local loose = TC:service()
check(loose and loose.data == "places" and loose.channel == 2, "a loose packet comes through as data, not as a handshake")
-- a stranger's data without a hi is ignored; a joiner only listens to its host
me = X
fake.SteamAPI_ISteamNetworkingMessages_SendMessageToUser(nil, (function() local s = ffi.new("coop_sni") s.u.steamID64 = ffi.new("uint64_t", 0) local v = ffi.new("uint64_t", 0) for d in H:gmatch("%d") do v = v * 10 + (d:byte() - 48) end s.u.steamID64 = v return s end)(), "junk", 4, 8, 0)
me = H
check(TH:service() == nil, "data from an id that never said hi is ignored")
-- round trip: pings a second later
clock = clock + 1.1
me = H TH:service()
me = C clock = clock + 0.05 TC:service()
me = H clock = clock + 0.05 TH:service()
check(hp:round_trip_time() < 100 and hp:last_round_trip_time() >= 90 and hp:last_round_trip_time() <= 110,
  "round trip measured (" .. hp:last_round_trip_time() .. " ms)")
-- Steam takes no more for a moment (its send buffer is full): what it refused goes later, in order
do
  local realSend, sends = fake.SteamAPI_ISteamNetworkingMessages_SendMessageToUser, 0
  me = H
  fake.SteamAPI_ISteamNetworkingMessages_SendMessageToUser = function(...)
    sends = sends + 1
    if sends > 2 then return 25 end
    return realSend(...)
  end
  for i = 1, 6 do hp:send("piece" .. i, 1) end
  TH:flush()
  hp:send("piece7", 1)
  TH:flush()
  fake.SteamAPI_ISteamNetworkingMessages_SendMessageToUser = realSend
  hp:send("piece8", 1)
  TH:flush()
  me = C
  local came = {}
  for _ = 1, 12 do local e = TC:service() if e and e.type == "receive" then came[#came + 1] = e.data end end
  check(table.concat(came, " ") == "piece1 piece2 piece3 piece4 piece5 piece6 piece7 piece8", "a full send buffer loses nothing and keeps the order (" .. table.concat(came, " ") .. ")")
end
-- leaving: the other side gets a disconnect
me = C
toHost:disconnect_now()
me = H
ev = TH:service()
check(ev and ev.type == "disconnect" and ev.peer == hp and ev.data == 1, "bye -> disconnect on the host, as one who left")
-- a peer that goes quiet is dropped after the timeout
me = C
local TC2 = steam.newTransport("client")
TC2:connect(H)
me = H
local ev2 = TH:service()
me = C TC2:service()
me = H TH:service() -- (what the joiner sent so far arrives now, not 25 s late)
clock = clock + 25
me = H
local gone = nil
for _ = 1, 3 do local e = TH:service() if e and e.type == "disconnect" then gone = e end end
check(ev2 and ev2.type == "connect" and gone and gone.peer == ev2.peer and gone.data ~= 1, "quiet for longer than the timeout -> disconnect")
TH:destroy() TC:destroy() TC2:destroy()
check(steam.acceptAll == false, "a closed host stops accepting")

-- ---- the real lobby code on top: a host and a joiner, joined with "steam:<id>#CODE"
currentVersion = "0.5.3b"
player = { rank = 1, mnb2Rank = 1, ribs = {}, eyes = 1, nose = 1, mouth = 1, hair = 1 }
rankTell = function(n) return "Rank" .. n end
mnb2RankTell = function(n) return "Cmd" .. n end
modLibrary = { option = function() return nil end, debugLog = function() end }
fake.SteamAPI_ISteamUser_GetSteamID = function() local v = ffi.new("uint64_t", 0) for d in me:gmatch("%d") do v = v * 10 + (d:byte() - 48) end return v end
local function freshNet()
  package.loaded["includes/mods/mnb_coop/coop_net"] = nil
  local n = require("includes/mods/mnb_coop/coop_net")
  n.steam = steam
  return n
end
local hostNet, joinNet = freshNet(), freshNet()
me = H
check(hostNet.hostGame(47998) and hostNet.steamAddress() == "steam:" .. H, "hosting: reachable through Steam (" .. tostring(hostNet.steamAddress()) .. ")")
local ownAddress = hostNet.steamAddress()
local selfNet = freshNet()
check(not selfNet.join(ownAddress) and selfNet.status:find("127.0.0.1", 1, true) ~= nil, "joining your own Steam address says to use 127.0.0.1")
me = C
check(joinNet.join(ownAddress .. "#" .. hostNet.joinCode) and joinNet.role == "connecting", "joining with steam:<id>#CODE")
local function pump(n)
  for _ = 1, n do
    clock = clock + 0.02
    me = H hostNet.update()
    me = C joinNet.update()
  end
end
pump(30)
check(joinNet.role == "client" and joinNet.mySeat == 2 and hostNet.playerCount() == 2, "seated through Steam (" .. joinNet.status .. ")")
pump(80)
check(joinNet.playerCount() == 2 and joinNet.seats[1] and joinNet.seats[1].name ~= nil, "the lobby list reaches the joiner")
me = C
joinNet.setReady(true)
pump(80)
check(hostNet.seats[2] and hostNet.seats[2].ready == true, "orders reach the host (READY)")
-- a big message (an avatar-sized one) goes in pieces and comes back whole
local got = nil
joinNet.onHostMessage = function(msg) if msg.t == "bigtest" then got = msg end end
me = H
hostNet.sendTo(2, { t = "bigtest", blob = ("x"):rep(30000) })
pump(20)
check(got and #got.blob == 30000, "a 30 KB message arrives whole")
-- a wrong join code is refused
me = X
local strangerNet = freshNet()
strangerNet.join("steam:" .. H .. "#WRONG")
for _ = 1, 40 do clock = clock + 0.02 me = H hostNet.update() me = X strangerNet.update() end
check(strangerNet.role == "offline" and strangerNet.status:find("join code") ~= nil, "wrong code refused through Steam too (" .. strangerNet.status .. ")")
-- the joiner leaves: the host frees the seat
me = C
joinNet.leave()
pump(10)
check(hostNet.playerCount() == 1, "leaving frees the seat")
me = H hostNet.leave()

-- ---- OPEN GAMES: a fake Steam lobby service (lobbies with key/value cards, answers by call id)
check(ffi.sizeof("coop_lobby_made") == 16 and ffi.offsetof("coop_lobby_made", "lobby") == 8 and ffi.sizeof("coop_lobby_list") == 4
  and ffi.sizeof("coop_pingloc") == 512, "LobbyCreated_t, LobbyMatchList_t, SteamNetworkPingLocation_t layouts")
local VERSION = hostNet.VERSION
local lobbies, answers, lastList, nextCall, requests, keepStr = {}, {}, {}, 100, 0, {}
local function key(id) return (tostring(id):gsub("ULL$", "")) end
local function cstr(s) local b = ffi.new("char[?]", #s + 1, s) keepStr[#keepStr + 1] = b return b end
local function newCall(a) nextCall = nextCall + 1 answers[nextCall] = a return ffi.new("uint64_t", nextCall) end
fake.SteamAPI_ISteamMatchmaking_CreateLobby = function(_, kind, max)
  local lid = tostring(9000 + nextCall)
  lobbies[lid] = { owner = me, data = {}, kind = kind }
  return newCall({ id = 513, lobby = tonumber(lid) })
end
fake.SteamAPI_ISteamMatchmaking_SetLobbyData = function(_, id, k, v)
  local l = lobbies[key(id)]
  if not l then return false end
  l.data[k] = v
  return true
end
fake.SteamAPI_ISteamMatchmaking_LeaveLobby = function(_, id) lobbies[key(id)] = nil end
local filters = {}
fake.SteamAPI_ISteamMatchmaking_AddRequestLobbyListStringFilter = function(_, k, v) filters[k] = v end
fake.SteamAPI_ISteamMatchmaking_AddRequestLobbyListDistanceFilter = function(_, d) filters.distance = d end
fake.SteamAPI_ISteamMatchmaking_AddRequestLobbyListResultCountFilter = function() end
fake.SteamAPI_ISteamMatchmaking_RequestLobbyList = function()
  requests = requests + 1
  local list = {}
  for lid, l in pairs(lobbies) do
    local ok = true
    for k, v in pairs(filters) do if k ~= "distance" and l.data[k] ~= v then ok = false end end
    if ok then list[#list + 1] = lid end
  end
  return newCall({ id = 510, list = list })
end
fake.SteamAPI_ISteamMatchmaking_GetLobbyByIndex = function(_, i)
  local v = ffi.new("uint64_t", 0)
  for d in (lastList[i + 1] or "0"):gmatch("%d") do v = v * 10 + (d:byte() - 48) end
  return v
end
fake.SteamAPI_ISteamMatchmaking_GetLobbyData = function(_, id, k)
  local l = lobbies[key(id)]
  return cstr(l and l.data[k] or "")
end
fake.SteamAPI_ISteamUtils_IsAPICallCompleted = function(_, call, failed)
  failed[0] = false
  return answers[tonumber(call)] ~= nil
end
fake.SteamAPI_ISteamUtils_GetAPICallResult = function(_, call, out, size, expected, failed)
  local a = answers[tonumber(call)]
  if not a or a.id ~= expected then return false end
  answers[tonumber(call)] = nil
  failed[0] = false
  if expected == 513 then
    local r = ffi.cast("coop_lobby_made *", out)
    r.result, r.lobby = 1, a.lobby
  else
    ffi.cast("coop_lobby_list *", out).count = #a.list
    lastList = a.list
  end
  return true
end
fake.SteamAPI_RegisterCallResult = function() end
fake.SteamAPI_UnregisterCallResult = function() end
fake.SteamAPI_ISteamNetworkingUtils_GetLocalPingLocation = function() return 1.0 end
fake.SteamAPI_ISteamNetworkingUtils_ConvertPingLocationToString = function(_, _, buf) ffi.copy(buf, "loc:" .. me) end
fake.SteamAPI_ISteamNetworkingUtils_ParsePingLocationString = function(_, s, loc)
  if not s:match("^loc:") then return false end
  loc.data[0] = 42
  return true
end
fake.SteamAPI_ISteamNetworkingUtils_EstimatePingTimeFromLocalHost = function(_, loc) return loc.data[0] == 42 and 85 or -1 end
steam._install(fake, ffi.cast("void *", 1), ffi.cast("void *", 2), ffi.cast("void *", 3), ffi.cast("void *", 4))
check(steam.lobbies, "open games: available with Steam's lobbies")

-- the host lists its lobby: made by Steam, then its card written on it
me = H
local card = { mnb_coop = "1", v = VERSION, host = H, name = "Host\1Name", n = "1", max = "3", where = "campaign", locked = "0", code = "ABCDE" }
steam.updateGames(card, false)
check(not steam.listed(), "listed only once Steam answers")
steam.updateGames(card, false)
local mine = nil
for _, l in pairs(lobbies) do if l.owner == H then mine = l end end
check(steam.listed() and mine and mine.kind == 2 and mine.data.name == "Host\1Name" and mine.data.code == "ABCDE"
  and mine.data.ping == "loc:" .. H, "listed: a public lobby with the card and the ping location")
card.n = "2"
steam.updateGames(card, false)
check(mine.data.n == "2", "the card follows the lobby (players)")
-- other lobbies out there: an older co-op, a full one, a junk one, a strange name, and someone else's game
lobbies["7001"] = { owner = X, data = { mnb_coop = "1", v = "0.0.1", host = X, name = "Old", n = "1", max = "3" } }
lobbies["7002"] = { owner = "4", data = { mnb_coop = "1", v = VERSION, host = "76561198000000004", name = "Full", n = "3", max = "3" } }
lobbies["7003"] = { owner = "5", data = { mnb_coop = "1", v = VERSION, host = "nope", name = "Junk" } }
lobbies["7004"] = { owner = "6", data = { mnb_coop = "1", v = VERSION, host = "76561198000000006", name = "\255\254Bad", n = "1", max = "3",
  where = "<script>", locked = "1", code = "SECRET" } }
lobbies["7005"] = { owner = "7", data = { other = "1" } }

-- a player not in a lobby looks (another PC: its own copy of the module)
package.loaded["includes/mods/mnb_coop/coop_steam"] = nil
local steamC = require("includes/mods/mnb_coop/coop_steam")
steamC._install(fake, ffi.cast("void *", 1), ffi.cast("void *", 2), ffi.cast("void *", 3), ffi.cast("void *", 4))
me = C
steamC.updateGames(nil, true)
check(steamC.looking and requests == 1 and filters.mnb_coop == "1" and filters.distance == 3, "looks worldwide, for co-op lobbies only")
steamC.updateGames(nil, true)
check(steam.listed(), "(the host's listing is still up)")
local G = steamC.games
local names = {}
for k, g in ipairs(G) do names[k] = g.name end
check(#G == 4 and names[1] == "HostName" and names[2] == "Bad" and names[3] == "Full" and names[4] == "Old",
  "the list: open ones nearest first, then full, then other versions; junk left out (" .. table.concat(names, ", ") .. ")")
check(G[1].host == H and G[1].code == "ABCDE" and G[1].where == "campaign" and G[1].ping == 85 and G[1].n == 2 and G[1].same,
  "a card: host, code, where, ping, players")
check(G[2].locked and G[2].where == "lobby" and G[2].ping == nil and G[3].full and not G[4].same, "locked, full and other versions are told")
steamC.updateGames(nil, true)
check(requests == 1, "not asked again before " .. steam.REFRESH .. " s")
clock = clock + steam.REFRESH + 1
steamC.updateGames(nil, true)
steamC.updateGames(nil, true)
check(requests == 2 and #steamC.games == 4, "asked again after " .. steam.REFRESH .. " s")
steamC.updateGames(nil, false)
check(steam.listed(), "(still up)")
-- the host's own lobby isn't in its own list
me = H
steam.findGames()
steam.updateGames(card, false)
local own = false
for _, g in ipairs(steam.games) do if g.host == H then own = true end end
check(not own and #steam.games == 3, "your own lobby isn't listed for you")
-- the lobby closes: off the list at once
steam.updateGames(nil, false)
check(not steam.listed() and mine and lobbies[key(9000 + 100)] == nil, "closed: the Steam lobby is left")
local left = true
for _, l in pairs(lobbies) do if l.owner == H then left = false end end
check(left, "nothing of ours stays on Steam")
-- closed while Steam was still making it: left as soon as it arrives
steam.updateGames(card, false)
steam.updateGames(nil, false)
steam.updateGames(nil, false)
left = true
for _, l in pairs(lobbies) do if l.owner == H then left = false end end
check(left and not steam.listed(), "closed while being made: left when it arrives")
-- a lobby the host can't make is tried again later, not every frame
local made = 0
local realCreate = fake.SteamAPI_ISteamMatchmaking_CreateLobby
fake.SteamAPI_ISteamMatchmaking_CreateLobby = function() made = made + 1 return newCall({ id = 513, lobby = 0, fail = true }) end
local realResult = fake.SteamAPI_ISteamUtils_GetAPICallResult
fake.SteamAPI_ISteamUtils_GetAPICallResult = function(_, call, out, size, expected, failed)
  local a = answers[tonumber(call)]
  if a and a.fail then answers[tonumber(call)] = nil ffi.cast("coop_lobby_made *", out).result = 2 return true end
  return realResult(_, call, out, size, expected, failed)
end
for _ = 1, 10 do steam.updateGames(card, false) end
check(made == 1 and not steam.listed(), "Steam refused the lobby: not asked again at once")
clock = clock + 31
steam.updateGames(card, false)
check(made == 2, "asked again 30 s later")
fake.SteamAPI_ISteamMatchmaking_CreateLobby, fake.SteamAPI_ISteamUtils_GetAPICallResult = realCreate, realResult
steam.updateGames(nil, false)
-- a stranger's text can't break the screen
check(steam.readCard(function(k) return ({ mnb_coop = "1", host = H, name = ("x"):rep(80), n = "99", max = "-4", v = "1.2" })[k] or "" end).name == ("x"):rep(24),
  "long names are cut")
local odd = steam.readCard(function(k) return ({ mnb_coop = "1", host = H, n = "99", max = "-4", v = "1.2", code = "a b" })[k] or "" end)
check(odd.name == "A player" and odd.n == 64 and odd.max == 1 and odd.v == "?" and odd.code == nil, "odd numbers, versions and codes are tamed")

love.timer.getTime = realTime
steam._install(nil, nil)

print(("%d passed, %d failed"):format(passes, fails))
love.event.quit(fails == 0 and 0 or 1)
