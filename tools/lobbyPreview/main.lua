-- The Multiplayer page drawn with the game's own fonts and pictures, to look at its layout
-- without the game:  lovec tools/lobbyPreview
-- Writes lobby_host.png (hosting, Germans picked), lobby_teammate.png and lobby_room.png here.
-- Needs <workspace>/vanilla-src and, for the side switch, ../german-side.
local HERE = love.filesystem.getSource():gsub("[/\\]+$", "")
local MOD = HERE .. "/../.."
local VANILLA = os.getenv("MNB_VANILLA_DIR") or (MOD .. "/../../vanilla-src")

local function data(path)
    local f = assert(io.open(VANILLA .. "/" .. path, "rb"), path)
    local bytes = f:read("*a")
    f:close()
    return love.filesystem.newFileData(bytes, path:match("[^/]+$"))
end
local function image(path) return love.graphics.newImage(data(path)) end

function love.load()
    for _, n in ipairs({ "coop_codec", "coop_profile", "coop_mods", "coop_net", "coop_store", "coop_campaign", "coop_lobby" }) do
        package.preload["includes/mods/mnb_coop/" .. n] = function() return assert(loadfile(MOD .. "/" .. n .. ".lua"))() end
    end
    package.preload["includes/ser"] = function() return assert(loadfile(VANILLA .. "/includes/ser.lua"))() end
    nonoFont = love.graphics.newFont(data("fonts/impact.ttf"), 15)
    cardFont = love.graphics.newFont(data("fonts/impact.ttf"), 18)
    bigFont = love.graphics.newFont(data("fonts/impact.ttf"), 25)
    for _, n in ipairs({ "squadIcon1", "profileIcon1", "campaingIcon1", "classicIcon1", "optionsIcon1" }) do _G[n] = image("ui/" .. n .. ".png") end
    titlePic = image("ui/title.png")
    randNbr = function(n) return love.math.random(1, n) end
    isMNB2Rib = function() return false end
    menu_classicButton, op_resetClassicButton = function() end, function() end
    buttons, Button = {}, { new = function() return {} end }
    player = { gameType = 0, gameState = 1, gsWantSide = "german", ribs = {} }
    uiFade = 255
    assert(loadfile(MOD .. "/../german-side/script_side.lua"))()
    germanSide.menuSide = "german"

    local net = require("includes/mods/mnb_coop/coop_net")
    local lobby = require("includes/mods/mnb_coop/coop_lobby")
    local profile = require("includes/mods/mnb_coop/coop_profile")
    profile.drawFace = function(_, x, y, s) love.graphics.setColor(0.3, 0.3, 0.3) love.graphics.rectangle("fill", x, y, s, s) end
    mnbCoop = { lobby = lobby }
    local function shot(name, page)
        menuPage = page
        local canvas = love.graphics.newCanvas(1280, 720)
        love.graphics.setCanvas(canvas)
        love.graphics.clear(0.13, 0.13, 0.13)
        -- what the game draws on every menu page (drawFiles.lua:2555)
        love.graphics.setColor(1, 1, 1, 1)
        love.graphics.draw(titlePic, 500, 10)
        love.graphics.setColor(love.math.colorFromBytes(101, 24, 24))
        love.graphics.line(25, 160, 1255, 160)
        love.graphics.line(25, 675, 1255, 675)
        lobby.draw()
        love.graphics.setCanvas()
        local f = assert(io.open(HERE .. "/" .. name .. ".png", "wb"))
        f:write(canvas:newImageData():encode("png"):getString())
        f:close()
        print("wrote " .. name .. ".png")
    end
    net.seats = { { name = "Host", where = "lobby" }, { name = "Ann", where = "lobby", ready = true }, { name = "Bob", where = "lobby" } }
    net.role, net.mySeat, net.status, net.joinCode = "host", 1, "Hosting", "AB12C"
    shot("lobby_host", lobby.getPage())
    lobby.room = { title = "CO-OP CLASSIC" }
    shot("lobby_room", lobby.getRoomPage())
    lobby.room = nil
    net.role, net.mySeat, net.side = "client", 2, "us"
    shot("lobby_teammate", lobby.getPage())
    love.event.quit()
end
