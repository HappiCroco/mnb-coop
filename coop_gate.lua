-- =============================================================================
-- START SCREEN: single player or multiplayer
-- Asked once each time the game starts, before the main menu, until the player
-- ticks "Remember my choice" (coop/settings.txt, startWith). Back from the
-- Multiplayer lobby comes here too, so the tick can be taken off again.
-- Game 1.0's menus only (drawn with their own kit); without them it stays away.
-- =============================================================================
local net = require("includes/mods/mnb_coop/coop_net")
local profile = require("includes/mods/mnb_coop/coop_profile")
local lobby = require("includes/mods/mnb_coop/coop_lobby")

local gate = { page = nil, asked = false, remember = false }

local CARDS = {
    { id = "coopGateSingle", x = 38, title = "SINGLE PLAYER", sub = "Your own war and your own saves. The game as it comes.",
        photo = "ui/menuCampaign.jpg", fx = 0.40, fy = 0.74 },
    { id = "coopGateMulti", x = 652, title = "MULTIPLAYER", sub = "Up to three players. Host, join a teammate, or find an open game.",
        photo = "ui/squadLostPic.png", fx = 0.48, fy = 0.9, badge = "CO-OP MOD" },
}
local CARD = { y = 170, w = 590, h = 400 }
local TICK = { x = 38, y = 600, w = 330, h = 50 }
local QUIT = { x = 1103, y = 616, w = 139, h = 48 }
-- on the game's Options page, in the title strip of INTERFACE & CONTROLS (optionsMenu.lua: the panel at 654,102,
-- its rivet at 1219). Not in the top bar: German Side's tabs stand there; not at the bottom: the page's hints.
local OPTION = { x = 902, y = 108, w = 300, h = 34 }
local ANSWERS = { [""] = "ASK ME", single = "SINGLE PLAYER", multi = "MULTIPLAYER" }
local NEXT = { [""] = "single", single = "multi", multi = "" }

local kit, chrome
local function menus() -- game 1.0's menu and its kit
    if type(rawget(_G, "MainMenu")) ~= "table" then return false end
    if kit == nil then
        local ok, a = pcall(require, "includes/trenchUI")
        local okc, b = pcall(require, "includes/menuChrome")
        kit = ok and okc and type(a) == "table" and type(b) == "table" and type(a.text) == "function"
            and type(b.photo) == "function" and type(b.brand) == "function" and a or false
        chrome = kit and b
    end
    return kit ~= false
end

function gate.getPage()
    if gate.page then return gate.page end
    local menu = lobby.modMenu()
    gate.page = menu and menu.allocatePage and menu.allocatePage("mnb_coop", "gate", nil, nil) or 144
    return gate.page
end
local function here() return gate.page ~= nil and menuPage == gate.page end

function gate.open()
    if not menus() then return end
    profile.loadSettings()
    gate.remember = profile.settings.startWith ~= ""
    menuPage = gate.getPage()
    mouseOverText = ""
end

