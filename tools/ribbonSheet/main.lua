-- All co-op ribbons on one sheet, 4x, with their names, to look at them:
--   D:/Programming/LOVE/lovec.exe tools/ribbonSheet
-- Writes previews/ribbons.png.
local HERE = love.filesystem.getSource():gsub("[/\\]+$", "")
local MOD = HERE .. "/../.."

local function image(path)
    local f = assert(io.open(path, "rb"))
    local bytes = f:read("*a")
    f:close()
    return love.graphics.newImage(love.filesystem.newFileData(bytes, path:match("[^/]+$")))
end

function love.load()
    local ribbons = assert(loadfile(MOD .. "/coop_ribbons.lua"))()
    local S, ROW = 4, 28 * 4 + 16
    local canvas = love.graphics.newCanvas(900, #ribbons.list * ROW + 16)
    love.graphics.setCanvas(canvas)
    love.graphics.clear(0.1, 0.1, 0.1)
    love.graphics.setDefaultFilter("nearest", "nearest")
    local font = love.graphics.newFont(16)
    love.graphics.setFont(font)
    for k, def in ipairs(ribbons.list) do
        local y = 8 + (k - 1) * ROW
        love.graphics.setColor(1, 1, 1)
        local ok, img = pcall(image, MOD .. "/sprites/" .. def.image)
        if ok then
            img:setFilter("nearest", "nearest")
            love.graphics.draw(img, 8, y, 0, S, S)
        end
        love.graphics.print(def.id .. "  " .. def.name, 330, y + 8)
        love.graphics.setColor(0.75, 0.75, 0.75)
        love.graphics.printf((def.desc or ""):gsub(" \n ", " "), 330, y + 34, 560)
    end
    love.graphics.setCanvas()
    os.execute('mkdir "' .. (MOD .. "/previews"):gsub("/", "\\") .. '" 2>nul')
    local out = assert(io.open(MOD .. "/previews/ribbons.png", "wb"))
    out:write(canvas:newImageData():encode("png"):getString())
    out:close()
    print("wrote previews/ribbons.png")
    love.event.quit()
end
