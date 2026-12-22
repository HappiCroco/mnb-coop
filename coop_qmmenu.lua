-- =============================================================================
-- QUARTERMASTER'S MOD MENU ON GAME 1.0
-- QuarterMaster (up to 2.5.0) puts its mod settings and keybinds pages into the game's menu code
-- with patches made for the old menu. On 1.0 two of them no longer match: the pages still open and
-- their buttons work, but nothing draws them (a blank screen), and the main menu has no way in.
-- This draws the page (mods' own pages too) and puts MOD SETTINGS and KEYBINDS on the main menu.
-- With a QuarterMaster that does either itself, that half does nothing.
--
-- The same file is in every mod of ours that has settings (mnb_coop: coop_qmmenu.lua, german-side:
-- script_qmMenu.lua): the first one loaded does it, the others stand back. It needs no game patch
-- and no other file; keep the copies identical.
-- =============================================================================
if type(rawget(_G, "qmMenuOn10")) == "table" then return qmMenuOn10 end

local qmMenu = { ownPages = false, ownButtons = false } -- QuarterMaster was seen doing it itself
local ours = false -- one of its draw functions is being called by us

local QMT = rawget(_G, "QM")
local menu = type(QMT) == "table" and type(QMT.Menu) == "table" and QMT.Menu or nil
local input = menu and type(QMT.Input) == "table" and QMT.Input or nil
local okKit, kit = pcall(require, "includes/trenchUI")
local mainMenu = rawget(_G, "MainMenu")
if not menu or not okKit or type(kit) ~= "table" or type(kit.button) ~= "function" or type(mainMenu) ~= "table"
    or type(rawget(_G, "drawState1")) ~= "function" then
    return qmMenu -- (no QuarterMaster menu, or not game 1.0)
end
qmMenuOn10 = qmMenu

-- t[name] tells us when QuarterMaster calls it; returns the plain function
local function listen(t, name, told)
    local plain = t and t[name]
    if type(plain) ~= "function" then return nil end
    t[name] = function(...)
        if not ours then told() end
        return plain(...)
    end
    return plain
end

-- ---------------------------------------------------------------- the pages
local function own() qmMenu.ownPages = true end
local pages = {
    [menu.PAGE_MOD_MODES or 85] = listen(menu, "drawModModes", own),
    [menu.PAGE_MOD_OPTIONS or 86] = listen(menu, "drawModOptions", own),
    [input and input.PAGE_CONTROLS or 87] = listen(input, "drawControlsMenu", own),
}
listen(menu, "registerMainMenuButton", function() qmMenu.ownButtons = true end)

local function pageDraw()
    if qmMenu.ownPages then return nil end
    if pages[menuPage] then return pages[menuPage] end
    local custom = type(menu.customPages) == "table" and menu.customPages[menuPage]
    return type(custom) == "table" and type(custom.draw) == "function" and custom.draw or nil
end

local map
local function backdrop()
    local g = love.graphics
    g.setColor(10 / 255, 11 / 255, 10 / 255, 1)
    g.rectangle("fill", 0, 0, 1280, 720)
    if map == nil then
        local ok, img = pcall(g.newImage, "ui/menuMap.png")
        map = ok and img or false
    end
    if map then
        g.setColor(1, 1, 1, 0.3)
        g.draw(map, 0, 0, 0, 1280 / map:getWidth(), 720 / map:getHeight())
    end
    g.setColor(1, 1, 1, 1) -- (QuarterMaster's coloured text is multiplied by the colour set)
end

-- Drawn under the game's own frame: that one adds nothing on these pages but the tooltip.
local gameDraw = drawState1
function drawState1(...)
    local draw = pageDraw()
    if not draw then return gameDraw(...) end
    local g = love.graphics
    local fades = { uiFade, titleFade, dateFade }
    uiFade = 255 -- (QuarterMaster fades with the old menu's number)
    g.push("all")
    local depth = g.getStackDepth()
    backdrop()
    ours = true
    local ok, err = pcall(draw)
    ours = false
    while g.getStackDepth() > depth do g.pop() end
    g.pop()
    if not ok and qmMenu.said ~= err then
        qmMenu.said = err
        print("[mod menu] " .. tostring(err))
    end
    titleFade, dateFade = 0, 0 -- (the old menu's title and lines)
    local r = { gameDraw(...) }
    uiFade, titleFade, dateFade = fades[1], fades[2], fades[3]
    return unpack(r)
end

-- ---------------------------------------------------------------- the way in, on the main menu
-- Between the news line and WIKI in 1.0's footer.
local ENTRIES = {
    { id = "menu_modOptions", label = "MOD SETTINGS", x = 610, y = 606, w = 156, h = 32 },
    { id = "menu_controls", label = "KEYBINDS", x = 610, y = 643, w = 156, h = 32 },
}

local function shown()
    return menuPage == 1 and not qmMenu.ownButtons and type(player) == "table" and player.gameState ~= 0
end

local gameButtons = mainMenu.buttons
function mainMenu.buttons(...)
    local r = { gameButtons(...) }
    if shown() then
        for _, e in ipairs(ENTRIES) do
            if type(rawget(_G, e.id .. "Button")) == "function" then
                buttons[#buttons + 1] = Button.new(e.x, e.y, e.w, e.h, e.id, "active", true, "")
            end
        end
    end
    return unpack(r)
end

local gameMenuDraw = mainMenu.draw
function mainMenu.draw(...)
    local r = { gameMenuDraw(...) }
    if shown() then
        love.graphics.push("all")
        for _, e in ipairs(ENTRIES) do
            if type(rawget(_G, e.id .. "Button")) == "function" then kit.button(e.x, e.y, e.w, e.h, e.label) end
        end
        love.graphics.pop()
    end
    return unpack(r)
end

return qmMenu
