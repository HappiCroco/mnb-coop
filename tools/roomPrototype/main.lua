-- A clickable mock-up of the Ready Room with the Classic settings on its card (type, map, difficulty), to
-- judge before the mod changes:   lovec tools/roomPrototype   (SHOT=<file.png>: one picture, then quit)
-- The screen is a picture of the real one (tests/screentest: room-host.png, room-teammate.png,
-- git-ignored); the card's lower half and the big button are drawn with the co-op's own coop_ui.lua.
-- T: the teammate's view. Esc: close.
local HERE = love.filesystem.getSource():gsub("[/\\]+$", "")
local MOD = HERE .. "/../.."
local VANILLA = os.getenv("MNB_VANILLA_DIR") or (MOD .. "/../../../game-versions/current")

local function fileData(path)
    local f = assert(io.open(path, "rb"), path)
    local b = f:read("*a")
    f:close()
    return love.filesystem.newFileData(b, path:match("[^/\\]+$"))
end
table.insert(package.loaders, 2, function(name)
    local f = name:match("^includes/") and io.open(VANILLA .. "/" .. name .. ".lua", "rb")
    if not f then return nil end
    local text = f:read("*a")
    f:close()
    return assert(loadstring(text, "@" .. name))
end)

local ui, rooms
local BRIEF = { x = 40, y = 146, w = 300, h = 522 }
local BIG = { x = 352, y = 612, w = 888, h = 56 }
local ROWS = { y = 322, h = 34, step = 42, label = 96 } -- in the card
local SETTINGS = {
    { name = "TYPE", at = 1, { "Defend the middle", "You start around a radar and they come from both sides." },
        { "Hold the left", "The usual Classic: everyone on the left, they come from the right." } },
    { name = "MAP", at = 1, { "Random", "A bit of everything, as Classic always does." },
        { "Open fields", "Long views and little cover." },
        { "Woods", "Trees and bushes everywhere: short views." },
        { "Village", "Houses, ruins and walls to fight over." } },
    { name = "DIFFICULTY", at = 1, { "Normal", "Classic as it is." },
        { "Hard", "A third more enemies, a little tougher and better shots." },
        { "Brutal", "Three quarters more enemies, tougher and better shots." } },
}
local teammate, ready, last = false, false, 1

function love.load()
    local font = function(size) return love.graphics.newFont(fileData(VANILLA .. "/fonts/impact.ttf"), size) end
    daFont, nonoFont, cardFont, bigFont, biggerFont = font(12), font(15), font(18), font(25), font(35)
    ui = assert(loadfile(MOD .. "/coop_ui.lua"))()
    rooms = { host = love.graphics.newImage(fileData(HERE .. "/room-host.png")),
        teammate = love.graphics.newImage(fileData(HERE .. "/room-teammate.png")) }
end

-- the box of setting k; its two arrows are its ends
local function box(k)
    return BRIEF.x + 16 + ROWS.label, BRIEF.y + ROWS.y + (k - 1) * ROWS.step, BRIEF.w - 32 - ROWS.label, ROWS.h
end

local function arrow(x, y, dir, hot)
    ui.color(hot and ui.TEXT or ui.SOFT)
    love.graphics.polygon("fill", x + 5 * dir, y, x - 4 * dir, y - 6, x - 4 * dir, y + 6)
end

function love.draw()
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.draw(teammate and rooms.teammate or rooms.host)
    ui.color(ui.PANEL)
    love.graphics.rectangle("fill", BRIEF.x + 2, BRIEF.y + 310, BRIEF.w - 4, BRIEF.h - 312)
    for k, s in ipairs(SETTINGS) do
        local x, y, w, h = box(k)
        local hot = ui.hovered(x, y, w, h)
        if hot then last = k end
        ui.line(s.name, BRIEF.x + 16, y + (h - ui.font("small"):getHeight()) / 2, ROWS.label - 6, "left", "small", ui.FAINT)
        if teammate then
            ui.line(s[s.at][1], x, y + (h - ui.font("mid"):getHeight()) / 2, w, "left", { "mid", "small" }, ui.TEXT)
        else
            local mx = love.mouse.getX()
            ui.color(hot and ui.RAISED or ui.BG)
            love.graphics.rectangle("fill", x, y, w, h)
            ui.color(ui.LINE)
            love.graphics.rectangle("line", x + 0.5, y + 0.5, w - 1, h - 1)
            arrow(x + 13, y + h / 2, -1, hot and mx < x + w / 2)
            arrow(x + w - 13, y + h / 2, 1, hot and mx >= x + w / 2)
            ui.line(s[s.at][1], x + 22, y + (h - ui.font("mid"):getHeight()) / 2, w - 44, "center", { "mid", "small" }, ui.TEXT)
        end
    end
    ui.para(SETTINGS[last][SETTINGS[last].at][2], BRIEF.x + 16, BRIEF.y + ROWS.y + 3 * ROWS.step + 8, BRIEF.w - 32, "left", "small")
    if teammate then
        ui.button(BIG.x, BIG.y, BIG.w, BIG.h, ready and "READY (click to take it back)" or "READY UP",
            { primary = not ready, size = { "big", "mid" }, color = ready and ui.GREEN or nil })
    else
        ui.button(BIG.x, BIG.y, BIG.w, BIG.h, "START", { primary = true, size = { "big", "mid" } })
    end
    if os.getenv("SHOT") and not shot then
        shot = true
        love.graphics.captureScreenshot(function(img)
            local f = assert(io.open(os.getenv("SHOT"), "wb"))
            f:write(img:encode("png"):getString())
            f:close()
            love.event.quit()
        end)
    end
end

function love.mousepressed(mx, my, button)
    if button ~= 1 and button ~= 2 then return end
    if ui.hovered(BIG.x, BIG.y, BIG.w, BIG.h) and teammate then ready = not ready end
    if teammate then return end
    for k, s in ipairs(SETTINGS) do
        local x, y, w, h = box(k)
        if ui.hovered(x, y, w, h) then s.at = (s.at - 1 + (mx < x + w / 2 and -1 or 1)) % #s + 1 end
    end
end

function love.keypressed(key)
    if key == "escape" then love.event.quit() end
    if key == "t" then teammate = not teammate end
end

if os.getenv("VIEW") == "teammate" then teammate = true end
