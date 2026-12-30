-- =============================================================================
-- CO-OP CAMPAIGN: SECTORS AND DIFFICULTIES (1.6.0; forward only since 1.7.0)
-- 19 sectors in five areas (18 before game 1.0), from Omaha Beach to the Elbe. Your own campaign only moves forward
-- (plans/front-line.md, topic 1): you play the sector your war is at, and securing it opens the
-- next one. Earlier sectors are fought again only as a guest in a teammate's war. A win in your
-- own sector counts on your map whoever hosts it; a win in a teammate's sector ahead of yours
-- counts as one win in your own (ops.recordFor): playing with someone ahead pulls you forward a
-- step at a time, never skipping. Everyone lands on Omaha Beach first (ops.landed).
--
-- The sectors are the game's own (sectorTell, mnb2.lua:6961). It picks map, weapons and
-- special troops from player.gainz, "days won", so a mission here sets gainz to a day
-- inside the sector and the game's code does the rest (bcChecks.lua:333 menu_goButton,
-- mapBuild.lua:11149 generateBiome).
--
-- Kept in the co-op save:
--   player.coopFront = { w = { wins per sector }, b = { hardest difficulty won }, v = FRONT_VERSION }
--   player.coopOp    = { sector, diff, gainz, dayz, field }  the mission picked last;
--                      field = 1: its battlefield is still there (a lost one is fought again on it)
--   player.coopBc    = { [difficulty] = three battle conditions (ids) }  each difficulty has its own
--   player.coopWar   = which war this is (1, 2...): each war won makes the Germans a step tougher
--   player.coopWars  = wars won so far; player.coopLanded = 1 once this player has won Omaha Beach
--   player.coopAhead = days ahead of schedule (0-10); player.coopEncircled = 1 while the war is in a
--                      pocket; player.coopGrace = first-try wins still to go before it can close again
--   player.coopOp.hold = the mission is a Hold (the way out of the pocket)
--   player.coopOp.war  = a German war's mission (German Side); such a war has a front instead of the sectors: player.gsWar
-- =============================================================================
local ops = {}

-- need = missions to win before it counts as secured. from/to = the game's days for it.
-- lon/lat: where it is (coop_map.lua); left: its name goes left of it; crop: which part of its
-- picture shows (0 top, 1 bottom).
ops.SECTORS = {
    { zone = 1, name = "Omaha Beach", from = 1, to = 1, need = 1, area = 1, lon = -0.87, lat = 49.38, when = "6 June 1944" },
    { zone = 2, name = "Aure Valley", from = 2, to = 4, need = 1, area = 1, lon = -0.74, lat = 49.27, when = "June 1944" },
    { zone = 3, name = "Hedgerows", from = 5, to = 24, need = 3, area = 1, lon = -0.93, lat = 49.16, when = "June 1944" },
    { zone = 4, name = "St-Lo", from = 25, to = 47, need = 2, area = 1, lon = -1.15, lat = 49.07, when = "July 1944" },
    { zone = 5, name = "Vire", from = 48, to = 61, need = 2, area = 1, lon = -0.86, lat = 48.86, when = "August 1944" },
    { zone = 6, name = "Operation Luttich", from = 62, to = 67, need = 1, area = 1, lon = -1.02, lat = 48.66, when = "August 1944" },
    { zone = 7, name = "Outskirts of Brest", from = 68, to = 84, need = 2, area = 2, lon = -4.08, lat = 48.47, when = "August 1944" },
    { zone = 8, name = "Brest Fortress", from = 85, to = 104, need = 2, area = 2, lon = -4.47, lat = 48.42, left = true, when = "September 1944" },
    { zone = 9, name = "Siegfried Line", from = 105, to = 107, need = 1, area = 3, lon = 6.03, lat = 50.98, when = "September 1944" },
    { zone = 10, name = "Aachen", from = 108, to = 136, need = 3, area = 3, lon = 6.09, lat = 50.78, when = "October 1944" },
    { zone = 11, name = "Hurtgen Forest", from = 137, to = 162, need = 3, area = 3, lon = 6.36, lat = 50.68, when = "November 1944" },
    { zone = 12, name = "Rhine", from = 163, to = 184, need = 2, area = 3, lon = 6.90, lat = 51.00, when = "December 1944" },
    { zone = 13, name = "Ardennes", from = 185, to = 215, need = 2, area = 4, lon = 5.83, lat = 50.14, when = "January 1945" },
    { zone = 14, name = "Roer", from = 216, to = 231, need = 2, area = 4, lon = 6.38, lat = 50.91, when = "February 1945" },
    { zone = 15, name = "Cologne Plain", from = 232, to = 261, need = 2, area = 4, lon = 6.72, lat = 51.00, when = "February 1945" },
    { zone = 16, name = "Munchen-Gladbach", from = 262, to = 267, need = 1, area = 4, lon = 6.43, lat = 51.20, when = "March 1945" },
    -- game 1.0 split the old Heart of Germany (268-329, zone 18) into Heart of Germany (zone 17)
    -- and the Magdeburg Corridor (zone 18, the old briefing picture), and the Elbe starts at 320
    -- (zoneNbrTell, sectorTell2); old saves are moved over in ops.progress (FRONT_VERSION)
    { zone = 17, name = "Heart of Germany", from = 268, to = 299, need = 3, area = 5, lon = 8.75, lat = 51.72, when = "April 1945" },
    { zone = 18, name = "Magdeburg Corridor", from = 300, to = 319, need = 2, area = 5, lon = 11.63, lat = 52.13, crop = 0.95, when = "April 1945" },
    { zone = 19, name = "Elbe River", from = 320, to = 332, need = 1, area = 5, lon = 11.25, lat = 53.08, when = "May 1945" },
}
local FRONT_VERSION = 2

