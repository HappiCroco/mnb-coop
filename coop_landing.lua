-- =============================================================================
-- OMAHA'S TWO SIDE BOATS ARE THE TEAMMATES' (2026-12-22)
-- Game 1.0 plays the way in to Omaha as a cutscene (includes/landingSequence.lua): the player's boat in
-- the middle, an escort above and one below it, both scenery. The lower one is hit by rifle fire and
-- peels away; the upper one pulls alongside and is blown up by a shell short of the beach. Co-op's own
-- boats (coop_campaign.lua, "the D-Day boats") lay on top of them.
--
-- Now a teammate's boat IS the escort of its side: it sails where the game's would, with its wake
-- and spray, his men in it instead of the drawn crew, and draws level with the host's boat before the
-- ramps drop. Player 2 has the lower one, so that with two players the upper one still blows up;
-- player 3 has the upper one, and then no shell hits it.
--
-- The game's module is one table everybody shares, and what is local in it is reached as an upvalue
-- (`position`, `voice`). If a game update renames them, the scenery stays as the game has it.
-- =============================================================================
local landing = {}

local Landing, Strike, theirPosition = nil, nil, nil
local STRIKE_AT = 280 -- (Strike.distance, the game's; read from it below)
local NEVER = -1e9

local function ramp(x, lo, hi)
    local u = math.max(0, math.min(1, (x - lo) / (hi - lo)))
    return u * u * (3 - 2 * u)
end

-- side: -1 the upper boat, 1 the lower one (as in the game's module)
function landing.sideOf(y) return y < 360 and -1 or 1 end

-- the teammate's boat on that side, one of the game's placeables (also on a teammate's screen), or nil
local function boatOn(side)
    for _, pl in ipairs(type(player) == "table" and type(player.placeables) == "table" and player.placeables or {}) do
        if type(pl) == "table" and pl.coopBoat and type(pl.x) == "number" and type(pl.y) == "number" and landing.sideOf(pl.y) == side then return pl end
    end
end
landing.boatOn = boatOn

-- A side a teammate has had: the game's escort doesn't come back there when his boat leaves.
local function taken(side)
    return type(player) == "table" and player[side < 0 and "coopSideUp" or "coopSideLow"] == 1
end
function landing.take(side) player[side < 0 and "coopSideUp" or "coopSideLow"] = 1 end
function landing.reset() player.coopSideUp, player.coopSideLow = 0, 0 end

-- Host: where a teammate's boat is now on the way in: on the game's course for that escort, then
-- over to its place on the beach (dockX, dockY). nil when there is no cutscene (before 1.0, or ashore).
function landing.course(side, dockX, dockY)
    if not theirPosition then return nil end
    local ok, t = pcall(Landing.time, player)
    local bgx = tonumber(player.bgx)
    if not ok or not t or not bgx then return nil end
    local okp, x, y = pcall(theirPosition, side, t, 1300) -- (1300: the start of the run in, nobody turning away yet)
    if not okp or type(x) ~= "number" or type(y) ~= "number" then return nil end
    -- (the upper one hangs back until "Steady yourself, commander" has faded: it stands over its place)
    local join = side < 0 and ramp(1300 - bgx, 680, 1230) or ramp(1300 - bgx, 60, 850)
    return x + (dockX - x) * join, y + (dockY - y) * join
end

local function upvalue(fn, wanted)
    for i = 1, 60 do
        local name, value = debug.getupvalue(fn, i)
        if not name then return nil end
        if name == wanted then return i, value end
    end
end

function landing.install()
    local ok, module = pcall(require, "includes/landingSequence")
    local oks, strike = pcall(require, "includes/landingStrike")
    local okc, crew = pcall(require, "includes/landingCrew")
    if not (ok and oks and okc) or type(module) ~= "table" or type(strike) ~= "table" or type(crew) ~= "table" then return false end
    if type(module.water) ~= "function" or type(module.time) ~= "function" or type(crew.draw) ~= "function" then return false end
    local i, position = upvalue(module.water, "position")
    if type(position) ~= "function" then
        print("[mnb_coop] Omaha: the game's side boats have changed; teammates' boats sail beside them")
        return false
    end
    Landing, Strike, theirPosition = module, strike, position
    STRIKE_AT = tonumber(strike.distance) or STRIKE_AT

    -- one local function shared by the whole module: wake, hull, spray, bullet hits all follow it
    debug.setupvalue(module.water, i, function(side, t, bgx)
        local pl = boatOn(side)
        if pl then return pl.x, pl.y, 0, 1 end
        if taken(side) then return -3000, -3000, 0, 1 end
        return position(side, t, bgx)
    end)
    local draw = crew.draw
    crew.draw = function(side, ...)
        if not boatOn(side) then return draw(side, ...) end -- (else his own men stand there)
    end
    -- the shell for the upper boat: not with a teammate in it
    local time = module.time
    module.time = function(...)
        strike.distance = (boatOn(-1) or taken(-1)) and NEVER or STRIKE_AT
        return time(...)
    end
    -- "man down!" and "medic!" are about the lower boat's drawn crew
    if type(module.update) == "function" then
        local v, voice = upvalue(module.update, "voice")
        if type(voice) == "function" then
            debug.setupvalue(module.update, v, function(...)
                if not boatOn(1) and not taken(1) then return voice(...) end
            end)
        end
    end
    return true
end

return landing
