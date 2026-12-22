-- =============================================================================
-- THE CAMPAIGN MAP (1.6.0): north-west Europe, 1944, drawn from the coordinates below
-- (longitude, latitude; our own tracing, rough on purpose). No picture files.
--   map.draw(x, y, w, h, view)      land, rivers, towns in a box; view = { lon, lat, span }
--   map.point(x, y, w, h, view, lon, lat) -> screen x, y
-- span = degrees of latitude from top to bottom of the box.
-- =============================================================================
local map = {}

local SQUEEZE = 0.645 -- a degree of longitude against one of latitude, at 50 degrees north

-- where each area of coop_operations.AREAS looks
map.VIEWS = {
    { lon = -0.95, lat = 49.02, span = 1.15 },
    { lon = -4.15, lat = 48.42, span = 1.25 },
    { lon = 6.42, lat = 50.86, span = 0.95 },
    { lon = 6.25, lat = 50.64, span = 1.75 },
    { lon = 9.2, lat = 52.25, span = 4.2 },
}

local CONTINENT = {
    -2.2, 44.5, -1.2, 46.1, -2.1, 46.9, -2.2, 47.27, -2.5, 47.3, -2.9, 47.55, -3.1, 47.5, -3.4, 47.7, -4.0, 47.85, -4.35, 47.8, -4.7, 48.03,
    -4.3, 48.1, -4.55, 48.17, -4.6, 48.28, -4.35, 48.28, -4.22, 48.32, -4.32, 48.36, -4.5, 48.375, -4.77, 48.335, -4.79, 48.42, -4.72, 48.54, -4.55, 48.62,
    -4.3, 48.66, -4.0, 48.72, -3.85, 48.65, -3.58, 48.72, -3.5, 48.83, -3.22, 48.86, -3.05, 48.8, -2.75, 48.52, -2.5, 48.6, -2.3, 48.68, -2.0, 48.65,
    -1.85, 48.7, -1.72, 48.61, -1.5, 48.63, -1.42, 48.67, -1.57, 48.75, -1.6, 48.84, -1.55, 49.0, -1.6, 49.2, -1.72, 49.32, -1.82, 49.39, -1.85, 49.55, -1.94, 49.72,
    -1.8, 49.68, -1.62, 49.65, -1.45, 49.7, -1.27, 49.7, -1.26, 49.6, -1.3, 49.55, -1.21, 49.45, -1.17, 49.38, -1.13, 49.35, -1.05, 49.39, -0.99, 49.395,
    -0.87, 49.395, -0.75, 49.355, -0.6, 49.345, -0.45, 49.335, -0.25, 49.29, -0.1, 49.3, 0.05, 49.36, 0.22, 49.42, 0.1, 49.49, 0.2, 49.71, 0.6, 49.86, 1.08, 49.93,
    1.45, 50.1, 1.55, 50.4, 1.6, 50.87, 1.85, 50.97, 2.4, 51.05, 2.9, 51.23, 3.35, 51.37, 3.7, 51.36, 4.2, 51.36, 3.9, 51.43, 3.5, 51.45,
    3.7, 51.6, 4.0, 51.85, 4.1, 52.0, 4.4, 52.22, 4.55, 52.45, 4.65, 52.75, 4.75, 52.95, 5.05, 52.93, 5.4, 53.17, 6.2, 53.4, 6.85, 53.42, 7.02, 53.3,
    7.2, 53.35, 7.1, 53.55, 7.5, 53.68, 8.0, 53.7, 8.15, 53.52, 8.3, 53.6, 8.5, 53.55, 8.5, 53.7, 8.6, 53.88, 9.0, 53.84, 8.95, 53.95, 8.85, 54.1, 8.85, 54.3, 8.6, 54.35,
    9.0, 54.5, 8.7, 54.9, 8.6, 55.3, 8.1, 55.6, 8.1, 57.0, 16.0, 57.0, 16.0, 44.5,
}