ops.AREAS = { "NORMANDY", "BRITTANY", "THE WEST WALL", "ARDENNES AND ROER", "INTO GERMANY" }

-- men: Germans on the field, times the game's 30 (45 in an assault). tough: the game's own
-- difficulty step (player.diff: +25 health, +15 skill, +10 XP each, ai.lua:2632-2753).
-- aim, health: our own smaller step on top of each German as he is made (campaign.lua,
-- spawnAxisTroops). Until 1.8.2 HARD was the game's step 1 and BRUTAL step 2: the game gives
-- step 1 only after a war won, and +15 on a base aim of 6 made every German hit three and a
-- half times as often (an Omaha on HARD: 29 men at aim 21, SS at 31; the owner lost five of
-- six men on the first mission). So the step stays for MASTER and the wars after a win.
-- xp: what each German is worth, times the game's own (plans/front-line.md topic 3: the
-- difficulty is the part of the line you hit, a gap or a strongpoint). There are no level caps
-- since 1.7.0: a forward-only campaign can't be farmed. (Days ahead came from the difficulty
-- before 1.7.0; now they are counted: ops.ahead.)
ops.DIFFS = {
    { name = "EASY", men = 0.8, tough = 0, xp = 0.5, text = "A gap in their line: a fifth fewer Germans, each worth half the XP. A place to learn." },
    { name = "NORMAL", men = 1, tough = 0, xp = 1, text = "The campaign as the game made it." },
    { name = "HARD", men = 1.35, tough = 0, aim = 5, health = 15, xp = 1.5, text = "A third more Germans, a little tougher and better shots, each worth half again the XP." },
    { name = "BRUTAL", men = 1.75, tough = 0, aim = 10, health = 25, xp = 2, text = "Their strongpoint: three quarters more Germans, tougher and better shots, each worth double the XP." },
    -- the game's "masters" mode (player.diff 4: +100 health, +60 skill), the top of its new game
    -- plus. finished: only when everyone in the lobby has won the war once (campaign.unfinished)
    { name = "MASTER", men = 1.75, tough = 4, xp = 2, finished = true,
        text = "As many Germans as on BRUTAL, much tougher and better shots. For those who have won the war." },
}

-- XP for fighting away from your own war (topic 1): per area ahead of it, and once behind it
ops.AHEAD_XP, ops.AHEAD_MAX, ops.BEHIND_XP = 0.25, 0.5, 0.25

function ops.sector(i) return ops.SECTORS[tonumber(i) or 0] end
function ops.diff(d) return ops.DIFFS[tonumber(d) or 0] or ops.DIFFS[2] end

local function times(x)
    return (x == math.floor(x) and ("%d"):format(x) or ("%g"):format(x)) .. "x"
end

-- the same after a difficulty's name: ", 2x XP", or nothing
function ops.xpShort(d)
    local xp = ops.diff(d).xp
    return xp == 1 and "" or ", " .. times(xp) .. " XP"
end

function ops.xpText(d)
    local xp = ops.diff(d).xp
    return xp == 1 and "The game's own XP per German" or ("XP per German " .. times(xp))
end

-- which war profile `p` is in (1 = the first); each war won makes the Germans a step tougher
function ops.war(p) return math.max(1, math.floor(tonumber(type(p) == "table" and p.coopWar) or 1)) end

