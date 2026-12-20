-- =============================================================================
-- CO-OP RIBBONS
-- Ribbons of our own, numbered from 201 (the game's go to 111, plus 998/999). They are
-- ordinary game ribbons: a number in player.ribs, a picture _G["rib<id>"], a name
-- _G["ribName_<id>"] and a text _G["ribDesc_<id>"]. So the game's own ribbon screen
-- (drawFiles.lua:2937, draws every owned ribbon in the order earned, 72 slots), the tooltip
-- (urb_engine.lua:8170), hasRib and announceRibbon work with them without changes.
--
-- They can only be earned inside co-op play: the co-op campaign, or a co-op Classic defense
-- battle (nothing co-op lands on a solo run). The pictures are drawn by
-- tools/ribbons/main.lua into sprites/coop_rib<id>.png and read here from the mod's folder
-- with io.open (love.graphics.newImage only reaches the game's own files).
-- =============================================================================
local ribbons = {}

ribbons.W, ribbons.H = 75, 28 -- the game's ribbon size
ribbons.list = {}
ribbons.byId = {}

-- the mod's folder: <game>/Mods/mnb_coop (tests set ribbons.dir)
function ribbons.modDir()
    if ribbons.dir then return ribbons.dir end
    local base = love and love.filesystem and love.filesystem.getSourceBaseDirectory and love.filesystem.getSourceBaseDirectory()
    if not base then return nil end
    return base .. "/Mods/mnb_coop"
end

-- Where co-op counts: the co-op campaign, or a co-op Classic defense battle.
function ribbons.inCoop()
    local c = rawget(_G, "mnbCoop")
    if type(c) ~= "table" then return false end
    if type(c.campaign) == "table" and c.campaign.active then return true end
    if type(c.defense) == "table" and c.defense.on then return true end
    return false
end

-- the profile's own counters for co-op ribbons: player.coopStats (a plain table of numbers)
function ribbons.stats()
    if type(player) ~= "table" then return {} end
    if type(player.coopStats) ~= "table" then player.coopStats = {} end
    return player.coopStats
end

function ribbons.addStat(name, n)
    local s = ribbons.stats()
    s[name] = (tonumber(s[name]) or 0) + (n or 1)
    return s[name]
end

function ribbons.stat(name)
    return tonumber(ribbons.stats()[name]) or 0
end

local function hasIt(id)
    if type(hasRib) == "function" then return hasRib(id) end
    for _, n in ipairs(player.ribs or {}) do if n == id then return true end end
    return false
end

-- The wave counters only count in a defense battle (the campaign has no waves).
local function inDefense()
    local c = rawget(_G, "mnbCoop")
    return type(c) == "table" and type(c.defense) == "table" and c.defense.on == true
        and type(player) == "table" and player.gameType == 1
end

-- ---------------------------------------------------------------- the registry
-- def: { id, name, desc, image, check = function() -> true when earned }
function ribbons.register(def)
    ribbons.list[#ribbons.list + 1] = def
    ribbons.byId[def.id] = def
    _G["ribName_" .. def.id] = def.name
    _G["ribDesc_" .. def.id] = def.desc
end

ribbons.register({
    id = 201, name = "Two-Front War", image = "coop_rib201.png",
    desc = "Survive 100 waves in a co-op Classic defense, \n +2 to the TP cap",
    check = function() return inDefense() and (tonumber(player.currentWave) or 0) >= 100 end,
})

ribbons.register({
    id = 202, name = "Hold the Line", image = "coop_rib202.png",
    -- TODO: the effect (two free riflemen guarding the radar at the start of a defense) is not built yet
    desc = "Reach wave 50 in a co-op defense with no German \n reaching the radar. Two free riflemen guard the radar at the start",
    check = function()
        return inDefense() and (tonumber(player.currentWave) or 0) >= 50 and (tonumber(player.mnb2Miss) or 0) == 0
    end,
})

ribbons.register({
    id = 203, name = "Brothers in Arms", image = "coop_rib203.png",
    -- TODO: nothing counts "revives" yet; when the revive hook exists it calls ribbons.addStat("revives")
    desc = "Revive 25 of a teammate's soldiers",
    check = function() return ribbons.stat("revives") >= 25 end,
})

-- ---------------------------------------------------------------- the co-op campaign's (1.7.0)
-- plans/front-line.md topic 8: the bonus grows with how hard a ribbon is to get; the easy end is
-- honour only. Earned by what happens in the war (coop_campaign.lua calls ribbons.missionWon,
-- ribbons.giveOn), on each player's own profile; the bonuses go to that player's own soldiers.
local never = function() return false end

-- Difficulty points: every mission won, by its difficulty. A war is 34 missions, so the tiers sit
-- at a war's worth of EASY, NORMAL, HARD and BRUTAL.
ribbons.POINTS = { 1, 2, 3, 4, 5 }
ribbons.TIERS = { { 204, 34 }, { 205, 68 }, { 206, 102 }, { 207, 136 } }
-- XP for your soldiers in co-op campaign battles: the best tier's, and Ten Days Ahead's on top
ribbons.XP = { [205] = 0.05, [206] = 0.10, [207] = 0.15 }
ribbons.AHEAD_XP = 0.05

ribbons.register({ id = 204, name = "Front Line Service", image = "coop_rib204.png", check = never,
    desc = "34 points of co-op campaign wins \n (EASY 1, NORMAL 2, HARD 3, BRUTAL 4, MASTER 5)" })
ribbons.register({ id = 205, name = "Assault Ribbon", image = "coop_rib205.png", check = never,
    desc = "68 points of co-op campaign wins, \n +5% XP for your soldiers in co-op battles" })
ribbons.register({ id = 206, name = "Breakthrough Ribbon", image = "coop_rib206.png", check = never,
    desc = "102 points of co-op campaign wins, \n +10% XP for your soldiers in co-op battles" })
ribbons.register({ id = 207, name = "Iron Line", image = "coop_rib207.png", check = never,
    desc = "136 points of co-op campaign wins, \n +15% XP for your soldiers in co-op battles" })
ribbons.register({ id = 208, name = "Pocket Survivor", image = "coop_rib208.png", check = never,
    desc = "Win a Hold in your own war, \n your soldiers get one more veterancy save in co-op battles" })
ribbons.register({ id = 209, name = "Relief Column", image = "coop_rib209.png", check = never,
    desc = "Fight in a teammate's Hold and win it, \n your soldiers get half again the assist XP" })
ribbons.register({ id = 210, name = "Ten Days Ahead", image = "coop_rib210.png", check = never,
    desc = "Take your war 10 days ahead of schedule, \n +5% XP for your soldiers in co-op battles" })
ribbons.register({ id = 211, name = "Pathfinder", image = "coop_rib211.png", check = never,
    desc = "Pull teammates forward 5 times: \n win in your war with them while theirs is behind" })

local function hasOn(p, id)
    for _, n in ipairs(type(p) == "table" and type(p.ribs) == "table" and p.ribs or {}) do if n == id then return true end end
    return false
end
ribbons.hasOn = hasOn

-- ribbon `id` on profile p (not always the one playing: a teammate's own save), once
function ribbons.giveOn(p, id)
    if type(p) ~= "table" or not ribbons.byId[id] or hasOn(p, id) then return false end
    local saved = player
    player = p
    local ok, got = pcall(ribbons.award, id)
    player = saved
    return ok and got
end

-- a counter in p.coopStats, n added
function ribbons.statOn(p, name, n)
    if type(p.coopStats) ~= "table" then p.coopStats = {} end
    p.coopStats[name] = (tonumber(p.coopStats[name]) or 0) + (n or 0)
    return p.coopStats[name]
end

-- a co-op campaign mission won on difficulty d, on profile p: its points, and the tiers they reach
function ribbons.missionWon(p, d)
    local pts = ribbons.statOn(p, "diffPoints", ribbons.POINTS[tonumber(d) or 0] or 0)
    for _, t in ipairs(ribbons.TIERS) do
        if pts >= t[2] then ribbons.giveOn(p, t[1]) end
    end
    return pts
end

-- what a player's ribbons (a list of ids) add to his soldiers' XP
function ribbons.xpBonus(ribs)
    local best, has = 0, {}
    for _, id in ipairs(type(ribs) == "table" and ribs or {}) do has[id] = true end
    for id, x in pairs(ribbons.XP) do if has[id] and x > best then best = x end end
    return best + (has[210] and ribbons.AHEAD_XP or 0)
end

function ribbons.listHas(ribs, id)
    for _, n in ipairs(type(ribs) == "table" and ribs or {}) do if n == id then return true end end
    return false
end

-- ---------------------------------------------------------------- pictures
local function readFile(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

-- the ribbon's Image: the mod's png, or a plain flat colour when the file is missing
-- (the game draws _G["rib<id>"] without checking, so it must never be nil)
function ribbons.loadImage(def)
    local dir = ribbons.modDir()
    local bytes = dir and readFile(dir .. "/sprites/" .. def.image)
    if bytes then
        local ok, img = pcall(function()
            return love.graphics.newImage(love.filesystem.newFileData(bytes, def.image))
        end)
        if ok and img then return img end
    end
    local d = love.image.newImageData(ribbons.W, ribbons.H)
    d:mapPixel(function() return 0.35, 0.4, 0.3, 1 end)
    return love.graphics.newImage(d)
end

function ribbons.loadImages()
    for _, def in ipairs(ribbons.list) do
        if rawget(_G, "rib" .. def.id) == nil then
            local ok, img = pcall(ribbons.loadImage, def)
            if ok then _G["rib" .. def.id] = img else print("[mnb_coop] ribbon " .. def.id .. " picture: " .. tostring(img)) end
        end
    end
end

-- ---------------------------------------------------------------- awarding
function ribbons.award(id)
    if type(player) ~= "table" then return false end
    if type(player.ribs) ~= "table" then player.ribs = {} end
    if hasIt(id) then return false end
    player.ribs[#player.ribs + 1] = id
    if type(announceRibbon) == "function" then
        local ok, err = pcall(announceRibbon, id)
        if not ok then print("[mnb_coop] announceRibbon: " .. tostring(err)) end
    end
    return true
end

-- one co-op ribbon: only in co-op play, only once
function ribbons.check(id)
    local def = ribbons.byId[id]
    if not def or not ribbons.inCoop() or type(player) ~= "table" then return false end
    if type(player.ribs) ~= "table" or hasIt(id) then return false end
    local ok, earned = pcall(def.check)
    if ok and earned then return ribbons.award(id) end
    return false
end

function ribbons.checkAll()
    for _, def in ipairs(ribbons.list) do ribbons.check(def.id) end
end

-- checkRibCondition(n): our ids go to the registry, the game's ids to the game. The game
-- calls it for the wave ribbons after every wave (mnb2.lua:853-866), so ribbon 65 (100 waves)
-- doubles as our "a wave just ended" moment.
function ribbons.wrapCheck(orig)
    return function(ribNbr, ...)
        if type(ribNbr) == "number" and ribbons.byId[ribNbr] then
            return ribbons.check(ribNbr)
        end
        local r = { orig(ribNbr, ...) }
        if ribNbr == 65 then
            local ok, err = pcall(ribbons.checkAll)
            if not ok then print("[mnb_coop] ribbons: " .. tostring(err)) end
        end
        return unpack(r)
    end
end

-- Two-Front War: +2 to the TP cap. The game clamps inside giveTp to its global tpMax
-- (mnb2.lua:894-952), so we let it run and, if it cut the pool short, put back what the
-- clamp took, up to tpMax + 2. before = player.tp before the call, nbr = what was given.
function ribbons.afterGiveTp(before, nbr)
    if type(player) ~= "table" or type(before) ~= "number" or type(nbr) ~= "number" then return end
    if player.mnb2SubGame == 6 or player.mnb2SubGame == 8 then return end -- the game doesn't clamp there
    if not ribbons.inCoop() or not hasIt(201) then return end
    local cap = tonumber(rawget(_G, "tpMax"))
    if not cap then return end
    local want = before + nbr
    if player.tp < want then player.tp = math.min(want, cap + 2) end
end

-- How much our ribbons raise the TP cap above the game's tpMax (the wallets cap teammates with it)
function ribbons.capBonus()
    if type(player) ~= "table" or player.mnb2SubGame == 6 or player.mnb2SubGame == 8 then return 0 end
    if ribbons.inCoop() and hasIt(201) then return 2 end
    return 0
end

-- ---------------------------------------------------------------- start up
function ribbons.install()
    ribbons.loadImages()
    if type(checkRibCondition) == "function" and not ribbons.wrapped then
        checkRibCondition = ribbons.wrapCheck(checkRibCondition)
        ribbons.wrapped = true
    end
end

return ribbons
