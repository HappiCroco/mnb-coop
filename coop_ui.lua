-- =============================================================================
-- CO-OP SCREENS: ONE LOOK (1.6.0)
-- What every co-op screen is built from: colours, text, buttons, panels, the header with
-- the party and the tabs, and the tooltip. coop_lobby.lua has the screens themselves.
-- The game's Impact fonts and dark red stay, so it still reads as Mud and Blood; the layout is
-- ours. 1280x720, like all of the game's menus.
-- =============================================================================
local ui = {}

ui.BG = { 0.063, 0.059, 0.055 }
ui.HEADER = { 0.09, 0.083, 0.076 }
ui.PANEL = { 0.128, 0.118, 0.108 }
ui.RAISED = { 0.185, 0.17, 0.155 }
ui.LINE = { 0.29, 0.265, 0.24 }
ui.TEXT = { 0.91, 0.885, 0.83 }
ui.SOFT = { 0.66, 0.63, 0.575 }
ui.FAINT = { 0.43, 0.405, 0.37 }
ui.RED = { 0.49, 0.11, 0.095 }
ui.HOT = { 0.74, 0.19, 0.15 }
ui.GREEN = { 0.52, 0.66, 0.33 }
ui.GOLD = { 0.83, 0.66, 0.31 }

ui.HEADER_H = 130 -- the header ends here; screens start at TOP
ui.TOP = 146
ui.BOTTOM = 668

-- The game's fonts (main.lua:49-57), smaller ones standing in for any that is missing.
function ui.font(size)
    local f = size == "tiny" and daFont or size == "small" and nonoFont or size == "mid" and cardFont or size == "big" and bigFont
        or size == "title" and biggerFont
    return f or nonoFont or love.graphics.getFont()
end

function ui.color(c, a) love.graphics.setColor(c[1], c[2], c[3], a or 1) end

function ui.hovered(x, y, w, h)
    local mx, my = love.mouse.getPosition()
    return mx > x and mx < x + w and my > y and my < y + h
end

-- The text cut to width w with dots, if it must be.
function ui.cut(text, font, w)
    text = tostring(text)
    if font:getWidth(text) <= w then return text end
    while #text > 1 and font:getWidth(text .. "...") > w do
        text = text:sub(1, -2)
        while #text > 1 and text:byte(-1) >= 128 and text:byte(-1) < 192 do text = text:sub(1, -2) end -- (whole UTF-8 letters)
        if text:byte(-1) >= 192 then text = text:sub(1, -2) end
    end
    return text .. "..."
end

-- One line; the first of `sizes` that fits w is used, the last one is cut.
function ui.line(text, x, y, w, align, sizes, color, alpha)
    if type(sizes) == "string" then sizes = { sizes } end
    local font
    for _, size in ipairs(sizes) do
        font = ui.font(size)
        if font:getWidth(tostring(text)) <= w then break end
    end
    local top = ui.font(sizes[1])
    text = ui.cut(text, font, w)
    y = y + math.floor((top:getHeight() - font:getHeight()) / 2)
    love.graphics.setFont(font)
    love.graphics.setColor(0, 0, 0, 0.75 * (alpha or 1))
    love.graphics.printf(text, math.floor(x) + 1, math.floor(y) + 1, w + 2, align or "left")
    ui.color(color or ui.TEXT, alpha)
    love.graphics.printf(text, math.floor(x), math.floor(y), w + 2, align or "left")
end

-- Wrapped text. Returns its height.
function ui.para(text, x, y, w, align, size, color)
    local font = ui.font(size)
    love.graphics.setFont(font)
    ui.color(color or ui.SOFT)
    love.graphics.printf(text, math.floor(x), math.floor(y), w, align or "left")
    local _, lines = font:getWrap(text, w)
    return #lines * font:getHeight()
end

function ui.panel(x, y, w, h, color)
    ui.color(color or ui.PANEL)
    love.graphics.rectangle("fill", x, y, w, h)
    ui.color(ui.LINE)
    love.graphics.setLineWidth(1)
    love.graphics.rectangle("line", x + 0.5, y + 0.5, w - 1, h - 1)
end

-- A small heading over a thin line.
function ui.heading(text, x, y, w)
    ui.line(text, x, y, w, "left", "small", ui.SOFT)
    ui.color(ui.LINE)
    love.graphics.rectangle("fill", x, y + ui.font("small"):getHeight() + 2, w, 1)