local BRITAIN = {
    -5.7, 50.05, -5.2, 49.96, -5.0, 50.15, -4.65, 50.33, -4.15, 50.35, -3.65, 50.22, -3.5, 50.45, -3.4, 50.62, -2.95, 50.72, -2.45, 50.52, -2.42, 50.63, -1.95, 50.6,
    -1.55, 50.72, -1.1, 50.78, -0.75, 50.73, 0.25, 50.74, 0.6, 50.86, 0.97, 50.91, 1.4, 51.15, 1.42, 51.37, 0.75, 51.47, 0.95, 51.75, 1.3, 51.9, 1.6, 52.2,
    1.75, 52.6, 1.3, 52.93, 0.5, 52.97, 0.2, 52.85, 0.3, 53.2, 0.0, 53.6, -0.2, 55.0, -3.0, 55.0, -3.2, 53.4, -4.4, 53.1, -4.2, 52.4, -5.2, 51.8, -3.2, 51.4, -4.2, 51.2, -5.0, 50.5,
}

-- the Danish sound and the Baltic coast, cut out of the block above (only the Elbe view sees it)
local BALTIC = { 9.9, 54.8, 10.2, 54.35, 10.9, 54.35, 10.9, 53.98, 11.5, 53.98, 12.2, 54.2, 12.9, 54.45, 13.8, 54.1, 14.3, 53.95, 16.0, 54.3, 16.0, 57.0, 10.6, 57.0, 10.4, 55.6 }

local RIVERS = {
    { 3.1, 48.5, 2.35, 48.86, 1.9, 48.95, 1.3, 49.15, 1.1, 49.43, 0.65, 49.45, 0.22, 49.43 },                                       -- Seine
    { -0.89, 48.75, -0.93, 48.84, -1.0, 48.95, -1.09, 49.12, -1.07, 49.22, -1.1, 49.35 },                                           -- Vire
    { -0.5, 48.75, -0.45, 48.95, -0.38, 49.15, -0.25, 49.29 },                                                                      -- Orne
    { -0.6, 49.12, -0.78, 49.22, -0.9, 49.31, -1.08, 49.34 },                                                                       -- Aure
    { -3.6, 48.35, -3.95, 48.4, -4.22, 48.45, -4.3, 48.37 },                                                                        -- Elorn
    { -3.6, 48.25, -3.9, 48.2, -4.1, 48.2, -4.25, 48.3 },                                                                           -- Aulne
    { 7.6, 47.6, 7.8, 48.6, 8.4, 49.0, 8.45, 49.5, 8.27, 50.0, 7.6, 50.35, 7.1, 50.73, 6.97, 50.94, 6.85, 51.1, 6.77, 51.23, 6.7, 51.45, 6.6, 51.66, 6.1, 51.85, 5.5, 51.95, 4.5, 51.9 }, -- Rhine
    { 5.4, 49.15, 5.0, 49.65, 4.8, 49.95, 4.9, 50.25, 4.87, 50.47, 5.25, 50.52, 5.57, 50.63, 5.7, 50.85, 5.8, 51.05, 6.0, 51.2, 6.17, 51.37, 5.95, 51.72, 5.0, 51.75 },             -- Meuse
    { 6.15, 50.5, 6.38, 50.6, 6.48, 50.7, 6.48, 50.8, 6.36, 50.92, 6.27, 51.02, 6.15, 51.08, 5.99, 51.19 },                         -- Roer
    { 6.4, 50.45, 6.75, 50.65, 6.7, 50.9, 6.62, 51.08, 6.75, 51.2 },                                                                -- Erft
    { 5.6, 49.95, 5.9, 49.9, 6.13, 49.87, 6.45, 49.75, 6.65, 49.78, 7.1, 50.05, 7.6, 50.35 },                                       -- Sure, Moselle
    { 5.9, 50.4, 5.75, 50.45, 5.57, 50.6 },                                                                                         -- Ambleve
    { 9.65, 51.42, 9.4, 51.65, 9.35, 51.95, 8.9, 52.25, 9.1, 52.55, 9.1, 52.9, 8.8, 53.08, 8.5, 53.5 },                             -- Weser
    { 13.0, 51.4, 12.3, 51.87, 11.65, 52.13, 12.0, 52.55, 11.85, 52.9, 11.5, 53.05, 11.2, 53.13, 10.6, 53.37, 9.95, 53.55, 9.4, 53.82, 9.0, 53.88 }, -- Elbe
    { 8.3, 51.35, 7.6, 51.42, 7.1, 51.4, 6.72, 51.45 },                                                                             -- Ruhr
}

