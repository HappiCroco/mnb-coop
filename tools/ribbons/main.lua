-- Co-op ribbon art generator. Renders each ribbon recipe to sprites/coop_rib<id>.png.
--   D:/Programming/LOVE/lovec.exe tools/ribbons [output dir]
-- (output dir defaults to the repo's sprites/ folder). Our own designs, in the game's ribbon style,
-- measured from its ribbons (2026-12-19, owner: "use the existing ribbons as reference"):
--   * 75x28; the stripes mostly run up and down; each stripe is rounded (lighter down its middle) and
--     the whole ribbon is lit in the middle, darker at the top, the bottom and the ends;
--   * smooth colour, no cloth texture; crisp edges between stripes;
--   * stars are big (a centre star about the ribbon's height, side stars two thirds of it), filled
--     with a metal gradient lit from the upper left (gold, silver, bronze), with a thin dark outline;
--   * other marks are medallions and diamonds: metal, dark rim, the same light.
-- Drawn at S times the size, then every SxS block averaged into one pixel (smooth edges).
local W, H, S = 75, 28, 4

local OUT = arg and arg[2]
if not OUT or OUT == "" then OUT = love.filesystem.getSource() .. "/../../sprites" end
OUT = OUT:gsub("\\", "/"):gsub("/+$", "") .. "/"

local function rgb(h) return { tonumber(h:sub(1, 2), 16) / 255, tonumber(h:sub(3, 4), 16) / 255, tonumber(h:sub(5, 6), 16) / 255 } end
local function mix(a, b, t) return { a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t } end
local function scale(c, k) return { c[1] * k, c[2] * k, c[3] * k } end

-- metals: highlight, body, shadow, outline
local METAL = {
  gold = { rgb("fbf26a"), rgb("f0d238"), rgb("c47e1c"), rgb("5c3a0a") },
  silver = { rgb("ffffff"), rgb("d6d8dc"), rgb("74787e"), rgb("34363a") },
  bronze = { rgb("eab26a"), rgb("b06c2a"), rgb("6a3a12"), rgb("3a2008") },
}

-- a metal colour at t (0 the lit spot, 1 the far edge)
local function metalAt(m, t)
  t = math.max(0, math.min(1, t))
  if t < 0.35 then return mix(m[1], m[2], t / 0.35) end
  return mix(m[2], m[3], (t - 0.35) / 0.65)
end

-- ---------------------------------------------------------------- shapes (final-pixel units)
local function starPoints(cx, cy, R)
  local pts = {}
  for k = 0, 9 do
    local a = -math.pi / 2 + k * math.pi / 5
    local r = (k % 2 == 0) and R or R * 0.42
    pts[#pts + 1] = { cx + math.cos(a) * r, cy + math.sin(a) * r }
  end
  return pts
end

local function inPoly(pts, x, y)
  local inside, j = false, #pts
  for i = 1, #pts do
    local xi, yi, xj, yj = pts[i][1], pts[i][2], pts[j][1], pts[j][2]
    if (yi > y) ~= (yj > y) and x < (xj - xi) * (y - yi) / (yj - yi) + xi then inside = not inside end
    j = i
  end
  return inside
end

local function edgeDist(pts, x, y)
  local best, j = 1e9, #pts
  for i = 1, #pts do
    local ax, ay, bx, by = pts[j][1], pts[j][2], pts[i][1], pts[i][2]
    local dx, dy = bx - ax, by - ay
    local t = math.max(0, math.min(1, ((x - ax) * dx + (y - ay) * dy) / (dx * dx + dy * dy)))
    local ex, ey = ax + dx * t - x, ay + dy * t - y
    best = math.min(best, math.sqrt(ex * ex + ey * ey))
    j = i
  end
  return best
end

-- an emblem: a function (u, v) -> colour or nil
local function star(cx, cy, R, metal)
  local m, pts = METAL[metal], starPoints(cx, cy, R)
  local lx, ly = cx - R * 0.18, cy - R * 0.28 -- (lit from the upper left)
  return function(u, v)
    if not inPoly(pts, u, v) then return nil end
    if edgeDist(pts, u, v) < 0.6 then return m[4] end
    return metalAt(m, math.sqrt((u - lx) ^ 2 + (v - ly) ^ 2) / (R * 1.15))
  end
end

-- a round medallion; glyph(u, v) -> true where its dark mark is
local function medal(cx, cy, R, metal, glyph)
  local m = METAL[metal]
  local lx, ly = cx - R * 0.25, cy - R * 0.3
  return function(u, v)
    local d = math.sqrt((u - cx) ^ 2 + (v - cy) ^ 2)
    if d > R then return nil end
    if d > R - 1.3 then return m[4] end
    if glyph and glyph(u - cx, v - cy) then return scale(m[4], 1.4) end
    return metalAt(m, math.sqrt((u - lx) ^ 2 + (v - ly) ^ 2) / (R * 1.2))
  end
end

local function diamond(cx, cy, R, metal)
  local m = METAL[metal]
  local lx, ly = cx - R * 0.2, cy - R * 0.3
  return function(u, v)
    local d = math.abs(u - cx) + math.abs(v - cy)
    if d > R then return nil end
    if d > R - 2.0 then return scale(m[4], 0.6) end
    return metalAt(m, math.sqrt((u - lx) ^ 2 + (v - ly) ^ 2) / (R * 0.95))
  end
end

-- ---------------------------------------------------------------- the ribbon
-- spec.bands: { size, colour[, glow] } left to right (spec.across: top to bottom), adding up to the
-- width (height). glow: the stripe has a bright spot in its middle, as some of the game's do.
-- spec.marks: emblems, drawn in order over the stripes.
local function ribbon(id, name, spec)
  local across = spec.across
  local span = across and H or W
  local bands, at = {}, 0
  for _, b in ipairs(spec.bands) do
    bands[#bands + 1] = { from = at, to = at + b[1], c = rgb(b[2]), glow = b[3] }
    at = at + b[1]
  end
  local k = span / at -- (sizes may add up to a little more or less: stretched to fit)
  for _, b in ipairs(bands) do b.from, b.to = b.from * k, b.to * k end

  local function shade(u, v)
    local p = across and v or u
    local band = bands[#bands]
    for _, b in ipairs(bands) do if p < b.to then band = b break end end
    local c = band.c
    -- the stripe is rounded: lighter down its middle
    local t = (p - band.from) / math.max(0.001, band.to - band.from)
    local round = 0.86 + 0.14 * math.sin(math.pi * t)
    -- the ribbon is lit in the middle, like a spotlight: its ends and corners fall off nearly to black
    local dx, dy = (u - W / 2) / (W / 2), (v - H / 2) / (H / 2)
    local light = 1.15 - 0.62 * (0.75 * dx * dx + 0.55 * dy * dy)
    if across then light = 1.15 - 0.62 * (0.95 * dx * dx + 0.3 * dy * dy) end
    local glow = 0
    if band.glow then
      local mid = (band.from + band.to) / 2
      local gx, gy = across and (u - W / 2) / 18 or (u - mid) / 7, across and (v - mid) / 5 or (v - H / 2) / 9
      glow = 0.45 * math.max(0, 1 - math.sqrt(gx * gx + gy * gy))
    end
    return scale(c, round * light + glow)
  end

  local d = love.image.newImageData(W, H)
  for y = 0, H - 1 do
    for x = 0, W - 1 do
      local r, g, b = 0, 0, 0
      for sy = 0, S - 1 do
        for sx = 0, S - 1 do
          local u, v = x + (sx + 0.5) / S, y + (sy + 0.5) / S
          local c
          for i = #(spec.marks or {}), 1, -1 do
            c = spec.marks[i](u, v)
            if c then break end
          end
          c = c or shade(u, v)
          r, g, b = r + c[1], g + c[2], b + c[3]
        end
      end
      local n = S * S
      d:setPixel(x, y, math.min(1, r / n), math.min(1, g / n), math.min(1, b / n), 1)
    end
  end
  local file = "coop_rib" .. id .. ".png"
  local f = assert(io.open(OUT .. file, "wb"))
  f:write(d:encode("png"):getString())
  f:close()
  print("wrote " .. OUT .. file .. " (" .. name .. ")")
end

os.execute('mkdir "' .. OUT:gsub("/", "\\") .. '" 2>nul')

local MID = W / 2
local BIG, SMALL = 13, 8.5 -- star sizes: the middle one (nearly the ribbon's height), the side ones

-- ---------------------------------------------------------------- 1.0's
-- 201 Two-Front War: red on one side, blue on the other, a cream line between, a silver star on each front
ribbon(201, "Two-Front War", { bands = { { 3, "1e1e22" }, { 32, "a82828" }, { 5, "eee4c4" }, { 32, "2a52a8" }, { 3, "1e1e22" } },
  marks = { star(19, 14, SMALL + 1, "silver"), star(56, 14, SMALL + 1, "silver") } })

-- 202 Hold the Line: dark green, two gold stripes, a gold medallion with a radar sweep
ribbon(202, "Hold the Line", { bands = { { 14, "2c4a2c" }, { 7, "c89a2a", true }, { 33, "2c4a2c" }, { 7, "c89a2a", true }, { 14, "2c4a2c" } },
  marks = { medal(MID, 14, 10, "gold", function(x, y)
    local d = math.sqrt(x * x + y * y)
    return math.abs(d - 5.5) < 0.55 or (x > 0 and y < 0 and math.abs(x + y * 1.0) < 0.6 and d < 7.5) or d < 1.1
  end) } })

-- 203 Brothers in Arms: the three seat colours side by side on olive
ribbon(203, "Brothers in Arms", { bands = { { 12, "5a6430" }, { 2, "161616" }, { 15, "b23232", true }, { 2, "161616" }, { 13, "2e5ab2", true },
  { 2, "161616" }, { 15, "3e8e30", true }, { 2, "161616" }, { 12, "5a6430" } } })

-- ---------------------------------------------------------------- the co-op campaign's (1.7.0, plans/front-line.md topic 8)
-- the difficulty tiers: one family (olive and red), a star more and a better metal each step

-- 204 Front Line Service: olive, a white stripe between two thin reds in the middle
ribbon(204, "Front Line Service", { bands = { { 28, "5c6432" }, { 4, "9a1e1e" }, { 11, "f0ece0" }, { 4, "9a1e1e" }, { 28, "5c6432" } } })

-- 205 Assault Ribbon: olive, two red stripes, a bronze star
ribbon(205, "Assault Ribbon", { bands = { { 14, "5c6432" }, { 9, "9a1e1e", true }, { 29, "5c6432" }, { 9, "9a1e1e", true }, { 14, "5c6432" } },
  marks = { star(MID, 14, BIG, "bronze") } })

-- 206 Breakthrough Ribbon: red, two gold stripes, two silver stars
ribbon(206, "Breakthrough Ribbon", { bands = { { 6, "4a5228" }, { 11, "8e1c1c" }, { 8, "c8962a", true }, { 25, "8e1c1c" }, { 8, "c8962a", true }, { 11, "8e1c1c" }, { 6, "4a5228" } },
  marks = { star(MID - 9, 14, SMALL + 1, "silver"), star(MID + 9, 14, SMALL + 1, "silver") } })

-- 207 Iron Line: steel and black, a red middle, three gold stars
ribbon(207, "Iron Line", { bands = { { 14, "6e747a" }, { 4, "141416" }, { 13, "2c2e32" }, { 13, "9a1e1e", true }, { 13, "2c2e32" }, { 4, "141416" }, { 14, "6e747a" } },
  marks = { star(13, 14, SMALL, "gold"), star(MID, 14, BIG, "gold"), star(W - 13, 14, SMALL, "gold") } })

-- 208 Pocket Survivor: earth brown, cream edges, a silver medallion with a ring (the pocket) and its middle
ribbon(208, "Pocket Survivor", { bands = { { 6, "efe6cc" }, { 63, "6a4626" }, { 6, "efe6cc" } },
  marks = { medal(MID, 14, 10.5, "silver", function(x, y)
    local d = math.sqrt(x * x + y * y)
    local a = math.atan2(y, x)
    return (math.abs(d - 5.6) < 0.7 and (a % (math.pi / 3)) > 0.3) or d < 1.6
  end) } })

-- 209 Relief Column: blue, white, a red middle, a gold star over it
ribbon(209, "Relief Column", { bands = { { 16, "26468e" }, { 9, "f0ece0" }, { 25, "9a1e1e", true }, { 9, "f0ece0" }, { 16, "26468e" } },
  marks = { star(MID, 14, BIG, "gold") } })

-- 210 Ten Days Ahead: bands across, red and gold, a gold medallion with a ten (X)
ribbon(210, "Ten Days Ahead", { across = true, bands = { { 4, "2a1414" }, { 5, "a82828" }, { 4, "d8a830", true }, { 2, "2a1414" }, { 4, "d8a830", true }, { 5, "a82828" }, { 4, "2a1414" } },
  marks = { medal(MID, 14, 11, "gold", function(x, y)
    return math.abs(x) <= 4.6 and math.abs(y) <= 5.6 and (math.abs(x - y * 0.82) < 0.95 or math.abs(x + y * 0.82) < 0.95)
  end) } })

-- 211 Pathfinder: teal, cream edges, gold stripes, a gold diamond (the way on)
ribbon(211, "Pathfinder", { bands = { { 6, "efe6cc" }, { 15, "2a5c5e" }, { 6, "c8962a", true }, { 21, "2a5c5e" }, { 6, "c8962a", true }, { 15, "2a5c5e" }, { 6, "efe6cc" } },
  marks = { diamond(MID, 14, 11, "gold") } })

love.event.quit()