end

-- o: primary (the screen's one red button), on (picked), off (can't be clicked), size, color
function ui.button(x, y, w, h, label, o)
    o = o or {}
    local hot = not o.off and ui.hovered(x, y, w, h)
    local fill = (o.primary and not o.off) and (hot and ui.HOT or ui.RED) or (o.on and ui.RED) or (hot and ui.LINE) or ui.RAISED
    ui.color(fill, o.off and 0.45 or 1)
    love.graphics.rectangle("fill", x, y, w, h)
    love.graphics.setLineWidth(1)
    ui.color((hot or o.on) and ui.HOT or ui.LINE, o.off and 0.5 or 1)
    love.graphics.rectangle("line", x + 0.5, y + 0.5, w - 1, h - 1)
    local sizes = o.size or { "mid", "small", "tiny" }
    local font = ui.font(type(sizes) == "table" and sizes[1] or sizes)
    ui.line(label, x + 6, y + (h - font:getHeight()) / 2, w - 12, "center", sizes, o.off and ui.FAINT or o.color or ui.TEXT)
    return hot
end

-- An image filling a box, cropped (the middle of it, or `at` = 0 top .. 1 bottom), tinted.
function ui.picture(img, x, y, w, h, color, alpha, at)
    ui.color({ 0.03, 0.03, 0.03 })
    love.graphics.rectangle("fill", x, y, w, h)
    if img then
        local iw, ih = img:getDimensions()
        local s = math.max(w / iw, h / ih)
        -- (only the part that shows is drawn)
        local qw, qh = w / s, h / s
        local quad = love.graphics.newQuad((iw - qw) / 2, (ih - qh) * (at or 0.5), qw, qh, iw, ih)
        ui.color(color or ui.HOT, alpha)
        love.graphics.draw(img, quad, x, y, 0, s, s)
    end
    ui.color(ui.LINE)
    love.graphics.setLineWidth(1)
    love.graphics.rectangle("line", x + 0.5, y + 0.5, w - 1, h - 1)
end

-- An icon centred in a box, kept in shape.
function ui.icon(img, x, y, w, h, color, alpha)
    if not img then return end
    local iw, ih = img:getDimensions()
    local s = math.min(w / iw, h / ih)
    ui.color(color or { 1, 1, 1 }, alpha)
    love.graphics.draw(img, x + w / 2, y + h / 2, 0, s, s, iw / 2, ih / 2)
end

-- filled out of total, as small blocks
function ui.pips(x, y, filled, total, color, size)
    size = size or 9
    for k = 1, total do
        ui.color(k <= filled and (color or ui.GOLD) or ui.RAISED)
        love.graphics.rectangle("fill", x + (k - 1) * (size + 4), y, size, size)
        ui.color(ui.LINE)
        love.graphics.rectangle("line", x + (k - 1) * (size + 4) + 0.5, y + 0.5, size - 1, size - 1)
    end
end

-- The game draws a tooltip as bare text that runs off the right edge; on our screens it
-- gets a box that stays on screen.
function ui.tooltip(text)
    local font = ui.font("small")
    local w = 0
    for l in (text .. "\n"):gmatch("([^\n]*)\n") do w = math.max(w, font:getWidth(l)) end
    w = math.min(w, 440)
    local _, lines = font:getWrap(text, w)
    local h = #lines * font:getHeight()
    local mx, my = love.mouse.getPosition()
    local x, y = mx + 18, my + 16
    if x + w + 18 > 1276 then x = mx - w - 30 end
    if y + h + 14 > 716 then y = my - h - 20 end
    x, y = math.max(4, x), math.max(4, y)
    love.graphics.setColor(0.03, 0.028, 0.025, 0.96)
    love.graphics.rectangle("fill", x, y, w + 18, h + 12)
    ui.color(ui.LINE)
    love.graphics.setLineWidth(1)
    love.graphics.rectangle("line", x + 0.5, y + 0.5, w + 17, h + 11)
    love.graphics.setFont(font)
    ui.color(ui.TEXT)
    love.graphics.printf(text, math.floor(x + 9), math.floor(y + 6), w + 2, "left")
end

return ui
