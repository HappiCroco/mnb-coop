-- =============================================================================
-- TEAMMATE COMMUNICATION (1.8.0; the owner's ask, 2026-12-20): pings, callout wheels, chat.
--   Middle mouse: a ping where you click ("look here"); click twice quickly: DANGER there.
--   Hold Z / C / V: a wheel (combat / supply / talk) opens at the mouse; let go on a callout.
--     Combat and supply callouts are pinned where the wheel opened; every callout is also said
--     in a bubble over your nearest soldier, and talk callouts go in the chat too.
--   Enter: a chat line (Enter sends, Esc or Enter on an empty line closes).
-- Keys checked free on 2026-12-20: the game uses A/D and arrows, 1-7, H, R, Tab, Space, Backspace,
-- Esc, F1-F9; the co-op G; Wayfinder X (hold while ordering, so not X); the cinema editor uses C,
-- X and Enter only while its F11 editor is open. Nothing uses the middle mouse button.
-- Nothing here touches the battle: each message goes to the host, who checks it, shows it and
-- passes it on to everyone else. Pictures and sounds are the game's own (loaded by it already).
-- =============================================================================
local net = require("includes/mods/mnb_coop/coop_net")

local comms = {}

comms.WHEEL_KEYS = { z = 1, c = 2, v = 3 }
-- Eight callouts a wheel, from the top, clockwise (opposites face each other: attack / fall back,
-- yes / no). { text, the game's picture, pinned on the map? }
comms.WHEELS = {
    { name = "COMBAT", pin = true, items = {
        { "Attack here", "offensivePostureIcon" }, { "Go go go!", "tauntPic" }, { "Covering fire", "fiftyIcon" },
        { "Armour here", "m10Icon" }, { "Fall back", "retreatPic" }, { "Hold here", "holdFast" },
        { "Watch the flank", "allAround" }, { "Sniper here", "spec_sniper" } } },
    { name = "SUPPLY", pin = true, items = {
        { "Ammo here", "spec_gunner" }, { "Weapon here", "flamerIcon" }, { "Supplies here", "supplyIcon" },
        { "Calling support", "radioProceeduresIcon" }, { "Need TP", "consumableTPIcon" }, { "Wire here", "wireIcon" },
        { "Mines here", "atMineIcon" }, { "Need a medic", "spec_medic" } } },
    { name = "TALK", pin = false, items = {
        { "Yes", "okButtonIcon" }, { "Thanks", "sitRepIcon" }, { "Nice one", "heroism" }, { "Ready", "spec_officer" },
        { "No", "noSkill" }, { "Sorry", "radarIcon" }, { "Wait", "sargeIcon" }, { "Help!", "tipBubble" } } },
}

comms.CHAT_MAX = 120       -- letters a chat line
comms.CHAT_SHOWN = 10      -- seconds a line stays (then fades for one)
comms.CHAT_LINES = 6       -- lines shown (12 while typing)
comms.SYSTEM_SHOWN = { 12, 25, 25 }                                          -- seconds a system message stays, by kind:
comms.SYSTEM_COLORS = { { 0.95, 0.8, 0.35 }, { 1, 0.6, 0.2 }, { 1, 0.35, 0.3 } } -- news, worth a look, serious
comms.PING_LIFE = { look = 5, danger = 7, call = 6 }
comms.PINGS_EACH = 3       -- a player's pings on the map at once (the oldest goes)
comms.DOUBLE = 0.35        -- seconds between the two clicks of a DANGER ping
comms.BUBBLE_LIFE = 3.5
comms.BURST, comms.REFILL = 6, 2 -- messages a player may send at once, and per second after that

local pings, bubbles, chat = {}, {}, {}
local typing = nil    -- the chat line being written (nil: closed)
local wheel = nil     -- { w, sx, sy, wx, wy } while a wheel key is held
local lastMid = nil   -- the last middle click: { at, sx, sy, wx, wy }
local midDown = false
local buckets = {}    -- seat -> { n, at }: how many messages he may still send now
local keyRepeat = nil

local function now() return love.timer.getTime() end

-- ---------------------------------------------------------------- who and where
function comms.active() return net.role == "host" or net.role == "client" end

local function mySeat() return net.role == "host" and 1 or net.mySeat end

-- a battle on this screen: the host's own, or the one a teammate watches
function comms.inBattle()
    if not comms.active() or type(player) ~= "table" or player.gameState ~= 0 then return false end
    local b = mnbCoop and mnbCoop.battle
    return net.role == "host" and not (b and b.viewing) or (b and b.viewing) == true
end

local function camera()
    if type(player) ~= "table" then return 0, 0 end
    return tonumber(player.screenx) or 0, tonumber(player.screeny) or 0
end

local function seatName(seat)
    if seat == 0 then return "Co-op" end -- (replies to this player's own commands)
    local s = net.seats and net.seats[seat]
    local name = type(s) == "table" and type(s.name) == "string" and s.name or ("Player " .. tostring(seat))
    return (name:gsub("%c", ""):sub(1, 24))
end

-- the seat's colour, lightened to read on the dark sea and the mud
local function seatColor(seat)
    local c = net.SEAT_COLORS and net.SEAT_COLORS[seat] or { 200, 200, 200 }
    return { (c[1] / 255) * 0.6 + 0.4, (c[2] / 255) * 0.6 + 0.4, (c[3] / 255) * 0.6 + 0.4 }
end

-- Text made safe for the game's font: valid UTF-8, no control characters, at most `max` letters.
local okUtf8, utf8 = pcall(require, "utf8")
function comms.cleanText(s, max)
    if type(s) ~= "string" then return "" end
    s = s:gsub("%c", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if okUtf8 and utf8 and not utf8.len(s) then s = s:gsub("[\128-\255]", "") end
    if okUtf8 and utf8 and (utf8.len(s) or 0) > max then
        s = s:sub(1, (utf8.offset(s, max + 1) or (#s + 1)) - 1)
    elseif #s > max * 4 then
        s = s:sub(1, max)
    end
    return s
end

local function place(v, lo, hi)
    v = tonumber(v)
    if not v or v ~= v or v == math.huge or v == -math.huge then return nil end
    return math.max(lo, math.min(hi, v))
end

-- One message checked, as it may come from anyone: a clean copy, or nil.
function comms.check(msg)
    if type(msg) ~= "table" then return nil end
    local k = msg.k
    if k == "ping" then
        local x, y = place(msg.x, -2000, 30000), place(msg.y, -1000, 2000)
        if not x or not y then return nil end
        return { k = "ping", x = x, y = y, d = msg.d == true or nil }
    elseif k == "call" then
        local w, i = tonumber(msg.w), tonumber(msg.i)
        if not w or not i or not comms.WHEELS[w] or w % 1 ~= 0 or i % 1 ~= 0 or not comms.WHEELS[w].items[i] then return nil end
        return { k = "call", w = w, i = i, x = place(msg.x, -2000, 30000), y = place(msg.y, -1000, 2000) }
    elseif k == "chat" then
        local text = comms.cleanText(msg.text, comms.CHAT_MAX)
        if text == "" then return nil end
        return { k = "chat", text = text }
    end
    return nil
end

-- may `seat` send one more now? (a few at once, then two a second)
local function allowed(seat)
    local t = now()
    local b = buckets[seat] or { n = comms.BURST, at = t }
    b.n = math.min(comms.BURST, b.n + math.max(0, t - b.at) * comms.REFILL)
    b.at = t
    buckets[seat] = b
    if b.n < 1 then return false end
    b.n = b.n - 1
    return true
end

-- ---------------------------------------------------------------- showing them
local function sound(name, volume)
    local src = rawget(_G, name)
    if not src or type(src) ~= "userdata" and type(src) ~= "table" then return end
    local b = mnbCoop and mnbCoop.battle
    if b then b.localSound = true end -- (a teammate's window plays only its own sounds then)
    pcall(function()
        local s = src:clone()
        s:setVolume(volume or 0.7)
        s:play()
    end)
    if b then b.localSound = false end
end

local function ownerOf(t)
    local sq = mnbCoop and mnbCoop.squad
    if sq and type(sq.ownerOf) == "function" then
        local ok, s = pcall(sq.ownerOf, t)
        if ok then return s end
    end
    return t.coopSeat
end

-- the seat's soldier standing nearest to x, y (or any of his, without a place)
local function nearestSoldier(seat, x, y)
    if type(player) ~= "table" or type(player.deployedTroops) ~= "table" then return nil end
    local best, bestD
    for _, t in ipairs(player.deployedTroops) do
        if type(t) == "table" and t.faction == "allied" and (tonumber(t.health) or 0) > 10 and (tonumber(t.dead) or 0) == 0
            and tonumber(t.x) and tonumber(t.y) and t.x > -1000 and ownerOf(t) == seat then
            local d = (x and y) and ((t.x - x) ^ 2 + (t.y - y) ^ 2) or 0
            if not best or d < bestD then best, bestD = t, d end
        end
    end
    return best
end

local function addChat(seat, text, said)
    chat[#chat + 1] = { seat = seat, name = seatName(seat), text = text, at = now(), said = said }
    while #chat > 60 do table.remove(chat, 1) end
end

-- A line nobody typed: who joined or left, which mods are missing (coop_net.lua). It has no name in
-- front, so no player can write one. Read again like the rest of the chat: Enter.
function comms.system(text, kind)
    text = comms.cleanText(text, 400)
    if text == "" then return end
    addChat(0, text)
    chat[#chat].sys = comms.SYSTEM_COLORS[kind] and kind or 1
    sound("perkClick", 0.7)
end

local function addPing(seat, p)
    p.seat, p.at = seat, now()
    if p.kind == "danger" then
        -- (the second click of the two: it takes the place of the first's ping)
        for k = #pings, 1, -1 do
            local q = pings[k]
            if q.seat == seat and q.kind == "look" and p.at - q.at < 1 and (q.x - p.x) ^ 2 + (q.y - p.y) ^ 2 < 120 ^ 2 then table.remove(pings, k) end
        end
    end
    local mine = 0
    for k = #pings, 1, -1 do
        if pings[k].seat == seat then
            mine = mine + 1
            if mine >= comms.PINGS_EACH then table.remove(pings, k) end
        end
    end
    pings[#pings + 1] = p
end

-- What a checked message from `seat` does on this screen.
function comms.apply(seat, m)
    if m.k == "ping" then
        addPing(seat, { kind = m.d and "danger" or "look", x = m.x, y = m.y })
        if m.d then sound("backLine", 0.6) else sound("mapClick", 0.8) end
    elseif m.k == "call" then
        local wl = comms.WHEELS[m.w]
        local item = wl.items[m.i]
        if wl.pin and m.x and m.y then addPing(seat, { kind = "call", w = m.w, i = m.i, x = m.x, y = m.y }) end
        local t = nearestSoldier(seat, m.x, m.y)
        if t then
            for k = #bubbles, 1, -1 do if bubbles[k].seat == seat then table.remove(bubbles, k) end end
            bubbles[#bubbles + 1] = { seat = seat, id = t.id, text = item[1], at = now() }
        end
        if not wl.pin then addChat(seat, item[1], true) end
        sound("perkClick", 0.7)
    elseif m.k == "chat" then
        addChat(seat, m.text)
        sound("perkClick", 0.5)
    end
end

-- ---------------------------------------------------------------- moderation (1.9.0)
-- Chat commands for the host and moderators (coop_net.lua, net.modAction), for the battle, where
-- the lobby's cards aren't on screen: /kick NAME, /mute NAME, /unmute NAME; the host also /mod and
-- /unmod NAME. NAME: the start of a player's name, or his seat number. Never shown to anyone else.
local COMMANDS = { kick = "kick", mute = "mute", unmute = "unmute", mod = "mod", unmod = "unmod" }
local function seatNamed(text)
    local n = tonumber(text)
    if n and net.seats[n] then return n end
    text = tostring(text or ""):lower()
    if text == "" then return nil end
    local found
    for seat, s in pairs(net.seats or {}) do
        if type(s.name) == "string" and s.name:lower():sub(1, #text) == text then
            if found then return nil, "more than one player's name starts like that" end
            found = seat
        end
    end
    return found
end

local function tellLocal(text) addChat(0, text, true) end

-- `text` typed by `seat`: a command? Then it is done (on the host) or sent there, and true.
function comms.command(seat, text)
    local word, rest = tostring(text or ""):match("^/(%a+)%s*(.-)%s*$")
    local act = word and COMMANDS[word:lower()]
    if not act then return false end
    if net.role ~= "host" then
        net.sendToHost({ t = "comm", k = "chat", text = text }) -- (the host reads commands)
        return true
    end
    local target, why = seatNamed(rest)
    local ok
    if not target then
        ok, why = false, why or "no player by that name"
    elseif act == "mod" or act == "unmod" then
        if seat ~= 1 then ok, why = false, "only the host makes moderators"
        else ok = net.setModerator(target, act == "mod") why = "not someone you can do that to" end
    else
        ok, why = net.modAction(seat, act, target)
    end
    local reply = ok and ("Done: /" .. act .. " " .. tostring(net.seats[target] and net.seats[target].name or target)) or ("Not done: " .. tostring(why))
    if seat == 1 then tellLocal(reply) else net.sendTo(seat, { t = "note", text = reply }) end
    return true
end

-- ---------------------------------------------------------------- the network
-- This player's own: shown here at once, sent to the host (or, on the host, to everyone).
local function say(m)
    local me = mySeat()
    if not me or not comms.active() then return end
    if m.k == "chat" and comms.command(me, m.text) then return end
    m = comms.check(m)
    if not m or not allowed(me) then return end
    comms.apply(me, m)
    local out = { t = "comm", k = m.k, x = m.x, y = m.y, d = m.d, w = m.w, i = m.i, text = m.text }
    if net.role == "host" then
        out.s = 1
        for seat in pairs(net.seats or {}) do if seat ~= 1 then net.sendTo(seat, out) end end
    else
        net.sendToHost(out)
    end
end
comms._say = say -- (tests)

-- Host: a teammate's message, checked, shown, passed on to the others. True: understood.
function comms.onClientMessage(seat, msg)
    if type(msg) ~= "table" or msg.t ~= "comm" then return false end
    local m = comms.check(msg)
    if not m or not allowed(seat) then return true end
    if m.k == "chat" and comms.command(seat, m.text) then return true end
    -- (a muted player's chat goes nowhere; his pings and callouts still help his team)
    if m.k == "chat" and net.seats[seat] and net.seats[seat].muted then return true end
    comms.apply(seat, m)
    local out = { t = "comm", s = seat, k = m.k, x = m.x, y = m.y, d = m.d, w = m.w, i = m.i, text = m.text }
    for other in pairs(net.seats or {}) do
        if other ~= 1 and other ~= seat then net.sendTo(other, out) end
    end
    return true
end

-- Teammate: someone's message, from the host.
function comms.onHostMessage(msg)
    local seat = tonumber(msg.s)
    if not seat or seat % 1 ~= 0 or seat < 1 or seat > (net.MAX_SEATS or 3) or seat == net.mySeat then return end
    local m = comms.check(msg)
    if m then comms.apply(seat, m) end
end

function comms.reset()
    pings, bubbles, chat, buckets = {}, {}, {}, {}
    wheel, lastMid, midDown = nil, nil, false
    if typing then comms.closeChat() end
end

-- ---------------------------------------------------------------- input
function comms.wantsKeyboard() return typing ~= nil end

function comms.openChat()
    typing = ""
    keyRepeat = love.keyboard.hasKeyRepeat and love.keyboard.hasKeyRepeat() or false
    if love.keyboard.setKeyRepeat then love.keyboard.setKeyRepeat(true) end
end

function comms.closeChat()
    typing = nil
    if love.keyboard.setKeyRepeat then love.keyboard.setKeyRepeat(keyRepeat == true) end
end

-- While the chat line is open the camera stays put: the game's camera reads A/D straight from the
-- keyboard (screenControl, urb_engine.lua:17196), so "a" or "d" in a sentence would scroll the field.
-- The frame's update runs between these two (mnb_coop_main.lua). (1.8.0 hid every key from
-- love.keyboard.isDown instead: QuarterMaster's input layer wraps that function too, took ours for
-- the game's, and the two called each other until the stack ran out: the 1.8.0 crash.)
function comms.holdCamera()
    if not typing or type(player) ~= "table" then return nil end
    return { player.screenx, player.screeny, player.masterScreenx, player.masterScreeny }
end

function comms.releaseCamera(held)
    if held and type(player) == "table" then
        player.screenx, player.screeny, player.masterScreenx, player.masterScreeny = held[1], held[2], held[3], held[4]
    end
end

local function ctrlHeld() return love.keyboard.isDown("lctrl") or love.keyboard.isDown("rctrl") end

-- the last letter off the end (a whole UTF-8 letter)
local function dropLast(s)
    if okUtf8 and utf8 and utf8.len(s) and utf8.len(s) > 0 then
        return s:sub(1, (utf8.offset(s, -1) or #s) - 1)
    end
    return s:sub(1, -2)
end

-- Returns true when the key was ours.
-- Game 1.0 uses Enter itself: it saves a soldier's new name on the Squad screen and closes a letter.
function comms.gameWantsEnter()
    if type(player) ~= "table" or player.gameState == 0 then return false end
    if menuPage == 3 and (tonumber(rawget(_G, "changeName")) or 0) ~= 0 then return true end
    local letters = rawget(_G, "MemorialView")
    return type(letters) == "table" and type(letters.reading) == "function" and letters.reading() and true or false
end

-- What a key does in the chat line. A table, not one comparison each: QuarterMaster (3.2) reads those as "both act when it is
-- pressed" with its own menu's text row, which takes every key while it is open and passes none on (the owner saw five such notices).
local CHAT_KEYS = { ["return"] = "send", kpenter = "send", escape = "close", backspace = "rub", v = "paste" }

function comms.keypressed(key)
    local act = CHAT_KEYS[key]
    if typing then
        if act == "send" then
            local text = typing
            comms.closeChat()
            if comms.cleanText(text, comms.CHAT_MAX) ~= "" then say({ k = "chat", text = text }) end
        elseif act == "close" then
            comms.closeChat()
        elseif act == "rub" then
            typing = dropLast(typing)
        elseif act == "paste" and ctrlHeld() and love.system and love.system.getClipboardText then
            local ok, clip = pcall(love.system.getClipboardText)
            if ok and type(clip) == "string" then typing = comms.cleanText(typing .. clip, comms.CHAT_MAX) end
        end
        return true -- (every key is the chat's while it is open)
    end
    if not comms.active() then return false end
    if act == "send" then
        if comms.gameWantsEnter() then return false end
        comms.openChat()
        return true
    end
    local w = comms.WHEEL_KEYS[key]
    if w and comms.inBattle() and not ctrlHeld() then
        if not wheel then
            local mx, my = love.mouse.getPosition()
            local gw, gh = love.graphics.getDimensions()
            local cx, cy = camera()
            wheel = { w = w, key = key, sx = math.max(130, math.min(gw - 130, mx)), sy = math.max(130, math.min(gh - 130, my)),
                wx = mx + cx, wy = my + cy }
        end
        return true
    end
    return false
end

function comms.textinput(t)
    if not typing then return false end
    if type(t) == "string" and not t:match("%c") then typing = comms.cleanText(typing .. t, comms.CHAT_MAX) end
    if t == " " and typing:sub(-1) ~= " " then typing = typing .. " " end -- (cleanText trims the end)
    return true
end

-- the callout the mouse points at on the open wheel (nil: the middle, nothing)
local WHEEL_R, WHEEL_DEAD = 92, 30
function comms.wheelPick(dx, dy)
    if dx * dx + dy * dy < WHEEL_DEAD * WHEEL_DEAD then return nil end
    local a = (math.atan2(dy, dx) + math.pi / 2) % (2 * math.pi) -- (0 at the top, clockwise)
    return math.floor((a + math.pi / 8) / (math.pi / 4)) % 8 + 1
end

local function closeWheel(pick)
    local w = wheel
    wheel = nil
    if w and pick then say({ k = "call", w = w.w, i = pick, x = w.wx, y = w.wy }) end
end

local function wheelUnderMouse()
    if not wheel then return nil end
    local mx, my = love.mouse.getPosition()
    return comms.wheelPick(mx - wheel.sx, my - wheel.sy)
end

function comms.keyreleased(key)
    if wheel and key == wheel.key then
        closeWheel(wheelUnderMouse())
        return true
    end
    return comms.WHEEL_KEYS[key] ~= nil and comms.inBattle()
end

function comms.mousepressed(x, y, button)
    if wheel then return true end -- (taken on release: left picks, right cancels)
    if button == 3 and comms.inBattle() then
        midDown = true
        return true
    end
    return false
end

function comms.mousereleased(x, y, button)
    if wheel then
        if button == 1 then closeWheel(wheelUnderMouse()) else closeWheel(nil) end
        return true
    end
    if button ~= 3 then return false end
    if not midDown then return comms.inBattle() end
    midDown = false
    if not comms.inBattle() then return true end
    local cx, cy = camera()
    local t = now()
    if lastMid and t - lastMid.at <= comms.DOUBLE and math.abs(x - lastMid.sx) + math.abs(y - lastMid.sy) < 40 then
        say({ k = "ping", x = lastMid.wx, y = lastMid.wy, d = true })
        lastMid = nil
    else
        say({ k = "ping", x = x + cx, y = y + cy })
        lastMid = { at = t, sx = x, sy = y, wx = x + cx, wy = y + cy }
    end
    return true
end

-- ---------------------------------------------------------------- drawing
local function font(kind)
    local f = kind == "big" and rawget(_G, "cardFont") or kind == "small" and rawget(_G, "daFont") or rawget(_G, "nonoFont")
    return f or love.graphics.getFont()
end

local function outlined(text, x, y, c, a, w, align)
    love.graphics.setColor(0, 0, 0, a * 0.9)
    for _, d in ipairs({ { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 } }) do
        if w then love.graphics.printf(text, x + d[1], y + d[2], w, align or "left") else love.graphics.print(text, x + d[1], y + d[2]) end
    end
    love.graphics.setColor(c[1], c[2], c[3], a)
    if w then love.graphics.printf(text, x, y, w, align or "left") else love.graphics.print(text, x, y) end
end

local function picture(name, x, y, size, a)
    local img = rawget(_G, name)
    if type(img) ~= "userdata" then return false end
    local ok, w, h = pcall(img.getDimensions, img)
    if not ok or not w or w <= 0 then return false end
    local s = size / math.max(w, h)
    love.graphics.setColor(1, 1, 1, a)
    love.graphics.draw(img, x, y, 0, s, s, w / 2, h / 2)
    return true
end

local function pingLook(p)
    if p.kind == "danger" then return "designate", "DANGER" end
    if p.kind == "call" then
        local item = comms.WHEELS[p.w].items[p.i]
        return item[2], item[1]
    end
    return "attention", nil
end

local function drawPing(p, t, gw, gh, cx, cy)
    local life = comms.PING_LIFE[p.kind] or 5
    local age = t - p.at
    local a = math.min(1, (life - age) / 0.8)
    local c = p.kind == "danger" and { 1, 0.25, 0.2 } or seatColor(p.seat)
    local x, y = p.x - cx, p.y - cy
    local icon, label = pingLook(p)
    local m = 26
    if x < m or x > gw - m or y < m or y > gh - 60 then
        -- off the screen: an arrow at its edge, pointing at it
        local ox, oy = gw / 2, gh / 2
        local dx, dy = x - ox, y - oy
        local k = math.min((gw / 2 - m) / math.max(1, math.abs(dx)), (gh / 2 - 60) / math.max(1, math.abs(dy)))
        local ex, ey = ox + dx * k, oy + dy * k
        local ang = math.atan2(dy, dx)
        love.graphics.setColor(0, 0, 0, a * 0.7)
        love.graphics.circle("fill", ex, ey, 15)
        love.graphics.setColor(c[1], c[2], c[3], a)
        love.graphics.circle("line", ex, ey, 15)
        local tx, ty = ex + math.cos(ang) * 21, ey + math.sin(ang) * 21
        love.graphics.polygon("fill", tx, ty, ex + math.cos(ang + 2.6) * 14 + math.cos(ang) * 8, ey + math.sin(ang + 2.6) * 14 + math.sin(ang) * 8,
            ex + math.cos(ang - 2.6) * 14 + math.cos(ang) * 8, ey + math.sin(ang - 2.6) * 14 + math.sin(ang) * 8)
        picture(icon, ex, ey, 20, a)
        return
    end
    local pulse = (age * (p.kind == "danger" and 2.2 or 1.4)) % 1
    love.graphics.setLineWidth(2)
    if p.kind == "danger" then
        local ring = rawget(_G, "actionableIntelligenceCursor")
        if type(ring) == "userdata" then
            local w, h = ring:getDimensions()
            local s = (0.45 + 0.1 * math.sin(age * 8)) * 100 / math.max(w, h)
            love.graphics.setColor(1, 1, 1, a)
            love.graphics.draw(ring, x, y, age * 1.5, s, s, w / 2, h / 2)
        end
        love.graphics.setColor(c[1], c[2], c[3], a * (1 - pulse))
        love.graphics.circle("line", x, y, 18 + 34 * pulse)
        picture("designate", x, y - 40, 30, a)
    elseif p.kind == "call" then
        love.graphics.setColor(c[1], c[2], c[3], a * (1 - pulse) * 0.8)
        love.graphics.circle("line", x, y, 8 + 22 * pulse)
        love.graphics.setColor(c[1], c[2], c[3], a)
        love.graphics.circle("fill", x, y, 3)
        love.graphics.line(x, y, x, y - 24)
        love.graphics.setColor(0, 0, 0, a * 0.6)
        love.graphics.circle("fill", x, y - 44, 21)
        love.graphics.setColor(c[1], c[2], c[3], a)
        love.graphics.circle("line", x, y - 44, 21)
        picture(icon, x, y - 44, 36, a)
    else
        love.graphics.setColor(c[1], c[2], c[3], a * (1 - pulse))
        love.graphics.circle("line", x, y, 8 + 26 * pulse)
        love.graphics.setColor(c[1], c[2], c[3], a)
        love.graphics.circle("line", x, y, 7)
        love.graphics.circle("fill", x, y, 2.5)
        picture("attention", x, y - 26, 22, a)
    end
    love.graphics.setLineWidth(1)
    local f = font("small")
    love.graphics.setFont(f)
    local top = p.kind == "call" and y - 66 - f:getHeight() or p.kind == "danger" and y - 58 - f:getHeight() or y - 40 - f:getHeight()
    if label then
        love.graphics.setFont(font())
        outlined(label, x - 80, top - font():getHeight() + 2, p.kind == "danger" and c or { 1, 1, 1 }, a, 160, "center")
        love.graphics.setFont(f)
    end
    outlined(seatName(p.seat), x - 80, y + 10, c, a * 0.9, 160, "center")
end

local function drawBubbles(t, cx, cy)
    if type(player) ~= "table" or type(player.deployedTroops) ~= "table" then return end
    local byId = {}
    for _, s in ipairs(player.deployedTroops) do if type(s) == "table" and s.id then byId[s.id] = s end end
    love.graphics.setFont(font())
    local f = font()
    for k = #bubbles, 1, -1 do
        local b = bubbles[k]
        local age = t - b.at
        local s = byId[b.id]
        if age > comms.BUBBLE_LIFE or not s or not tonumber(s.x) then
            table.remove(bubbles, k)
        else
            local a = math.min(1, (comms.BUBBLE_LIFE - age) / 0.6, age / 0.12)
            local x, y = s.x - cx, s.y - cy - 34
            local w, h = f:getWidth(b.text) + 14, f:getHeight() + 6
            local c = seatColor(b.seat)
            love.graphics.setColor(0.96, 0.94, 0.88, a * 0.95)
            love.graphics.rectangle("fill", x - w / 2, y - h, w, h, 5, 5)
            love.graphics.polygon("fill", x - 5, y, x + 5, y, x, y + 7)
            love.graphics.setColor(c[1] * 0.7, c[2] * 0.7, c[3] * 0.7, a)
            love.graphics.setLineWidth(2)
            love.graphics.rectangle("line", x - w / 2, y - h, w, h, 5, 5)
            love.graphics.setLineWidth(1)
            love.graphics.setColor(0.08, 0.07, 0.06, a)
            love.graphics.print(b.text, x - w / 2 + 7, y - h + 3)
        end
    end
end

local function drawWheel()
    if not wheel then return end
    local wl = comms.WHEELS[wheel.w]
    local pick = wheelUnderMouse()
    local me = mySeat() or 1
    local c = seatColor(me)
    local x, y = wheel.sx, wheel.sy
    love.graphics.setColor(0, 0, 0, 0.55)
    love.graphics.circle("fill", x, y, WHEEL_R + 34)
    love.graphics.setColor(c[1], c[2], c[3], 0.5)
    love.graphics.setLineWidth(2)
    love.graphics.circle("line", x, y, WHEEL_R + 34)
    love.graphics.circle("line", x, y, WHEEL_DEAD)
    love.graphics.setLineWidth(1)
    love.graphics.setFont(font("small"))
    outlined(wl.name, x - 60, y - font("small"):getHeight() / 2, { 0.85, 0.82, 0.75 }, 1, 120, "center")
    for i, item in ipairs(wl.items) do
        local ang = -math.pi / 2 + (i - 1) * math.pi / 4
        local ix, iy = x + math.cos(ang) * WHEEL_R, y + math.sin(ang) * WHEEL_R
        local hot = pick == i
        love.graphics.setColor(hot and c[1] * 0.45 or 0.1, hot and c[2] * 0.45 or 0.1, hot and c[3] * 0.45 or 0.1, 0.95)
        love.graphics.circle("fill", ix, iy, hot and 27 or 23)
        love.graphics.setColor(hot and c[1] or 0.45, hot and c[2] or 0.42, hot and c[3] or 0.38, 1)
        love.graphics.setLineWidth(hot and 3 or 1)
        love.graphics.circle("line", ix, iy, hot and 27 or 23)
        love.graphics.setLineWidth(1)
        picture(item[2], ix, iy, hot and 42 or 34, hot and 1 or 0.85)
    end
    if pick then
        love.graphics.setFont(font("big"))
        local f = font("big")
        local item = wl.items[pick]
        local ang = -math.pi / 2 + (pick - 1) * math.pi / 4
        local lx, ly = x + math.cos(ang) * (WHEEL_R + 48), y + math.sin(ang) * (WHEEL_R + 48) - f:getHeight() / 2
        outlined(item[1], lx - 100, ly, { 1, 1, 1 }, 1, 200, "center")
    end
end

local function drawChat(t, gw, gh)
    local f = font()
    love.graphics.setFont(f)
    local lh = f:getHeight() + 2
    local baseY = gh - 108 -- (above the game's tip line and the face bar)
    local width = math.min(560, gw - 40)
    if typing then
        local hint = "Enter sends   Esc closes"
        local small = font("small")
        love.graphics.setColor(0.05, 0.05, 0.05, 0.9)
        love.graphics.rectangle("fill", 14, baseY, width + 12, lh + 6, 3, 3)
        local me = mySeat() or 1
        local c = seatColor(me)
        love.graphics.setColor(c[1], c[2], c[3], 0.9)
        love.graphics.rectangle("line", 14, baseY, width + 12, lh + 6, 3, 3)
        local caret = (math.floor(t * 2) % 2 == 0) and "_" or ""
        local room = width - small:getWidth(hint) - 16
        local shown = typing
        while #shown > 0 and f:getWidth("Say: " .. shown .. "_") > room do -- (the end of a long line: drop its first letters)
            local second = okUtf8 and utf8 and utf8.len(shown) and utf8.offset(shown, 2) or 2
            shown = shown:sub(second)
        end
        outlined("Say: " .. shown .. caret, 20, baseY + 3, { 1, 1, 1 }, 1)
        love.graphics.setFont(small)
        outlined(hint, 20, baseY + 3 + (lh - small:getHeight()) / 2, { 0.66, 0.63, 0.575 }, 0.9, width - 4, "right")
        love.graphics.setFont(f)
    end
    local lines = {}
    local most = typing and 12 or comms.CHAT_LINES
    for k = #chat, 1, -1 do
        local e = chat[k]
        local age = t - e.at
        local a = typing and 1 or math.min(1, (comms.SYSTEM_SHOWN[e.sys] or comms.CHAT_SHOWN) + 1 - age)
        if a > 0 then
            local _, wrapped = f:getWrap(e.sys and e.text or e.name .. ": " .. e.text, width)
            for j = #wrapped, 1, -1 do
                table.insert(lines, 1, { e = e, text = wrapped[j], first = j == 1, a = a })
            end
        end
        if #lines >= most then break end
    end
    while #lines > most do table.remove(lines, 1) end
    local y = baseY - 6 - #lines * lh
    if #lines > 0 and not comms.inBattle() then -- (the menus have text of their own under it)
        local w, a = 0, 0
        for _, l in ipairs(lines) do w, a = math.max(w, f:getWidth(l.text)), math.max(a, l.a) end
        love.graphics.setColor(0.05, 0.05, 0.05, 0.94 * a)
        love.graphics.rectangle("fill", 14, y - 4, w + 14, #lines * lh + 6, 3, 3)
    end
    for _, l in ipairs(lines) do
        local c = seatColor(l.e.seat)
        if l.e.sys then
            outlined(l.text, 20, y, comms.SYSTEM_COLORS[l.e.sys], l.a)
        elseif l.first then
            local name = l.e.name .. ": "
            outlined(name, 20, y, c, l.a)
            local rest = l.text:sub(#name + 1)
            outlined(rest, 20 + f:getWidth(name), y, l.e.said and { 0.9, 0.85, 0.6 } or { 1, 1, 1 }, l.a)
        else
            outlined(l.text, 20, y, { 1, 1, 1 }, l.a)
        end
        y = y + lh
    end
end

-- Everything of the above, over whatever this screen shows (love.draw, after the game).
function comms.draw()
    if not comms.active() and #chat == 0 then return end
    local t = now()
    local gw, gh = love.graphics.getDimensions()
    love.graphics.push("all")
    love.graphics.origin()
    if comms.inBattle() then
        local cx, cy = camera()
        for k = #pings, 1, -1 do
            if t - pings[k].at > (comms.PING_LIFE[pings[k].kind] or 5) then table.remove(pings, k) end
        end
        for _, p in ipairs(pings) do drawPing(p, t, gw, gh, cx, cy) end
        drawBubbles(t, cx, cy)
        drawWheel()
    else
        wheel = nil
    end
    drawChat(t, gw, gh)
    love.graphics.pop()
end

-- (tests)
comms._state = function() return { pings = pings, bubbles = bubbles, chat = chat, typing = typing, wheel = wheel } end

return comms
