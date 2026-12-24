-- A clickable mock-up of the co-op on game 1.0's menus, to judge before any mod code changes:
--   MNB_VANILLA_DIR=<a 1.0 source> lovec tools/menuPrototype
-- First a start screen (SINGLE PLAYER / MULTIPLAYER). Single player is the game's own 1.0 menu,
-- running for real (its Career, Squad, Options and Mods panels open; the modes only say so).
-- Multiplayer is the same menu laid out for co-op, drawn here with the game's own UI kit
-- (trenchUI.lua, menuChrome.lua) and pictures; its screens behind it show today's co-op screens
-- (tools/lobbyPreview pictures) as stand-ins. Nothing here is the mod: no network, no saves.
-- Esc goes back to the start screen.
local HERE = love.filesystem.getSource():gsub("[/\\]+$", "")
local MOD = HERE .. "/../.."
local VANILLA = os.getenv("MNB_VANILLA_DIR") or (MOD .. "/../../../game-versions/current")

local H = assert(loadfile(MOD .. "/../../workspace/mnb-tools/tools/vcBot/headless.lua"), "no headless.lua")()
H.VANILLA, H.MOD = VANILLA, "none"
local real = { graphics = love.graphics, image = love.image, window = love.window, mouse = love.mouse, keyboard = love.keyboard }
H.install()
for k, v in pairs(real) do love[k] = v end
love.filesystem.read = function(name) return H.saves[name] end

-- the game's files from VANILLA
local function bytes(path)
    local f = io.open(path:match("^%a:") and path or (VANILLA .. "/" .. path), "rb")
    if not f then return nil end
    local b = f:read("*a")
    f:close()
    return b
end
local function fileData(path)
    local b = bytes(path)
    return b and love.filesystem.newFileData(b, path:match("[^/]+$")) or nil
end
local g = love.graphics
local newImage, newFont, setNewFont, newShader = g.newImage, g.newFont, g.setNewFont, g.newShader
g.newImage = function(p, ...)
    if type(p) ~= "string" then return newImage(p, ...) end
    local d = fileData(p)
    return d and newImage(d, ...) or newImage(love.image.newImageData(4, 4))
end
local imageData = love.image.newImageData
love.image.newImageData = function(p, ...)
    if type(p) == "string" then
        local d = fileData(p)
        return d and imageData(d) or imageData(4, 4)
    end
    return imageData(p, ...)
end
local function fontArgs(p, ...)
    if type(p) == "string" and p:match("%.ttf$") then return fileData(p), ... end
    return p, ...
end
g.newFont = function(...) return newFont(fontArgs(...)) end
g.setNewFont = function(...) return setNewFont(fontArgs(...)) end
g.newShader = function(a, b)
    if type(a) == "string" and a:match("%.glsl$") then a = bytes(a) or a end
    if type(b) == "string" and b:match("%.glsl$") then b = bytes(b) or b end
    return newShader(a, b)
end

-- the game boots (no mods), then this file runs the window
assert(loadstring(assert(H.readFile(VANILLA .. "/main.lua"), "no main.lua in " .. VANILLA), "@main.lua"))()
for k, v in pairs(_G) do
    if type(k) == "string" and k:match("^steam") and type(v) == "function" then _G[k] = function() end end
end
love.load()
player.gameState, player.brutalityWarn = 1, 1
-- from here on the window is this file's: the game's own handlers are put away
love.load = function() end
for _, name in ipairs({ "mousepressed", "keyreleased", "textinput", "wheelmoved", "focus", "resize" }) do love[name] = function() end end

local UI = require("includes/trenchUI")
local Chrome = require("includes/menuChrome")
local text, rect, font = UI.text, UI.rect, UI.font
local white, grey, black = { 249, 248, 242 }, { 205, 205, 194 }, { 7, 8, 8 }
local wine, red, gold = { 100, 21, 21 }, { 163, 45, 36 }, UI.brass

local map = g.newImage("ui/menuMap.png")
local function photo(path) return g.newImage(path) end
local function preview(name) -- today's co-op screens, from tools/lobbyPreview
    local d = fileData(MOD:gsub("\\", "/") .. "/tools/lobbyPreview/" .. name .. ".png")
    return d and newImage(d) or nil
end