-- every frame: the first time the main menu shows after the game started
function gate.update()
    if gate.asked or type(player) ~= "table" or player.gameState == 0 then return end
    if menuPage == lobby.page and lobby.page then gate.asked = true return end -- (a Steam join was quicker)
    if menuPage ~= 1 then return end -- (the intro, the first start's warning)
    gate.asked = true
    if net.role ~= "offline" or not menus() then return end
    profile.loadSettings()
    local with = profile.settings.startWith
    if with == "single" then return end
    if with == "multi" then return coopOpenButton() end
    gate.open()
end

-- ---------------------------------------------------------------- clicks
local function sound(name)
    if type(MainMenu[name]) == "function" then pcall(MainMenu[name]) end
end
local function keep(choice)
    profile.settings.startWith = gate.remember and choice or ""
    profile.saveSettings()
end

function coopGateSingleButton()
    sound("selectSound")
    keep("single")
    menuPage = 1
    mouseOverText = ""
end
function coopGateMultiButton()
    keep("multi")
    coopOpenButton() -- (with its own click)
end
function coopGateTickButton()
    sound("selectSound")
    gate.remember = not gate.remember
    if not gate.remember then keep() end -- (taken off: asked again even if the game is closed from here)
end
function coopGateQuitButton() love.event.quit() end
function coopGateOptionButton() -- Options: ask me, single player, multiplayer (MainMenu.activate in mnb_coop_main.lua)
    sound("selectSound")
    profile.settings.startWith = NEXT[profile.settings.startWith] or ""
    profile.saveSettings()
end

local function onOptions()
    return menuPage == 8 and type(player) == "table" and player.gameState ~= 0 and menus()
end

-- Back from the Multiplayer lobby
function gate.install()
    local back = coopBackButton
    function coopBackButton(...)
        back(...)
        gate.open()
    end
end

function gate.registerButtons()
    local function add(id, x, y, w, h) buttons[#buttons + 1] = Button.new(x, y, w, h, id, "active", true, "") end
    if onOptions() then add("coopGateOption", OPTION.x, OPTION.y, OPTION.w, OPTION.h) end
    if not here() then return end
    for _, c in ipairs(CARDS) do add(c.id, c.x, CARD.y, CARD.w, CARD.h) end
    add("coopGateTick", TICK.x, TICK.y, TICK.w, TICK.h)
    add("coopGateQuit", QUIT.x, QUIT.y, QUIT.w, QUIT.h)
end

-- ---------------------------------------------------------------- drawing
local BLACK, WHITE, WINE, RED = { 7, 8, 8 }, { 249, 248, 242 }, { 100, 21, 21 }, { 163, 45, 36 }

-- like the main menu's own cards (mainMenu.lua card)
local function card(c)
    local g = love.graphics
    if c.image == nil then
        local ok, img = pcall(g.newImage, c.photo, { mipmaps = true })
        c.image = ok and img or false
    end
    local x, y, w, h = c.x, CARD.y, CARD.w, CARD.h
    local hot = kit.inside(x, y, w, h)
    kit.rect(x - 2, y + 3, w + 4, h + 3, BLACK, 175)
    g.setScissor(x, y, w, h)
    if c.image then
        local iw, ih = c.image:getDimensions()
        local s = math.max(w / iw, h / ih) * 1.05
        chrome.photo(c.image, x - (iw * s - w) * c.fx, y - (ih * s - h) * c.fy, s, hot and 1 or 0.89)
    end
    kit.fade(x, y, w, 55, BLACK, 46)
    kit.fade(x, y + h, w, -181, BLACK, 255)
    kit.fade(x, y + h, w, -115, BLACK, 255)
    kit.fade(x, y + h, w, -107, WINE, hot and 235 or 90)
    g.setScissor()
    kit.frame(x, y, w, h, hot and kit.brass or { 134, 128, 107 })
    kit.frame(x + 1, y + 1, w - 2, h - 2, BLACK, 160)
    if c.badge then
        local wide = kit.font(16):getWidth(c.badge) + 30
        kit.rect(x + 13, y + 13, wide, 30, WINE, 244)
        kit.text(c.badge, x + 13, y + 18, wide, kit.font(16), WHITE, "center")
    end
    local base = y + h - 95
    kit.rect(x + 19, base - 12, hot and w - 38 or 48, 3, hot and kit.brass or RED)
    kit.text(c.title, x + 18, base, w - 56, kit.font(38), hot and kit.cream or WHITE)
    kit.text(c.sub, x + 19, base + 54, w - 24, kit.font(16, true), { 234, 233, 220 })
    g.setLineWidth(3)
    kit.color(hot and WHITE or kit.brass)
    local ax = x + w - 32 + (hot and 6 or 0)
    g.line(ax, base + 15, ax + 8, base + 23, ax, base + 31)
    g.setLineWidth(1)
    kit.rect(x, y + h - 4, w, 4, hot and kit.brass or WINE)
end

-- the main menu's map (mainMenu.lua backdrop)
local map
local function backdrop()
    local g = love.graphics
    if map == nil then
        local ok, img = pcall(g.newImage, "ui/menuMap.png")
        map = ok and img or false
    end
    kit.rect(0, 0, 1280, 720, BLACK)
    if map then
        local zoom = 1.035 + 0.026 * math.sin(love.timer.getTime() * 0.14)
        local s = zoom * math.max(1280 / map:getWidth(), 720 / map:getHeight())
        g.setColor(1, 1, 1, 1)
        g.draw(map, 640, 360, 0, s, s, map:getWidth() / 2, map:getHeight() / 2)
    end
    kit.rect(0, 0, 1280, 720, BLACK, 91)
    kit.fade(0, 0, 520, 720, BLACK, 174, true)
end

function gate.draw()
    if onOptions() then
        kit.button(OPTION.x, OPTION.y, OPTION.w, OPTION.h, "[CO-OP] AT START:  " .. (ANSWERS[profile.settings.startWith] or ANSWERS[""]))
        return
    end
    if not here() or not menus() then return end
    local g = love.graphics
    g.push("all")
    local depth = g.getStackDepth()
    local ok, err = pcall(function()
        g.origin()
        g.setScissor()
        backdrop()
        kit.rect(0, 0, 1280, 84, BLACK, 236)
        chrome.brand()
        kit.text("HOW DO YOU WANT TO FIGHT?", 38, 112, 800, kit.font(30), kit.brass)
        for _, c in ipairs(CARDS) do card(c) end
        local hot = kit.inside(TICK.x, TICK.y, TICK.w, TICK.h)
        kit.rect(TICK.x, TICK.y + 5, 24, 24, BLACK, 200)
        kit.frame(TICK.x, TICK.y + 5, 24, 24, hot and kit.brass or kit.edge)
        if gate.remember then kit.rect(TICK.x + 5, TICK.y + 10, 14, 14, kit.brass) end
        kit.text("Remember my choice", TICK.x + 36, TICK.y + 5, TICK.w - 36, kit.font(19), hot and WHITE or kit.cream)
        kit.text("(change it later in Options)", TICK.x + 36, TICK.y + 31, 400, kit.font(15, true), kit.muted)
        hot = kit.inside(QUIT.x, QUIT.y, QUIT.w, QUIT.h)
        kit.rect(QUIT.x, QUIT.y, QUIT.w, QUIT.h, hot and WINE or { 52, 25, 24 })
        kit.fade(QUIT.x, QUIT.y, QUIT.w, QUIT.h, WHITE, hot and 28 or 12)
        kit.frame(QUIT.x, QUIT.y, QUIT.w, QUIT.h, hot and kit.brass or { 139, 60, 49 })
        kit.text("QUIT", QUIT.x, QUIT.y + 11, QUIT.w, kit.font(20), hot and WHITE or kit.cream, "center")
    end)
    while g.getStackDepth() > depth do g.pop() end
    g.pop()
    if not ok then print("[mnb_coop] start screen: " .. tostring(err)) end
end

return gate
