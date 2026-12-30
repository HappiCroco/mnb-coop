-- Headless test of coop_codec / coop_profile / coop_net: codec safety, showcase, addresses,
-- a real lobby over enet on localhost (join code, version check, kick, leave) and the guard.
local MOD = os.getenv("COOP_DIR")
-- a clock eight times as fast, for the mod and for the waits here: they were 45 seconds of sleeping (SLOW=1: the real one)
if not os.getenv("SLOW") then
    local FAST, now, sleep = 8, love.timer.getTime, love.timer.sleep
    love.timer.getTime = function() return now() * FAST end
    love.timer.sleep = function(s) sleep(s / FAST) end
end
local function pre(name, file)
    package.preload[name] = function() return assert(loadfile(MOD .. "/" .. file))() end
end
pre("includes/mods/mnb_coop/coop_codec", "coop_codec.lua")
pre("includes/mods/mnb_coop/coop_profile", "coop_profile.lua")
pre("includes/mods/mnb_coop/coop_mods", "coop_mods.lua")
pre("includes/mods/mnb_coop/coop_net", "coop_net.lua")

local fails, passes = 0, 0
local function check(cond, what) if cond then passes = passes + 1 else
        fails = fails + 1
        print("FAIL: " .. what)
    end end

-- codec
local codec = require("includes/mods/mnb_coop/coop_codec")
local v = { t = "x", n = 3, f = 1.5, b = true, list = { 1, 2, "three" }, nested = { a = { b = { c = "d" } } }, bin = "\0\1\255:;" }
local back = codec.decode(codec.encode(v))
check(back and back.t == "x" and back.n == 3 and back.f == 1.5 and back.b == true and back.list[3] == "three" and back.nested.a.b.c == "d" and back.bin == v.bin, "codec roundtrip")
check(codec.decode("s999:abc") == nil, "codec rejects bad length")
check(codec.decode("t5;") == nil, "codec rejects truncated table")
check(codec.decode("return os.exit()") == nil, "codec rejects code")
local deep = {}
local cur = deep
for i = 1, 20 do
    cur.x = {}
    cur = cur.x
end
check(not pcall(codec.encode, deep), "codec refuses deep encode")
check(codec.decode(("t1;n1;"):rep(30) .. "N") == nil, "codec rejects deep decode")

-- game stubs
currentVersion = "0.5.3b"
player = { rank = 5, mnb2Rank = 3, ribs = { 7, 12 }, eyes = 2, nose = 3, mouth = 4, hair = 5 }
rankTell = function(n) return "Rank" .. n end
mnb2RankTell = function(n) return "Cmd" .. n end
for i = 1, 13 do
    _G["playerRank" .. i] = true
    _G["command_" .. i] = true
end
_G.rib7, _G.rib12 = true, true
_G.ribName_7, _G.ribDesc_7 = "Seven", "desc"
modLibrary = { option = function() return nil end, debugLog = function() end }

local net = require("includes/mods/mnb_coop/coop_net")
local profile = require("includes/mods/mnb_coop/coop_profile")

-- showcase cycling
profile.settings.showKind = "campaign"
check(profile.showcase().kind == "campaign" and profile.showcase().n == 5, "showcase campaign")
profile.nextShowcase(); check(profile.showcase().kind == "classic" and profile.showcase().n == 3, "showcase classic")
profile.nextShowcase(); check(profile.showcase().kind == "ribbon" and profile.showcase().n == 7, "showcase rib 7")
profile.nextShowcase(); check(profile.showcase().n == 12, "showcase rib 12")
profile.nextShowcase(); check(profile.showcase().kind == "none", "showcase none")
profile.nextShowcase(); check(profile.showcase().kind == "campaign", "showcase wraps")
check(profile.showcaseText({ kind = "ribbon", n = 7 }) == "Seven: desc", "ribbon text")

