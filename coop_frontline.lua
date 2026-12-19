-- =============================================================================
-- THE GERMANS' FRONT LINE, WITH MORE THAN ONE SQUAD (1.6.0)
-- The game has one squad, and its Germans steer by one number: alliedFrontLine(), the x of the
-- soldier furthest ahead (urb_engine.lua:23092; alliedFrontLine2 at 23276). A German further
-- than 2000 from it holds still (isInFightBubble, 17639), and one behind it walks to it
-- (axisAI2, 17867) instead of fighting what is in front of him. Two things break that in co-op:
--   * a downed soldier (health 1-10) still counts, and each time he bleeds he is "flagged"
--     (ai.lua:1883), which puts him ahead of everybody. One player's men down far ahead hold
--     the front line there, and the Germans leave the other player's squad alone;
--   * two squads far apart: only the one furthest ahead has a fight around it.
-- So, hosting teammates: downed men don't count while anyone stands, and a German who is
-- making up his mind (soldierAI, the vehicle AIs) is told the front line of the squad
-- nearest to him. Everything else (strikes, drops, music) gets the furthest standing soldier.
-- =============================================================================
local net = require("includes/mods/mnb_coop/coop_net")

local frontline = {}
local acting = nil -- the German (soldier or vehicle) whose decision is being made

-- true when several players' soldiers are in this battle, run on this machine. (The defense
-- around the radar has fronts of its own: coop_defense.lua.)
function frontline.active()
    if net.role ~= "host" or net.playerCount() < 2 then return false end
    if type(player) ~= "table" or player.gameState ~= 0 then return false end
    return not (mnbCoop and mnbCoop.defense and mnbCoop.defense.on)
end

local function standing(t)
    return type(t) == "table" and t.faction == "allied" and (t.health or 0) > 10 and (t.dead or 0) == 0 and t.coopGone ~= 1
end

-- whose squad a soldier is in: a seat, or 0 for the allies nobody commands
local function groupOf(t)
    local squad = mnbCoop and mnbCoop.squad
    return t.playerControlled == 1 and (squad and squad.ownerOf(t) or 1) or 0
end

-- The group with the standing soldier nearest to `dude`, or nil if nobody stands.
-- commanded: only the players' own squads.
local function nearestGroup(dude, commanded)
    local best, group
    local dx, dy = dude.x or 0, dude.y or 0
    for _, t in ipairs(player.deployedTroops) do
        if standing(t) and (not commanded or t.playerControlled == 1) then
            local x, y = t.x - dx, t.y - dy
            local d = x * x + y * y
            if not best or d < best then best, group = d, groupOf(t) end
        end
    end
    return group
end

-- The furthest standing soldier, spotted ones first, as the game's rule goes. group: that
-- squad only. Second value: the furthest one that is spotted, or nil.
local function furthest(group, commanded)
    local any, spotted
    for _, t in ipairs(player.deployedTroops) do
        if standing(t) and (not commanded or t.playerControlled == 1) and (group == nil or groupOf(t) == group) then
            if not any or t.x > any then any = t.x end
            if (t.flagged or 0) > 0 and (t.bridgeSoldier or 0) == 0 and (not spotted or t.x > spotted) then spotted = t.x end
        end
    end
    return any, spotted
end

-- alliedFrontLine: never below 100, as in the game
function frontline.wrapFront(orig)
    return function(...)
        if not frontline.active() then return orig(...) end
        local any, spotted = furthest(acting and nearestGroup(acting) or nil)
        if not any then return orig(...) end -- nobody standing: crewed vehicles, or downed men
        return math.max(100, spotted or any)
    end
end

-- alliedFrontLine2: spotted soldiers of the players only, else 100
function frontline.wrapFront2(orig)
    return function(...)
        if not frontline.active() then return orig(...) end
        local _, spotted = furthest(acting and nearestGroup(acting, true) or nil, true)
        return math.max(100, spotted or 100)
    end
end

-- An AI function (its first argument is the soldier or vehicle that decides): inside it, the
-- front line is the one that German faces.
function frontline.wrapAI(orig)
    return function(dude, ...)
        if type(dude) ~= "table" or dude.faction ~= "axis" or not frontline.active() then return orig(dude, ...) end
        local before = acting
        acting = dude
        local r = { pcall(orig, dude, ...) }
        acting = before
        if not r[1] then error(r[2], 0) end
        return unpack(r, 2)
    end
end

-- the game's functions, wrapped (mnb_coop_main.lua, after coop_defense's wraps)
frontline.AI = { "soldierAI", "isInFightBubble", "tankAI", "truckAI", "benzAI", "pumaAI", "bikeAI", "sdkfz2AI", "horseCartAI",
    "pak36AI", "stationaryAI" }

return frontline
