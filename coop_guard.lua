-- =============================================================================
-- PLAYERS CAN'T HURT EACH OTHER'S SOLDIERS (1.9.0, 2026-12-21)
-- The owner: someone "might get a rocket launcher and just shoot" a teammate's men, or kill another
-- player's squad "for funsies and then leave". With the host's option protectTeammates on (it is by
-- default), an allied blast doesn't hurt a soldier of ANOTHER player: rockets, rifle and hand
-- grenades, artillery, mortars, precision strikes, bombs, strafing. A player's own blasts still hurt
-- his own men, as in the game, and every German blast hurts everyone.
--
-- The game never asks who caused a blast before it hurts (exploDamageCheck, urb_engine.lua:45181;
-- read for this, 2026-12-21). Who caused one is found here, on the host, while it is made
-- (createExplosion): its shooter (`dad`), its memorial or ribbon source (a soldier's id), or the
-- strike or weapon hit that is making it (each wrapped below: its arguments name the shooter, or it
-- is an allied support call). A support call's caller isn't recorded by the game: its blasts spare
-- every player's soldiers, the caller's own too (the price of not knowing).
-- Not covered yet: burning ground and flamers, the air burst (it hurts by its own loop), mines.
-- Every blast spared is counted per player who caused it (guard.blocked): shown on lobby cards.
-- =============================================================================
local guard = {}
local net = require("includes/mods/mnb_coop/coop_net")

guard.blocked = {}  -- seat -> blasts of his that would have hurt another player's soldier
guard.spared = 0    -- soldiers spared, all told
local current = nil -- the blast being made: a seat number, "allied" (a player's side, caller unknown) or nil

local squad -- (coop_squad.lua; set by guard.install)

-- protection is on: the host's option, in a co-op battle with teammates
local function active()
    if net.role ~= "host" or net.playerCount() < 2 then return false end
    return net.isOn("protectTeammates", true)
end
guard.active = active

local function troopById(id)
    if id == nil then return nil end
    for _, t in ipairs(type(player) == "table" and player.deployedTroops or {}) do
        if t.id == id then return t end
    end
    return nil
end

-- What one value says about who caused it: a seat, "allied", "axis", or nil (says nothing).
local function sideOf(v)
    if type(v) ~= "table" then return nil end
    local t = v
    if v.faction == nil then
        t = troopById(v.soldierId)
        if not t then return nil end
    elseif v.id ~= nil and not v.health then
        t = troopById(v.id) or v -- (a memorial source is a copy: its soldier, if still here)
    end
    if t.faction == "axis" then return "axis" end
    if t.faction ~= "allied" then return nil end
    local seat = squad and squad.ownerOf(t)
    return seat or "allied"
end

-- the first of the values that says something
local function sourceOf(...)
    for k = 1, select("#", ...) do
        local s = sideOf((select(k, ...)))
        if s then return s end
    end
    return nil
end
guard._sourceOf = sourceOf

-- Is soldier `dude` spared from the blast being made?
function guard.spares(dude)
    if current == nil or current == "axis" or type(dude) ~= "table" or not active() then return false end
    local owner = squad and squad.ownerOf(dude)
    if not owner then return false end            -- nobody's soldier (an NPC, a German)
    if current == owner then return false end      -- his own blast: as in the game
    return true                                     -- another player's, or a support call's
end

-- Runs fn with `src` as the cause of the blasts it makes (unless a blast inside already knows better).
local function within(src, fn, ...)
    local before = current
    current = src or current
    local r = { pcall(fn, ...) }
    current = before
    if not r[1] then error(r[2], 0) end
    return unpack(r, 2)
end
guard._within = within

-- allied support calls (their arguments don't name the caller)
local STRIKES = { "alliedArtyIncoming", "hvyMortarIncoming", "precisionStrikeIncoming", "alliedBomb", "alliedStrafe",
    "p47Strafing", "howitzerArtyIncoming", "wespeArtyIncoming" }
-- ... and the two that German guns fire through as well: only the gun says whose shell it is
-- (wespeArtyIncoming: the Wespe, and 1.0's M7 Priest)
local GERMAN_TOO = { howitzerArtyIncoming = true, wespeArtyIncoming = true }
-- weapon hits whose arguments carry the shooter (bazookaHit: arg4, the soldier) or a thrown
-- grenade's sources (fragBlast: ribbon and memorial sources)
local HITS = { "bazookaHit", "bazookaHit2", "shrekHit", "stuartHit", "greyHit", "pumaHit", "priestHit", "fragBlast",
    "contactFragBlast", "atGrenadeBlast", "molotovBlast" }

function guard.install(squadModule)
    squad = squadModule
    -- every blast: who caused it, while its damage is dealt (createExplosion deals it at once)
    if type(createExplosion) == "function" then
        local coopCreateExplosion = createExplosion
        function createExplosion(tag, x, y, dad, ribbonSource, memorialSource, ...)
            local src = sourceOf(dad, memorialSource, ribbonSource)
            return within(src, coopCreateExplosion, tag, x, y, dad, ribbonSource, memorialSource, ...)
        end
    end
    if type(exploDamageCheck) == "function" then
        local coopExploDamageCheck = exploDamageCheck
        function exploDamageCheck(dude, explo, ...)
            if guard.spares(dude) then
                guard.spared = guard.spared + 1
                if type(current) == "number" then guard.blocked[current] = (guard.blocked[current] or 0) + 1 end
                return
            end
            local score = mnbCoop and mnbCoop.score
            if score then return score.hit(dude, current, coopExploDamageCheck, dude, explo, ...) end -- (the team panel's kills)
            return coopExploDamageCheck(dude, explo, ...)
        end
    end
    -- The game notes who threw a grenade in the campaign only, for its letters home. In Classic too, for your
    -- side's men: without it their blasts were nobody's, so they hurt teammates' men and counted for nobody.
    -- (Only a throw's note: Memorial.launch must stay empty in Classic, ai.lua ~692 passes the soldier instead.)
    local memorial = rawget(_G, "CampaignMemorial")
    if type(memorial) == "table" and type(memorial.grenade) == "function" then
        local coopGrenade = memorial.grenade
        function memorial.grenade(source, ...)
            local noted = coopGrenade(source, ...)
            if noted == nil and type(source) == "table" and source.faction == "allied" and source.id and type(player) == "table"
                and player.gameType == 1 and net.role == "host" and net.playerCount() > 1 then
                noted = { x = source.x, y = source.y, id = source.id, faction = source.faction }
            end
            return noted
        end
    end
    -- A strike only queues its blasts (player.delayedAction, run seconds later by delayUpdate): until
    -- 2026-12-22 they went off with nobody as their cause and hurt everyone. Queued under a name of
    -- ours, they still know.
    function coopAlliedBlast(...) return within("allied", createExplosion, ...) end
    for _, name in ipairs(STRIKES) do
        local fn = rawget(_G, name)
        if type(fn) == "function" then
            _G[name] = function(...)
                -- (a gun's shell names the gun: the German howitzer comes through here too)
                local src = sourceOf(...) or (not GERMAN_TOO[name] and "allied" or nil)
                local queue = type(player) == "table" and player.delayedAction
                local n = type(queue) == "table" and #queue or 0
                local r = { within(src, fn, ...) }
                if src and src ~= "axis" and active() and type(queue) == "table" then
                    for k = n + 1, #queue do
                        if queue[k].action == "createExplosion" then queue[k].action = "coopAlliedBlast" end
                    end
                end
                return unpack(r)
            end
        end
    end
    for _, name in ipairs(HITS) do
        local fn = rawget(_G, name)
        if type(fn) == "function" then
            _G[name] = function(...) return within(sourceOf(...), fn, ...) end
        end
    end
end

-- a new lobby or battle: the counts start over
function guard.reset()
    guard.blocked, guard.spared, current = {}, 0, nil
end

return guard
