-- The game's own menus with the co-op on them, drawn by the game's real code and pictures, to
-- look at without starting the game:  lovec tools/menuPreview
-- Boots the unpacked game like tests/gametest (MNB_VANILLA_DIR, default <workspace>/game-versions/current;
-- game 1.0's menus need a 1.0 one) with real drawing instead of the stand-ins, loads this mod, and
-- writes one png per screen here (menu_*.png). Sound, Steam and saves stay stand-ins.
-- Needs ../../workspace/mnb-tools/tools/vcBot/headless.lua (from this repo's folder).
local HERE = love.filesystem.getSource():gsub("[/\\]+$", "")
local MOD = HERE .. "/../.."
local VANILLA = os.getenv("MNB_VANILLA_DIR") or (MOD .. "/../../../game-versions/current")
local say = print

local H = assert(loadfile(MOD .. "/../../workspace/mnb-tools/tools/vcBot/headless.lua"), "no headless.lua")()
H.VANILLA, H.MOD = VANILLA, "none"

-- the real drawing modules, put back after headless swaps in its stand-ins
local realGraphics, realImage, realWindow = love.graphics, love.image, love.window
H.install()
love.graphics, love.image, love.window = realGraphics, realImage, realWindow
love.filesystem.read = function(name) return H.saves[name] end

-- the game's files are read from VANILLA: pictures, fonts, shaders
local function bytes(path)
    local f = io.open(VANILLA .. "/" .. path, "rb")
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
local missing = {}
local newImage, newFont, setNewFont, newShader = g.newImage, g.newFont, g.setNewFont, g.newShader
g.newImage = function(p, ...)
    if type(p) ~= "string" then return newImage(p, ...) end
    local d = fileData(p)
    if not d then
        missing[#missing + 1] = p
        return newImage(love.image.newImageData(4, 4))
    end
    return newImage(d, ...)
end
local imageData = love.image.newImageData
love.image.newImageData = function(p, ...)
    if type(p) == "string" then
        local d = fileData(p)
        if not d then missing[#missing + 1] = p return imageData(4, 4) end
        return imageData(d)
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

-- this mod's files, then the game boots
for f in io.popen('dir /b "' .. MOD:gsub("/", "\\") .. '\\*.lua"'):lines() do
    local name = f:match("^(.+)%.lua$")
    if name and name ~= "config" then
        package.preload["includes/mods/mnb_coop/" .. name] = function() return assert(loadfile(MOD .. "/" .. f))() end
    end
end
assert(loadstring(assert(H.readFile(VANILLA .. "/main.lua"), "no main.lua in " .. VANILLA), "@main.lua"))()
for k, v in pairs(_G) do
    if type(k) == "string" and k:match("^steam") and type(v) == "function" then _G[k] = function() end end
end
local M = require("includes/mods/mnb_coop/mnb_coop_main")
M.steam.init = function() end
love.load()

local canvas = g.newCanvas(1280, 720)
local function shot(name, mx, my)
    H.mouse.x, H.mouse.y = mx or -10, my or -10
    buttons = {}
    if type(buttonUpdateMenu) == "function" then buttonUpdateMenu(1 / 60) end
    M.registerMenuButtons()
    g.setCanvas(canvas)
    g.clear(0, 0, 0, 1)
    g.origin()
    g.setColor(1, 1, 1, 1)
    drawState1()
    g.setCanvas()
    local out = assert(io.open(HERE .. "/" .. name .. ".png", "wb"))
    out:write(canvas:newImageData():encode("png"):getString())
    out:close()
    say("wrote " .. name .. ".png")
end

player.gameState, player.brutalityWarn = 1, 1
menuPage = 1
shot("menu_main")
shot("menu_main_hover", 470, 40)
M.net.role, M.net.seats = "host", { { name = "Host" }, { name = "Ann" } }
shot("menu_main_hosting")
M.net.role, M.net.seats = "offline", {}

-- inside co-op: the game's menus on the co-op profile (the Squad panel with GOING / HOME)
if M.campaign.enter() then
    player.gameState, player.brutalityWarn = 1, 1
    menuPage = 1
    shot("menu_main_coop")
    menuPage = 3
    shot("menu_squad_coop")
    M.campaign.exit()
end

if #missing > 0 then say(#missing .. " pictures not found, e.g. " .. missing[1]) end
love.event.quit(0)
