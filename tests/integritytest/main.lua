-- The fair-play checks (coop_integrity.lua): what an edited teammate's save gives away, and what
-- an honest one never trips.
local MOD = os.getenv("COOP_DIR")
package.preload["includes/mods/mnb_coop/coop_integrity"] = function() return assert(loadfile(MOD .. "/coop_integrity.lua"))() end
local integrity = require("includes/mods/mnb_coop/coop_integrity")

local fails, passes = 0, 0
local function check(ok, what)
    if ok then passes = passes + 1 else fails = fails + 1 print("FAIL: " .. what) end
end

-- ---- soldiers: what the game makes passes
local function soldier(xp, level, perks, name)
    local p = {}
    for k = 1, perks do p[k] = k end
    return { name = name or "Smith", xp = xp, level = level, perks = p }
end
check(#integrity.soldier(soldier(0, 1, 1)) == 0, "a rookie: nothing")
check(#integrity.soldier(soldier(35, 4, 4)) == 0, "35 XP, level 4, four perks: nothing")
check(#integrity.soldier(soldier(100, 11, 11)) == 0, "a full veteran: nothing")
check(#integrity.soldier(soldier(64, 3, 2)) == 0, "a level behind his XP (XP given without the level): nothing")
check(#integrity.soldier({ name = "Old" }) == 0, "an old soldier without the fields: nothing")
-- ... and what it can't
local r = integrity.soldier(soldier(500, 11, 3))
check(#r == 1 and r[1]:find("500 XP"), "XP above 100: " .. tostring(r[1]))
r = integrity.soldier(soldier(20, 11, 3))
check(#r == 1 and r[1]:find("level 11 with 20 XP"), "level 11 at 20 XP: " .. tostring(r[1]))
r = integrity.soldier(soldier(30, 4, 9))
check(#r == 1 and r[1]:find("9 perks"), "nine perks at level 4: " .. tostring(r[1]))
r = integrity.soldier({ name = "Nan", xp = 0 / 0, level = 1 / 0, perks = {} })
check(#r >= 1, "nonsense numbers are caught, not a crash")

-- ---- the win-point ribbons
local TIERS = { { 204, 34 }, { 205, 68 }, { 206, 102 }, { 207, 136 } }
check(#integrity.ribbons({ 204, 205 }, 80, TIERS) == 0, "two tiers with the points: nothing")
check(#integrity.ribbons({ 204, 205, 206, 207, 208 }, nil, TIERS) == 0, "every tier in order, an older co-op sending no points: nothing")
r = integrity.ribbons({ 207 }, nil, TIERS, function(id) return "R" .. id end)
check(#r == 1 and r[1] == "R207 without R204, which comes first", "the top tier alone: " .. tostring(r[1]))
r = integrity.ribbons({ 204, 205, 206 }, 40, TIERS)
check(#r == 2, "two tiers above 40 points: " .. table.concat(r, "; "))

-- ---- the soldiers seen die
local host = {}
integrity.sawFall(host, "222", "u7", "Duncan")
r = integrity.backFromDead(host, "222", { { coopUid = "u7", name = "Duncan" }, { coopUid = "u8", name = "Ellis" } })
check(#r == 1 and r[1]:find("Duncan died"), "a soldier seen die, back: " .. tostring(r[1]))
check(#integrity.backFromDead(host, "333", { { coopUid = "u7", name = "Duncan" } }) == 0, "another player's soldier with the same id: nothing")
for k = 1, integrity.KEEP_FALLEN + 30 do integrity.sawFall(host, "222", "x" .. k, "X") end
local n = 0
for _ in pairs(host.coopSeenFallen["222"]) do n = n + 1 end
check(n == integrity.KEEP_FALLEN, "the list of the dead stays short (" .. n .. ")")
for k = 1, integrity.KEEP_PLAYERS + 5 do integrity.sawFall(host, "p" .. k, "u", "U") end
n = 0
for _ in pairs(host.coopSeenFallen) do n = n + 1 end
check(n == integrity.KEEP_PLAYERS, "so does the list of players (" .. n .. ")")

-- ---- a whole roster
local R = { TIERS = TIERS, byId = { [204] = { name = "Front Line Service" }, [207] = { name = "Iron Line" } } }
local honest = { soldiers = { { pos = 1, soldier = soldier(55, 6, 5, "Able") }, { pos = 2, soldier = soldier(10, 2, 2, "Baker") } },
    ribs = { 204 }, stats = { diffPoints = 40 } }
check(#integrity.roster(honest, "444", host, R) == 0, "an honest roster: nothing")
local edited = { soldiers = { { pos = 1, soldier = soldier(9999, 11, 21, "Rambo") } }, ribs = { 207 }, stats = { diffPoints = 3 } }
r = integrity.roster(edited, "444", host, R)
check(#r == 4, "an edited one: XP, perks and two for the ribbon (" .. table.concat(r, "; ") .. ")")
check(#integrity.roster({ soldiers = "x", ribs = 7 }, nil, nil, nil) == 0, "junk: nothing, no crash")
local many = { soldiers = {} }
for k = 1, 20 do many.soldiers[k] = { pos = 1, soldier = soldier(999, 11, 21) } end
check(#integrity.roster(many, nil, nil, nil) == integrity.MAX_REASONS, "at most " .. integrity.MAX_REASONS .. " reasons")

-- ---- the card's tooltip
check(#integrity.tipLines({}) == 0, "a plain card: no lines")
local lines = integrity.tipLines({ verified = false, flags = { "a", "b" } })
check(#lines == 4 and lines[1]:find("Steam id") and lines[2]:find("edited"), "unchecked id and flags: " .. table.concat(lines, " | "))

print(("%d passed, %d failed"):format(passes, fails))
love.event.quit(fails == 0 and 0 or 1)