-- the game's own difficulty step for difficulty d in this war: the new game plus stacks on it,
-- up to the game's top (4, its "masters")
function ops.toughness(p, d) return math.min(4, ops.diff(d).tough + ops.war(p) - 1) end

-- our own step for difficulty d: aim and health added to each German (0, 0 for most)
function ops.bump(d)
    local D = ops.diff(d)
    return tonumber(D.aim) or 0, tonumber(D.health) or 0
end

-- ---------------------------------------------------------------- progress
-- The progress of profile `p`; one from before 1.6 gets it from how far its war was.
function ops.progress(p)
    local f = p.coopFront
    if type(f) ~= "table" or type(f.w) ~= "table" or type(f.b) ~= "table" then
        f = { w = {}, b = {} }
        local day = tonumber(p.gainz) or 1
        for i, s in ipairs(ops.SECTORS) do
            local done = day > s.to
            f.w[i], f.b[i] = done and s.need or 0, done and 2 or 0
        end
        f.v = FRONT_VERSION
        p.coopFront = f
    end
    if f.v == nil then
        -- a war from before game 1.0 (18 sectors): its 17 was the whole old Heart of Germany and
        -- its 18 the Elbe. The Elbe moves to 19; the new Magdeburg Corridor (18) counts as secured
        -- if the old Heart of Germany was, since its days were part of it.
        local heartDone = (tonumber(f.w[17]) or 0) >= ops.SECTORS[17].need
        f.w[19], f.b[19] = f.w[18], f.b[18]
        f.w[18], f.b[18] = heartDone and ops.SECTORS[18].need or 0, heartDone and f.b[17] or 0
        local op = type(p.coopOp) == "table" and p.coopOp
        if op then
            local i = tonumber(op.sector)
            if i == 18 then op.sector = 19
            elseif i == 17 and (tonumber(op.gainz) or 0) > ops.SECTORS[17].to then
                op.gainz, op.field = ops.SECTORS[17].to, nil -- its day now lies in the corridor
            end
        end
        f.v = FRONT_VERSION
    end
    for i in ipairs(ops.SECTORS) do f.w[i], f.b[i] = tonumber(f.w[i]) or 0, tonumber(f.b[i]) or 0 end
    -- (a German war, with German Side, begins the day after: Omaha is the Americans' landing)
    if ops.german(p) then f.w[1] = ops.SECTORS[1].need end
    return f
end

function ops.german(p) return type(p) == "table" and p.gsCampaign == "german" end

-- a line of ours in a German war: the enemy is American
function ops.words(text)
    return (tostring(text):gsub("%f[%a]a German%f[%A]", "an American"):gsub("%f[%a]Germans%f[%A]", "Americans"):gsub("%f[%a]German%f[%A]", "American"))
end

function ops.secured(p, i) return ops.progress(p).w[i] >= ops.SECTORS[i].need end
function ops.open(p, i) return i == 1 or ops.secured(p, i - 1) or ops.progress(p).w[i] > 0 end

function ops.securedCount(p, area)
    local n, total = 0, 0
    for i, s in ipairs(ops.SECTORS) do
        if not area or s.area == area then
            total = total + 1
            if ops.secured(p, i) then n = n + 1 end
        end
    end
    return n, total
end

-- this war's map secured, all of it
function ops.finished(p)
    local n, total = ops.securedCount(p)
    return n == total
end

-- the war won once, in this war or an earlier one: what MASTER asks of everyone
function ops.wonWar(p)
    return type(p) == "table" and ((tonumber(p.coopWars) or 0) >= 1 or ops.finished(p))
end

-- this player has landed on Omaha Beach (once in all his wars): until then it is the only
-- battle he can fight in (plans/front-line.md, topic 1: everyone's trial of fire)
function ops.landed(p)
    return type(p) == "table" and (p.coopLanded == 1 or (tonumber(p.coopWars) or 0) >= 1 or ops.secured(p, 1))
end

-- the sector the war is at: the first open one that isn't secured (the last one if all are)
function ops.current(p)
    for i in ipairs(ops.SECTORS) do
        if ops.open(p, i) and not ops.secured(p, i) then return i end
    end
    return #ops.SECTORS
end

-- Sector i can be picked on your own map: only the one your war is at (forward only), and none
-- once the whole map is secured (a new war starts it over: campaign.restart "war").
function ops.playable(p, i)
    return i == ops.current(p) and not ops.secured(p, i)
end

-- Why sector i can't be picked on this map, or nil.
function ops.whyNot(p, i)
    if ops.playable(p, i) then return nil end
    if ops.finished(p) then return "The war is won: a new war starts it over, the Germans a step tougher" end
    if ops.secured(p, i) then return "Secured: your war only goes forward. Fight here again in a teammate's war" end
    return "First secure " .. ops.SECTORS[ops.current(p)].name
end

-- ---------------------------------------------------------------- days ahead, the pocket
-- (plans/front-line.md topics 5-7) Each war counts how far ahead of schedule it is: a first-try win
-- +1, a win after a retry 0, a loss (or the whole team falling back) -1, between 0 and 10. The game's
-- sector ribbons go by it (Merit, Honor), and at 8 the line closes around the war: Encircled. Germans
-- then come at the flanks with no call, and no condition brings friendlies overland. It stays
-- until a Hold is won (no days taken off for it); after that, 5 first-try wins before it can close
-- again.
ops.MAX_AHEAD, ops.ENCIRCLE_AT, ops.HOLD_GRACE = 10, 8, 5

-- the conditions that bring friendlies overland: never rolled while encircled (topic 6): Replacements,
-- Stray Cat, Motorized Infantry, Gravy Train, Tiger Hunt (conditionTitle_7/15/32/60/68,
-- localisation.lua:1378-1439). H-Hour, A Bridge Too Far, Link Up, Partisans and Maverick still come.
ops.OVERLAND = { [7] = true, [15] = true, [32] = true, [60] = true, [68] = true }

function ops.ahead(p)
    local a = type(p) == "table" and tonumber(p.coopAhead) or 0
    return a >= 0 and math.floor(math.min(a, ops.MAX_AHEAD)) or 0
end

function ops.encircled(p) return type(p) == "table" and p.coopEncircled == 1 end

-- A battle's result on p's war: "first" (won on the first try), "retry" (won after a lost try) or
-- "lost". Returns true when it closed the pocket.
function ops.addResult(p, kind)
    local a = ops.ahead(p)
    if kind == "first" then a = a + 1 elseif kind == "lost" then a = a - 1 end
    p.coopAhead = math.max(0, math.min(ops.MAX_AHEAD, a))
    local grace = math.max(0, tonumber(p.coopGrace) or 0)
    if kind == "first" and grace > 0 then grace = grace - 1 end
    p.coopGrace = grace > 0 and grace or nil
    if not ops.encircled(p) and p.coopAhead >= ops.ENCIRCLE_AT and grace <= 0 then
        p.coopEncircled = 1
        return true
    end
    return false
end

-- A Hold won: out of the pocket, the days kept.
function ops.breakOut(p)
    p.coopEncircled, p.coopGrace = nil, ops.HOLD_GRACE
end

-- A battle in sector i counts on p's war (its result, and a win on the map): in his own sector or
-- ahead of it, after his landing (only Omaha before), while his war isn't won.
function ops.countsFor(p, i)
    i = tonumber(i)
    if not ops.sector(i) or ops.finished(p) then return false end
    return i >= ops.current(p) and (ops.landed(p) or i == 1)
end

-- The chance of a flank attack every FLANK_EVERY seconds of an encircled battle (topic 6): about 1 in 3
-- at 8 days ahead, half at 10. 2 to 4 Germans from the top or bottom edge, a little ahead of the squad.
ops.FLANK_EVERY = 90
function ops.flankChance(ahead)
    return math.min(0.5, 1 / 3 + math.max(0, (tonumber(ahead) or 0) - ops.ENCIRCLE_AT) / 12)
end

-- A war's area against yours: XP for fighting away from your own war (topic 1). mission:
-- the sector of the battle; own: the sector your own war is at.
function ops.positionXp(mission, own)
    local m, o = ops.sector(mission), ops.sector(own)
    if not m or not o then return 1 end
    local d = m.area - o.area
    if d > 0 then return 1 + math.min(ops.AHEAD_MAX, d * ops.AHEAD_XP) end
    if d < 0 then return 1 - ops.BEHIND_XP end
    return 1
end

-- A mission won in sector i. Returns true if that secured it.
function ops.record(p, i, d)
    local s = ops.sector(i)
    if not s then return false end
    local f, before = ops.progress(p), ops.secured(p, i)
    f.w[i] = math.min(s.need, f.w[i] + 1)
    f.b[i] = math.max(f.b[i], math.max(1, math.min(#ops.DIFFS, tonumber(d) or 1)))
    if i == 1 and ops.secured(p, 1) and p.coopLanded ~= 1 then
        p.coopLanded = 1
        p.coopOriginalsDue = 1 -- (the Original Six award for his whole roster: campaign.awardOriginals)
    end
    return not before and ops.secured(p, i)
end

-- A win in sector i, as it counts on the map of profile p, who took part (topic 1): in his own
-- sector it counts there; in one ahead of his it counts as one win in his own (pulled forward a
-- step, never skipping); behind his war, or once his map is all secured, nothing. Before he has
-- landed on Omaha only Omaha counts. Returns the sector it counted in (or nil) and whether that
-- secured it.
function ops.recordFor(p, i, d)
    if not ops.countsFor(p, i) then return nil, false end
    local cur = ops.current(p)
    return cur, ops.record(p, cur, d)
end

-- ---------------------------------------------------------------- a mission
-- The game's day for the next mission in sector i: further on with each win, the sector's
-- last day for the one that secures it (the game gives a sector's ribbon for passing it).
function ops.missionDay(p, i)
    local s, w = ops.SECTORS[i], ops.progress(p).w[i] -- (the Americans' war: a German mission has its own map)
    if w >= s.need then return s.from + love.math.random(0, s.to - s.from) end
    if w >= s.need - 1 then return s.to end
    return s.from + math.floor((s.to - s.from + 1) * w / s.need)
end

local function call(name)
    local fn = rawget(_G, name)
    if type(fn) == "function" then
        local ok, err = pcall(fn)
        if not ok then print("[mnb_coop] operation, " .. name .. ": " .. tostring(err)) end
    end
end

-- ---------------------------------------------------------------- battle conditions
-- Each difficulty has a roll of three of its own. It stays until a mission is won on that
-- difficulty (the game rolls new ones after every win), so losing, or winning somewhere easier,
-- doesn't get rid of a bad one. The commander ability Tactical Advantage does (ops.reroll).
local BC_COUNT = 74

local function idsOf(list)
    local out, seen = {}, {}
    for k = 1, 3 do
        local id = type(list) == "table" and list[k]
        id = tonumber(type(id) == "table" and id.id or id)
        if id == 70 then id = 69 end -- (Rear Echelon is for a war behind schedule: not on this map)
        if not id or seen[id] then return nil end
        seen[id], out[k] = true, id
    end
    return out
end

-- none of the overland ones in a set, while p's war is encircled; in a German war none that only make
-- sense in German Side's own missions (its coopWar.NOT_HERE)
local function allowed(p, ids)
    local gs = ids and ops.german(p) and rawget(_G, "germanSide")
    local out = type(gs) == "table" and type(gs.coopWar) == "table" and gs.coopWar.NOT_HERE
    if out then for _, id in ipairs(ids) do if out[id] then return nil end end end
    if not ids or not ops.encircled(p) then return ids end
    for _, id in ipairs(ids) do if ops.OVERLAND[id] then return nil end end
    return ids
end

-- Three new ones, by the game's own roll (setNewBc, bcChecks.lua:1642), which works on `player`.
local function roll(p)
    local kept, out = p.bc, nil
    if p == player and type(kept) == "table" and type(rawget(_G, "setNewBc")) == "function" then
        for _ = 1, 40 do
            p.bc = { {}, {}, {} }
            if pcall(setNewBc) then out = allowed(p, idsOf(p.bc)) end
            if out then break end
        end
        p.bc = kept
    end
    while not out do
        out = allowed(p, idsOf({ love.math.random(BC_COUNT), love.math.random(BC_COUNT), love.math.random(BC_COUNT) }))
    end
    return out
end

-- Every difficulty has its three (rolled once, when the co-op save opens, and kept in it).
function ops.rollMissing(p)
    if type(p.coopBc) ~= "table" then p.coopBc = {} end
    for d in ipairs(ops.DIFFS) do
        p.coopBc[d] = allowed(p, idsOf(p.coopBc[d])) or roll(p) -- (encircled: a set that would bring friendlies is rolled again)
    end
    ops.warOf(p)
    return p.coopBc
end

-- ---------------------------------------------------------------- a German war (German Side's G.coopWar)
-- No map of sectors: p.gsWar has a front, a day and three missions to choose from, as in a war alone; each mission is a
-- day, won or lost, and moves the front of everyone who was there. bc: today's three conditions, for all three missions.
local function germanWar()
    local gs = rawget(_G, "germanSide")
    return type(gs) == "table" and type(gs.coopWar) == "table" and type(gs.coopWar.war) == "function" and gs.coopWar or nil
end
ops.germanWar = germanWar

-- profile p's war, with its missions and conditions, or nil
function ops.warOf(p)
    local g = ops.german(p) and germanWar()
    if not g then return nil end
    local war = g.war(p)
    if not war.over then war.bc = allowed(p, idsOf(war.bc)) or roll(p) end
    return war
end

-- mission k of today's three, to be fought: the offer, its conditions and the day
function ops.offer(p, k)
    local war = ops.warOf(p)
    local o = war and not war.over and type(war.offers) == "table" and war.offers[k]
    if not o then return nil end
    return { type = o.type, map = o.map, level = o.level, us = o.us, friend = o.friend, day = war.day, wins = tonumber(war.wins), bc = { unpack(war.bc) } } -- (wins: in a row, for how good they are)
end

-- one from the network, or nil
function ops.cleanOffer(o)
    local g = germanWar()
    local out = g and g.cleanOffer(o)
    if not out then return nil end
    local ids = idsOf(o.bc)
    for _, id in ipairs(ids or {}) do if not rawget(_G, "cond" .. id) then return nil end end
    out.bc = ids or {}
    return out
end

-- the sector a map of the game's lies in
function ops.sectorOf(map)
    for i, s in ipairs(ops.SECTORS) do if map <= s.to then return i end end
    return #ops.SECTORS
end

-- The three that count in sector i on difficulty d.
function ops.conditions(p, i, d)
    local out = {}
    for k, id in ipairs(ops.rollMissing(p)[d]) do out[k] = id end
    if i == 1 then -- (Violence of Action never falls on the beach: setNewBc gives Warm Meal)
        local has = {}
        for _, id in ipairs(out) do has[id] = true end
        for k, id in ipairs(out) do
            if id == 1 then out[k] = has[10] and 22 or 10 end
        end
    end
    return out
end

-- What the screens may show of them: No Brief hides the rest, as in the game (drawFiles.lua:3796).
function ops.shown(ids)
    for _, id in ipairs(ids) do if id == 62 then return { 62 } end end
    return ids
end

-- Tactical Advantage (ability 10): new conditions for one difficulty. Returns the ability, or nil
-- without it; uses left; and why it can't be used now, or nil.
function ops.rerollState(p, d)
    for _, skill in ipairs(type(p.skill) == "table" and p.skill or {}) do
        if type(skill) == "table" and skill.id == 10 then
            local left, op = (tonumber(skill.rarity) or 1) - (tonumber(skill.use) or 0), p.coopOp
            local why
            if (tonumber(skill.timer) or 0) > 0 then
                why = skill.gsWait and "Back in " .. skill.gsWait .. ": every mission takes some off" -- (a German war has no clocks: script_warWaits.lua)
                    or ("Ready again after %d min of battle"):format(math.ceil(skill.timer / 60))
            elseif type(op) == "table" and op.field == 1 and op.diff == d and p.ui_mapReset == 0 then
                why = "Only before the first try: you lost a battle under these"
            end
            return skill, math.max(0, left), why
        end
    end
end

function ops.reroll(p, d)
    local skill, left, why = ops.rerollState(p, d)
    if not skill or left <= 0 or why then return false end
    local war = ops.warOf(p)
    if war then war.bc = roll(p) else ops.rollMissing(p)[d] = roll(p) end
    skill.use = (tonumber(skill.use) or 0) + 1 -- (counted as the game does: reRollBcButton, urb_engine.lua:9465)
    if skill.use >= (tonumber(skill.rarity) or 1) then skill.timer, skill.use = 1800, 0 end
    return true
end

-- Sets the co-op profile `p` (which is the global `player` now) up for a mission in sector
-- i on difficulty d, before the game's menu_goButton. Returns "again" when it is the one just
-- lost: the same battlefield, the survivors reinforced, as in the game.
-- war: a German war's mission (ops.offer), with how many players: German Side's script_coopWar.lua reads it here.
function ops.prepare(p, i, d, hold, war, hardcore)
    local op = p.coopOp
    hold = hold and true or nil
    hardcore = hardcore and ops.canHardcore(i, hold, war) or nil
    p.shuffleMaps = 0 -- (the option for random maps: the sector picks it here)
    p.hardcoreDDay = hardcore and 1 or 0
    if not war and type(op) == "table" and op.sector == i and op.diff == d and op.field == 1 and p.ui_mapReset == 0 and op.hold == hold
        and op.hardcore == hardcore then
        p.gainz, p.dayz, p.diff = op.gainz, op.dayz, ops.toughness(p, d)
        op.retry = true -- (a win now is a win after a retry: no day gained, topic 5)
        return "again"
    end
    call("clearNPCs") -- the Germans left on the last field
    call("soldierBcResetAll")
    call("bcReset") -- the last mission's conditions
    p.bc = {}
    for k, id in ipairs(war and war.bc or ops.conditions(p, i, d)) do p.bc[k] = { id = id } end
    for k = #p.bc + 1, 3 do p.bc[k] = { id = ({ 10, 21, 22 })[k] } end -- (never fewer than three: the game reads them all)
    -- (a Hold is fought on the sector's first day: it doesn't pass the sector, so no sector ribbon comes
    -- of it, urb_engine.lua:39340)
    local s = ops.SECTORS[i]
    local day = war and war.map or hold and s.to > s.from and s.from or ops.missionDay(p, i)
    -- the days ahead are the war's own count (topic 5): the game's sector ribbons and Tip of the Spear
    -- go by gainz - dayz (urb_engine.lua:39340-39600, bcChecks.lua:1657); new game plus stacks (topic 9)
    p.gainz, p.dayz, p.diff = day, math.max(1, day - ops.ahead(p)), ops.toughness(p, d)
    if day == 8 and p.dayz == 1 then p.dayz = 2 end -- (the game takes 8 and 1 for a broken save: drawFiles.lua:2329)
    p.coopOp = { sector = i, diff = d, gainz = p.gainz, dayz = p.dayz, field = 1, encircled = ops.encircled(p) or nil, hold = hold,
        war = war or nil, hardcore = hardcore }
    p.ui_gameStarted, p.ui_mapReset, p.ui_tries = 0, 1, 0
    p.endLine, p.flanking, p.currentCasualty = 12600, 0, 0
    p.keyboardBypass = 0
    if day == 1 then
        -- the landing from the start, as the game resets it after a won war (urb_engine.lua:1591)
        p.landed, p.beaching, p.beachFade, p.boatSpeed, p.freePlane = 0, 0, 8, 0, 3
    else
        -- as after the landing (drawFiles.lua:2100-2177)
        p.landed, p.beaching, p.beachFade, p.boatSpeed, p.bgx = 1, 1, -12, 1, 0
    end
    return "new"
end

-- The difficulty's share of extra (or fewer) Germans, on top of the battle conditions': the
-- game fills the map up to 30 + player.bcModAxisTroopBonus (resetEnemies, urb_engine.lua:40436).
-- Called after its affectBc, which sets that number for a new field.
function ops.addMen(p)
    if type(p.coopOp) ~= "table" or p.coopOp.war then return end -- (a German mission says how many itself)
    local base = (tonumber(p.bcModAssault) or 0) > 0 and 45 or 30
    p.bcModAxisTroopBonus = (tonumber(p.bcModAxisTroopBonus) or 0) + math.floor(base * (ops.diff(p.coopOp.diff).men - 1) + 0.5)
end

-- After the game's end-of-mission bookkeeping. won: the map was passed. Returns the sector
-- and whether it is now secured, or nil (no mission of ours).
function ops.finish(p, won)
    local op = p.coopOp
    if type(op) ~= "table" or not ops.sector(op.sector) then return nil end
    -- The game can end one mission twice in the same moment: a downed soldier past the finish
    -- counts as arrived but not as squad (urb_engine.lua:6728). The win counts once.
    if op.field ~= 1 then return nil end
    -- the game gives the landing's ribbon for every landing: once is enough
    local ribs = type(p.ribs) == "table" and p.ribs or {}
    for k = #ribs, 1, -1 do
        for j = 1, k - 1 do
            if ribs[j] == ribs[k] then
                table.remove(ribs, k)
                break
            end
        end
    end
    if tonumber(p.lastRib) and p.lastRib > #ribs then p.lastRib = #ribs end
    if op.war then -- (won or lost, the day is over: campaign.missionOver moves the front)
        op.field = 0
        return op.sector, false, won and "first" or "lost", false
    end
    if not won then
        -- (a retreat after flanking gives a new field with new conditions: urb_engine.lua:6777)
        ops.rollMissing(p)[op.diff] = idsOf(p.bc) or p.coopBc[op.diff]
        op.lost = (tonumber(op.lost) or 0) + 1
        return op.sector, false, "lost", ops.addResult(p, "lost")
    end
    op.field = 0
    if op.hold then -- a Hold won: out of the pocket, the map and the days as they were (topic 7)
        ops.breakOut(p)
        return op.sector, false, "hold", false
    end
    local kind = op.retry and "retry" or "first"
    local secured = ops.record(p, op.sector, op.diff)
    local closed = ops.addResult(p, kind)
    ops.rollMissing(p)[op.diff] = roll(p) -- this difficulty's; the other three keep theirs
    return op.sector, secured, kind, closed
end

-- ---------------------------------------------------------------- over the network
-- What teammates see of the mission in the ready room.
-- war: a German war's mission (ops.offer)
-- The game's Hardcore D-Day (a player asked; owner, 2026-12-24): about 25 more Germans, the
-- beach's own aim like the rest (skill 6, not 1), mortars that hurt, sometimes tanks. Off unless the game host turns it on in the ready room; the landing only (the
-- game reads player.hardcoreDDay nowhere else), and no XP for it.
function ops.canHardcore(sector, hold, war) return sector == 1 and not hold and not war end

function ops.brief(p, i, d, resume, hold, war)
    -- (as it was in a battle carried on, or a landing just lost and tried again)
    local last = type(p.coopOp) == "table" and p.coopOp or {}
    local hardcore = last.hardcore == true and (resume or last.sector == i and last.diff == d and last.field == 1 and p.ui_mapReset == 0
        and ops.canHardcore(i, hold, war)) and true or nil
    if resume and type(p.coopOp) == "table" then hold, war = p.coopOp.hold, p.coopOp.war end
    local bc = resume and idsOf(p.bc) or war and war.bc or ops.conditions(p, i, d)
    return { sector = i, diff = d, bc = ops.shown(bc), resume = resume or nil, ahead = ops.ahead(p), encircled = ops.encircled(p) or nil,
        hold = hold and true or nil, war = war or nil, hardcore = hardcore }
end

function ops.cleanBrief(b)
    if type(b) ~= "table" or not ops.sector(b.sector) or not ops.DIFFS[tonumber(b.diff) or 0] then return nil end
    local out = { sector = tonumber(b.sector), diff = tonumber(b.diff), bc = {}, resume = b.resume == true or nil,
        ahead = ops.ahead({ coopAhead = b.ahead }), encircled = b.encircled == true or nil, hold = b.hold == true or nil,
        war = ops.cleanOffer(b.war) }
    out.hardcore = b.hardcore == true and ops.canHardcore(out.sector, out.hold, out.war) or nil
    for k = 1, 3 do
        local id = type(b.bc) == "table" and tonumber(b.bc[k])
        if id and id == math.floor(id) and rawget(_G, "cond" .. id) then out.bc[#out.bc + 1] = id end
    end
    return out
end

-- A game host's map and battle conditions as they arrive (campaign.cleanSheet): whole numbers
-- in their range, and conditions the game has. What is missing is rolled like on a new save.
function ops.cleanProgress(f)
    -- (a teammate's front comes from the same co-op version, already in today's sectors)
    local out = { w = {}, b = {}, v = FRONT_VERSION }
    local function whole(list, i, top)
        local n = type(list) == "table" and tonumber(list[i]) or 0
        return n >= 0 and math.floor(math.min(n, top)) or 0 -- (nan too)
    end
    for i, s in ipairs(ops.SECTORS) do
        out.w[i] = whole(type(f) == "table" and f.w, i, s.need)
        out.b[i] = whole(type(f) == "table" and f.b, i, #ops.DIFFS)
    end
    return out
end

function ops.cleanConditions(list)
    local out = {}
    for d in ipairs(ops.DIFFS) do
        local ids = idsOf(type(list) == "table" and list[d] or nil)
        for _, id in ipairs(ids or {}) do
            if not rawget(_G, "cond" .. id) then ids = nil break end
        end
        out[d] = ids
    end
    return out
end

-- the game's own intel on a sector (localisation.lua:818-990): { label, text } pairs
function ops.intel(i)
    local zone, out = ops.SECTORS[i].zone, {}
    for _, e in ipairs({ { "Enemy", "enemy" }, { "Terrain", "terrain" }, { "Defences", "def" }, { "New threat", "spec" } }) do
        local text = rawget(_G, "ui_brief_" .. e[2] .. "_desc" .. zone)
        if type(text) == "string" then out[#out + 1] = { e[1], (text:gsub("^%s+", "")) } end
    end
    return out
end

function ops.picture(i) return rawget(_G, "briefing_" .. ops.SECTORS[i].zone) end

return ops