-- Germany's western border, and the West Wall behind it
local BORDER = { 7.1, 53.3, 7.05, 52.4, 6.7, 52.1, 6.0, 51.83, 6.2, 51.45, 6.07, 51.2, 5.95, 51.04, 6.06, 50.93, 6.02, 50.75, 6.25, 50.6, 6.38, 50.3, 6.13, 50.1,
    6.15, 49.85, 6.5, 49.72, 6.45, 49.47, 7.1, 49.15, 8.2, 48.97 }

-- towns: name, lon, lat, and the widest view (span) that shows them
local TOWNS = {
    { "Caen", -0.36, 49.18, 2 },{ "Carentan", -1.24, 49.3, 2 }, { "Cherbourg", -1.62, 49.63, 2 },
    { "Coutances", -1.45, 49.05, 2 }, { "Avranches", -1.36, 48.7, 2 }, { "Falaise", -0.2, 48.89, 2 }, { "Granville", -1.56, 48.84, 2 }, { "Flers", -0.57, 48.75, 2 },
    { "Morlaix", -3.83, 48.58, 2 }, { "Quimper", -4.1, 48.0, 2 }, { "Landerneau", -4.25, 48.38, 2 }, { "Crozon", -4.49, 48.24, 2 }, { "Carhaix", -3.57, 48.28, 2 },
    { "Cologne", 6.96, 50.93, 5 }, { "Dusseldorf", 6.78, 51.22, 1.8 }, { "Bonn", 7.1, 50.73, 1.8 }, { "Duren", 6.48, 50.8, 1.8 }, { "Maastricht", 5.7, 50.85, 1.8 },
    { "Liege", 5.57, 50.63, 1.8 }, { "Monschau", 6.24, 50.55, 1.8 }, { "Bastogne", 5.72, 50.0, 1.8 },
    { "Malmedy", 6.03, 50.43, 1.8 }, { "Roermond", 5.99, 51.19, 1.8 }, { "Essen", 7.0, 51.45, 5 }, { "Munster", 7.63, 51.96, 5 }, { "Kassel", 9.5, 51.31, 5 },
    { "Hannover", 9.73, 52.37, 5 }, { "Bremen", 8.8, 53.08, 5 }, { "Hamburg", 9.99, 53.55, 5 }, { "Berlin", 13.4, 52.52, 5 }, -- (Magdeburg: a sector since game 1.0)
}

local function flat(points) -- lon, lat -> map units (y down)
    local out = {}
    for i = 1, #points, 2 do out[i], out[i + 1] = points[i] * SQUEEZE, -points[i + 1] end
    return out
end

-- triangles of a shape, made once (love fills only convex polygons)
local shapes = {}
local function shape(points)
    local s = shapes[points]
    if not s then
        local line = flat(points)
        local ok, tris = pcall(love.math.triangulate, line)
        s = { line = line, tris = ok and tris or {} }
        shapes[points] = s
    end
    return s
end
map._shape, map._CONTINENT, map._BRITAIN, map._BALTIC = shape, CONTINENT, BRITAIN, BALTIC

local function scaleOf(h, view) return h / view.span end

function map.point(x, y, w, h, view, lon, lat)
    local k = scaleOf(h, view)
    return x + w / 2 + (lon - view.lon) * SQUEEZE * k, y + h / 2 - (lat - view.lat) * k