-- address parsing
local a, p, c = net.parseAddress(" name.playit.gg:12345#k7qxa ")
check(a == "name.playit.gg" and p == 12345 and c == "K7QXA", "parse playit + code")
a, p, c = net.parseAddress("192.168.0.10"); check(a == "192.168.0.10" and p == net.DEFAULT_PORT and c == nil, "parse ip")
a, p, c = net.parseAddress("192.168.0.151:47913DJXVV"); check(a == "192.168.0.151" and p == 47913 and c == "DJXVV", "parse code without #")
check(net.parseAddress("") == nil and net.parseAddress("a:b:c") == nil and net.parseAddress("#ABC") == nil, "parse rejects")

-- big messages go out in pieces under net.CHUNK bytes, and come back whole
local wire = {}
local fakePeer = { send = function(_, data, ch) wire[#wire + 1] = { data = data, ch = ch } end }
local big = codec.encode({ t = "avatar", data = ("PNG\0\1\2"):rep(9000) }) -- ~54 KB, like a Steam avatar
net._put(fakePeer, big, 0)
local biggest, whole = 0, nil
for i, w in ipairs(wire) do
    biggest = math.max(biggest, #w.data)
    local got = net._reassemble(fakePeer, 0, w.data, 200 * 1024)
    if got then
        whole = got
        check(i == #wire, "whole only after the last piece")
    end
end
check(#wire > 50 and biggest <= net.CHUNK, "split into " .. #wire .. " pieces, largest " .. biggest .. " bytes")
check(whole == big and codec.decode(whole).t == "avatar", "reassembled exactly")
wire = {}
net._put(fakePeer, codec.encode({ t = "lobby" }), 0)
check(#wire == 1 and wire[1].data:byte(1) ~= 0 and net._reassemble(fakePeer, 0, wire[1].data, 1000) == wire[1].data, "small messages go as they are")
check(select(2, net._reassemble({}, 0, "\0" .. 999999 .. ":x", 200 * 1024)) == "bad", "a piece claiming too big a total is refused")

-- second copies: whichever of a packet and its copy comes first counts, in order, once
do
  local L, P = net._lanes, {}
  local sentOut = {}
  local from = { send = function(_, data, ch) sentOut[#sentOut + 1] = { data = data, ch = ch } end }
  for i = 1, 4 do net._put(from, "m" .. i, 1) end
  net._put(from, ("b"):rep(10000), 1) -- (a big one: no copies)
  local ordered = sentOut
  sentOut = {}
  love.timer.sleep(0.03)
  check(L.send() and #sentOut == 1 and sentOut[1].ch == 2, "the copies of four small messages go in one loose packet, a big one's not at all")
  local copies, got = sentOut[1].data, {}
  local function take(data) got[#got + 1] = data end
  L.ordered(P, 1, ordered[1].data, take) -- the 2nd is lost: 3 and 4 wait behind it, the copies come
  check(#copies < 60 and L.copies(P, copies, take) and table.concat(got, ",") == "m1,m2,m3,m4", "the copies fill the gap, in order")
  L.copies(P, copies, take)
  for i = 2, 4 do L.ordered(P, 1, ordered[i].data, take) end
  check(#got == 4, "and what comes after them is dropped")
  for i = 5, #ordered do L.ordered(P, 1, ordered[i].data, take) end
  check(#got == #ordered, "the big message's pieces come through behind them")
  local head = function(ch, n, size) return love.data.pack("string", "<I1I4I2", ch, n, size) end
  local n = #got
  check(not L.copies(P, "\1" .. head(7, 1, 1) .. "x", take) and not L.copies(P, "\1" .. head(1, n + 1, 500) .. "x", take)
    and not L.copies(P, "\1\1\1", take) and not L.copies(P, "\1" .. head(1, n + 1, 0), take), "junk copies are refused")
  check(L.copies(P, "\1" .. head(1, n + 5000, 1) .. "x", take) and next(L.of(P).held[1]) == nil and #got == n, "copies of packets far ahead aren't kept")
end

local function freshNet()
    package.loaded["includes/mods/mnb_coop/coop_net"] = nil
    return require("includes/mods/mnb_coop/coop_net")
end
local hostNet = net
local PORT = 47999
local ADDR = "127.0.0.1:" .. PORT
local clients = {}
local function pump(n) for i = 1, n do
        hostNet.update()
        for _, cl in ipairs(clients) do cl.update() end
        love.timer.sleep(0.01)
    end end
local function waitSec(s)
    local t0 = love.timer.getTime()
    while love.timer.getTime() - t0 < s do pump(1) end
end

-- system messages: each window's, by its net
local told = {}
local function listen(n)
    told[n] = {}
    n.onSystem = function(text) table.insert(told[n], text) end
    return n
end
local function heard(n, what)
    for _, l in ipairs(told[n]) do if l:find(what, 1, true) then return true end end
    return false
end
listen(hostNet)

-- ---- lobby with a join code (the default)
check(hostNet.hostGame(PORT), "host opens port")
local code = hostNet.joinCode
check(type(code) == "string" and #code == 5, "join code made: " .. tostring(code))
local c1, c2 = freshNet(), freshNet()
clients = { c1, c2 }
listen(c1) listen(c2)
c1.join(ADDR .. "#" .. code:lower())
pump(60)
check(c1.role == "client" and c1.mySeat == 2, "client with code seated (" .. c1.status .. ")")
c2.join(ADDR) -- no code
pump(60)
check(c2.role == "offline" and c2.status:find("join code") ~= nil, "no code refused: " .. c2.status)
c2.join(ADDR .. "#WRONG")
pump(60)
check(c2.role == "offline" and c2.status:find("join code") ~= nil, "wrong code refused")
c2.join(ADDR .. "#" .. code)
pump(60)
check(c2.mySeat == 3 and hostNet.playerCount() == 3, "second client seated")
waitSec(1.2)
check(c1.playerCount() == 3 and c2.playerCount() == 3, "clients see 3 players")
check(heard(hostNet, "joined your game") and heard(c1, "joined the game") and not heard(c2, "joined the game"), "who joined: told to the host and the others, not to himself")
check(type(hostNet.modDiffs[2]) == "table" and type(c1.modDiffs[1]) == "table", "mod lists swapped at join (host per teammate, teammate against host)")
-- READY (the host can't start until everyone is ready)
check(not hostNet.readyToStart() and hostNet.status:find("to press READY") ~= nil, "host can't start before the teammates are ready")
-- a teammate's click shows at once and the next click flips from it, not from an older lobby view
c1.setReady(true)
check(c1.myReady(), "READY shows at once on the teammate's screen")
c1.setReady(not c1.myReady())
check(not c1.myReady(), "a quick second click takes it back")
c1.setReady(not c1.myReady())
pump(2) -- a lobby update sent before the clicks arrives meanwhile
check(c1.myReady(), "an older lobby update doesn't flip it back")
hostNet.setReady(true)
waitSec(1.2)
check(hostNet.seats[2].ready and not hostNet.allReady() and #hostNet.notReady() == 1, "one teammate ready, one not")
check(not hostNet.readyToStart() and hostNet.status:find(hostNet.seats[3].name, 1, true) ~= nil, "the host is told who isn't ready")
c2.setReady(true)
waitSec(1.2)
check(hostNet.allReady() and hostNet.readyToStart() and c2.seats[2] and c2.seats[2].ready, "ready synced; everyone ready: the host may start")
-- a battle that starts uses the ready up
hostNet.resetReady()
waitSec(1.2)
check(not hostNet.allReady() and not c1.myReady() and not c2.myReady(), "after a start everyone is not ready again")
c1.setReady(true) c2.setReady(true)
waitSec(1.2)
check(hostNet.allReady(), "ready again for the next one")
-- simulated ping (testing): a joiner set to 300 ms holds what it receives back ~150 ms, in order
do
  local realOption = c1.option
  c1.option = function(id, d) if id == "simLag" then return 300 end return realOption(id, d) end
  local got = {}
  local prevHook = c1.onHostMessage
  c1.onHostMessage = function(msg) if msg.t == "simtest" then got[#got + 1] = { n = msg.n, at = love.timer.getTime() } end end
  local sentAt = love.timer.getTime()
  for i = 1, 5 do hostNet.sendTo(2, { t = "simtest", n = i }) end
  hostNet.flush()
  for _ = 1, 80 do pump(1) if #got == 5 then break end end
  check(#got == 5 and got[1].at - sentAt >= 0.14, "held back by about half the simulated ping (" ..
    (got[1] and string.format("%.0f ms", (got[1].at - sentAt) * 1000) or "none") .. ")")
  local inOrder = true
  for i = 1, #got do if got[i].n ~= i then inOrder = false end end
  check(inOrder, "and still in order")
  check(c1.pings()[1] and c1.pings()[1].avg >= 300, "the ping shown includes it")
  c1.onHostMessage, c1.option = prevHook, realOption
  pump(30) -- (anything still held comes out)
end
-- positions: loose packets on a channel of their own (coop_motion.lua), next to the ordered ones
do
  local got, prevHook = {}, c1.onHostMessage
  c1.onHostMessage = function(msg) if msg.t == "mv" then got[#got + 1] = msg end end
  for i = 1, 20 do
    hostNet.broadcastLoose(codec.encode({ t = "mv", ht = i, d = ("\0\1\2"):rep(200) }))
    pump(2)
  end
  pump(20)
  local ordered = true
  for i = 2, #got do if got[i].ht <= got[i - 1].ht then ordered = false end end
  check(#got >= 15 and ordered and #got[1].d == 600, "loose packets arrive, never an older one after a newer (" .. #got .. " of 20)")
  c1.onHostMessage = prevHook
end
-- the ready room: the host's stage reaches every teammate, and goes away again
hostNet.setStage("CO-OP CLASSIC")
waitSec(1.2)
check(c1.stage == "CO-OP CLASSIC" and c2.stage == "CO-OP CLASSIC", "the ready room's title reaches the teammates")
hostNet.setSide("german")
waitSec(1.2)
check(c1.side == "german" and c2.side == "german", "the side the host plays reaches the teammates")
c1.setSide("us")
check(c1.side == "german", "a teammate can't set it")
c1.setStage("hacked")
check(c1.stage == "CO-OP CLASSIC", "a teammate can't set the stage")
-- a campaign mission: which one, and who everyone brings (each checked on arrival)
c1.cleanOp = function(o) return type(o) == "table" and { sector = o.sector } or nil end
c1.cleanCard = function(c) return type(c) == "table" and { name = c.name } or nil end
hostNet.setStage("CAMPAIGN", { sector = 10, diff = 3, bc = { 4 } })
hostNet.setSquads({ { { name = "Marks" } }, { { name = "Ann1" }, { name = "Ann2" } } })
waitSec(1.2)
check(c1.op and c1.op.sector == 10 and c1.squads[1][1].name == "Marks" and #c1.squads[2] == 2, "the mission and everyone's soldiers reach the teammates")
check(c2.op == nil, "(not without a check for them)")
hostNet.setStage(nil)
waitSec(1.2)
check(c1.stage == nil and c2.stage == nil and c1.op == nil and #c1.squads == 0, "the ready room closes for the teammates")
-- the game host: whose campaign is played (the battle stays on the server host's machine)
check(hostNet.leader == 1 and c1.leader == 1 and not hostNet.setLeader(4), "the host's own, to begin with; an empty seat can't be it")
hostNet.setLeader(2)
hostNet.setResume({ sector = 6, diff = 1 })
waitSec(1.2)
check(c1.leader == 2 and c2.leader == 2 and c1.resume and c1.resume.sector == 6, "everyone hears who it is, and of the battle kept for them")
c2.setLeader(3)
check(c2.leader == 2, "a teammate can't take it")
hostNet.setStage("CAMPAIGN", { sector = 6, diff = 1, bc = {} })
hostNet.resetReady()
c2.setReady(true)
waitSec(1.2)
check(#hostNet.notReady() == 1 and hostNet.notReady()[1] == hostNet.seats[1].name and not c1.allReady(), "the server host's READY is asked, the game host's isn't")
hostNet.setReady(true)
waitSec(1.2)
check(hostNet.allReady() and c1.allReady(), "both sides see everyone ready")
do
  local got
  local prevHook = hostNet.onClientMessage
  hostNet.onClientMessage = function(seat, msg) got = { seat, msg } return true end
  local ribs, w = {}, {}
  for i = 1, 111 do ribs[i] = i end
  for i = 1, 19 do w[i] = 3 end
  c1.sendToHost({ t = "deploy", sector = 10, diff = 3, sheet = { front = { w = w, b = w }, ribs = ribs, skill = { { id = 3, use = 1 } }, rank = 13 } })
  pump(40)
  check(got and got[1] == 2 and got[2].sector == 10 and #got[2].sheet.ribs == 111 and got[2].sheet.front.w[18] == 3, "the game host's campaign sheet arrives whole")
  hostNet.onClientMessage = prevHook
end
hostNet.setStage(nil)
hostNet.setLeader(1)
waitSec(1.2)
check(c1.leader == 1 and c1.resume == nil and #hostNet.notReady() == 1, "taken back: the usual rules again")
c1.setReady(true) c2.setReady(true)
-- where everyone is, on their cards (battle report, campaign...)
c1.setWhere("report")
hostNet.setWhere("campaign")
waitSec(1.2)
check(hostNet.seats[2].where == "report" and c2.seats[2] and c2.seats[2].where == "report", "a teammate's place reaches the host and the others")
check(c1.seats[1] and c1.seats[1].where == "campaign", "the host's place reaches the teammates")
c1.sendToHost({ t = "where", w = "hacked" })
c1.setReady(true) -- keeps the ready state the later checks expect
waitSec(1.2)
check(hostNet.seats[2].where == "report", "an unknown place is ignored")
-- a big avatar over real enet (sent in pieces): it arrives, nobody is dropped for "flooding",
-- and the lobby keeps flowing after it (a teammate was stuck at 0/3)
local function pngHead(w, h)
  local function u32(n) return string.char(math.floor(n / 16777216) % 256, math.floor(n / 65536) % 256, math.floor(n / 256) % 256, n % 256) end
  return "\137PNG\r\n\26\n" .. u32(13) .. "IHDR" .. u32(w) .. u32(h) .. "\8\6\0\0\0"
end
check(profile.isPng(pngHead(184, 184) .. "rest") and not profile.isPng(pngHead(30000, 30000) .. "rest")
  and not profile.isPng("\137PNG\r\n\26\nshort"), "avatars: a PNG claiming huge pixel sizes is refused before decoding")
local png = pngHead(184, 184) .. ("x"):rep(60 * 1024)
c1.sendToHost({ t = "avatar", data = png })
waitSec(1.5)
check(hostNet.playerCount() == 3 and c1.role == "client", "big avatar: nobody dropped")
check(c2.playerCount() == 3 and c2.seats[2] and c2.seats[2].ready, "lobby still arrives after it")

-- version mismatch
local c3 = freshNet()
c3.VERSION = "9.9.9"
clients = { c1, c2, c3 }
c3.join(ADDR .. "#" .. code)
pump(80)
check(c3.role == "offline" and c3.status:find("version") ~= nil, "mismatch refused: " .. c3.status)
check(hostNet.playerCount() == 3, "refused client got no seat")

-- German Side: while the Germans are played nobody comes in without it, or with another version
do
  hostNet.sideMod = function() return "0.29.0" end
  check(hostNet.sideGap(nil) == "missing" and hostNet.sideGap("0.28.1") == "version" and not hostNet.sideGap("0.29.0") and not hostNet.sideGap("?"), "who may play as the Germans")
  hostNet.setSide("german")
  c2.leave() -- (three is a full lobby)
  pump(60)
  local c4 = freshNet()
  clients = { c1, c2, c4 }
  c4.join(ADDR .. "#" .. code)
  pump(80)
  check(c4.role == "offline" and c4.status:find("German Side mod, version 0.29.0", 1, true), "without the mod: " .. c4.status)
  check(heard(hostNet, "couldn't join: no German Side mod") and hostNet.playerCount() == 2, "the host reads why")
  c4.sideMod = function() return "0.28.1" end
  c4.join(ADDR .. "#" .. code)
  pump(80)
  check(c4.role == "offline" and c4.status:find("you have 0.28.1", 1, true), "an old one: " .. c4.status)
  hostNet.setSide("us")
  c4.join(ADDR .. "#" .. code)
  pump(80)
  check(c4.role == "client" and hostNet.sideMods[c4.mySeat] == "0.28.1", "as the Americans he is welcome: " .. c4.status)
  local seat = c4.mySeat
  c4.leave()
  pump(80)
  check(hostNet.sideMods[seat] == nil and hostNet.playerCount() == 2, "and forgotten when he leaves")
  c4.sideMod = function() return "0.29.0" end
  hostNet.setSide("german")
  c4.join(ADDR .. "#" .. code)
  pump(80)
  check(c4.role == "client", "the same version: in, as the Germans")
  c4.leave()
  pump(80)
  hostNet.setSide("us")
  hostNet.sideMod = nil
  c2.join(ADDR .. "#" .. code)
  pump(80)
  check(c2.mySeat == 3 and hostNet.playerCount() == 3, "the lobby as it was")
end

-- new code: old address stops working, players stay
local old = code
hostNet.newJoinCode()
check(hostNet.joinCode ~= old and hostNet.playerCount() == 3, "new code keeps players")

-- moderators (1.9.0): the host's to give, never claimed; a moderator mutes and removes, not the host
c1.sendModAction("mute", 3)
pump(40)
check(not hostNet.seats[3].muted, "a player who isn't a moderator can't mute anyone")
c2.sendToHost({ t = "card", card = { name = "Sneaky", mod = true, muted = false } })
pump(40)
check(not hostNet.seats[3].mod, "nobody makes himself a moderator with his card")
check(hostNet.setModerator(2, true) and hostNet.isModerator(2), "the host makes a player a moderator")
pump(40)
check(c1.seats[2] and c1.seats[2].mod and c2.seats[2] and c2.seats[2].mod, "everyone sees who is a moderator")
check(hostNet.seats[2].verified == false and (profile.settings.moderators or "") == "",
  "one who joined by address isn't remembered as a moderator (his Steam id is only his word)")
c1.sendModAction("mute", 3)
pump(40)
check(hostNet.seats[3].muted and c2.seats[3] and c2.seats[3].muted, "a moderator mutes a player's chat")
check(not hostNet.modAction(2, "kick", 1) and not hostNet.modAction(2, "mute", 2), "a moderator can't act on the host, or on himself")
hostNet.setModerator(3, true)
check(not hostNet.modAction(2, "kick", 3), "nor on another moderator")
hostNet.setModerator(3, false)
c1.sendModAction("unmute", 3)
pump(40)
check(not hostNet.seats[3].muted, "and unmutes")
hostNet.setModerator(2, false)

-- kick: seat freed, can't come back
local kickedId = hostNet.seats[3] and hostNet.seats[3].steamId
hostNet.kick(3)
pump(60)
check(hostNet.seats[3] == nil and c2.role == "offline" and c2.status:find("removed") ~= nil, "kick: " .. c2.status)

check(heard(hostNet, "was removed by the host") and heard(c1, "was removed by the host"), "everyone hears of it")

-- leaving frees the seat
hostNet.setLeader(2)
local went = {}
hostNet.onSeatWhere = function(seat, from, to) went = { seat, from, to } end
c1.setWhere("battle")
pump(30)
c1.setWhere("lobby")
pump(30)
check(went[1] == 2 and went[2] == "battle" and went[3] == "lobby", "the host is told when a player goes from the battle to the lobby")
hostNet.onSeatWhere = nil
c1.leave()
pump(60)
check(heard(hostNet, "left the game") and not heard(hostNet, "lost connection"), "he left: " .. tostring(told[hostNet][#told[hostNet]]))
check(hostNet.seats[2] == nil and hostNet.playerCount() == 1, "seat freed after leave")
check(hostNet.leader == 1, "a game host who leaves: the host's campaign again")

-- ---- GUARD against strangers (raw enet, not our client)
local enet = require("enet")
local blockedBefore = hostNet.blocked
-- 1. a connection that never says hello is dropped after the timeout
local raw = enet.host_create()
local silent = raw:connect(ADDR, 2)
local t0 = love.timer.getTime()
local gotDisconnect = false
while love.timer.getTime() - t0 < hostNet.GUARD.HELLO_TIMEOUT + 1.5 do
    hostNet.update()
    local e = raw:service(0)
    if e and e.type == "disconnect" then gotDisconnect = true end
    love.timer.sleep(0.01)
end
check(gotDisconnect and hostNet.blocked > blockedBefore, "silent connection dropped after timeout")
-- 2. junk earns strikes, then a drop
local raw2 = enet.host_create()
local junk = raw2:connect(ADDR, 2)
local dropped2, sent = false, false
for i = 1, 120 do
    hostNet.update()
    local e = raw2:service(0)
    if e and e.type == "connect" and not sent then
        sent = true
        for k = 1, 6 do junk:send("t99999;garbage" .. k) end
    elseif e and e.type == "disconnect" then
        dropped2 = true
    end
    love.timer.sleep(0.01)
end
check(dropped2, "junk sender dropped after strikes")
-- 3. flooding (valid-looking messages, too many) is cut off
local raw3 = enet.host_create()
local flood = raw3:connect(ADDR, 2)
local dropped3, flooded = false, false
for i = 1, 150 do
    hostNet.update()
    local e = raw3:service(0)
    if e and e.type == "connect" and not flooded then
        flooded = true
        for k = 1, 200 do flood:send(codec.encode({ t = "ready", on = true })) end
    elseif e and e.type == "disconnect" then
        dropped3 = true
    end
    love.timer.sleep(0.01)
end
check(dropped3, "flooder dropped")
-- 3b. byte flooding with big packets in one piece (few messages, many bytes) is cut off too
local raw5 = enet.host_create()
local bigFlood = raw5:connect(ADDR, 2)
local dropped5, sent5 = false, false
local blob = codec.encode({ t = "ready", pad = ("x"):rep(150 * 1024) })
for i = 1, 200 do
    hostNet.update()
    local e = raw5:service(0)
    if e and e.type == "connect" and not sent5 then
        sent5 = true
        for k = 1, 4 do bigFlood:send(blob) end -- 600 KB in 4 messages: over the 400 KB/s byte limit
    elseif e and e.type == "disconnect" then
        dropped5 = true
    end
    love.timer.sleep(0.01)
end
check(dropped5, "big unsplit packets count their bytes: byte flooder dropped")
check(hostNet.playerCount() == 1 and hostNet.role == "host", "host still fine after attacks (blocked " .. hostNet.blocked .. ")")
-- 4. a real player can still get in afterwards
local c4 = freshNet()
clients = { c4 }
c4.join(ADDR .. "#" .. hostNet.joinCode)
pump(60)
check(c4.role == "client", "real player joins after attacks (" .. c4.status .. ")")
hostNet.leave()
pump(60)
check(c4.role == "offline", "client offline after host closes")

-- ---- open lobby (join code switched off)
check(hostNet.hostGame(PORT, false) and hostNet.joinCode == nil, "open lobby")
local c5 = freshNet()
clients = { c5 }
c5.join(ADDR)
pump(60)
check(c5.role == "client", "joins open lobby without code")
hostNet.shutdown()

-- ---- whose Steam id (security pass 2026-12-21): over Steam the connection says it, by address
-- only the joiner does; and only the host puts marks on cards
do
  local hostCard = net._hostCard
  local c = hostCard({ steamId = "76561198000000002", verified = true, flags = { "fake" } }, { sid = "76561198000000009" }, nil)
  check(c.steamId == "76561198000000009" and c.verified == nil and c.flags == nil,
    "over Steam: the connection's id, whatever the card says, and no marks of his own")
  c = hostCard({ steamId = "76561198000000002" }, setmetatable({}, { __index = function() return nil end }), { flags = { "kept" } })
  check(c.steamId == "76561198000000002" and c.verified == false and c.flags[1] == "kept", "by address: his word, marked unchecked; the host's marks stay")
end
print(("%d passed, %d failed"):format(passes, fails))
love.event.quit(fails == 0 and 0 or 1)