-- ---------------------------------------------------------------- state
local screen = "gate"          -- gate, sp, mp, stand-in
local standIn                  -- { title, image, note }
local remember = false
local role = "offline"         -- offline, host, teammate
local ready = false
local toast, toastAt = nil, 0
local hits, hover = {}, nil
local function say(s) toast, toastAt = s, love.timer.getTime() end
local function hit(id, x, y, w, h) hits[#hits + 1] = { id = id, x = x, y = y, w = w, h = h } end
local function inside(x, y, w, h)
    local mx, my = love.mouse.getPosition()
    return mx >= x and mx < x + w and my >= y and my < y + h
end

-- ---------------------------------------------------------------- the game's look
local function backdrop()
    local now = love.timer.getTime()
    local zoom = 1.035 + .026 * math.sin(now * .14)
    local s = zoom * math.max(1280 / map:getWidth(), 720 / map:getHeight())
    g.setColor(1, 1, 1, 1)
    g.draw(map, 640, 360, 0, s, s, map:getWidth() / 2, map:getHeight() / 2)
    rect(0, 0, 1280, 720, black, 91)
    UI.fade(0, 0, 520, 720, black, 174, true)
end

-- a mode card like the game's (mainMenu.lua card): photo, fades, title, line, arrow
local function card(id, x, y, w, h, img, fx, fy, zoom, title, sub, locked, badge)
    local hot = not locked and inside(x, y, w, h)
    local iw, ih = img:getDimensions()
    local s = math.max(w / iw, h / ih) * zoom
    rect(x - 2, y + 3, w + 4, h + 3, black, 175)
    g.setScissor(x, y, w, h)
    Chrome.photo(img, x - (iw * s - w) * fx, y - (ih * s - h) * fy, s, locked and .45 or (hot and 1 or .89))
    UI.fade(x, y, w, 55, black, 46)
    UI.fade(x, y + h, w, -181, black, 255)
    UI.fade(x, y + h, w, -115, black, 255)
    UI.fade(x, y + h, w, -107, wine, locked and 40 or (hot and 235 or 90))
    g.setScissor()
    UI.frame(x, y, w, h, hot and gold or { 134, 128, 107 })
    UI.frame(x + 1, y + 1, w - 2, h - 2, black, 160)
    if badge then
        local width = font(16):getWidth(badge) + 30
        rect(x + 13, y + 13, width, 30, locked and { 40, 42, 38 } or wine, 244)
        text(badge, x + 13, y + 18, width, font(16), locked and grey or white, "center")
    end
    local base = y + h - 95
    rect(x + 19, base - 12, hot and w - 38 or 48, 3, hot and gold or (locked and { 90, 90, 80 } or red))
    text(title, x + 18, base, w - 56, font(title:len() > 12 and 30 or 38), locked and grey or (hot and UI.cream or white))
    text(sub, x + 19, base + 54, w - 24, font(16, true), locked and { 150, 150, 140 } or { 234, 233, 220 })
    if not locked then
        g.setLineWidth(3)
        UI.color(hot and white or gold)
        local ax = x + w - 32 + (hot and 6 or 0)
        g.line(ax, base + 15, ax + 8, base + 23, ax, base + 31)
        g.setLineWidth(1)
    end
    rect(x, y + h - 4, w, 4, hot and gold or (locked and { 60, 60, 54 } or wine))
    hit(id, x, y, w, h)
end

-- a top-bar tool button like the game's
local function tool(id, x, label)
    local y, w, h = 17, 159, 50
    local hot = inside(x, y, w, h)
    rect(x, y, w, h, hot and wine or { 32, 34, 32 }, 235)
    UI.fade(x, y, w, h, white, hot and 30 or 12)
    UI.frame(x, y, w, h, hot and gold or { 79, 79, 69 })
    if hot then rect(x, y + h - 3, w, 3, gold) end
    text(label, x, y + 12, w, font(21), white, "center")
    hit(id, x, y, w, h)
end

-- a footer button like the game's
local function footerButton(id, x, y, w, h, label, kind)
    local hot = inside(x, y, w, h)
    rect(x, y, w, h, hot and wine or kind == "quit" and { 52, 25, 24 } or kind == "gold" and { 70, 54, 24 } or { 30, 33, 30 })
    UI.fade(x, y, w, h, white, hot and 28 or 12)
    UI.frame(x, y, w, h, hot and gold or kind == "quit" and { 139, 60, 49 } or kind == "gold" and gold or UI.edge)
    text(label, x, y + 11, w, font(20), hot and white or UI.cream, "center")
    hit(id, x, y, w, h)
end

local function header()
    rect(0, 0, 1280, 84, black, 236)
    Chrome.brand()
end

-- ---------------------------------------------------------------- the start screen
local photos = {
    campaign = photo("ui/menuCampaign.jpg"), classic = photo("ui/menuTrench.jpg"),
    mazocore = photo("ui/squadLostPic.png"), trench = photo("ui/menuClassic.jpg"),
}
local function drawGate()
    backdrop()
    header()
    text("HOW DO YOU WANT TO FIGHT?", 38, 112, 800, font(30), gold)
    card("gate_sp", 38, 170, 590, 400, photos.campaign, .40, .74, 1.05, "SINGLE PLAYER",
        "Your own war and your own saves. The game as it comes.")
    card("gate_mp", 652, 170, 590, 400, photos.mazocore, .48, .9, 1.05, "MULTIPLAYER",
        "Up to three players. Host, join a teammate, or find an open game.", false, "CO-OP MOD")
    -- remember the choice
    local x, y = 38, 600
    local hot = inside(x, y, 330, 34)
    UI.frame(x, y + 5, 24, 24, hot and gold or UI.edge)
    if remember then rect(x + 5, y + 10, 14, 14, gold) end
    text("Remember my choice", x + 36, y + 6, 300, font(19), hot and white or UI.cream)
    text("(change it later in Options)", x + 36, y + 32, 400, font(15, true), UI.muted)
    hit("gate_remember", x, y, 330, 34)
    footerButton("gate_quit", 1103, 616, 139, 48, "QUIT", "quit")
end

-- ---------------------------------------------------------------- multiplayer: the game's menu, for co-op
local seats = {
    { name = "HappiCroco", face = 1 },
    { name = "Ann", face = 2 },
}
local function partyChip(i, x, y)
    local w, h = 196, 78
    local s = seats[i]
    local troops = player.deployedTroops or {}
    rect(x, y, w, h, { 20, 22, 20 }, 230)
    UI.frame(x, y, w, h, s and (i == 1 and gold or UI.edge) or { 60, 60, 54 })
    if not s then
        text(role == "offline" and "-" or "OPEN SEAT", x, y + 18, w, font(20), UI.muted, "center")
        text(role == "host" and "invite from Steam" or "", x, y + 46, w, font(14, true), UI.muted, "center")
        hit("mp_invite", x, y, w, h)
        return
    end
    local t = troops[s.face]
    if t then Chrome.portrait(t, x + 8, y + 7, .8) end
    text(s.name, x + 84, y + 10, w - 92, font(20), white)
    local status = i == 1 and "HOST" or (ready and "READY" or "IN LOBBY")
    text(status, x + 84, y + 42, w - 92, font(16), i == 1 and gold or (ready and { 140, 190, 90 } or UI.muted))
end

local function drawMp()
    backdrop()
    header()
    -- (the gap where the MULTIPLAYER tile sits today: which menu this is)
    rect(400, 17, 150, 50, wine, 235)
    UI.frame(400, 17, 150, 50, gold)
    text("CO-OP", 400, 23, 150, font(30), white, "center")
    tool("mp_lobby", 570, role == "offline" and "LOBBY" or ("LOBBY " .. (#seats) .. "/3"))
    tool("mp_career", 741, "CAREER")
    tool("mp_squad", 912, "SQUAD")
    tool("mp_options", 1083, "OPTIONS")
    -- the co-op war, where the game shows its campaign progress
    UI.star(48, 118, 10, gold)
    text("CO-OP WAR 1", 66, 107, 340, font(18), gold)
    text("AACHEN", 38, 129, 430, font(42), white)
    text("9 / 19 SECTORS SECURED", 39, 188, 300, font(20), white)
    -- the party, where the game shows the route line
    if role == "offline" then
        text("Nobody here yet: HOST, JOIN or OPEN GAMES below.", 478, 140, 760, font(20, true), UI.muted, "right")
    else
        for i = 1, 3 do partyChip(i, 640 + (i - 1) * 204, 110) end
    end
    -- the modes
    local cards = {
        { "mp_campaign", photos.campaign, .40, .74, 1.16, "CO-OP CAMPAIGN", "Push the front together.", false },
        { "mp_classic", photos.classic, .84, .90, 1.18, "CO-OP CLASSIC", "Hold the radar, back to back.", false },
        { "mp_mazocore", photos.mazocore, .48, 1, 1.21, "MAZOCORE", "Single player only, for now.", true, "SOLO" },
        { "mp_trench", photos.trench, .03, .27, 1, "TRENCH", "Single player only, for now.", true, "SOLO" },
    }
    for i, c in ipairs(cards) do card(c[1], 38 + (i - 1) * 306, 244, 286, 318, c[2], c[3], c[4], c[5], c[6], c[7], c[8], c[9]) end
    -- the connection, where the game shows its news
    rect(0, 590, 1280, 130, black, 222)
    rect(0, 588, 1280, 2, wine)
    UI.fade(0, 590, 444, 130, wine, 91, true)
    UI.line(102, 614, 102, 688, UI.edge)
    text(role == "offline" and "OFF" or "ON", 24, 640, 78, font(24), role == "offline" and UI.muted or { 140, 190, 90 }, "center")
    if role == "offline" then
        text("NOT CONNECTED", 124, 607, 400, font(23), gold)
        text("Host a game for your teammates, or join theirs.", 124, 642, 400, font(16, true), white)
        footerButton("mp_host", 540, 616, 130, 48, "HOST", "gold")
        footerButton("mp_join", 680, 616, 130, 48, "JOIN")
        footerButton("mp_games", 820, 616, 190, 48, "OPEN GAMES")
    elseif role == "host" then
        text("HOSTING ON STEAM", 124, 607, 400, font(23), gold)
        text("Join code K7Q2. Teammates join from Steam,", 124, 642, 400, font(16, true), white)
        text("OPEN GAMES, or the address you copy.", 124, 666, 400, font(16, true), grey)
        footerButton("mp_copy", 540, 616, 190, 48, "COPY ADDRESS")
        footerButton("mp_stop", 740, 616, 150, 48, "STOP HOSTING")
    else
        text("IN HAPPICROCO'S GAME", 124, 607, 400, font(23), gold)
        text("The host picks the missions.", 124, 642, 400, font(16, true), white)
        text("READY UP when you're set.", 124, 666, 400, font(16, true), grey)
        footerButton("mp_ready", 540, 616, 150, 48, ready and "READY!" or "READY UP", ready and nil or "gold")
        footerButton("mp_leave", 700, 616, 130, 48, "LEAVE")
    end
    footerButton("mp_single", 1030, 616, 212, 48, "SINGLE PLAYER")
    text("back to the start screen", 1030, 670, 212, font(14, true), UI.muted, "center")
end

-- ---------------------------------------------------------------- the screens behind (stand-ins)
local function drawStandIn()
    rect(0, 0, 1280, 720, { 10, 11, 10 })
    Chrome.header(standIn.title)
    if standIn.image then
        local iw, ih = standIn.image:getDimensions()
        local s = math.min(1040 / iw, 560 / ih)
        g.setColor(1, 1, 1, 1)
        g.draw(standIn.image, 120, 92, 0, s, s)
        UI.frame(120, 92, iw * s, ih * s, UI.edge)
    end
    rect(0, 660, 1280, 60, black, 230)
    text(standIn.note, 270, 676, 980, font(16, true), UI.muted)
    if UI.button(38, 673, 208, 39, "BACK") then hover = "standin_back" end
    hit("standin_back", 38, 673, 208, 39)
end

local function open(title, previewName, note)
    standIn = { title = title, image = previewName and preview(previewName), note = note }
    screen = "stand-in"
end

-- ---------------------------------------------------------------- clicks
local MODES = { menu_campaign = "Campaign", menu_classic = "Classic", menu_mazocore = "Mazocore", menu_trench = "Trench" }
local function clickSp(label)
    if MODES[label] then return say(MODES[label] .. " starts here (the prototype stops at the menu)") end
    if label == "pause_yes" then screen = "gate" return end
    if label == "menu_wiki" or label == "menu_discord" or label == "menu_buy" then return say("(opens a web page in the game)") end
    local ok, err = pcall(MainMenu.activate, label)
    if not ok then say("the game's menu said: " .. tostring(err):sub(1, 120)) end
end

local function clickMine(id)
    if id == "gate_sp" then
        screen, menuPage = "sp", 1
    elseif id == "gate_mp" then
        screen = "mp"
    elseif id == "gate_remember" then
        remember = not remember
    elseif id == "gate_quit" then
        love.event.quit()
    elseif id == "mp_host" then
        role, seats = "host", { seats[1] }
        say("Hosting. Ann joins in 3 seconds (pretend)")
        hostAt = love.timer.getTime()
    elseif id == "mp_join" then
        role, ready = "teammate", false
        seats = { { name = "HappiCroco", face = 1 }, { name = "You", face = 3 } }
        say("Joined HappiCroco's game (pretend)")
    elseif id == "mp_games" then
        open("OPEN GAMES", "lobby_open_games", "Today: the lobby's game list. Here it would open as its own panel in this look.")
    elseif id == "mp_copy" then
        say("steam:76561198000000000#K7Q2 copied (pretend)")
    elseif id == "mp_stop" or id == "mp_leave" then
        role, ready = "offline", false
        seats = { { name = "HappiCroco", face = 1 }, { name = "Ann", face = 2 } }
    elseif id == "mp_ready" then
        ready = not ready
    elseif id == "mp_invite" then
        say(role == "host" and "Steam's invite window opens here" or "")
    elseif id == "mp_single" then
        screen = "gate"
    elseif id == "mp_lobby" then
        open("LOBBY", role == "teammate" and "lobby_teammate" or "lobby_host", "Today's lobby screen. In this plan it becomes the party, the address and chat, in this look.")
    elseif id == "mp_campaign" then
        open("THE FRONT", "front_area5", "Today's co-op campaign map (with 1.0's Magdeburg Corridor). It would be redrawn with this look.")
    elseif id == "mp_classic" then
        open("CO-OP CLASSIC", "room_classic", "Today's ready room for co-op Classic. Same: this look.")
    elseif id == "mp_career" then
        screen, menuPage = "sp", 2
        backTo = "mp"
    elseif id == "mp_squad" then
        screen, menuPage = "sp", 3
        backTo = "mp"
    elseif id == "mp_options" then
        screen, menuPage = "sp", 8
        backTo = "mp"
    elseif id == "mp_mazocore" or id == "mp_trench" then
        say("Single player only for now (one idea: Trench as versus, one player per side)")
    elseif id == "standin_back" then
        screen = "mp"
    end
end

-- ---------------------------------------------------------------- the loop
hostAt = nil
backTo = nil
function love.update(dt)
    if hostAt and love.timer.getTime() - hostAt > 3 and role == "host" then
        seats = { seats[1], { name = "Ann", face = 2 } }
        hostAt = nil
        say("Ann joined")
    end
    if screen == "sp" then
        -- (the game's panels give Back to the main menu: in the co-op view that is the co-op menu)
        if backTo and menuPage == 1 then screen, backTo = backTo, nil end
        buttons = {}
        player.gameState = 1
        local ok, err = pcall(buttonUpdateMenu, dt)
        if not ok then say(tostring(err):sub(1, 120)) end
    end
end

function love.draw()
    hits = {}
    g.origin()
    g.setColor(1, 1, 1, 1)
    if screen == "gate" then drawGate()
    elseif screen == "mp" then drawMp()
    elseif screen == "stand-in" then drawStandIn()
    else
        local ok, err = pcall(drawState1)
        if not ok then say(tostring(err):sub(1, 120)) end
    end
    if toast and love.timer.getTime() - toastAt < 3 then
        local w = font(18, true):getWidth(toast) + 40
        rect(640 - w / 2, 560, w, 40, black, 230)
        UI.frame(640 - w / 2, 560, w, 40, gold)
        text(toast, 640 - w / 2, 570, w, font(18, true), white, "center")
    end
    g.setColor(1, 1, 1, 1)
end

function love.mousereleased(x, y, b)
    if b ~= 1 then return end
    if screen == "sp" then
        for i = #buttons, 1, -1 do
            local bt = buttons[i]
            if bt.X and x > bt.X and x < bt.X + bt.width and y > bt.Y and y < bt.Y + bt.height then
                return clickSp(bt.label)
            end
        end
        return
    end
    for i = #hits, 1, -1 do
        local h = hits[i]
        if x >= h.x and x < h.x + h.w and y >= h.y and y < h.y + h.h then return clickMine(h.id) end
    end
end

-- SHOTS=1: draw each screen once into a png here and quit (to check it without clicking)
if os.getenv("SHOTS") then
    local canvas = g.newCanvas(1280, 720)
    local function shot(name)
        love.update(1 / 60)
        g.setCanvas(canvas)
        g.clear(0, 0, 0, 1)
        love.draw()
        g.setCanvas()
        local out = assert(io.open(HERE .. "/" .. name .. ".png", "wb"))
        out:write(canvas:newImageData():encode("png"):getString())
        out:close()
        print("wrote " .. name .. ".png")
    end
    shot("proto_gate")
    clickMine("gate_mp")
    shot("proto_mp_offline")
    clickMine("mp_host")
    seats = { seats[1], { name = "Ann", face = 2 } }
    shot("proto_mp_host")
    clickMine("mp_join")
    shot("proto_mp_teammate")
    clickMine("mp_campaign")
    shot("proto_front")
    screen, menuPage = "sp", 1
    shot("proto_sp")
    love.event.quit(0)
end

function love.keypressed(k)
    if k == "escape" then
        if screen == "sp" and backTo then screen, backTo = backTo, nil
        elseif screen == "stand-in" then screen = "mp"
        else screen, backTo = "gate", nil end
    end
end