end

-- on = true: that spot of the box shows on it
function map.inside(x, y, w, h, px, py) return px > x and px < x + w and py > y and py < y + h end

local SEA, LAND, SHORE = { 0.075, 0.095, 0.11 }, { 0.205, 0.195, 0.17 }, { 0.42, 0.39, 0.32 }
local RIVER, TOWN = { 0.17, 0.26, 0.33 }, { 0.52, 0.49, 0.41 }

-- Draw only inside this box from here on (until the pop). A scissor is in real pixels, whatever
-- the screen is scaled by.
function map.clip(x, y, w, h)
    local x1, y1 = love.graphics.transformPoint(x, y)
    local x2, y2 = love.graphics.transformPoint(x + w, y + h)
    love.graphics.intersectScissor(math.floor(x1), math.floor(y1), math.ceil(x2 - x1), math.ceil(y2 - y1))
end

local function fill(s, color)
    love.graphics.setColor(color)
    for _, t in ipairs(s.tris) do love.graphics.polygon("fill", t) end
end

function map.draw(x, y, w, h, view, font)
    local g = love.graphics
    local k = scaleOf(h, view)
    g.push("all")
    map.clip(x, y, w, h)
    g.setColor(SEA)
    g.rectangle("fill", x, y, w, h)
    g.push()
    g.translate(x + w / 2 - view.lon * SQUEEZE * k, y + h / 2 + view.lat * k)
    g.scale(k)
    g.setLineJoin("bevel")
    g.setLineStyle("smooth")
    for _, points in ipairs({ CONTINENT, BRITAIN }) do fill(shape(points), LAND) end
    fill(shape(BALTIC), SEA)
    g.setColor(SHORE)
    g.setLineWidth(2 / k)
    for _, points in ipairs({ CONTINENT, BRITAIN, BALTIC }) do g.polygon("line", shape(points).line) end
    g.setColor(RIVER)
    g.setLineWidth(3 / k)
    for _, r in ipairs(RIVERS) do g.line(shape(r).line) end
    -- the border, dashed
    g.setColor(0.4, 0.13, 0.11, 0.8)
    g.setLineWidth(2 / k)
    local b = shape(BORDER).line
    local dash = 9 / k
    for i = 1, #b - 3, 2 do
        local x1, y1, x2, y2 = b[i], b[i + 1], b[i + 2], b[i + 3]
        local d = math.sqrt((x2 - x1) ^ 2 + (y2 - y1) ^ 2)
        for at = 0, d, dash * 2 do
            local a, c = at / d, math.min(d, at + dash) / d
            g.line(x1 + (x2 - x1) * a, y1 + (y2 - y1) * a, x1 + (x2 - x1) * c, y1 + (y2 - y1) * c)
        end
    end
    g.pop()
    -- latitude and longitude lines, faint
    g.setLineWidth(1)
    g.setColor(1, 1, 1, 0.035)
    local step = view.span > 3 and 1 or 0.25
    for lat = math.floor((view.lat - view.span) / step) * step, view.lat + view.span, step do
        local _, py = map.point(x, y, w, h, view, view.lon, lat)
        g.line(x, py, x + w, py)
    end
    for lon = math.floor((view.lon - view.span * 2) / step) * step, view.lon + view.span * 2, step do
        local px = map.point(x, y, w, h, view, lon, view.lat)
        g.line(px, y, px, y + h)
    end
    if font then
        g.setFont(font)
        for _, t in ipairs(TOWNS) do
            if view.span <= t[4] and (t[4] < 5 or view.span > 1.4) then
                local px, py = map.point(x, y, w, h, view, t[2], t[3])
                g.setColor(TOWN)
                g.rectangle("fill", px - 2, py - 2, 4, 4)
                g.print(t[1], px + 6, py - font:getHeight() / 2)
            end
        end
    end
    g.pop()
end

return map
