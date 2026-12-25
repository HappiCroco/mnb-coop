-- Headless test of coop_comms.lua: pings (one click, two for DANGER), the callout wheels, chat; what
-- the host checks, shows and passes on; what a teammate shows; keys and clicks; the drawing.
local MOD = os.getenv("COOP_DIR")
for _, n in ipairs({ "coop_codec", "coop_profile", "coop_mods", "coop_net", "coop_comms" }) do
    package.preload["includes/mods/mnb_coop/" .. n] = function() return assert(loadfile(MOD .. "/" .. n .. ".lua"))() end
end
local fails, passes = 0, 0
local function check(c, w) if c then passes = passes + 1 else fails = fails + 1 print("FAIL: " .. w) end end

local clock = 100
love.timer.getTime = function() return clock end
local mouse = { 640, 360 }
love.mouse.getPosition = function() return mouse[1], mouse[2] end
local realIsDown = love.keyboard.isDown
local held = {}
love.keyboard.isDown = function(...)
    for i = 1, select("#", ...) do if held[select(i, ...)] then return true end end
    return false
end

local realIsDownWrap = love.keyboard.isDown
local net = require("includes/mods/mnb_coop/coop_net")
local comms = require("includes/mods/mnb_coop/coop_comms")
local S = comms._state
local sent, toHost = {}, {}
net.sendTo = function(seat, msg) sent[#sent + 1] = { seat = seat, msg = msg } end
net.sendToHost = function(msg) toHost[#toHost + 1] = msg end

-- three soldiers: the host's, two of Ann's
player = { gameState = 0, screenx = 0, screeny = 0, deployedTroops = {
    { id = 11, faction = "allied", health = 100, dead = 0, x = 400, y = 300, coopSeat = 1 },
    { id = 21, faction = "allied", health = 100, dead = 0, x = 900, y = 300, coopSeat = 2 },
    { id = 22, faction = "allied", health = 100, dead = 0, x = 1500, y = 500, coopSeat = 2 },
    { id = 99, faction = "axis", health = 100, dead = 0, x = 1400, y = 500 } } }
mnbCoop = { battle = { viewing = false }, squad = { ownerOf = function(t) return t.faction == "allied" and t.coopSeat or nil end } }

-- ---- what is let through
check(comms.check({ k = "ping", x = 10, y = 20 }).x == 10, "a ping")
check(comms.check({ k = "ping", x = "a", y = 1 }) == nil and comms.check({ k = "ping", x = 0 / 0, y = 1 }) == nil, "a ping without a place: no")
check(comms.check({ k = "ping", x = 1e9, y = -1e9 }).x == 30000, "far places are brought in")
check(comms.check({ k = "call", w = 1, i = 8 }) and comms.check({ k = "call", w = 4, i = 1 }) == nil and comms.check({ k = "call", w = 1, i = 9 }) == nil
    and comms.check({ k = "call", w = 1.5, i = 1 }) == nil, "callouts: only the wheels' own")
check(comms.check({ k = "chat", text = "  \1\2  " }) == nil, "an empty chat line: no")
check(comms.check({ k = "chat", text = "hi\nthere\0" }).text == "hi there", "control characters go")
check(#comms.check({ k = "chat", text = string.rep("x", 500) }).text == comms.CHAT_MAX, "a long line is cut")
check(comms.check({ k = "chat", text = "ok \255\254 fine" }).text == "ok  fine", "broken UTF-8 goes")
check(comms.check({ k = "sing" }) == nil and comms.check("x") == nil, "anything else: no")
check(comms.cleanText("ééééé", 3) == "ééé", "cut by letters, not bytes")

-- ---- the host: a teammate's messages, shown and passed on
net.role, net.mySeat = "host", 1
net.seats = { { name = "Host" }, { name = "Ann" }, { name = "Bob" } }
check(comms.onClientMessage(2, { t = "move" }) == false, "not ours: false")
check(comms.onClientMessage(2, { t = "comm", k = "ping", x = 500, y = 300 }) == true, "Ann's ping understood")
check(#S().pings == 1 and S().pings[1].seat == 2 and S().pings[1].kind == "look", "shown on the host")
check(#sent == 1 and sent[1].seat == 3 and sent[1].msg.s == 2 and sent[1].msg.k == "ping", "passed on to Bob only, as Ann's")
clock = clock + 0.2
comms.onClientMessage(2, { t = "comm", k = "ping", x = 505, y = 302, d = true })
check(#S().pings == 1 and S().pings[1].kind == "danger", "her second click: DANGER takes the first ping's place")
sent = {}
comms.onClientMessage(2, { t = "comm", k = "call", w = 1, i = 4, x = 1450, y = 480 })
local call = S().pings[#S().pings]
check(call.kind == "call" and call.w == 1 and call.i == 4, "a combat callout is pinned")
check(#S().bubbles == 1 and S().bubbles[1].id == 22 and S().bubbles[1].text == "Armour here", "said by her soldier nearest the spot")
comms.onClientMessage(2, { t = "comm", k = "call", w = 3, i = 1, x = 0, y = 0 })
check(#S().pings == 2 and S().chat[#S().chat].text == "Yes" and S().chat[#S().chat].said, "a talk callout: no pin, in the chat")
check(#S().bubbles == 1 and S().bubbles[1].text == "Yes" and S().bubbles[1].id == 21, "one bubble a player: the newest")
comms.onClientMessage(3, { t = "comm", k = "chat", text = "on my way\1" })
check(S().chat[#S().chat].text == "on my way" and S().chat[#S().chat].name == "Bob", "Bob's chat line")
check(sent[#sent].seat == 2 and sent[#sent].msg.text == "on my way", "passed on to Ann")
-- a flood: a few at once, then two a second
clock = clock + 10
local before = #S().chat
for k = 1, 20 do comms.onClientMessage(3, { t = "comm", k = "chat", text = "spam " .. k }) end
check(#S().chat - before == comms.BURST, "a flood: " .. (#S().chat - before) .. " of 20 shown")
clock = clock + 1
comms.onClientMessage(3, { t = "comm", k = "chat", text = "later" })
check(S().chat[#S().chat].text == "later", "a second later he may again")
-- three pings each at most
clock = clock + 10
for k = 1, 5 do comms.onClientMessage(2, { t = "comm", k = "ping", x = 100 * k, y = 300 }) clock = clock + 1 end
local hers = 0
for _, p in ipairs(S().pings) do if p.seat == 2 then hers = hers + 1 end end
check(hers == comms.PINGS_EACH, "her pings on the map at once: " .. hers)

-- ---- the host's own: middle clicks
comms.reset()
sent = {}
check(comms.mousepressed(300, 200, 3) == true, "middle press taken (the game would start a box)")
check(comms.mousereleased(300, 200, 3) == true and S().pings[1].kind == "look" and S().pings[1].seat == 1, "a click: a ping")
check(#sent == 2 and sent[1].msg.s == 1, "sent to both teammates")
clock = clock + 0.2
comms.mousepressed(305, 203, 3)
comms.mousereleased(305, 203, 3)
check(#S().pings == 1 and S().pings[1].kind == "danger" and S().pings[1].x == 300, "two quick clicks: DANGER, where the first was")
clock = clock + 1
comms.mousepressed(305, 203, 3)
comms.mousereleased(305, 203, 3)
check(S().pings[#S().pings].kind == "look", "a slow second click is a ping of its own")
check(comms.mousepressed(5, 5, 1) == false and comms.mousereleased(5, 5, 1) == false, "the left button stays the game's")
player.screenx = 1000
comms.mousepressed(100, 100, 3)
clock = clock + 1
comms.mousereleased(100, 100, 3)
check(S().pings[#S().pings].x == 1100, "the ping is where the camera looks")
player.screenx = 0

-- ---- the wheels
check(comms.wheelPick(0, 0) == nil, "the middle: nothing")
check(comms.wheelPick(0, -80) == 1 and comms.wheelPick(80, 0) == 3 and comms.wheelPick(0, 80) == 5 and comms.wheelPick(-80, 0) == 7, "up, right, down, left")
check(comms.wheelPick(60, -60) == 2 and comms.wheelPick(-60, -60) == 8, "the corners")
mouse = { 600, 400 }
player.screenx, player.screeny = 2000, 0
comms.reset()
sent = {}
check(comms.keypressed("z") == true and S().wheel and S().wheel.w == 1, "Z opens the combat wheel")
check(comms.keypressed("z") == true, "(key repeat: still the same wheel)")
mouse = { 600, 400 - 80 }
check(comms.keyreleased("z") == true and S().wheel == nil, "let go: closed")
local last = sent[#sent].msg
check(last.k == "call" and last.w == 1 and last.i == 1 and last.x == 2600 and last.y == 400, "Attack here, where the wheel opened")
check(#sent == 2, "(said to both teammates)")
mouse = { 600, 400 }
comms.keypressed("c")
comms.keyreleased("c")
check(#sent == 2, "let go in the middle: nothing said")
comms.keypressed("v")
mouse = { 680, 400 }
check(comms.mousepressed(680, 400, 1) == true and comms.mousereleased(680, 400, 1) == true, "a left click picks too")
check(sent[#sent].msg.w == 3 and sent[#sent].msg.i == 3, "Nice one")
comms.keypressed("v")
comms.mousepressed(680, 400, 2)
comms.mousereleased(680, 400, 2)
check(S().wheel == nil and sent[#sent].msg.i == 3 and #sent == 4, "a right click cancels")
held.lctrl = true
check(comms.keypressed("c") == false, "Ctrl+C stays the game's")
held.lctrl = nil
player.gameState = 1
check(comms.keypressed("z") == false and comms.mousepressed(1, 1, 3) == false, "no wheels or pings outside a battle")
player.gameState = 0

-- ---- chat
check(comms.keypressed("return") == true and comms.wantsKeyboard(), "Enter opens the chat line")
check(love.keyboard.isDown == realIsDownWrap, "love.keyboard.isDown is left alone (QuarterMaster wraps it too)")
player.screenx, player.screeny = 500, 0
local hold = comms.holdCamera()
player.screenx = 530 -- (the game's A/D)
comms.releaseCamera(hold)
check(player.screenx == 500, "while typing the camera stays put")
for c in ("hi a"):gmatch(".") do comms.textinput(c) end
comms.textinput(" ")
comms.textinput("x")
comms.keypressed("backspace")
check(S().typing == "hi a ", "typed, a letter taken back: '" .. tostring(S().typing) .. "'")
check(comms.keypressed("h") == true and comms.keypressed("space") == true, "every key is the chat's")
sent = {}
comms.keypressed("return")
check(not comms.wantsKeyboard() and comms.holdCamera() == nil, "sent: closed, the camera free again")
check(sent[1].msg.k == "chat" and sent[1].msg.text == "hi a" and S().chat[#S().chat].seat == 1, "sent and shown")
comms.keypressed("return")
comms.keypressed("return")
check(not comms.wantsKeyboard() and #sent == 2, "Enter on an empty line: closed, nothing sent")
comms.keypressed("return")
comms.textinput("é")
comms.keypressed("backspace")
check(S().typing == "", "backspace takes a whole letter")
comms.keypressed("escape")
check(not comms.wantsKeyboard(), "Esc closes")

-- ---- a teammate's window
comms.reset()
net.role, net.mySeat = "client", 2
mnbCoop.battle.viewing = true
toHost = {}
comms.mousepressed(10, 10, 3)
comms.mousereleased(10, 10, 3)
check(#toHost == 1 and toHost[1].k == "ping" and S().pings[1].seat == 2, "her ping: shown at once, sent to the host")
comms.onHostMessage({ t = "comm", s = 1, k = "chat", text = "go" })
check(S().chat[#S().chat].text == "go" and S().chat[#S().chat].seat == 1, "the host's line")
local n = #S().chat
comms.onHostMessage({ t = "comm", s = 2, k = "chat", text = "echo" })
comms.onHostMessage({ t = "comm", s = 9, k = "chat", text = "nobody" })
comms.onHostMessage({ t = "comm", s = 3, k = "call", w = 7, i = 1 })
check(#S().chat == n, "her own back, a seat that can't be, a callout that isn't: ignored")
net.role = "offline"
check(comms.keypressed("return") == false and comms.mousepressed(1, 1, 3) == false, "offline: nothing of this")
net.role = "client"

-- ---- the drawing (everything at once, on and off the screen)
attention = love.graphics.newImage(love.image.newImageData(23, 23))
designate = love.graphics.newImage(love.image.newImageData(46, 46))
comms.reset()
net.role, net.mySeat = "host", 1
mnbCoop.battle.viewing = false
player.screenx = 0
comms.onClientMessage(2, { t = "comm", k = "ping", x = 500, y = 300 })
comms.onClientMessage(2, { t = "comm", k = "ping", x = 5000, y = 300, d = true })
comms.onClientMessage(3, { t = "comm", k = "call", w = 2, i = 8, x = 900, y = 280 })
comms.onClientMessage(3, { t = "comm", k = "call", w = 1, i = 1, x = -900, y = 900 })
comms.onClientMessage(2, { t = "comm", k = "chat", text = string.rep("a long line ", 12) })
comms.keypressed("z")
comms.keypressed("return")
comms.textinput("h")
local canvas = love.graphics.newCanvas(1280, 720)
love.graphics.setCanvas(canvas)
local ok, err = pcall(comms.draw)
love.graphics.setCanvas()
check(ok, "everything draws (" .. tostring(err) .. ")")
clock = clock + 30
love.graphics.setCanvas(canvas)
ok, err = pcall(comms.draw)
love.graphics.setCanvas()
check(ok and #S().pings == 0 and #S().bubbles == 0, "later: the pings and bubbles are gone")
love.keyboard.isDown = realIsDown

-- ---- system messages
comms.reset()
comms.system("Ann joined\1 your game", 1)
comms.system("Ann doesn't have these mods of yours: Zed 2.1", 2)
comms.system("  ", 1)
comms.system("odd kind", 9)
local c = S().chat
check(#c == 3 and c[1].text == "Ann joined  your game" or #c == 3 and c[1].text == "Ann joined your game", "kept in the chat, cleaned")
check(c[1].sys == 1 and c[2].sys == 2 and c[3].sys == 1, "with their kinds")
local function drawn(what)
    local seen, was = false, love.graphics.print
    love.graphics.print = function(t, ...) if tostring(t):find(what, 1, true) then seen = true end return was(t, ...) end
    love.graphics.setCanvas(canvas)
    local okd, errd = pcall(comms.draw)
    love.graphics.setCanvas()
    love.graphics.print = was
    check(okd, "draws (" .. tostring(errd) .. ")")
    return seen
end
check(drawn("Ann joined") and not drawn("Co-op:"), "shown without a name in front")
clock = clock + 20
comms.onClientMessage(2, { t = "comm", k = "chat", text = "hello" })
clock = clock + 1
check(not drawn("Ann joined") and drawn("Zed 2.1"), "a warning stays longer than the news")
clock = clock + 11
check(not drawn("hello") and not drawn("Zed 2.1"), "all gone later")
comms.keypressed("return")
check(drawn("Zed 2.1") and drawn("Ann joined"), "Enter shows them again")
comms.keypressed("escape")

print(("%d passed, %d failed"):format(passes, fails))
love.event.quit(fails)
