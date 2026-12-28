-- =============================================================================
-- CO-OP BATTLE SYNC (step 2: watching)
-- The host runs the real battle. Clients get a MIRROR of the host's `player`
-- table and draw it with the game's own draw code; their own simulation is off.
--
--   Host, every frame : notes new effect entries (particles, explosions, cues)
--                       and every sound the game plays.
--   Host, 20 (or 10)/s: one "snap" message with only what changed since the last
--                       one, plus the new effects and sounds. zlib-compressed.
--   Client            : applies it to the mirror, smooths positions between
--                       snaps, and runs the effect lists itself (cue fading,
--                       particle motion in a sandbox where gameplay is switched off).
--
-- How "what changed" works (no list of fields to maintain):
--   * Plain fields of `player` (numbers, strings, nested tables) are diffed
--     against what was last sent. Floats are rounded to 0.01.
--   * Lists of tables (troops, vehicles, deco, buildings...) are diffed per
--     element. Elements are keyed by their table identity on the host, so a list
--     that shifts (blood decals trimmed from the front, a dead troop removed)
--     sends "removed k, added m" instead of resending everything.
--   * Effect lists (SPAWN) are never diffed: new entries go out once, whole.
--
-- Save safety: while watching, the client's real `player` is kept aside and
-- every file write outside coop/ is dropped, so the mirror can never reach the
-- game's save files. Leaving (Esc twice, host ends the battle, disconnect, quit)
-- puts the real `player` back first.
-- =============================================================================
local codec = require("includes/mods/mnb_coop/coop_codec")
local net = require("includes/mods/mnb_coop/coop_net")
local motion = require("includes/mods/mnb_coop/coop_motion") -- positions, in packets of their own
local letters = require("includes/mods/mnb_coop/coop_letters")

local battle = { motion = motion }

battle.viewing = false    -- client: watching the host's battle
battle.hostActive = false -- host: sending a battle
battle.stats = { snapBytes = 0, snapRaw = 0, fullBytes = 0, snaps = 0, sounds = 0 }

local DEL = "\1del" -- "this field is gone" in a delta
local NEW = "\1new" -- "this table starts from nothing" in a delta that says two at once (a field gone and back)
local MAXD = 6      -- nested table depth that is synced
local floor, abs, pi, min, max = math.floor, math.abs, math.pi, math.min, math.max

-- keys of `player` each machine keeps for itself (camera, settings, local weather)
local LOCAL = {
    showDirective = true, -- each player's own Classic directive panel (directiveMenuButton)
    screenx = true,
    screeny = true,
    masterScreenx = true,
    masterScreeny = true,
    memorialx = true,
    memorialy = true,
    gameState = true,
    rainParticles = true,
    fluffBalls = true,
    clouds = true,
    fullScreen = true,
    borderLess = true,
    brutalityWarn = true,
    scrollSpeed = true,
    fadeTimer = true,
}
-- host-only simulation state, never sent (delayed actions run gameplay functions)
-- (coopUnits: the soldiers of the host's other German units, at home)
local HOSTONLY = { delayedAction = true, troopBin = true, coopUnits = true }
-- effect lists: new entries are sent once and each client runs them itself
local SPAWN = {
    particles = true,
    topParticles = true,
    explosions = true,
    textCue = true,
    damageCue = true,
    uiCue = true,
    iconCue = true,
    tipCue = true,
    waterCircles = true,
    mineCircles = true,
}
local SPAWN_CAP = 2000 -- client: oldest effects are dropped above this
-- lists that are lists of tables even while empty
local KNOWN_LISTS = {
    deployedTroops = true,
    deployedVehicles = true,
    neutrals = true,
    planes = true,
    buildings = true,
    placeables = true,
    lootables = true,
    mineField = true,
    deco = true,
    bgPatch = true,
    forest = true,
    rocks = true,
    road = true,
    leaves = true,
    groundType = true,
    losBlockers = true,
    fire = true,
    xmasLights = true,
}
-- moving things: positions and angles are smoothed between snaps
local INTERP = { deployedTroops = true, deployedVehicles = true, neutrals = true, planes = true }
-- element fields each machine keeps for itself (selection is per player)
local ELEM_LOCAL = { selected = true }
-- element fields sent once when the element first arrives, then each machine's
-- own: roof fading follows each player's own mouse (fadeClosestRoof/buildingsUpdate)
local ELEM_INIT = { fading = true, targetRoofAlpha = true, roofAlpha = true }
-- the stars that go round a dazed man's head (ai.lua:14): six angles on every such man in every update. A teammate's
-- window turns them itself, by the game's own degrees a second
local STARS = { star1 = 100, star2 = 300, star3 = -200, star4 = 400, star5 = -300, star6 = 200 }
for f in pairs(STARS) do ELEM_INIT[f] = true end
-- element fields only the host's simulation reads, never sent: Wayfinder's (Gamiseus's
-- pathfinding mod) path on each unit; its timer changes every frame and the path is a list of
-- waypoint tables, which would swell every snapshot for nothing a teammate draws
local ELEM_HOSTONLY = { pathQueue = true, _pfGoalX = true, _pfGoalY = true, _pfRecheckTimer = true,
    _pfSnapTurn = true }
-- The AI's own thoughts, never drawn (2026-12-19, owner: fewer kilobytes). Each one was sent all
-- battle long and is never read by a teammate's window: tests/synctest READS=1 runs their frames
-- (drawing, the mouse on one soldier after another) with every field behind a watcher, and no
-- drawing code, game menu or mod we know reads them (checked by hand: drawFiles, main.lua,
-- Modular Soldiers, German Side, Gamiseus's mods; QuarterMaster's orders only write them, on the
-- host). Left out of the list though unread in that test: what panels the test doesn't open show
-- (shots, hits, combat time, ground, stars), `moving` and `activeShooter` (Modular Soldiers picks
-- a look by them), `targetx`/`targety` (orders), `pinned`, `aim`, `bipod`, `inTree`, `shortcut`.
for _, f in ipairs({ "tacticScore", "stress", "spamTouched", "seeksCover", "temporaryStop", "muddy", "lootSpam",
    "noObserve", "lastGround", "targetDistance", "obstruction", "currentROF", "consShot", "nextReloadAttempt",
    "nextRetreatAt", "nextSupportScan", "spotCalled", "npcImmunity", "latched", "gearTimer", "idleness", "mercySpam",
    "free360", "breathTimer", "stepTimer", "spamTimer", "patrolTimer", "actionTimer", "stateTimer",
    -- game 1.0: the service record's counters and miles walked (soldierStats.lua, read only by the
    -- squad menu, citations and letters, all after the battle on the host) and the Pionier's
    -- wait between jobs (pionier.lua); 6 KB/s together in synctest
    "serviceRecord", "totalGround", "pionierCooldown" }) do
    ELEM_HOSTONLY[f] = true
end
-- another mod's fields that stay on the host (coop_recon.lua)
function battle.hostOnly(names) for _, f in ipairs(names) do ELEM_HOSTONLY[f] = true end end

local function log(fmt, ...)
    if net.isOn("debug", false) then print("[mnb_coop] " .. string.format(fmt, ...)) end
end

local function isLocalKey(k)
    return LOCAL[k] or (type(k) == "string" and k:sub(1, 7) == "option_")
end

local function skipTop(k)
    return type(k) ~= "string" or isLocalKey(k) or HOSTONLY[k] or SPAWN[k]
end

local function skipNewElem(k) return ELEM_LOCAL[k] or ELEM_HOSTONLY[k] end
local function skipElem(k) return ELEM_LOCAL[k] or ELEM_INIT[k] or ELEM_HOSTONLY[k] end

-- ---------------------------------------------------------------- diff engine
local function q(v)
    if v ~= v then return 0 end
    if v == floor(v) or v == math.huge or v == -math.huge then return v end
    return floor(v * 100 + 0.5) / 100
end

-- A short fingerprint of the battle that the host and a teammate's copy work out the same way:
-- who is in it (ids, in order), how hurt (whole health points, of the value as sent) and who is
-- dead, soldiers and vehicles. These fields are never smoothed or changed on the teammate's side,
-- so after an update the copy's fingerprint is the host's, unless the copy went wrong.
-- (owner, 2026-12-18: "can we get auto resync?")
local function fingerprint(p)
    local h = 0
    local function mix(v)
        v = floor(q(v))
        if v ~= v or v == math.huge or v == -math.huge then v = 0 end -- (an endless number: a rule of its own)
        h = (h * 31 + v % 1000003) % 2147483647
    end
    for _, name in ipairs({ "deployedTroops", "deployedVehicles" }) do
        local list, n = p[name], 0
        if type(list) == "table" then
            for i = 1, #list do
                local el = list[i]
                if type(el) == "table" then
                    n = n + 1
                    mix(tonumber(el.id) or 0)
                    mix(tonumber(el.health) or 0)
                    mix(tonumber(el.dead) or 0)
                end
            end
        end
        mix(n)
    end
    return h
end
battle._fingerprint = fingerprint

local function syncable(v)
    local t = type(v)
    return t == "number" or t == "string" or t == "boolean" or t == "table"
end

-- Compares `cur` with `base` (our copy of what was last sent), brings `base` up
-- to date and returns the changes, or nil if nothing changed. `skip(k)` leaves
-- keys out (first level only). `hold(k, v, sent)`: true = this number's change can wait
-- (first level only): `base` keeps what was sent, so it goes out as soon as it can't.
-- `later`: keys not looked at this time once something was sent (first level only).
-- `cut`: what other mods said about their own fields (modCuts), at any depth: "host" never goes, "slow" waits
-- while `wait` is set.
-- A number that runs by itself ("down", "up", in seconds) goes only when it isn't where the teammate's own count has it by
-- now (runCounts), and one with a number for a rule only when it is off by that much, or 0.
local countedFrom = setmetatable({}, { __mode = "k" }) -- base -> { [field] = when it was sent }
local function ruleHolds(base, k, v, sent, rule)
    if type(rule) == "number" then return v == sent or v ~= 0 and abs(v - sent) < rule end
    local at = countedFrom[base] and countedFrom[base][k]
    if not at then return v == sent end
    local passed = love.timer.getTime() - at
    local there = rule == "up" and sent + passed or sent > 0 and max(0, sent - passed) or sent
    return abs(v - there) < 0.15
end
local function diffTable(base, cur, depth, skip, hold, later, cut, wait)
    local d
    for k, v in pairs(cur) do
        local tk = type(k)
        local c = cut and (cut[k] or tk == "number" and cut["#"])
        -- (qmBy: QuarterMaster's note on a shot of whose it is, the whole soldier with all he has)
        if (tk == "string" or tk == "number") and k ~= "qmBy" and not (skip and skip(k)) and not (later and later[k] and base[k] ~= nil)
            and c ~= "host" and not (c == "slow" and wait and base[k] ~= nil) then
            if c == "slow" then c = nil end
            local tv = type(v)
            if tv == "number" then
                v = q(v)
                local sent = base[k]
                local held
                if c and type(sent) == "number" then held = ruleHolds(base, k, v, sent, c)
                else held = sent == v or hold and type(sent) == "number" and hold(k, v, sent) end
                if not held then
                    base[k] = v
                    if c == "down" or c == "up" then
                        countedFrom[base] = countedFrom[base] or {}
                        countedFrom[base][k] = love.timer.getTime()
                    end
                    d = d or {}
                    d[k] = v
                end
            elseif tv == "string" or tv == "boolean" then
                if base[k] ~= v then
                    base[k] = v
                    d = d or {}
                    d[k] = v
                end
            elseif tv == "table" and depth < MAXD then
                local b = base[k]
                if type(b) ~= "table" then
                    b = {}
                    base[k] = b
                    d = d or {}
                    d[k] = diffTable(b, v, depth + 1, nil, nil, nil, c, wait) or {}
                else
                    local sub = diffTable(b, v, depth + 1, nil, nil, nil, c, wait)
                    if sub then
                        d = d or {}
                        d[k] = sub
                    end
                end
            end
        end
    end
    for k in pairs(base) do
        local v = cur[k]
        if v == nil or not syncable(v) or (skip and skip(k)) or (type(v) == "table" and depth >= MAXD) then
            base[k] = nil
            d = d or {}
            d[k] = DEL
        end
    end
    return d
end

local function applyDelta(target, d)
    for k, v in pairs(d) do
        if v == DEL then
            target[k] = nil
        elseif type(v) == "table" then
            local t = target[k]
            if type(t) ~= "table" or v[NEW] then
                t = {}
                target[k] = t
            end
            applyDelta(t, v)
        elseif k ~= NEW then
            target[k] = v
        end
    end
end

-- Puts a later delta on top of an earlier one: the two in one. `d` is left as it is, `into` is the caller's own.
local function mergeDelta(into, d)
    for k, v in pairs(d) do
        if type(v) == "table" then
            local t = into[k]
            if type(t) ~= "table" or v[NEW] then
                local gone = t == DEL
                t = {}
                if gone then t[NEW] = true end
                into[k] = t
            end
            mergeDelta(t, v)
        else
            into[k] = v
        end
    end
    return into
end

-- Timers: the game counts a dozen of them down on every unit, every frame (ai.lua:9-12), and
-- they were most of what went over the line (tests/synctest, FIELDS=1). A teammate's screen needs to know
-- that one runs, not its hundredths: a change under a second waits, unless the timer starts or
-- runs out with it. `flagged` (a German you can see) is one: below 2.5 he fades away
-- (drawFiles.lua:489), so the teammate's side counts that one down itself (battle.clientUpdate).
local isTimer = setmetatable({}, { __index = function(t, k)
    local yes = type(k) == "string" and (k == "flagged" or k:find("Timer$") ~= nil or k:find("CoolDown$") ~= nil)
    t[k] = yes
    return yes
end })
-- Countdowns a teammate's side only asks "above zero?" of (drawFiles.lua:265 and 847: the running
-- and dazed marks; main.lua:7923-8518: who a number key picks; Modular Soldiers: a firing
-- soldier's look). They go out only when that answer changes (2026-12-19: 0.3 KB/s each).
local SIGN_ONLY = { confused = true, retreating = true, activeShooter = true }
-- Counters that change with every shot and that only a panel shows, or nothing but the host's own rules
-- reads. They keep coming, a couple of seconds late: a unit's all at once, each unit in its turn.
local SLOW = { momentum = true, shotsRecieved = true, combatTime = true, damageRecieved = true, damageDealt = true,
    shots = true, hits = true, longShot = true }
local SLOW_TOP = { classicRibbons = true, battleRecords = true, mnb2TotalShots = true, mnb2EnemyShots = true, mnb2Shots = true,
    mnb2Hits = true, mnb2EnemyHits = true, mnb2TotalShotsRecieved = true, fightIntensity = true, highGroundAngle = true }
local SLOW_TURN = 48 -- updates; three times as many for the men no player commands
-- the same for how many rounds are in the gun of a man no player commands (no panel shows it), while it is the same gun
local SLOW_GUN = { weapon = true }
local function holdTimer(k, v, sent)
    if SIGN_ONLY[k] then return (v > 0) == (sent > 0) end
    if not isTimer[k] then return false end
    if v <= 0 and sent <= 0 then return true end
    return (v > 0) == (sent > 0) and abs(v - sent) < 1
end

-- effect entries are copied flat: their scalar fields only (an explosion's
-- `dad` is the whole shooter, not needed to draw it)
local function flatCopy(t)
    local c = {}
    for k, v in pairs(t) do
        local tv = type(v)
        if tv == "number" then c[k] = q(v) elseif tv == "string" or tv == "boolean" then c[k] = v end
    end
    return c
end

-- Particles have some 25 fields, most at the value addParticle starts them with
-- (particlesSystem.lua:126-148) or read only by the host's own update. Those stay home; the
-- teammate's side fills the first kind in again.
local PARTICLES = { particles = true, topParticles = true }
local PARTICLE_START = { scale = 1, lob = 0, faction = "", bounce = 0, walled = 0, shrink = 0, drift = 0, spin = 0, velocity = 0, drag = 0,
    fade = 0, expand = 0, trail = "", replaceable = 0 }
local PARTICLE_HOST = { targetRotation = true, once = true, bounced = true, wallImmune = true, bounceAngle = true,
    waterSplash = true, immunity = true, sounded = true, nextFrame = true }

-- Looks are made on each machine (owner, 2026-12-19: after a gib the teammate's game crawled;
-- "blood spatter... we shouldn't worry about that", but grenades must land in the same place).
-- A gib throws 20 to 35 body parts (gib, ripArm, shredLeg: urb_engine.lua:20451-20820), and
-- each flying part drops blood behind it: its `trail`, a 1 in 4 chance twice a frame
-- (particlesSystem.lua:6541-6609). That is hundreds of drops a second, and each one went
-- whole through the ordered stream. The teammate's screen fell behind, and the host then
-- slowed the updates for them. Effects were also most of every update (tests/synctest FIELDS=1:
-- an explosion's 20 sparks, 10-40 specks, fireballs and smoke, a missed shot's dirt). Now:
--   * trail drops are never sent: each machine drops its own behind whatever flies
--     (moveParticles), grenades' smoke included;
--   * every other look goes as a seed: the kind it was made as, x, y, angle, and whatever the
--     game changed on it right after making it (the explosion's smoke gets its own scale, alpha
--     and growth, urb_engine.lua:11754; a vehicle's casing more speed, ai.lua:3722). Each machine
--     makes its own with the game's addParticle: same spot, its own random flight.
-- What matters goes whole, as before (WHOLE): grenades and what flies to a place, flares,
-- smoke screens, parachutes, papers and props you pick up, the rounds that land as loot
-- (`replaceable`), wreck parts. So does a particle the game's particle update already moved
-- before the host looked at it (its changes can't be told from the game's own).
-- These are the kinds passed to addParticle (it calls "waterDrips" "waterDrip"). Each TRAIL kind
-- is made only by a trail (checked in the game's code, 2026-12-19).
local TRAIL = { bloodDrip = true, smokeDrip = true, gasDrip = true, wpDrip = true, burnDrip = true, flareDrip = true,
    waterDrips = true, someDrips = true }
local WHOLE = { fragGrenade = true, fragGrenade2 = true, molotovPart = true, contactGrenadePart = true, blendkorperPart = true,
    atGrenadePart = true, kitchenSinkPart = true, flarePart = true, redFlarePart = true, rifleGrenade = true,
    leuchtGrenade = true, rocketGrenade = true, stielgranate = true, bouncingBetty = true, fish = true, intelPaper = true,
    actionablePaper = true, intelMap = true, pamphlet = true, pamphletSmall = true, carWheel = true, cartWheel = true }
local WHOLE_PATTERNS = { "^parachute", "Prop$", "[Ss]mokeGrenade$", "[Ss]mokeScreen%d*$", "SmokeBall$", "^liveRound",
    "^panzer4_", "^opel_", "^stuart_", "^flakPanzer_", "^car_debris" }
local seedable = setmetatable({}, { __index = function(t, kind)
    local yes = type(kind) == "string" and not TRAIL[kind] and not WHOLE[kind]
    if yes then
        for _, pat in ipairs(WHOLE_PATTERNS) do if kind:find(pat) then yes = false break end end
    end
    t[kind] = yes
    return yes
end })
local made = setmetatable({}, { __mode = "k" }) -- host: particle -> its seed, or false for a trail drop
-- host: how many times the game's particle updates have run, and whether one is running now
-- (a particle made before the last one ran, or during it, has been moved since: it goes whole)
local particleRounds, inParticleUpdate = 0, false

local function effectCopy(list, t)
    local c = flatCopy(t)
    if PARTICLES[list] then
        for k, v in pairs(c) do if PARTICLE_HOST[k] or PARTICLE_START[k] == v then c[k] = nil end end
    end
    return c
end

-- ---------------------------------------------------------------- host capture
local keyOf = setmetatable({}, { __mode = "k" }) -- element table -> network key
local nextKey = 0

local function newCaptureState()
    return { top = {}, lists = {}, mode = {} }
end

-- units: one of the lists of moving things. packets: their places go in packets of their own
-- (coop_motion.lua) while they move.
-- What other mods say about the fields they keep in a battle, so that a battle with them isn't heavier than it has to be:
--   mnbCoopExtensions.sync = { { battle = { myMod = { plans = "host", score = "slow" } }, units = { myMod = { path = "host" } },
--       lists = { myMarks = { left = "slow" } } }, ... }
-- `battle` is about `player`, `units` about each soldier, vehicle and neutral, `lists` about what is in any other list of
-- `player`, by the list's name. "host": only the host's rules read it, so it is never sent. "slow": it may arrive some
-- seconds late (SLOW_TURN). "down" and "up": seconds that run by themselves, so the teammate's window counts them. A number:
-- it goes when it has changed by that much. A table goes one level deeper, and "#" stands for every number. Each mod appends its own.
-- (first QuarterMaster's own: every particle a mod makes with it has seconds left)
local OWN_RULES = { lists = { qmParticles = { lifeSpan = "down" }, qmTopParticles = { lifeSpan = "down" } } }
local function modCuts(what)
    local ext = rawget(_G, "mnbCoopExtensions")
    local list = type(ext) == "table" and ext.sync
    local all
    local function add(into, from)
        for k, v in pairs(from) do
            if type(v) == "table" then
                if into[k] ~= "host" then
                    if type(into[k]) ~= "table" then into[k] = {} end
                    add(into[k], v)
                end
            elseif v == "host" or into[k] == nil and (v == "slow" or v == "down" or v == "up" or type(v) == "number") then
                into[k] = v
            end
        end
    end
    list = { OWN_RULES, unpack(type(list) == "table" and list or {}) }
    for _, one in ipairs(list) do
        if type(one) == "table" and type(one[what]) == "table" then
            all = all or {}
            add(all, one[what])
        end
    end
    return all
end

local function captureList(lb, cur, fresh, units, packets, tick, cut)
    local keys, n = {}, 0
    local d = nil
    local elems = lb.elems
    local now = packets and love.timer.getTime()
    local key, slow -- the unit being compared, and whether its slow counters wait this time
    -- how long an enemy stays seen: a teammate's side counts a man's down by itself (battle.clientUpdate) and
    -- only fades him below 2.5, so it hears of it when its own count would come out wrong there
    lb.seenAt = lb.seenAt or {}
    local function holdSeen(v, sent)
        local theirs = max(0.01, sent - (now - (lb.seenAt[key] or 0)))
        if (v > 0) == (sent > 0) and (v <= 0 or abs(min(v, 3.2) - min(theirs, 3.2)) < 0.6) then return true end
        lb.seenAt[key] = now
        return false
    end
    local function hold(f, v, sent)
        if packets and motion.FIELDS[f] then return motion.isMoving(key, now) end
        if slow and SLOW[f] then return true end
        if f == "flagged" and packets and units == "men" then return holdSeen(v, sent) end
        return holdTimer(f, v, sent)
    end
    lb.born = nil -- the ones new in this update
    for i = 1, #cur do
        local el = cur[i]
        if type(el) == "table" then
            local k = keyOf[el]
            if not k then
                nextKey = nextKey + 1
                k = nextKey
                keyOf[el] = k
            end
            n = n + 1
            keys[n] = k
            local be = elems[k]
            local ed
            if not be then
                be = {}
                elems[k] = be
                ed = diffTable(be, el, 1, skipNewElem, nil, nil, cut) or {}
                for f in pairs(ELEM_INIT) do be[f] = nil end -- sent once, never diffed again
                lb.born = lb.born or {}
                lb.born[k] = true
            else
                key = k
                local commanded = el.playerControlled == 1
                slow = tick ~= nil and (k + tick) % (commanded and SLOW_TURN or SLOW_TURN * 3) ~= 0
                local gun, sent = el.weapon, be.weapon
                local same = slow and units and not commanded and type(gun) == "table" and type(sent) == "table" and gun.name == sent.name
                    and gun.tag == sent.tag
                ed = diffTable(be, el, 1, skipElem, units and hold or nil, same and SLOW_GUN or nil, cut, slow)
            end
            if ed then
                d = d or {}
                d.e = d.e or {}
                d.e[k] = ed
            end
        end
    end
    local old = lb.order
    local same = not fresh and #old == n
    if same then
        for i = 1, n do if old[i] ~= keys[i] then
                same = false
                break
            end end
    end
    if not same then
        d = d or {}
        local inNew = {}
        for i = 1, n do inNew[keys[i]] = true end
        local rm, kept = {}, {}
        for i = 1, #old do
            local k = old[i]
            if inNew[k] then kept[#kept + 1] = k else
                rm[#rm + 1] = k
                elems[k] = nil
            end
        end
        local appendOnly = not fresh and #kept <= n
        if appendOnly then
            for i = 1, #kept do if kept[i] ~= keys[i] then
                    appendOnly = false
                    break
                end end
        end
        if appendOnly then
            if #rm > 0 then d.rm = rm end
            if n > #kept then
                local add = {}
                for i = #kept + 1, n do add[#add + 1] = keys[i] end
                d.add = add
            end
        else
            d.o = keys
        end
        lb.order = keys
    end
    return d
end

-- Everything that changed in `player` since `st` was last captured.
-- A fresh `st` gives the full state.
local function capture(st)
    local p = player
    local msg = {}
    for k, v in pairs(p) do
        if not skipTop(k) and type(v) == "table" and st.mode[k] ~= "list"
            and (KNOWN_LISTS[k] or type(v[1]) == "table") then
            st.mode[k] = "list"
        end
    end
    local lr
    for k in pairs(st.mode) do
        local v = p[k]
        -- stops being a list: gone, not a table, or a table of plain fields now
        if type(v) ~= "table" or (not KNOWN_LISTS[k] and next(v) ~= nil and type(v[1]) ~= "table") then
            st.mode[k] = nil
            if st.lists[k] then
                st.lists[k] = nil
                lr = lr or {}
                lr[#lr + 1] = k
            end
        end
    end
    msg.lr = lr
    -- (st.tick: the host's own running copy; its slow counters wait for their turn)
    st.tick = st.tick and st.tick + 1
    if not st.cut then st.cut = { battle = modCuts("battle"), units = modCuts("units"), lists = modCuts("lists") or {} } end
    local wait = st.tick ~= nil and st.tick % SLOW_TURN ~= 0
    msg.s = diffTable(st.top, p, 0, function(k) return skipTop(k) or st.mode[k] == "list" end, nil, wait and SLOW_TOP or nil,
        st.cut.battle, wait)
    local l
    for k in pairs(st.mode) do
        local lb = st.lists[k]
        local fresh = false
        if not lb then
            lb = { order = {}, elems = {} }
            st.lists[k] = lb
            fresh = true
        end
        local ld = captureList(lb, p[k], fresh, INTERP[k] and (k == "deployedTroops" and "men" or "units"), INTERP[k] and st.packets, st.tick, INTERP[k] and st.cut.units or st.cut.lists[k])
        if ld then
            l = l or {}
            l[k] = ld
        end
    end
    msg.l = l
    return msg
end

-- client: the seconds other mods let run ("down" and "up" in modCuts)
local function onlyCounts(cut)
    local out
    for k, c in pairs(cut or {}) do
        if type(c) == "table" then c = onlyCounts(c) elseif c ~= "down" and c ~= "up" then c = nil end
        if c then
            out = out or {}
            out[k] = c
        end
    end
    return out
end
local function count(t, rules, dt)
    for k, c in pairs(rules) do
        if k == "#" then
            for _, v in ipairs(t) do if type(v) == "table" and type(c) == "table" then count(v, c, dt) end end
        else
            local v = t[k]
            if type(c) == "table" then
                if type(v) == "table" then count(v, c, dt) end
            elseif type(v) == "number" then
                if c == "up" then t[k] = v + dt elseif v > 0 then t[k] = max(0, v - dt) end
            end
        end
    end
end
local function runCounts(view, dt)
    if not view.counts then
        view.counts = { battle = onlyCounts(modCuts("battle")), units = onlyCounts(modCuts("units")), lists = onlyCounts(modCuts("lists")) }
    end
    local r = view.counts
    if r.battle then count(player, r.battle, dt) end
    for name in pairs(r.units and INTERP or {}) do
        for _, u in ipairs(type(player[name]) == "table" and player[name] or {}) do count(u, r.units, dt) end
    end
    for name, rules in pairs(r.lists or {}) do
        for _, e in ipairs(type(player[name]) == "table" and player[name] or {}) do if type(e) == "table" then count(e, rules, dt) end end
    end
end

-- current contents of every effect list, for a full state
local function spawnContents()
    local sp = {}
    for name in pairs(SPAWN) do
        local list = player[name]
        local items = {}
        if type(list) == "table" then
            for i = 1, #list do
                if type(list[i]) == "table" and made[list[i]] ~= false then items[#items + 1] = effectCopy(name, list[i]) end
            end
        end
        sp[name] = items
    end
    return sp
end

-- ---------------------------------------------------------------- sounds
-- One wrapper on the Source methods catches every sound the game plays (it plays
-- clones of global Sources: `_G["huh"..n]:clone():play()`). The host names each
-- Source by its global, clones inherit the name; clients play the same global.
local nameOf = setmetatable({}, { __mode = "k" })
-- A Source another mod made itself (not loaded into a game global), under the name of the
-- global that mod keeps it in on every machine: mnbCoopExtensions.sourceNames[src] = name
-- (2026-12-14, German Side: its recorded line, its silent line). First, because a mod that
-- moves the game's Sources between globals would otherwise get its own under a game name.
local function extName(src)
    local ext = rawget(_G, "mnbCoopExtensions")
    local names = type(ext) == "table" and ext.sourceNames
    return type(names) == "table" and names[src] or nil
end
local instId = setmetatable({}, { __mode = "k" }) -- host: looping instance -> id
local nextInst = 0
local lastNameScan = -100
local rawPlay, rawStop, rawClone

local function scanSourceNames()
    lastNameScan = love.timer.getTime()
    for k, v in pairs(_G) do
        if type(k) == "string" and type(v) == "userdata" and not nameOf[v] then
            local ok, isSource = pcall(function() return v:typeOf("Source") end)
            if ok and isSource then nameOf[v] = k end
        end
    end
    -- QuarterMaster's sound lines ([sound_lines], QM.Sounds.line) that a mod plays by their id are in no global:
    -- "@id@number", see qmSource
    local qm = rawget(_G, "QM")
    local sounds = type(qm) == "table" and rawget(qm, "Sounds")
    for id, list in pairs(type(sounds) == "table" and type(sounds.sources) == "table" and sounds.sources or {}) do
        for i, src in ipairs(type(list) == "table" and list or {}) do nameOf[src] = nameOf[src] or "@" .. id .. "@" .. i end
    end
end

-- client: the source behind such a name, loaded as QuarterMaster does at a line's first use
local function qmSource(name)
    local id, i = name:match("^@(.+)@(%d+)$")
    local qm = rawget(_G, "QM")
    local sounds = id and type(qm) == "table" and rawget(qm, "Sounds")
    local line = type(sounds) == "table" and type(sounds.lines) == "table" and sounds.lines[id]
    if not line or type(sounds.sources) ~= "table" then return nil end
    if sounds.sources[id] == nil then
        local load = rawget(_G, "__qm_sound_sources")
        local ok, list = pcall(function() return load(line.files, "static", 1, false) end)
        sounds.sources[id] = ok and list or false
    end
    return sounds.sources[id] and sounds.sources[id][tonumber(i)] or nil
end

-- host: the vehicle a loop belongs to. The game keeps each one's engine and tracks in globals of its own,
-- _G["opelIdle" .. id] (urb_engine.lua:29923-36959), which a teammate's machine doesn't have.
local VEHICLE_LOOPS = { "jeepIdle", "opelIdle", "opelWheel", "deuceIdle", "clownIdle", "goliathIdle", "bikeIdle",
    "horseCartIdle", "horseCartTrack", "tankTurretMove", "medTankIdle", "lightTankIdle", "hvyTankIdle", "hvyTankIdle2",
    "pantherIdle", "panzerTrackSound", "stugTrackSound", "tigerTrackSound", "pantherTrackSound" }
local function vehicleOf(src)
    for _, v in ipairs(type(player) == "table" and type(player.deployedVehicles) == "table" and player.deployedVehicles or {}) do
        if type(v) == "table" and v.id ~= nil then
            for _, loop in ipairs(VEHICLE_LOOPS) do
                if rawget(_G, loop .. v.id) == src then return v.id, loop end
            end
        end
    end
end

local H = nil -- host battle state
local C = nil -- client view state

-- The game's addParticle, wrapped (mnb_coop_main.lua): while the host sends a battle, it notes
-- which new particles are trail drops and which are looks, by the kind they were made as (the
-- particle's own `typez` can differ from it), with the fields addParticle gave it: what differs
-- from those when the host sends it is what the game changed afterwards.
function battle.wrapAddParticle(orig)
    if type(orig) ~= "function" then return orig end
    return function(particle, kind, x, y, r, ...)
        orig(particle, kind, x, y, r, ...)
        if battle.hostActive and type(particle) == "table" and type(kind) == "string" then
            if TRAIL[kind] then
                made[particle] = false
            elseif seedable[kind] and type(x) == "number" and type(y) == "number" and not inParticleUpdate then
                local start = {}
                for k, v in pairs(particle) do
                    local tv = type(v)
                    if tv == "number" or tv == "string" or tv == "boolean" then start[k] = v end
                end
                made[particle] = { kind = kind, x = x, y = y, r = tonumber(r) or 0, start = start, round = particleRounds }
            end
        end
    end
end

-- The game's particleUpdate and topParticleUpdate, wrapped (mnb_coop_main.lua): counted, see above.
function battle.wrapParticleUpdate(orig)
    if type(orig) ~= "function" then return orig end
    return function(...)
        inParticleUpdate = true
        orig(...)
        inParticleUpdate = false
        particleRounds = particleRounds + 1
    end
end

-- Sound distance. The game sets a sound's loudness from how far its source is from
-- the camera (volumeScale gfx.lua:13, gunScale/stepScale/ambiantScale/exploScale
-- urb_engine.lua:17285-17364), as in `clone:setVolume(stepScale(dude)/2.3)`. The host
-- notes the scale call just before a setVolume: where the sound is and the factor on
-- top; each teammate works the loudness out again from their own camera.
local SCALE_CODE = { volumeScale = "v", gunScale = "g", stepScale = "s", exploScale = "e", ambiantScale = "a" }
local SCALE_NAME = {}
for name, code in pairs(SCALE_CODE) do SCALE_NAME[code] = name end
local lastScale = nil -- the scale call waiting for its setVolume
local soundPlace = setmetatable({}, { __mode = "k" })
local DEFAULT_FACTOR = 1 / 2.3 -- the game's usual factor, for a sound silent on the host's camera

for name, code in pairs(SCALE_CODE) do
    local orig = rawget(_G, name)
    if type(orig) == "function" then
        _G[name] = function(a, b, ...)
            local v = orig(a, b, ...)
            if H then
                local x, y
                if code == "a" then x, y = a, b elseif type(a) == "table" then x, y = a.x, a.y end
                if type(x) == "number" and type(y) == "number" and type(v) == "number" then
                    lastScale = { k = code, x = x, y = y, v = v }
                end
            end
            return v
        end
    end
end

-- host: the setVolume right after a scale call belongs to that place. Gives { k, x, y, f }, or nil
local function takePlace(vol)
    local s = lastScale
    lastScale = nil
    if not s or type(vol) ~= "number" then return nil end
    local factor = s.v > 0 and vol / s.v or DEFAULT_FACTOR
    if factor < 0 or factor > 2 then return nil end
    return { k = s.k, x = s.x, y = s.y, f = factor }
end
local function noteVolume(src, vol) soundPlace[src] = takePlace(vol) end

-- A mod with sounds of its own that aren't in the game's globals (made of several sources, picked by chance, few at a
-- time) can have a teammate's window play them itself:
--   mnbCoopExtensions.cues[mod] = function(name, volume, pitch, spot) ... end   on every machine. volume is for this
--       window's camera, spot = { x, y } or nil
--   mnbCoop.battle.cue(mod, name, place, volume, pitch)   the host, for each sound. place: { x, y } with volume as it is
--       up close, one from takePlace, or nil for a sound that comes from nowhere
--   mnbCoop.battle.takePlace(volume)   where the game's last call of stepScale, gunScale or one of the others was for
--   mnbCoop.battle.unheard = true      while it plays its own sources, so that they aren't sent as well
battle.takePlace = function(vol) if H then return takePlace(vol) end end
function battle.cue(mod, name, place, volume, pitch)
    lastScale = nil
    if not H or #H.snd >= 48 then return end
    volume, pitch = tonumber(volume) or 1, tonumber(pitch) or 1
    local ev = { n = mod .. "@" .. name, v = q(volume), p = q(pitch) }
    if type(place) == "table" and tonumber(place.x) and tonumber(place.y) then
        ev.k, ev.x, ev.y = place.k or "s", floor(place.x + 0.5), floor(place.y + 0.5)
        ev.f = q(place.f and place.f * volume or volume)
    end
    H.snd[#H.snd + 1] = ev
end

-- client: this machine's loudness for a placed sound, or nil
local function placedVolume(ev)
    local fn = SCALE_NAME[ev.k]
    local x, y, f = tonumber(ev.x), tonumber(ev.y), tonumber(ev.f)
    if not fn or not x or not y or not f or type(_G[fn]) ~= "function" then return nil end
    local ok, v
    if ev.k == "a" then ok, v = pcall(_G[fn], x, y) else ok, v = pcall(_G[fn], { x = x, y = y }) end
    if not ok or type(v) ~= "number" then return nil end
    return math.max(0, math.min(1, v * f))
end
battle.placedVolume = placedVolume

-- long sounds that aren't loops but still change while playing (tracked like loops)
local LONG_SOUNDS = { introTune = true }
local lastSentVol = setmetatable({}, { __mode = "k" })

local function hostNoteSound(src)
    if battle.unheard then return end
    local name = extName(src) or nameOf[src]
    if not name and love.timer.getTime() - lastNameScan > 2 then
        scanSourceNames()
        name = nameOf[src]
    end
    if not name or #H.snd >= 48 then return end
    if player.reconTest and battle.ownSounds and battle.ownSounds[name] then return end -- (every window makes these itself)
    local okv, vol = pcall(src.getVolume, src)
    local okp, pitch = pcall(src.getPitch, src)
    local ev = { n = name, v = okv and q(vol) or 1, p = okp and q(pitch) or 1 }
    local place = soundPlace[src]
    if place then
        ev.k, ev.x, ev.y, ev.f = place.k, math.floor(place.x + 0.5), math.floor(place.y + 0.5), q(place.f)
    end
    local okl, looping = pcall(src.isLooping, src)
    looping = okl and looping
    if looping or LONG_SOUNDS[name] then
        -- (played again while still tracked: the teammate's old copy stops first, or it
        -- would play on with nobody left to stop it)
        if instId[src] then H.snd[#H.snd + 1] = { s = instId[src] } end
        nextInst = nextInst + 1
        instId[src] = nextInst
        lastSentVol[src] = ev.v
        ev.i = nextInst
        if looping then
            ev.l = 1
            local id, loop = vehicleOf(src)
            if id then
                ev.d = id
                if name == loop .. id then ev.n = loop end
            end
        end
    end
    H.snd[#H.snd + 1] = ev
end

-- host: a tracked sound (a loop, or a long one) got a new loudness after it started:
-- tensionLoop as the front moves (urb_engine.lua:6416-6448), introTune fading out
-- (main.lua:4352). Sounds placed by distance (engines: their setVolume follows a gunScale)
-- aren't sent: each teammate works those out from their own camera (updateLoopVolumes).
local function hostNoteVolume(src, vol)
    local id = instId[src]
    if not id or soundPlace[src] or type(vol) ~= "number" or #H.snd >= 48 then return end
    local last = lastSentVol[src]
    if last and math.abs(last - vol) < 0.02 and not (vol == 0 and last ~= 0) then return end
    lastSentVol[src] = q(vol)
    H.snd[#H.snd + 1] = { u = id, v = q(vol) }
end

local function hookSources()
    local okd, sd = pcall(love.sound.newSoundData, 16)
    if not okd then return false end
    local oks, src = pcall(love.audio.newSource, sd)
    if not oks or not src then return false end
    local mt = getmetatable(src)
    local methods = type(mt.__index) == "table" and mt.__index or mt
    rawPlay, rawStop, rawClone = methods.play, methods.stop, methods.clone
    if not (rawPlay and rawStop and rawClone) then return false end
    local rawSetVolume = methods.setVolume
    methods.play = function(s, ...)
        -- clients only hear the host's sounds, plus their own view keys' clicks
        if battle.viewing and not battle.localSound then return false end
        if H then pcall(hostNoteSound, s) end
        lastScale = nil
        return rawPlay(s, ...)
    end
    if rawSetVolume then
        methods.setVolume = function(s, v, ...)
            if H then
                pcall(noteVolume, s, v)
                pcall(hostNoteVolume, s, v)
            end
            return rawSetVolume(s, v, ...)
        end
    end
    -- the game stops everything at once when a battle ends (urb_engine.lua:5684, 5711):
    -- teammates still watching the mission report stop theirs too
    local rawStopAll = love.audio.stop
    if type(rawStopAll) == "function" then
        love.audio.stop = function(...)
            if H and select("#", ...) == 0 then
                H.snd[#H.snd + 1] = { sa = 1 }
                for s in pairs(instId) do instId[s] = nil end
            end
            return rawStopAll(...)
        end
    end
    methods.stop = function(s, ...)
        if H and instId[s] then
            H.snd[#H.snd + 1] = { s = instId[s] }
            instId[s] = nil
        end
        return rawStop(s, ...)
    end
    methods.clone = function(s, ...)
        local c = rawClone(s, ...)
        local name = extName(s) or nameOf[s]
        if name and c then nameOf[c] = name end
        return c
    end
    return true
end
battle.soundHooked = hookSources()

local function clientPlaySounds(list)
    for _, ev in ipairs(list) do
        if ev.sa then
            -- the host stopped every sound (a battle ended)
            for id, c in pairs(C.inst) do
                pcall(rawStop, c)
                C.inst[id] = nil
            end
        elseif ev.u then
            -- a tracked sound got a new loudness on the host
            local c = C.inst[ev.u]
            if c and (C.instName and C.instName[c]) ~= "ddayExploLoop" then -- (that one: my camera)
                pcall(c.setVolume, c, math.max(0, math.min(1, tonumber(ev.v) or 1)))
            end
        elseif ev.s then
            local c = C.inst[ev.s]
            if c then
                pcall(rawStop, c)
                C.inst[ev.s] = nil
            end
        elseif type(ev.n) == "string" and not (ev.i and C.inst[ev.i]) then -- (already playing here)
            local base = rawget(_G, ev.n)
            local mod, cue = ev.n:match("^([^@]+)@(.+)$")
            if base == nil and not mod then base = qmSource(ev.n) end
            if mod then
                local ext = rawget(_G, "mnbCoopExtensions")
                local fn = type(ext) == "table" and type(ext.cues) == "table" and ext.cues[mod]
                if type(fn) == "function" then
                    battle.localSound = true
                    local ok, err = pcall(fn, cue, placedVolume(ev) or tonumber(ev.v) or 1, max(0.01, tonumber(ev.p) or 1),
                        ev.k and { x = tonumber(ev.x), y = tonumber(ev.y) } or nil)
                    battle.localSound = false
                    if not ok then log("a mod's sound: %s", tostring(err)) end
                end
            elseif type(base) == "userdata" then
                local ok, c = pcall(rawClone, base)
                if ok and c then
                    -- a placed sound: as loud as it is from this player's own camera
                    pcall(c.setVolume, c, placedVolume(ev) or tonumber(ev.v) or 1)
                    pcall(c.setPitch, c, math.max(0.01, tonumber(ev.p) or 1))
                    if ev.i then
                        if ev.l then pcall(c.setLooping, c, true) end
                        C.inst[ev.i] = c
                        C.instName = C.instName or setmetatable({}, { __mode = "k" })
                        C.instName[c] = ev.d and ev.n .. ev.d or ev.n
                    end
                    pcall(rawPlay, c)
                end
            end
        end
    end
end

-- client, every frame: a vehicle's engine and track loops get louder and quieter with how far
-- the vehicle is from this player's camera. The game does it on the host every frame
-- (vehicleSound, urb_engine.lua:21654-21693: `_G["opelIdle"..dude.id]:setVolume(gunScale(dude))`),
-- but a loop starts before its first setVolume, so it reached teammates at the host's
-- full volume and stayed there: a half-track's engine was heard at full volume wherever
-- it was. The loop's name ends with its vehicle's id.
local function updateLoopVolumes()
    if not (C and C.inst and C.instName) or type(player) ~= "table" then return end
    local scale = rawget(_G, "gunScale")
    if type(scale) ~= "function" then return end
    local byId = {}
    for _, v in ipairs(type(player.deployedVehicles) == "table" and player.deployedVehicles or {}) do
        if type(v) == "table" and v.id ~= nil then byId[tostring(v.id)] = v end
    end
    for _, c in pairs(C.inst) do
        local name = C.instName[c]
        local digits = type(name) == "string" and name:match("%d+$")
        if name == "ddayExploLoop" then
            -- the beach's distant explosions: quieter the further right the camera is
            -- (urb_engine.lua:6466), from my own camera
            local sx = tonumber(player.screenx) or 0
            pcall(c.setVolume, c, math.max(0, math.min(1, (100 - sx / 100) / 100)))
        elseif digits then
            -- (the id is the longest tail of digits that is a vehicle: "hvyTankIdle2" .. id)
            local v
            for k = 1, #digits do
                v = byId[digits:sub(k)]
                if v then break end
            end
            if v and type(v.x) == "number" and type(v.y) == "number" then
                local ok, vol = pcall(scale, v)
                if ok and type(vol) == "number" then pcall(c.setVolume, c, math.max(0, math.min(1, vol))) end
            end
        end
    end
end
battle._updateLoopVolumes = updateLoopVolumes

-- ---------------------------------------------------------------- image globals
-- Some things the battle draw uses are globals the host sets while building the
-- map, not `player` fields: the background `bg` is `love.graphics.newImage(
-- "sprites/mudBg.png")` in preGameAdmin. The host remembers which file every
-- image came from and sends the file names of these globals; clients load the
-- same files (and get their own back when they stop watching).
local IMAGE_GLOBALS = { "bg" }
local imagePath = setmetatable({}, { __mode = "k" })

do
    local realNewImage = love.graphics.newImage
    love.graphics.newImage = function(src, ...)
        local img = realNewImage(src, ...)
        if type(src) == "string" and img then imagePath[img] = src end
        return img
    end
end

-- host: { name = path } for the image globals (only changed ones unless `all`)
local function imageGlobals(sent, all)
    local out
    for _, name in ipairs(IMAGE_GLOBALS) do
        local path = imagePath[rawget(_G, name)]
        if path and (all or sent[name] ~= path) then
            sent[name] = path
            out = out or {}
            out[name] = path
        end
    end
    return out
end

local imageCache = {}
local function safeImagePath(path)
    return type(path) == "string" and #path < 200 and not path:find("%.%.") and path:match("^[%w_/%-%.]+%.png$") ~= nil
end

-- client
local function applyImageGlobals(list)
    for name, path in pairs(list) do
        local known = false
        for _, n in ipairs(IMAGE_GLOBALS) do if n == name then known = true end end
        if known and safeImagePath(path) then
            local img = imageCache[path]
            if not img then
                local ok, loaded = pcall(love.graphics.newImage, path)
                if ok then
                    img = loaded
                    imageCache[path] = img
                end
            end
            if img then
                -- this machine's own picture comes back when the view ends; if it had none (it
                -- never played a battle itself), the host's stays: an empty `bg` crashed the next
                -- battle drawn here (drawFiles.lua:56)
                if C.savedGlobals[name] == nil and rawget(_G, name) ~= nil then C.savedGlobals[name] = { v = rawget(_G, name) } end
                _G[name] = img
            end
        end
    end
end

-- ---------------------------------------------------------------- debrief
-- After a battle the host's game shows a mission-end page (drawState1): 4 mission
-- successful, 5 retreat/squad lost, 10 classic debrief, 14 war won, 15 war lost.
-- The sync keeps running there so teammates see the same page. Those pages animate
-- with globals (box1..9Timer, play*once, fades, the classic temp* stats), which the
-- host sends as plain values. Clients accept only names matching these patterns.
battle.DEBRIEF_PAGES = { [4] = true, [5] = true, [10] = true, [14] = true, [15] = true }
local GLOBAL_PATTERNS = { "^box%dTimer$", "^play%d+once$", "^temp[%w_]+$", "^mnb2Wave%w*$" }
local GLOBAL_NAMES = { uiFade = true, dateFade = true, bgFade = true, tipText = true }

local function isSyncedGlobal(name)
    if type(name) ~= "string" or #name > 40 then return false end
    if GLOBAL_NAMES[name] then return true end
    for _, p in ipairs(GLOBAL_PATTERNS) do if name:match(p) then return true end end
    return false
end

-- host: changed debrief globals since `sent` (all of them if `all`)
local function debriefGlobals(sent, all)
    local out
    for k, v in pairs(_G) do
        local tv = type(v)
        if (tv == "number" or tv == "string" or tv == "boolean") and isSyncedGlobal(k) then
            if tv == "number" then v = q(v) end
            if all or sent[k] ~= v then
                sent[k] = v
                out = out or {}
                out[k] = v
            end
        end
    end
    return out
end

-- client
local function applyDebriefGlobals(list)
    for name, v in pairs(list) do
        local tv = type(v)
        if tv == "string" then v = v:sub(1, 400) end
        if tv == "number" and v ~= v then v, tv = 0, "number" end
        -- (only plain values over plain values: never over one of the game's functions or tables)
        local cur = type(rawget(_G, name))
        if isSyncedGlobal(name) and (tv == "number" or tv == "string" or tv == "boolean")
            and (cur == "nil" or cur == "number" or cur == "string" or cur == "boolean") then
            if C.savedGlobals[name] == nil then C.savedGlobals[name] = { v = rawget(_G, name) } end
            _G[name] = v
        end
    end
end

-- host: what the host's screen shows (battle, or which mission-end page)
local function viewState()
    -- pz: the host has the game paused (the global `pause`, Esc): teammates see a PAUSED banner
    -- instead of everyone just freezing
    -- rs: the teammate the battle is holding for (a resync), their name
    return { gs = player.gameState == 0 and 0 or 1, page = tonumber(menuPage) or 0,
        pz = (tonumber(rawget(_G, "pause")) or 0) ~= 0 and 1 or 0, rs = battle.resyncHolding() }
end

-- client: show the same thing
local function applyView(v)
    if type(v) ~= "table" then return end
    -- only a banner: the teammate's own `pause` stays 0 (their window must keep drawing and
    -- taking their keys; the host's updates simply stop moving things)
    if C then
        C.hostPaused = v.pz == 1 and v.gs == 0
        C.resyncWait = type(v.rs) == "string" and v.gs == 0 and v.rs or nil
    end
    if v.gs == 0 then
        player.gameState = 0
    elseif battle.DEBRIEF_PAGES[v.page] then
        player.gameState = 1
        menuPage = v.page
        player.screenx, player.screeny = 0, 0 -- menus draw unscrolled (runTime1 does the same)
        mouseOverId = -99
    end
end

-- ---------------------------------------------------------------- packing
-- Compressed in pieces of Z_PIECE bytes, each on its own (security pass 2026-12-21): LÖVE unpacks
-- zlib with no limit on what comes out, so one crafted message of a few MB could unpack into
-- gigabytes on a teammate's PC (a "zip bomb"). Pieces let the teammate refuse any piece bigger than
-- an honest one can be (zlib can't pack 64 KB into more than Z_PIECE_MAX), so one piece unpacks into
-- at most about a thousand times that (some 70 MB, once), and stop once the whole message passes
-- Z_TOTAL_MAX. (16 KB pieces packed the first full state a quarter bigger: 107 KB against 91.)
local Z_PIECE, Z_PIECE_MAX, Z_TOTAL_MAX = 65536, 65536 + 1024, 24 * 1024 * 1024
battle.Z_PIECE, battle.Z_TOTAL_MAX = Z_PIECE, Z_TOTAL_MAX

local function pack(msg, level)
    local raw = codec.encode(msg)
    battle.stats.lastRaw = #raw
    if #raw < 400 then return raw end
    local pieces, size = {}, 0
    for i = 1, #raw, Z_PIECE do
        local ok, z = pcall(love.data.compress, "string", "zlib", raw:sub(i, i + Z_PIECE - 1), level or 3)
        if not ok or type(z) ~= "string" or #z > Z_PIECE_MAX then return raw end
        pieces[#pieces + 1] = z
        size = size + #z
    end
    if size < #raw then return codec.encode({ t = "z", z = pieces }) end
    return raw
end

-- Teammate: the pieces of a "z" message back into one string, or nil if they can't be honest ones.
function battle.unpackZ(z)
    if type(z) ~= "table" or #z == 0 or #z > Z_TOTAL_MAX / Z_PIECE then return nil end
    local out, total = {}, 0
    for k = 1, #z do
        local piece = z[k]
        if type(piece) ~= "string" or #piece > Z_PIECE_MAX then return nil end
        local ok, raw = pcall(love.data.decompress, "string", "zlib", piece)
        if not ok or type(raw) ~= "string" or #raw > Z_PIECE then return nil end
        total = total + #raw
        if total > Z_TOTAL_MAX then return nil end
        out[k] = raw
    end
    return table.concat(out)
end

-- ---------------------------------------------------------------- host side
local seen = setmetatable({}, { __mode = "k" }) -- effect entries already sent
local seedLife = setmetatable({}, { __mode = "k" }) -- seed -> how many seconds its look lasts

local function markSpawnsSeen()
    for name in pairs(SPAWN) do
        local list = player[name]
        if type(list) == "table" then
            for i = 1, #list do if type(list[i]) == "table" then seen[list[i]] = true end end
        end
    end
end

-- Host: runs fn, and whatever words and effects it makes show on this window only (German Side: what it tells the host's
-- player alone, "Click where the grenades should land").
function battle.keepHere(fn, ...)
    local before = {}
    for name in pairs(SPAWN) do for _, el in ipairs(type(player[name]) == "table" and player[name] or {}) do before[el] = true end end
    local results = { pcall(fn, ...) }
    for name in pairs(SPAWN) do
        for _, el in ipairs(type(player[name]) == "table" and player[name] or {}) do if type(el) == "table" and not before[el] then seen[el] = true end end
    end
    if not results[1] then error(results[2], 0) end
    return unpack(results, 2)
end

local function hostScanSpawns()
    for name in pairs(SPAWN) do
        local list = player[name]
        if type(list) == "table" then
            for i = 1, #list do
                local el = list[i]
                if type(el) == "table" and not seen[el] then
                    seen[el] = true
                    local mk = made[el]
                    if mk == false or el.typez == "casingSmoke" then
                        -- a trail drop, or a big gun's case smoking: each machine drops its own
                    elseif mk and PARTICLES[name] and mk.round == particleRounds then
                        -- a look: its seed, and what the game changed on it since it made it
                        H.seeds = H.seeds or {}
                        local s = H.seeds[name]
                        if not s then
                            s = {}
                            H.seeds[name] = s
                        end
                        if #s < 400 then
                            local seed = { mk.kind, floor(mk.x + 0.5), floor(mk.y + 0.5), q(mk.r) }
                            local changed
                            for k, v in pairs(el) do
                                local tv = type(v)
                                if type(k) == "string" and not PARTICLE_HOST[k] and mk.start[k] ~= v
                                    and (tv == "number" or tv == "string" or tv == "boolean") then
                                    changed = changed or {}
                                    changed[k] = tv == "number" and q(v) or v
                                end
                            end
                            seed[5] = changed
                            s[#s + 1] = seed
                            seedLife[seed] = tonumber(mk.start.lifeSpan) or 0
                        end
                    else
                        local pend = H.pend[name]
                        if not pend then
                            pend = {}
                            H.pend[name] = pend
                        end
                        if #pend < 400 then pend[#pend + 1] = effectCopy(name, el) end
                    end
                end
            end
        end
    end
end

-- host: the loops and long sounds playing right now. The game starts the battle's background
-- (bgSound, night, rain, the river, the beach's explosions, the landing boat, the intro tune:
-- urb_engine.lua:40350-40393, mnb2.lua:369-382) while it sets the battle up, before the sync
-- starts, so they never reached teammates as they were played (sync audit 2026-11-13; Classic's
-- background loop had its own fix, startBackground, which this replaces). Sent with the
-- battle's first full state, and to anyone joining later.
local function playingSounds()
    local list = {}
    for src, name in pairs(nameOf) do
        local okp, playing = pcall(src.isPlaying, src)
        if okp and playing and #list < 32 and not (player.reconTest and battle.ownSounds and battle.ownSounds[name]) then
            local okl, looping = pcall(src.isLooping, src)
            looping = okl and looping
            local okd, dur = pcall(src.getDuration, src)
            if looping or LONG_SOUNDS[name] or (okd and type(dur) == "number" and dur > 4) then
                if not instId[src] then
                    nextInst = nextInst + 1
                    instId[src] = nextInst
                end
                local okv, vol = pcall(src.getVolume, src)
                local okpi, pitch = pcall(src.getPitch, src)
                local ev = { n = name, v = okv and q(vol) or 1, p = okpi and q(pitch) or 1, i = instId[src] }
                if looping then ev.l = 1 end
                local place = soundPlace[src]
                if place then
                    ev.k, ev.x, ev.y, ev.f = place.k, math.floor(place.x + 0.5), math.floor(place.y + 0.5), q(place.f)
                end
                list[#list + 1] = ev
            end
        end
    end
    return list
end

local function fullMessage(st)
    local msg = capture(st)
    msg.t = "bfull"
    if battle.soundHooked then
        local ok, snd = pcall(playingSounds)
        if ok and #snd > 0 then msg.snd = snd end
    end
    msg.sp = spawnContents()
    msg.cam = { player.masterScreenx or player.screenx or 0, player.masterScreeny or player.screeny or 0 }
    msg.img = imageGlobals({}, true)
    msg.view = viewState()
    msg.g = debriefGlobals({}, true)
    msg.host = net.seats[1] and net.seats[1].name or "Host"
    if H and H.words then msg.w = H.words.all end
    return msg
end

local function hostStart()
    H = { st = newCaptureState(), pend = {}, snd = {}, acc = 0, seq = 0, joiners = {}, imgSent = {}, gSent = {},
        sentAt = {}, lag = {}, startAt = love.timer.getTime(), motionAcc = 0 }
    H.st.packets, H.st.tick = true, 0
    motion.hostStart()
    battle.hostActive, net.battleFlushes = true, true
    if battle.soundHooked then scanSourceNames() end
    markSpawnsSeen()
    local full = fullMessage(H.st)
    imageGlobals(H.imgSent, true)
    debriefGlobals(H.gSent, true)
    local data = pack(full, 6) -- (a whole battle: a sixth smaller than at 3, for 15 ms once)
    battle.stats.fullBytes = #data
    net.broadcastRaw(data, 1)
    log("battle sync started, full state %d bytes", #data)
end

local function hostStop()
    if not H then return end
    H = nil
    motion.hostStop()
    battle.hostActive, net.battleFlushes = false, nil
    net.broadcastRaw(codec.encode({ t = "bend" }), 1)
    log("battle sync stopped")
end

-- ---------------------------------------------------------------- automatic rate
-- Each teammate reports the last update it has applied ("lag", four
-- times a second). The host remembers when it sent each update, so now - sentAt, minus the
-- round trip, is how long that update waited in line: the teammate's backlog. When a backlog
-- builds, the host sends fewer updates per second (one shared stream, so it follows the
-- slowest teammate); once everyone has been current for a while it climbs back, never above
-- the rate chosen in the options. Option autoRate (on by default) turns it off.
-- With more teammates than FEW, one slow line would slow everybody: there the rate stays, and the one who is
-- behind gets each unit's changes in every second update, or every fourth (box.pace, "each teammate's own update").
battle.FEW = 4             -- players
battle.MANY_RATE = 20      -- updates per second at most with more than MANY players
battle.MANY = 8
local RATES = { 10, 20, 30, 45, 60 }
local LAG_HIGH, LAG_LOW = 0.5, 0.15        -- seconds behind: step down above, may step up below
local STEP_DOWN_GAP, STEP_UP_CALM = 2, 10  -- seconds between steps down; calm needed before a step up
local LAG_FRESH = 3                        -- a report older than this doesn't count
local SENT_KEEP = 512                      -- updates whose send time is remembered
battle.LAG_REPORT = 0.25                   -- teammate: seconds between reports

local function chosenRate()
    local r = tonumber(net.option("syncRate", 30)) or 30
    if net.playerCount() > battle.MANY then r = math.min(r, battle.MANY_RATE) end
    return math.max(1, math.min(60, r))
end

local function rateBelow(r)
    for i = #RATES, 1, -1 do if RATES[i] < r then return RATES[i] end end
    return nil
end

local function rateAbove(r, cap)
    for i = 1, #RATES do if RATES[i] > r then return math.min(RATES[i], cap) end end
    return cap
end

-- the updates per second the host sends right now
function battle.currentRate()
    local cap = chosenRate()
    if not H or not net.isOn("autoRate", true) then return cap end
    return math.min(H.rate or cap, cap)
end

-- host, every frame: move the rate by the worst backlog
local function updateRate(now)
    local cap = chosenRate()
    if not net.isOn("autoRate", true) then
        H.rate = cap
        return
    end
    H.rate = math.min(H.rate or cap, cap)
    if net.playerCount() > battle.FEW then
        H.rate = cap
        battle.stats.lag, battle.stats.lagSeat = 0, nil
        for seat, l in pairs(H.lag) do
            local box = net.seats[seat] and H.boxes and H.boxes[seat]
            if box and now - l.at < LAG_FRESH then
                if l.v > (battle.stats.lag or 0) then battle.stats.lag, battle.stats.lagSeat = l.v, seat end
                if l.v >= LAG_LOW then box.calmSince = nil else box.calmSince = box.calmSince or now end
                if l.v > LAG_HIGH and box.pace < 4 and now - (box.paceAt or -STEP_DOWN_GAP) >= STEP_DOWN_GAP then
                    box.pace, box.paceAt = box.pace * 2, now
                    if net.restCopies then net.restCopies(seat) end
                    log("%s is %.1f s behind: units in every %d. update", net.seats[seat].name or "?", l.v, box.pace)
                elseif box.pace > 1 and box.calmSince and now - box.calmSince >= STEP_UP_CALM then
                    box.pace, box.calmSince = box.pace / 2, now
                end
            end
        end
        return
    end
    local worst, who = 0, nil
    for seat, l in pairs(H.lag) do
        if net.seats[seat] and now - l.at < LAG_FRESH and l.v > worst then worst, who = l.v, seat end
    end
    battle.stats.lag, battle.stats.lagSeat = worst, who
    if worst > LAG_HIGH then
        H.calmSince = nil
        local lower = rateBelow(H.rate)
        if lower and now - (H.rateAt or -STEP_DOWN_GAP) >= STEP_DOWN_GAP then
            H.rate, H.rateAt = lower, now
            if who and net.restCopies then net.restCopies(who) end -- (their line is full: no second copies)
            log("%s is %.1f s behind: updates down to %d/s", who and net.seats[who] and net.seats[who].name or "?", worst, lower)
        end
    elseif worst < LAG_LOW then
        H.calmSince = H.calmSince or now
        if H.rate < cap and now - H.calmSince >= STEP_UP_CALM then
            H.rate, H.rateAt, H.calmSince = rateAbove(H.rate, cap), now, now
            log("everyone current: updates up to %d/s", H.rate)
        end
    else
        H.calmSince = nil
    end
end

-- A teammate's resync (their menu, "Resync with the host"; 1.3.2, owner: soldiers jumping and
-- ignoring orders while the updates pile up): the host sends them the whole battle right after
-- its next update, the way it does for someone joining mid-battle (H.joiners), and their window
-- rebuilds its copy from it. At most one every RESYNC_GAP seconds per teammate.
battle.RESYNC_GAP = 5
-- 1.3.4 (owner: "does it pause the game until it syncs?"): the battle holds while they resync,
-- so nobody plays on without them: the host's simulation (runTime0) waits until their window
-- says it has the whole battle ("resynced"), at most RESYNC_HOLD_MAX seconds, or until they
-- leave. Not the game's own pause (that opens the host's pause screen): a banner for everyone.
battle.RESYNC_HOLD_MAX = 8
-- 1.4.2 (owner: "the message resync with host stayed even after the resync"): the host took a
-- second ask as a repeat when it came less than RESYNC_GAP after the first by its own clock. The
-- teammate's window waits RESYNC_GAP between asks, but a quicker trip for the second one made the
-- host's gap a bit shorter, so it ignored it and the teammate's "Resyncing with the host..." stayed
-- up for good. The host's own gap is now shorter than the teammate's, and the teammate's window
-- gives up on an answer after RESYNC_WAIT seconds.
battle.RESYNC_GAP_HOST = 3
battle.RESYNC_WAIT = 10
-- Automatic resync (1.4.2, option autoResync): the host puts the battle's fingerprint in an
-- update every CHECK_EVERY seconds; a teammate's window whose copy misses it CHECK_MISSES times
-- in a row asks for the whole battle itself, at most once every AUTO_GAP seconds (each resync
-- holds the battle for everyone for a moment).
battle.CHECK_EVERY = 1
battle.CHECK_MISSES = 2
battle.AUTO_GAP = 30

-- Host: the name of a teammate the battle is waiting on, or nil (drops holds that ran out)
function battle.resyncHolding()
    if not (H and H.hold) then return nil end
    local now = love.timer.getTime()
    for seat, deadline in pairs(H.hold) do
        if not net.seats[seat] then
            H.hold[seat] = nil
        elseif now >= deadline then
            H.hold[seat] = nil
            log("seat %d's resync took too long: carrying on", seat)
        end
    end
    local seat = next(H.hold)
    if not seat then return nil end
    return net.seats[seat] and net.seats[seat].name or ("Player " .. seat)
end

-- the battle itself (drawFiles.lua runTime0) waits while a teammate resyncs
local coopRunTime0 = runTime0
function runTime0(...)
    if battle.resyncHolding() then return end
    if coopRunTime0 then return coopRunTime0(...) end
end

-- Host: a teammate's "lag" report, "resync" request or "resynced" answer. Returns true if the
-- message is ours.
function battle.onClientMessage(seat, msg)
    if type(msg) ~= "table" then return false end
    if msg.t == "resync" then
        if H and H.joiners then
            local now = love.timer.getTime()
            H.resyncAt = H.resyncAt or {}
            if now - (H.resyncAt[seat] or -1e9) >= battle.RESYNC_GAP_HOST then
                H.resyncAt[seat] = now
                H.joiners[seat] = true
                -- (with many players somebody is always resyncing: the battle goes on)
                if net.playerCount() <= battle.FEW then
                    H.hold = H.hold or {}
                    H.hold[seat] = now + battle.RESYNC_HOLD_MAX
                end
                log("seat %d asked for the whole battle again", seat)
            end
        end
        return true
    end
    if msg.t == "resynced" then
        if H and H.hold and H.hold[seat] then
            H.hold[seat] = nil
            log("seat %d has the whole battle again: carrying on", seat)
        end
        return true
    end
    if msg.t ~= "lag" then return false end
    if net.noteLoss then net.noteLoss(seat, msg.l) end -- (their line loses packets: a second copy of each)
    if not H then return true end
    H.deaf = H.deaf or {} -- whose connection lets no loose packets through
    H.deaf[seat] = msg.m == 0 and love.timer.getTime() - (H.startAt or 0) > 5 or nil
    if battle.noteView then battle.noteView(seat, msg.v) end
    local n = tonumber(msg.n)
    if not n or n ~= math.floor(n) or n > H.seq or n <= H.seq - SENT_KEEP then return true end
    local e = H.sentAt[n % SENT_KEEP]
    if not e or e.n ~= n then return true end
    local now = love.timer.getTime()
    local ping = (net.seats[seat] and tonumber(net.seats[seat].ping) or 0) / 1000
    local v = math.max(0, now - e.t - ping)
    local l = H.lag[seat]
    if l then
        l.v, l.at = l.v * 0.5 + v * 0.5, now
    else
        H.lag[seat] = { v = v, at = now }
    end
    return true
end

-- Flashes and banners the game keeps in globals, set in its update and cleared by its draw
-- (sync audit 2026-11-13, docs/sync-audit.md): lightning (lightningFlash, urb_engine.lua:5821,
-- with ambientLight 100 at 5819), gunfire and explosions lighting a night sky
-- (ambientLightFlash, urb_engine.lua:9691, 10465), and the "critical engagement" banner
-- (majorTimer / majorEvent, urb_engine.lua:5761, drawn while majorTimer > 255). The host
-- notes them every frame (a flash lasts one frame) and sends them with the next update.
local function hostLatchFx()
    local f = H.fx or {}
    H.fx = f
    local lf = tonumber(rawget(_G, "lightningFlash")) or 0
    if lf > 0 then f.lf = math.max(f.lf or 0, lf) end
    local af = tonumber(rawget(_G, "ambientLightFlash")) or 0
    if af > 0 then f.af = math.max(f.af or 0, af) end
end

local function hostFxMessage()
    local f = H.fx or {}
    H.fx = {}
    local shown = (tonumber(rawget(_G, "majorTimer")) or 0) > 255
    local ev = rawget(_G, "majorEvent")
    ev = type(ev) == "string" and ev:sub(1, 80) or nil
    if shown ~= (H.majorShown or false) or (shown and ev ~= H.majorEvent) then
        H.majorShown, H.majorEvent = shown, ev
        f.mt, f.me = shown and 355 or 0, ev
    end
    if next(f) then return f end
    return nil
end

-- client: show them (the game's draw clears the flashes again)
local function applyFx(f)
    if type(f) ~= "table" then return end
    local lf, af = tonumber(f.lf), tonumber(f.af)
    if lf and lf > 0 then
        lightningFlash = math.min(255, lf)
        ambientLight = 100
    end
    if af and af > 0 then ambientLightFlash = math.max(tonumber(ambientLightFlash) or 0, math.min(255, af)) end
    local mt = tonumber(f.mt)
    if mt and mt == mt then
        majorTimer = math.max(-1000, math.min(1000, mt)) -- (finite: an endless banner otherwise)
        if type(f.me) == "string" then majorEvent = f.me:sub(1, 80) end
    end
end
battle._applyFx = applyFx

-- ---------------------------------------------------------------- looks and sounds, short
-- Most of an update was blood, sparks and shots: a name, a place and a number each, in words. Every name is
-- said once now and has a number from then on (msg.w; the whole of them with a full state), and what is only a
-- name, a place and an angle or a loudness goes as a few bytes:
--   looks (msg.pb, by list): a place, how many, then each one's name and angle
--   sounds (msg.sb): name, distance rule, place, factor, pitch
-- A look the game changed, a loop and a sound without a place go as before.
local Short = { PLACE = "<i3i3I1", LOOK = "<I2I2", SOUND = "<I2I1i3i3I1I1", MOST = 65000 }

function Short.word(text)
    local w = H.words
    if not w then
        w = { n = 0, of = {}, all = {} }
        H.words = w
    end
    local id = w.of[text]
    if not id and w.n < Short.MOST and #text < 100 then
        id = w.n + 1
        w.n, w.of[text], w.all[id] = id, id, text
        w.new = w.new or {}
        w.new[id] = text
    end
    return id
end

local function mapped(v) return v == v and abs(v) < 8e6 end

-- { list = { seed, ... } } -> the short ones as bytes by list, the rest by list; nil for none
function Short.looks(ps)
    local short, rest
    for name, seeds in pairs(ps) do
        local parts, group, n, gx, gy = {}, {}, 0, nil, nil
        local function close()
            if n > 0 then parts[#parts + 1] = love.data.pack("string", Short.PLACE, gx, gy, n) .. table.concat(group) end
            group, n = {}, 0
        end
        for _, s in ipairs(seeds) do
            local id = not s[5] and mapped(s[2]) and mapped(s[3]) and abs(s[4]) < 50 and Short.word(s[1])
            if id then
                if s[2] ~= gx or s[3] ~= gy or n == 255 then
                    close()
                    gx, gy = s[2], s[3]
                end
                n = n + 1
                group[n] = love.data.pack("string", Short.LOOK, id, floor(s[4] / (2 * pi) * 65536 + 0.5) % 65536)
            else
                rest = rest or {}
                rest[name] = rest[name] or {}
                table.insert(rest[name], s)
            end
        end
        close()
        if #parts > 0 then
            short = short or {}
            short[name] = table.concat(parts)
        end
    end
    return short, rest
end

function Short.readLooks(pb)
    local ps = {}
    for name, d in pairs(pb) do
        local at, seeds = 1, {}
        while type(d) == "string" and at + 6 <= #d do
            local x, y, n = love.data.unpack(Short.PLACE, d, at)
            at = at + 7
            for _ = 1, n do
                if at + 3 > #d then break end
                local id, r = love.data.unpack(Short.LOOK, d, at)
                at = at + 4
                seeds[#seeds + 1] = { C.words[id], x, y, r / 65536 * 2 * pi }
            end
        end
        ps[name] = seeds
    end
    return ps
end

function Short.sounds(snd)
    local parts, rest = {}, nil
    for _, ev in ipairs(snd) do
        local id = ev.n and ev.k and not ev.i and mapped(ev.x) and mapped(ev.y) and ev.f <= 2 and ev.p < 2.55 and Short.word(ev.n)
        if id then
            parts[#parts + 1] = love.data.pack("string", Short.SOUND, id, ev.k:byte(), ev.x, ev.y, floor(ev.f * 100 + 0.5),
                max(1, floor(ev.p * 100 + 0.5)))
        else
            rest = rest or {}
            rest[#rest + 1] = ev
        end
    end
    return #parts > 0 and table.concat(parts) or nil, rest
end

function Short.readSounds(d)
    local list = {}
    for at = 1, #d - 10, 11 do
        local id, k, x, y, f, p = love.data.unpack(Short.SOUND, d, at)
        list[#list + 1] = { n = C.words[id], k = string.char(k), x = x, y = y, f = f / 100, v = 0, p = p / 100 }
    end
    return list
end

-- puts looks and sounds into message `m`
function Short.into(m, ps, snd)
    if ps and next(ps) then m.pb, m.ps = Short.looks(ps) else m.ps = nil end
    if snd and #snd > 0 then m.sb, m.snd = Short.sounds(snd) else m.snd = nil end
end

-- ---------------------------------------------------------------- each teammate's own update
-- The whole battle went to everybody, thirty times a second, though a screen shows a part of it. Now each
-- teammate's window says what it shows ("lag", v), and the host sends that part as it happens. A unit further
-- than NEAR from it, and nobody of theirs, is "far": what changes on it waits in the teammate's box and goes
-- once a second, merged into one, or at once when it comes near. Nothing is left out, so every copy is still
-- the whole battle: with the once-a-second fingerprint everything that waited goes along.
-- Effects and sounds: one far away is over before anybody could look. A look that stays (blood, debris) waits
-- in the box until its place comes near; a sound out of earshot isn't sent; loops and the explosions heard
-- across the map always are.
-- What everybody gets alike is written once, and a teammate for whom nothing is far gets that very message.
local NEAR, NEAR_OUT = 450, 650    -- px round the screen: comes near within, far again beyond
local LOOK_EVERY = 0.2             -- seconds between two looks at who is near a teammate
local VIEW_FRESH = 5               -- a teammate whose window said nothing for so long gets everything
local SEEDS_KEPT, SEED_STAYS = 300, 8 -- looks that wait for one teammate; seconds one lasts to be worth it
local EARSHOT = { s = 1600, a = 1600, g = 2100, v = 2100, e = 5200 } -- px, by the game's distance rule (SCALE_CODE)

local function boxOf(seat)
    H.boxes = H.boxes or {}
    local box = H.boxes[seat]
    if not box then
        box = { mail = {}, seeds = {}, pace = 1 }
        H.boxes[seat] = box
    end
    return box
end

-- a teammate's window shows this part of the map: { x, y, w, h }
function battle.noteView(seat, v)
    if not H or type(v) ~= "table" then return end
    local x, y, w, h = tonumber(v[1]), tonumber(v[2]), tonumber(v[3]), tonumber(v[4])
    if not (x and y and w and h) or abs(x) > 1e6 or abs(y) > 1e6 or not (w > 0 and w < 1e5 and h > 0 and h < 1e5) then return end
    local box = boxOf(seat)
    box.view, box.viewAt = { x, y, x + w, y + h }, love.timer.getTime()
    box.lookAt = nil
end

local function inside(view, x, y, by)
    return x > view[1] - by and x < view[3] + by and y > view[2] - by and y < view[4] + by
end

-- who is near this teammate's screen: box.near[key] is false for the far ones; nil when nobody is far
local function lookAround(seat, box, now)
    if not box.view or now - box.viewAt > VIEW_FRESH or not H.st.packets or player.gameState ~= 0 then
        box.near = nil
        return
    end
    if box.lookAt and now - box.lookAt < LOOK_EVERY then return end
    box.lookAt = now
    local squad = package.loaded["includes/mods/mnb_coop/coop_squad"]
    local ownerOf = type(squad) == "table" and squad.ownerOf
    local was, near, far = box.near, {}, 0
    for name in pairs(INTERP) do
        for _, el in ipairs(type(player[name]) == "table" and player[name] or {}) do
            local key = type(el) == "table" and keyOf[el]
            local x, y = key and tonumber(el.x), key and tonumber(el.y)
            if x and y then
                local is = name == "planes" or inside(box.view, x, y, was and was[key] == false and NEAR or NEAR_OUT)
                    or (el.playerControlled == 1 and ownerOf and ownerOf(el) == seat) or false
                near[key] = is
                if not is then far = far + 1 end
            end
        end
    end
    box.near = far > 0 and near or nil
end

-- One teammate's update out of the shared one. `pieces`: the parts written already, for everybody. Returns the
-- lists, looks and sounds for them (nil, nil, nil, true: the same as everybody's).
local function ownParts(seat, box, msg, pieces, all)
    local lists, same = {}, true
    local near, pace = box.near, box.pace
    local gone = msg.lr or {}
    for _, name in ipairs(gone) do box.mail[name] = nil end
    for name, ld in pairs(msg.l or {}) do if not INTERP[name] then lists[name] = pieces.list(name, ld) end end
    for name in pairs(INTERP) do
        local ld = msg.l and msg.l[name]
        local mail = box.mail[name]
        local e = ld and ld.e
        if e or (mail and next(mail)) then
            local lb = H.st.lists[name]
            local born = lb and lb.born or {}
            local n, parts = 0, {}
            local function now(key)
                return all or born[key] or ((not near or near[key] ~= false) and (pace == 1 or (key + H.seq) % pace == 0))
            end
            local function add(key, text)
                n = n + 1
                parts[#parts + 1] = "n" .. key .. ";"
                parts[#parts + 1] = text
            end
            for key, ed in pairs(e or {}) do
                local waiting = mail and mail[key]
                if now(key) and not waiting then
                    add(key, pieces.unit(ed))
                else
                    same = false
                    if not mail then
                        mail = {}
                        box.mail[name] = mail
                    end
                    mail[key] = mergeDelta(waiting or {}, ed)
                end
            end
            for key, waiting in pairs(mail or {}) do
                if not (lb and lb.elems[key]) then
                    mail[key] = nil
                elseif now(key) then
                    -- (where he came to rest a while ago, and he walks again: his place is the packets')
                    if motion.isMoving(key, msg.ht) then waiting.x, waiting.y, waiting.rotation = nil, nil, nil end
                    if next(waiting) then add(key, codec.encode(waiting)) end
                    mail[key] = nil
                    same = false
                end
            end
            if n > 0 or (ld and (ld.rm or ld.add or ld.o)) then
                lists[name] = { e = n > 0 and codec.ready("t" .. n .. ";" .. table.concat(parts)) or nil,
                    rm = ld and ld.rm, add = ld and ld.add, o = ld and ld.o }
            end
        elseif ld then
            lists[name] = ld
        end
    end
    local ps, snd = nil, nil
    local view = box.near and box.view
    if view then
        local function throw(name, seed)
            ps = ps or {}
            ps[name] = ps[name] or {}
            ps[name][#ps[name] + 1] = seed
        end
        for name, seeds in pairs(msg.ps or {}) do
            for _, seed in ipairs(seeds) do
                if inside(view, seed[2], seed[3], NEAR) then
                    throw(name, seed)
                else
                    same = false
                    local life = seedLife[seed] or 0
                    if life >= SEED_STAYS then
                        if #box.seeds >= SEEDS_KEPT then table.remove(box.seeds, 1) end
                        box.seeds[#box.seeds + 1] = { name = name, seed = seed, till = msg.ht + life }
                    end
                end
            end
        end
        local cx, cy = (view[1] + view[3]) / 2, (view[2] + view[4]) / 2
        for _, ev in ipairs(msg.snd or {}) do
            local ear = ev.k and not ev.i and EARSHOT[ev.k]
            if ear and (ev.x - cx) ^ 2 + (ev.y - cy) ^ 2 > ear * ear then same = false else
                snd = snd or {}
                snd[#snd + 1] = ev
            end
        end
        if #box.seeds > 0 and box.seedsAt ~= box.lookAt then
            box.seedsAt = box.lookAt
            local kept = {}
            for _, s in ipairs(box.seeds) do
                if s.till > msg.ht then
                    if inside(view, s.seed[2], s.seed[3], NEAR) then
                        throw(s.name, s.seed)
                        same = false
                    else
                        kept[#kept + 1] = s
                    end
                end
            end
            box.seeds = kept
        end
    else
        ps, snd = msg.ps, msg.snd
        for _, s in ipairs(box.seeds) do
            same = false
            if s.till > msg.ht then
                if ps == msg.ps then
                    ps = {}
                    for name, seeds in pairs(msg.ps or {}) do ps[name] = { unpack(seeds) } end
                end
                ps[s.name] = ps[s.name] or {}
                table.insert(ps[s.name], s.seed)
            end
        end
        box.seeds = {}
    end
    if same then return nil, nil, nil, true end
    return lists, ps, snd, false
end

-- The parts of an update, each written when the first teammate needs it.
local function writer()
    local units, lists = {}, {}
    return {
        unit = function(t)
            local r = units[t]
            if not r then
                r = codec.encode(t)
                units[t] = r
            end
            return r
        end,
        list = function(name, ld)
            local r = lists[name]
            if not r then
                r = codec.ready(codec.encode(ld))
                lists[name] = r
            end
            return r
        end,
    }
end



local function sendUpdates(msg)
    local now = love.timer.getTime()
    local pieces, everybody, both = writer(), nil, nil
    local few = net.playerCount() <= battle.FEW
    local every = net.playerCount() > battle.MANY and battle.CHECK_EVERY * 2 or battle.CHECK_EVERY
    local ck = nil
    local looks, sounds = msg.ps, msg.snd
    if looks then for name, seeds in pairs(looks) do for _, s in ipairs(seeds) do if not s[5] then Short.word(s[1]) end end end end
    if sounds then for _, ev in ipairs(sounds) do if ev.n and ev.k and not ev.i then Short.word(ev.n) end end end
    if H.words then msg.w, H.words.new = H.words.new, nil end -- (new names go to everybody, whoever needs them now)
    local shared = {}
    for k, v in pairs(msg) do shared[k] = v end
    Short.into(shared, looks, sounds)
    for seat = 2, net.MAX_SEATS do
        if net.seats[seat] and not H.joiners[seat] then
            local box = boxOf(seat)
            lookAround(seat, box, now)
            -- once a second the battle's fingerprint as of this update: a teammate whose copy doesn't
            -- match it resyncs by itself (battle.checkFingerprint). All that waited goes with it.
            -- (not everybody in the same update; every other second with many players)
            box.ckAt = box.ckAt or (few and -1e9 or now - every * (seat % 16) / 16)
            local check = now - box.ckAt >= every
            if check then
                box.ckAt = now
                ck = ck or fingerprint(player)
            end
            local lists, ps, snd, same = ownParts(seat, box, msg, pieces, check)
            local data
            if same then
                if check then
                    if not both then
                        shared.ck = ck
                        both = pack(shared)
                        shared.ck = nil
                    end
                    data = both
                else
                    everybody = everybody or pack(shared)
                    data = everybody
                end
            else
                local own = {}
                for k, v in pairs(msg) do if k ~= "l" and k ~= "ps" and k ~= "snd" then own[k] = type(v) == "table" and pieces.list("\1" .. k, v) or v end end
                own.ck = check and ck or nil
                own.l = next(lists) and lists or nil
                Short.into(own, ps, snd)
                data = pack(own)
            end
            battle.stats.snapBytes = #data
            net.sendRawTo(seat, data, 1)
        end
    end
end

-- everyone's places, in packets of their own (coop_motion.lua)
local function sendPlaces(rate)
    local now = love.timer.getTime()
    local o = motion.worldOffset(player) -- (Mazocore's shift of the world: the places' frame)
    motion.look(player, keyOf, now, rate)
    for seat = 2, net.MAX_SEATS do
        if net.seats[seat] then
            local box = boxOf(seat)
            lookAround(seat, box, now)
            for _, d in ipairs(motion.packetsFor(seat, box.near)) do
                net.sendLooseTo(seat, codec.encode({ t = "mv", ht = now, d = d, o = o ~= 0 and o or nil }))
            end
        end
    end
end

local function hostTick()
    H.seq = H.seq + 1
    H.sentAt[H.seq % SENT_KEEP] = { n = H.seq, t = love.timer.getTime() }
    local msg = capture(H.st)
    msg.t, msg.n = "snap", H.seq
    msg.ht = love.timer.getTime() -- host clock: teammates play the updates back on this schedule
    msg.img = imageGlobals(H.imgSent, false)
    -- what the host's screen shows: when it changes, and twice a second
    local view = viewState()
    local known = view.gs .. "," .. view.page .. "," .. view.pz .. "," .. tostring(view.rs)
    if known ~= H.viewSent or msg.ht - (H.viewAt or 0) > 0.5 then msg.view, H.viewSent, H.viewAt = view, known, msg.ht end
    msg.fx = hostFxMessage()
    if player.gameState ~= 0 then msg.g = debriefGlobals(H.gSent, false) end -- only the mission-end pages need them
    if next(H.pend) then
        msg.sp = H.pend
        H.pend = {}
    end
    if H.seeds and next(H.seeds) then
        msg.ps = H.seeds
        H.seeds = {}
    end
    if #H.snd > 0 then
        msg.snd = H.snd
        battle.stats.sounds = battle.stats.sounds + #H.snd
        H.snd = {}
    end
    battle.stats.snaps = battle.stats.snaps + 1
    sendUpdates(msg)
    -- players who joined mid-battle get the whole state right after a tick, when
    -- the shared baseline matches what everyone else has
    if next(H.joiners) then
        local full = pack(fullMessage(newCaptureState()), 6)
        battle.stats.fullBytes = #full
        for seat in pairs(H.joiners) do
            net.sendRawTo(seat, full, 1)
            if H.boxes then H.boxes[seat] = nil end -- (nothing waits for them any more)
        end
        H.joiners = {}
    end
end

function battle.onSeatJoined(seat)
    if H then H.joiners[seat] = true end
end

-- Called after the game's own update, every frame.
function battle.hostUpdate(dt)
    if net.role ~= "host" or net.playerCount() < 2 then
        if H then hostStop() end
        return
    end
    local inBattle = player and player.gameState == 0
    -- after a battle, keep going while the host is on a mission-end page
    local inDebrief = H and player and player.gameState ~= 0 and battle.DEBRIEF_PAGES[menuPage]
    if inBattle and not H then
        hostStart()
    elseif not inBattle and not inDebrief and H then
        hostStop()
    end
    if not H then return end
    hostScanSpawns()
    hostLatchFx()
    H.acc = H.acc + dt
    updateRate(love.timer.getTime())
    local interval = 1 / battle.currentRate() -- (config.lua, maybe lowered; at most one per frame)
    -- everyone's places, in packets of their own: 30 a second, 20 while the updates are slowed
    -- down for somebody whose line is full. In the same frame as an update where the two are due together: they
    -- share a packet on the line then.
    H.motionAcc = (H.motionAcc or 0) + dt
    local every = 1 / (battle.currentRate() < 30 and 20 or 30)
    local together = H.acc >= interval and H.motionAcc >= every * 0.5
    if H.motionAcc >= every or together then
        H.motionAcc = math.max(0, math.min(H.motionAcc - every, every))
        for seat in pairs(H.deaf or {}) do if not net.seats[seat] then H.deaf[seat] = nil end end
        H.st.packets = next(H.deaf or {}) == nil
        if inBattle then sendPlaces(1 / every) end
    end
    if H.acc >= interval then
        H.acc = math.min(H.acc - interval, interval)
        local t0 = love.timer.getTime()
        hostTick()
        local now = love.timer.getTime()
        -- for the stats panel: the cost of one update (smoothed) and updates per second
        local s = battle.stats
        s.tickMs = (s.tickMs or 0) * 0.9 + (now - t0) * 1000 * 0.1
        if s.lastTickAt then s.rate = (s.rate or 0) * 0.9 + (1 / math.max(0.001, now - s.lastTickAt)) * 0.1 end
        s.lastTickAt = now
    end
    -- out now: enet would otherwise send it at the next frame's service call, one
    -- frame later (the update is made after this frame's service, in hostUpdate)
    net.flush()
end

-- ---------------------------------------------------------------- client side
-- (besides position and rotations: fields the game changes every frame that would otherwise
-- step at the update rate on a teammate's screen. Sync audit 2026-11-13, docs/sync-audit.md:
-- a turret turning (ai.lua:3583), a plane fading and growing (urb_engine.lua:10329-10340), the
-- promotion and highlight rings (ai.lua:34-43).)
local SMOOTH_FIELDS = { turretCurrentAngle = true, alpha = true, scale = true,
    promotionCircle = true, highlightCircle = true }
local function isInterpField(f)
    return f == "x" or f == "y" or SMOOTH_FIELDS[f] == true or (type(f) == "string" and f:find("[Rr]otation") ~= nil)
end

local function lerpAngle(a, b, t)
    local d = b - a
    -- radians that wrapped around: take the short way
    if abs(d) > pi and abs(a) <= 2 * pi + 0.1 and abs(b) <= 2 * pi + 0.1 then
        d = (d + pi) % (2 * pi) - pi
    end
    return a + d * t
end

local function applyList(k, ld)
    local st = C.lists[k]
    local arr = player[k]
    local reorder = false
    if not st or type(arr) ~= "table" then
        st = { order = {}, byKey = {} }
        C.lists[k] = st
        arr = {}
        player[k] = arr
        reorder = true
    end
    local smooth = INTERP[k]
    local now = love.timer.getTime()
    if ld.e then
        for key, ed in pairs(ld.e) do
            local el = st.byKey[key]
            if not el then
                el = {}
                st.byKey[key] = el
                applyDelta(el, ed)
            elseif smooth then
                -- his place: shown with the ones from the packets (coop_motion.lua)
                if (ed.x or ed.y or ed.rotation) and motion.fromUpdate(key, C.lastPlayed, el, ed) then
                    ed.x, ed.y, ed.rotation = nil, nil, nil
                end
                local it = C.interp[el]
                local from
                for f, v in pairs(ed) do
                    if type(v) == "number" and isInterpField(f) and type(el[f]) == "number" then
                        from = from or {}
                        from[f] = el[f]
                    end
                end
                -- Fields still gliding that this snap doesn't touch keep gliding to where they
                -- were going. (They used to be finished at once: any other change to a moving
                -- soldier, his health, his animation, a y without an x, made him jump to the
                -- end of his move: jitter at any rate.) When the glide
                -- restarts below (new t0), they restart from where they are now.
                if it and from then
                    for f, p in pairs(it) do
                        if f ~= "t0" and ed[f] == nil then it[f] = { el[f], p[2] } end
                    end
                end
                applyDelta(el, ed)
                if from then
                    it = it or {}
                    C.interp[el] = it
                    it.t0 = now
                    for f, a in pairs(from) do
                        local b = el[f]
                        if f:find("[Rr]otation") or abs(b - a) < 400 then
                            it[f] = { a, b }
                            el[f] = a
                        else
                            it[f] = nil -- teleport: jump
                        end
                    end
                end
            else
                applyDelta(el, ed)
            end
        end
    end
    if ld.o then
        local keep = {}
        for _, key in ipairs(ld.o) do keep[key] = true end
        for key in pairs(st.byKey) do if not keep[key] then st.byKey[key] = nil end end
        st.order = ld.o
        reorder = true
    end
    if ld.rm then
        local gone = {}
        for _, key in ipairs(ld.rm) do
            gone[key] = true
            st.byKey[key] = nil
        end
        local o = {}
        for _, key in ipairs(st.order) do if not gone[key] then o[#o + 1] = key end end
        st.order = o
        reorder = true
    end
    if ld.add then
        for _, key in ipairs(ld.add) do st.order[#st.order + 1] = key end
        reorder = true
    end
    if reorder then
        for i = #arr, 1, -1 do arr[i] = nil end
        local o, used = {}, {}
        for _, key in ipairs(st.order) do
            local el = st.byKey[key]
            if el and not used[key] then
                used[key] = true
                o[#o + 1] = key
                arr[#arr + 1] = el
            end
        end
        st.order = o
    end
end

-- client: the host's seeds, made here with the game's own addParticle, then what the host's game
-- changed on them put on top (only looks: the kind comes from the line)
local function throwSeeds(ps)
    local add = rawget(_G, "addParticle")
    if type(add) ~= "function" then return end
    for name, s in pairs(ps) do
        if PARTICLES[name] and type(s) == "table" then
            local list = player[name]
            if type(list) ~= "table" then
                list = {}
                player[name] = list
            end
            for _, seed in ipairs(s) do
                if type(seed) ~= "table" then seed = {} end
                local kind, x, y, r = seed[1], tonumber(seed[2]), tonumber(seed[3]), tonumber(seed[4])
                if type(kind) == "string" and seedable[kind] and x and y and r then
                    local p = {}
                    if pcall(add, p, kind, x, y, r) then
                        if type(seed[5]) == "table" then
                            for k, v in pairs(seed[5]) do
                                local tv = type(v)
                                if type(k) == "string" and (tv == "number" or tv == "string" or tv == "boolean") then p[k] = v end
                            end
                        end
                        if type(p.x) == "number" and type(p.y) == "number" then list[#list + 1] = p end
                    end
                end
            end
            local extra = #list - SPAWN_CAP
            if extra > 0 then for _ = 1, extra do table.remove(list, 1) end end
        end
    end
end

-- Game 1.0's Mazocore moved the whole world `delta` px left (worldOrigin.lua, on the host): the same
-- here, before the update that says so is put in. Everything the host moved comes in that update
-- anyway; what only this screen has moves here: its camera, its own effects and smoke, the glides
-- in progress and this player's own soldiers' guesses. The game's own shift does the moving, on a
-- stand-in profile that sees this copy's lists, so its own Mazocore numbers aren't counted twice.
local Origin = nil
local SHIFTED_KEYS = { "screenx", "masterScreenx", "endLine", "reorgX", "alliedFlarex", "highGroundX" }
local SHIFTED_FIELDS = { x = true, targetx = true, fragx = true, callx = true, patrolX = true, homeBasex = true, trenchHome = true }
local function shiftWorld(delta)
    if Origin == nil then
        local ok, mod = pcall(require, "includes/worldOrigin")
        Origin = ok and type(mod) == "table" and type(mod.shift) == "function" and mod or false
    end
    if not Origin or delta == 0 or delta ~= delta then return end
    local stand = setmetatable({ mazocore = { chunks = {}, offset = 0, generated = 0, floor = 0 }, delayedAction = {} },
        { __index = player })
    local ok, err = pcall(Origin.shift, stand, delta)
    if not ok then log("world shift: %s", tostring(err)) return end
    for _, k in ipairs(SHIFTED_KEYS) do
        local v = rawget(stand, k)
        if v ~= nil then player[k] = v end
    end
    for _, it in pairs(C.interp) do
        for f, p in pairs(it) do
            if SHIFTED_FIELDS[f] and type(p) == "table" then p[1], p[2] = p[1] - delta, p[2] - delta end
        end
    end
    motion.shift(delta)
end
battle._shiftWorld = shiftWorld

local function applySnap(msg)
    -- (Mazocore: the world moved on the host since the last update)
    local ms = type(msg.s) == "table" and msg.s.mazocore
    local newOffset = type(ms) == "table" and tonumber(ms.offset)
    local oldOffset = type(player.mazocore) == "table" and tonumber(player.mazocore.offset)
    if newOffset and oldOffset and newOffset ~= oldOffset and math.abs(newOffset - oldOffset) < 1e6 then
        shiftWorld(newOffset - oldOffset)
    end
    if type(msg.lr) == "table" then
        for _, k in ipairs(msg.lr) do
            C.lists[k] = nil
            player[k] = nil
        end
    end
    if type(msg.s) == "table" then applyDelta(player, msg.s) end
    if type(msg.l) == "table" then
        for k, ld in pairs(msg.l) do
            if type(k) == "string" and type(ld) == "table" then applyList(k, ld) end
        end
    end
    if type(msg.sp) == "table" then
        for name, items in pairs(msg.sp) do
            if SPAWN[name] and type(items) == "table" then
                local list = player[name]
                if type(list) ~= "table" then
                    list = {}
                    player[name] = list
                end
                for _, it in ipairs(items) do
                    if PARTICLES[name] then
                        for k, v in pairs(PARTICLE_START) do if it[k] == nil then it[k] = v end end
                    end
                    if not motion.knownDot(it) then list[#list + 1] = it end -- (the mark of an order is there already)
                end
                local extra = #list - SPAWN_CAP
                if extra > 0 then for _ = 1, extra do table.remove(list, 1) end end
            end
        end
    end
    if type(msg.w) == "table" then
        for id, text in pairs(msg.w) do if type(id) == "number" and type(text) == "string" then C.words[id] = text end end
    end
    if type(msg.pb) == "table" then throwSeeds(Short.readLooks(msg.pb)) end
    if type(msg.ps) == "table" then throwSeeds(msg.ps) end
    if type(msg.snd) == "table" then clientPlaySounds(msg.snd) end
    if type(msg.sb) == "string" then clientPlaySounds(Short.readSounds(msg.sb)) end
    if type(msg.img) == "table" then applyImageGlobals(msg.img) end
    if type(msg.g) == "table" then applyDebriefGlobals(msg.g) end
    if msg.view then applyView(msg.view) end
    if msg.fx then applyFx(msg.fx) end
    if msg.ck ~= nil then battle.checkFingerprint(msg.ck) end
end

-- The host's battle may be on a map type of QuarterMaster's (another mod's map): its ground, houses and trees have
-- pictures of their own, which QuarterMaster puts in place on the machine that builds the map.
local function holdMapPictures(id)
    local maps = type(QM) == "table" and QM.Maps
    if type(maps) ~= "table" or type(maps.hold) ~= "function" or type(maps.types) ~= "table" then return end
    local ok, err = pcall(maps.hold, id and maps.types[id] or nil)
    if not ok then log("the map's pictures: %s", tostring(err)) end
end

local function startView(msg)
    -- (first full state of a battle, while this machine's own `player` is still in place and its
    -- saves still go through: mnb_coop_main opens the co-op save here if it isn't open)
    if not C and battle.beforeView then pcall(battle.beforeView, msg) end
    if not C then
        C = { real = player, inst = {}, savedGlobals = {} }
        pcall(love.audio.stop)
        mousePrompt, mousePrompter, mousePromptLock = 0, 0, 0 -- armed skills come from the host (squad.onPrompt)
        specID, specDisplay, skillDisplay, abilityDisplay = -99, 0, 0, 0
        mnb2MenuDisplay = 0 -- this player's own Classic menu page
    end
    -- the mirror starts from nothing but this machine's own settings and camera,
    -- so nothing of the client's own profile can mix into the host's battle
    local m = {}
    for k, v in pairs(C.real) do
        if isLocalKey(k) and type(v) ~= "table" then m[k] = v end
    end
    m.rainParticles, m.fluffBalls, m.clouds = {}, {}, {}
    m.gameState = 0
    player = m
    C.lists, C.interp, C.words = {}, setmetatable({}, { __mode = "k" }), {}
    motion.clientReset()
    C.lastAt, C.interval = love.timer.getTime(), 0.05
    C.queue, C.offset, C.spread, C.sendGap, C.lastHt, C.creptAt = {}, nil, nil, nil, nil, nil -- (playout buffer)
    C.pclock, C.lastPlayed, C.playedAt, C.behind = nil, nil, nil, nil
    C.minA, C.minB, C.winAt = nil, nil, nil
    C.viewStartAt = love.timer.getTime() -- the "WATCHING" banner fades from here (option watchBanner)
    C.hostName = type(msg.host) == "string" and msg.host:gsub("%c", " "):sub(1, 32) or "Host"
    applySnap(msg)
    if player.qmMapType ~= C.mapType then
        C.mapType = player.qmMapType
        holdMapPictures(C.mapType)
    end
    local again = C.resync -- (a resync this window asked for: it keeps its own camera)
    C.resync, C.ckMisses = nil, 0
    if again then
        player.screenx, player.screeny = again.cx, again.cy
        player.masterScreenx, player.masterScreeny = again.mx, again.my
        pcall(net.sendToHost, { t = "resynced" }) -- the host's battle, held for us, carries on
        pcall(anounceStuff, "Resynced with the host")
        log("resynced: the whole battle again from the host")
    elseif type(msg.cam) == "table" then
        local x, y = tonumber(msg.cam[1]) or 0, tonumber(msg.cam[2]) or 0
        -- (a special mission: everyone at his own men, German Side's script_coopWar.lua)
        local look = type(player.gsSpecial) == "table" and player.gsSpecial.look
        x = type(look) == "table" and tonumber(look[net.mySeat]) or x
        player.screenx, player.masterScreenx, player.screeny, player.masterScreeny = x, x, y, y
    end
    battle.viewing = true
    C.hostLeft = nil -- (a new battle while a kept report was still open)
    battle.leaveAskedAt = nil
    buttons = {}
    mouseOverText = ""
    pause = 0
    if battle.onStartView then pcall(battle.onStartView) end
    log("watching the host's battle")
end

-- Puts the client's own `player` back. Safe to call when not watching.
function battle.stopView(why)
    if not C then return end
    for _, c in pairs(C.inst) do pcall(rawStop, c) end
    pcall(love.audio.stop)
    for name, saved in pairs(C.savedGlobals) do _G[name] = saved.v end
    if C.mapType then holdMapPictures(nil) end
    -- (what other mods set up for the time of watching: mnbCoopExtensions.watchOver = { function() ... end })
    local ext = rawget(_G, "mnbCoopExtensions")
    for _, fn in ipairs(type(ext) == "table" and type(ext.watchOver) == "table" and ext.watchOver or {}) do
        local ok, err = pcall(fn)
        if not ok then print("[mnb_coop] a mod's end of watching: " .. tostring(err)) end
    end
    player = C.real
    player.gameState = 1
    pcall(love.graphics.setBackgroundColor, 0, 0, 0) -- (the game's own, main.lua:4248)
    local fought = C.fought -- seconds of campaign battle seen (campaign.coolDown)
    C = nil
    battle.viewing = false
    battle.menuOpen = false
    buttons = {}
    mouseOverText = ""
    mouseOverId = -99 -- no soldier card left over from the host's battle
    specID, specDisplay, skillDisplay, abilityDisplay = -99, 0, 0, 0 -- nor a promotion panel
    mousePrompt, mousePrompter, mousePromptLock = 0, 0, 0             -- nor an armed skill
    mnb2MenuDisplay = 0                                               -- nor an open Classic menu
    if fought and battle.onFought then
        local ok, err = pcall(battle.onFought, fought)
        if not ok then log("cooldowns: %s", tostring(err)) end
    end
    if battle.onStopView then pcall(battle.onStopView, why) end
    log("stopped watching (%s)", tostring(why))
end

-- Client: Back on the mission report. This teammate is done with it: back to the lobby
-- now, still in the session; the host's next battle brings them in again (its "bfull").
-- Their soldiers' results come from the host when it leaves the report, as before.
function battle.leaveReport()
    if not battle.inDebrief() then return end
    pcall(function() _G["weaponInspect" .. randNbr(5)]:clone():play() end)
    battle.stopView("you left the mission report; you'll join the host's next battle")
end

-- Messages from the host (net.onHostMessage).
function battle.onHostMessage(msg)
    if msg.t == "z" then
        local raw = battle.unpackZ(msg.z)
        if not raw then return end
        msg = codec.decode(raw, codec.HOST_LIMITS)
        if type(msg) ~= "table" then return end
    end
    if msg.t == "bfull" then
        startView(msg)
    elseif msg.t == "snap" then
        if not C then return end
        if type(msg.n) == "number" then C.lastN = msg.n end -- reported back: the automatic rate
        battle.queueSnap(msg)
    elseif msg.t == "mv" then
        if C then motion.onPacket(msg) end
    elseif msg.t == "bend" then
        battle.playSnaps(true) -- what's still waiting comes first (the mission-end page, say)
        if battle.inDebrief() then
            -- the host left the mission report: this teammate keeps their own copy, as it
            -- stands, until they press Back themselves
            C.hostLeft = true
            C.hostPaused = false
        else
            battle.stopView("the host's battle ended")
        end
    elseif battle.onOther then
        battle.onOther(msg) -- (coop_recon.lua)
    end
end

-- Client: this machine's own `player`, while the host's battle stands in its place
function battle.realPlayer() return C and C.real or player end
battle.pack = pack

-- ---- client: effects animated locally, looks only
-- The game's particleUpdate/topParticleUpdate also land grenades, drop
-- paratroopers and hurt troops, so clients don't run them (a first try ran them
-- in a sandbox with gameplay switched off: a switched-off helper returning nil
-- made the game's code error every frame and every flash and tracer froze).
-- Instead this small mover does only what you see, with the same motion rules
-- (particlesSystem.lua:6531-6942 and 1-33): lifetime, drift, spin, drag, fade,
-- grow/shrink, flight along rotationz. What a particle DOES when it lands
-- (explosion, blood, loot) comes from the host as its own event.
-- Thrown and fired grenades fly to a spot (targetx/targety): the game turns them toward it
-- every frame, swells them on the way up (the lob) and bounces them off it with a short
-- roll (particlesSystem.lua:6566-6591, 6685-6733). Without that they flew straight on past
-- it on a teammate's screen. The roll's direction is random, as in the game.
local LOBBED = { fragGrenade = true, flarePart = true, contactGrenade = true, redFlarePart = true,
    rifleGrenade = true, leuchtGrenade = true, rocketGrenade = true, stielgranate = true }
local FACES_FLIGHT = { rifleGrenade = true, leuchtGrenade = true, rocketGrenade = true }
-- these go off where they land and are gone (particlesSystem.lua:6785, 6808, 6858-6872); the
-- explosion comes from the host. Only the rest roll on. (sync audit 2026-11-13)
local GONE_ON_ARRIVAL = { rifleGrenade = true, leuchtGrenade = true, contactGrenade = true,
    rocketGrenade = true, stielgranate = true }
local GONE_SPRITES = { loot_molotov = true, loot_blendkorper = true }

-- returns true when the particle is gone
local function steerLobbed(p, dt)
    local tx, ty = tonumber(p.targetx), tonumber(p.targety)
    if not tx or not ty then return end
    local bounce, vel = tonumber(p.bounce) or 0, tonumber(p.velocity) or 0
    local d = math.sqrt((p.x - tx) ^ 2 + (p.y - ty) ^ 2)
    if d < 10 and bounce == 0 then
        if GONE_ON_ARRIVAL[p.typez] or GONE_SPRITES[p.sprite] then return true end
        p.bounce, p.velocity, p.drag, p.spin = 1, 100 + love.math.random(1, 200), 5, 0
        p.targetx = p.x + 150 - love.math.random(1, 300)
        p.targety = p.y + 150 - love.math.random(1, 300)
        return
    end
    if bounce ~= 1 then
        local r = math.atan2(p.y - ty, p.x - tx) + 1.57079632679
        p.rotationz = r
        if FACES_FLIGHT[p.typez] then p.innerRotation = r end
    end
    local lob = tonumber(p.lob) or 0
    if lob > 0 and vel ~= 0 and (tonumber(p.walled) or 0) == 0 then
        p.expand = d > (lob / 2) * dt and 0.1 or -0.1
    end
    local expand = tonumber(p.expand) or 0
    if expand > 0 then
        if vel > 0 and (tonumber(p.walled) or 0) == 0 and bounce == 0 then
            p.scale = math.min(2, (tonumber(p.scale) or 1) + expand * dt)
        end
    elseif (tonumber(p.shrink) or 0) == 0 then
        p.scale = 1
    end
end

-- a drop behind something flying, as the game does it (particlesSystem.lua:6541-6549 and
-- 6600-6608: a 1 in 4 chance, twice a frame; drifting with the landing boat). The host never
-- sends these (TRAIL above): each machine drops its own.
local function dropTrail(list, p, drift)
    local kind = p.trail
    if not TRAIL[kind] or love.math.random(1, 100) >= 25 then return end
    local add = rawget(_G, "addParticle")
    if type(add) ~= "function" then return end
    local d = {}
    local R = love.math.random
    if not pcall(add, d, kind, p.x + 3 - R(1, 6), p.y + 3 - R(1, 6), tonumber(p.innerRotation) or 0) then return end
    if type(d.x) ~= "number" or type(d.y) ~= "number" then return end
    if player.landed == 0 then d.drift = drift end
    list[#list + 1] = d
end

-- Game 1.0's shell cases of big guns (cannonCasings.lua) fly by numbers of their own (vx, vy, height)
-- and come to rest in player.particles. The host sends one once, as it leaves the gun: from there the
-- game's own flight runs here too (nothing in it is random). Its sounds don't play on a teammate's
-- machine by themselves, and the splash comes from the host. Returns true when it leaves this list.
local casings = nil
local function moveCasing(p, dt, resting)
    if casings == nil then
        local ok, m = pcall(require, "includes/cannonCasings")
        casings = ok and type(m) == "table" and type(m.updateFlight) == "function" and m or false
    end
    if not casings then return true end
    p.sounded = p.sounded or 0 -- (not sent: PARTICLE_HOST)
    if resting then
        casings.smoke(p, dt)
        p.lifeSpan = p.lifeSpan - dt
        p.alpha = math.min(255, 255 * p.lifeSpan)
        return p.lifeSpan <= 0
    end
    local circle = createWaterCircle
    createWaterCircle = function() end
    local ok, gone = pcall(casings.updateFlight, p, dt)
    createWaterCircle = circle
    return not ok or gone
end

-- trails: this is player.particles (the game drops trails only there)
local function moveParticles(list, dt, trails)
    if type(list) ~= "table" then return end
    local step = dt * 60
    for i = #list, 1, -1 do
        local p = list[i]
        if type(p) ~= "table" or type(p.x) ~= "number" or type(p.y) ~= "number" then
            table.remove(list, i)
        elseif p.typez == "cannonCasing" then
            local ok, gone = pcall(moveCasing, p, dt, trails)
            if not ok or gone then table.remove(list, i) end
        else
            local lobbed = LOBBED[p.typez]
            if lobbed and steerLobbed(p, dt) then p.lifeSpan = -1 end
            local life = (tonumber(p.lifeSpan) or 0) - dt
            p.lifeSpan = life
            p.innerRotation = (tonumber(p.innerRotation) or 0) + (tonumber(p.spin) or 0) * step
            p.x = p.x + (tonumber(p.drift) or 0)
            local vel, drag = tonumber(p.velocity) or 0, tonumber(p.drag) or 0
            if trails and vel > 0 and drag > 0 and dt > 0 then dropTrail(list, p, -8) end
            if drag > 0 and vel > 0 then
                vel = vel - drag * step
                if vel < 0 then
                    vel = 0
                    p.spin = 0
                    -- a round that lands becomes loot on the ground: the host's ground list brings
                    -- it (replaceTicle, urb_engine.lua:46866); it lay there twice before
                    if (tonumber(p.replaceable) or 0) == 1 then life = -1 end
                end
                p.velocity = vel
            end
            if trails and vel > 0 and dt > 0 then dropTrail(list, p, -4) end
            local fade = tonumber(p.fade) or 0
            if fade > 0 then p.alpha = (tonumber(p.alpha) or 0) - fade * step end
            local expand, shrink = tonumber(p.expand) or 0, tonumber(p.shrink) or 0
            if expand ~= 0 and not lobbed then p.scale = math.min(4, (tonumber(p.scale) or 1) + expand * dt) end
            if shrink > 0 and (tonumber(p.scale) or 0) > 0.0001 then p.scale = p.scale - shrink * dt end
            local rot = tonumber(p.rotationz)
            if vel ~= 0 and rot then
                p.x = p.x + math.sin(rot + pi) * vel * dt
                p.y = p.y - math.cos(rot + pi) * vel * dt
            end
            if life < 0 then table.remove(list, i) end
        end
    end
end

-- Weather: each machine keeps its own rain, floating fluff and dark clouds (LOCAL above: they
-- follow the camera), but the game only makes them when a mission starts (bcChecks.lua:856-898)
-- and moves them in its battle update (drawFiles.lua:1947-2027), neither of which a teammate
-- runs: their sky was clear in the rain (sync audit 2026-11-13). The same, on their own camera.
local function weatherUpdate(dt)
    local p = player
    local sx, sy = tonumber(p.screenx) or 0, tonumber(p.screeny) or 0
    local many = tonumber(p.option_maxParticles) or 1
    local R = love.math.random
    if p.bcModRain == 1 then
        local rain = p.rainParticles
        if type(rain) ~= "table" then rain = {} p.rainParticles = rain end
        if #rain == 0 then
            for _ = 1, 10 + many * 50 do
                rain[#rain + 1] = { frame = R(1, 11), x = sx + R(1, 3600) - 1800, y = R(1, 720), alpha = 200, timer = R(1, 5) / 100 }
            end
        end
        for _, d in ipairs(rain) do
            d.timer = d.timer + dt
            if d.timer >= 0.04 then d.timer, d.frame = 0, d.frame + 1 end
            if d.frame > 16 then d.frame, d.x, d.y = 1, sx + R(1, 3600) - 1800, R(1, 1320) - 300 end
        end
    end
    if p.fluff == 1 then
        local fluff = p.fluffBalls
        if type(fluff) ~= "table" then fluff = {} p.fluffBalls = fluff end
        local function fresh(b)
            b.rotation, b.timer, b.scale = math.rad(R(1, 360)), R(1, 60), R(1, 20)
            b.drag, b.alpha = 200 - ((20 - b.scale) * 5), R(1, 200) + 10
        end
        if #fluff == 0 then
            for _ = 1, 10 + many * 10 do
                local b = { x = sx + R(1, 1280), y = R(1, 720) }
                fresh(b)
                fluff[#fluff + 1] = b
            end
        end
        local clock = tonumber(rawget(_G, "fluffClock")) or 0
        for _, b in ipairs(fluff) do
            local redraw = false
            b.timer = b.timer - dt
            if b.timer < 0 then redraw, b.x, b.y = true, sx + R(1, 1280), sy + R(1, 720) end
            if b.x < sx then
                redraw = true
                if clock > 0 then b.x, b.y = sx + 1275, sy + R(1, 720) else b.x, b.y = sx + R(1, 1280), sy + R(1, 720) end
            elseif b.x > sx + 1280 then
                redraw = true
                if clock > 0 then b.x, b.y = sx + 5, sy + R(1, 720) else b.x, b.y = sx + R(1, 1280), sy + R(1, 720) end
            end
            b.rotation = b.rotation + (R(1, 7) - 4) / 100
            b.x = b.x - math.sin(b.rotation) * ((100 - b.drag) / 20) * dt
            b.y = b.y + math.cos(b.rotation) * ((100 - b.drag) / 20) * dt
            if redraw then fresh(b) end
        end
    end
    if p.bcModDarkClouds == 1 then
        local clouds = p.clouds
        if type(clouds) ~= "table" then clouds = {} p.clouds = clouds end
        if #clouds == 0 then
            for _ = 1, 15 + many * 5 do
                clouds[#clouds + 1] = { type = R(1, 4), speed = R(1, 10), x = sx + R(1, 1500) - 750, y = R(1, 1020) - 300 }
            end
        end
        for _, c in ipairs(clouds) do
            c.x = c.x - c.speed * dt
            if c.x < sx - 1300 then c.x, c.y = sx + R(1, 750) + 1280, R(1, 870) - 150 end
            if c.x > sx + 2000 then c.x, c.y = sx - (R(1, 749) + 500), R(1, 870) - 150 end
        end
    end
end
battle._weatherUpdate = weatherUpdate

-- water and mine ripples: grow, then go (particlesSystem.lua:6516-6528)
local function moveCircles(list, dt)
    if type(list) ~= "table" then return end
    for i = #list, 1, -1 do
        local c = list[i]
        if type(c) ~= "table" then
            table.remove(list, i)
        else
            c.timer = (tonumber(c.timer) or 0) + dt * 50
            if c.timer > 300 then table.remove(list, i) end
        end
    end
end

local function safeCall(fn, dt)
    if type(fn) == "function" then
        local ok, err = pcall(fn, dt)
        if not ok then log("view update: %s", tostring(err)) end
    end
end

-- ---------------------------------------------------------------- playout buffer
-- (a recording of a co-op game showed a slight jitter) Updates cross the internet unevenly: a few close together, then a gap. Applied the moment they
-- arrived, every gap was a small stall. Now each update carries the host's clock (`ht`) and
-- is applied on the host's own schedule, a short moment behind it:
--     play at = ht + offset + delay
--   offset: the shortest trip seen (arrival - ht); it creeps up slowly so a route that got
--           longer is followed;
--   delay:  room for the unevenness: 2.5 send intervals + 2.5x the recent spread of trip
--           times (40 to 350 ms; at 30/s about 83 ms, at 60/s about 42 ms on a steady line).
-- Each update is smoothed over the time until the next one plays, so movement is even. An
-- update that comes too late plays at once (and the spread grows, so the delay does too).
-- (the floor was 80 ms; at 60 updates/s that wasted half the gain and orders felt delayed.
-- 40 ms lets a fast host rate shrink the delay; it still grows by itself
-- with the spread when the line gets uneven.)
local PLAY_MIN, PLAY_MAX = 0.04, 0.35
-- (on a real line soldiers could hop from spot to spot: "popcorning".) Updates are reliable and in order, so one lost packet holds the next ones back until
-- it's sent again, a round trip later: a stall longer than the buffer, then a clump. The clump
-- used to play all at once (one hop). Now the screen keeps its own play clock on the host's
-- time: it never runs past the updates it has (it waits on the last one instead of jumping
-- later), and when it's behind it plays the backlog faster, up to FAST times, gliding through
-- each one, until it's caught up. Only more than JUMP behind does it skip ahead.
local FAST, JUMP = 2.0, 1.5

function battle.queueSnap(msg)
    local now = love.timer.getTime()
    local ht = tonumber(msg.ht)
    if not ht then -- (a host without the clock: as before, at once)
        C.interval = 0.05
        applySnap(msg)
        return
    end
    local trip = now - ht
    -- offset: the shortest trip of the last 3-6 s (two 3 s windows). It drops at once to a
    -- shorter trip and follows a route that got longer within seconds. (It was the shortest
    -- trip ever, creeping up 2 ms a second: after a line got slower, updates came later than
    -- the buffer expected and played the moment they came, unsmoothed.)
    if not C.winAt or now - C.winAt > 3 then
        C.minA, C.minB, C.winAt = C.minB or trip, trip, now
    elseif trip < C.minB then
        C.minB = trip
    end
    C.offset = math.min(C.minA, C.minB)
    C.spread = (C.spread or 0) * 0.95 + math.abs(trip - C.offset) * 0.05
    if C.lastHt then
        local gap = ht - C.lastHt
        if gap > 0 and gap < 1 then C.sendGap = (C.sendGap or gap) * 0.9 + gap * 0.1 end
    end
    C.lastHt = ht
    local delay = math.max(PLAY_MIN, math.min(PLAY_MAX, 2.5 * (C.sendGap or 0.033) + 2.5 * C.spread))
    C.playDelay = delay
    C.queue = C.queue or {}
    C.queue[#C.queue + 1] = { ht = ht, msg = msg }
end

-- for the stats panel: how far behind the host this screen plays (ms), or nil
function battle.bufferMs()
    if not (C and C.playDelay) then return nil end
    return math.floor((C.playDelay + math.max(0, C.behind or 0)) * 1000 + 0.5)
end

local function playOne(e, rate)
    -- smooth this one over the time until the next one is due (shorter while catching up)
    local nextE = C.queue[1]
    local span = nextE and (nextE.ht - e.ht) or (C.sendGap or 0.05)
    C.interval = math.max(0.016, math.min(0.25, span / rate))
    C.lastPlayed = e.ht
    applySnap(e.msg)
end

-- Every frame (and before the battle ends): apply the updates whose time has come.
-- all = true: everything waiting, now.
function battle.playSnaps(all)
    if not C or not C.queue then return end
    local q = C.queue
    local now = love.timer.getTime()
    local dt = now - (C.playedAt or now)
    C.playedAt = now
    if all or not C.offset then
        while q[1] do playOne(table.remove(q, 1), 1) end
        C.pclock = C.lastPlayed
        return
    end
    -- the host's time this screen should show now
    local target = now - C.offset - (C.playDelay or PLAY_MIN)
    C.pclock = C.pclock or target
    local behind = target - C.pclock
    local rate = 1
    if behind > JUMP then
        C.pclock = target -- too far behind to catch up smoothly
    else
        rate = math.max(0.75, math.min(FAST, 1 + behind * 3))
        C.pclock = math.min(target, C.pclock + dt * rate)
    end
    -- never past the newest update there is: wait on it (the backlog then plays faster)
    local newest = q[#q] and q[#q].ht or C.lastPlayed
    if newest and C.pclock > newest then C.pclock = newest end
    C.behind = target - C.pclock
    while q[1] and q[1].ht <= C.pclock do playOne(table.remove(q, 1), rate) end
end

-- Client: replaces the game's update while watching.
-- client: on the host's mission-end page rather than in the battle
function battle.inDebrief()
    return C ~= nil and type(player) == "table" and player.gameState ~= 0
end

-- The Classic battle's background loop (gunfire in the distance) starts while the host
-- sets the battle up (mnb2.lua:369-377), before the sync runs, so it never reaches a
-- teammate. Their window starts the game's own loop once, as the game would have.
function battle.startBackground()
    if not C or C.bgStarted or type(player) ~= "table" or player.gameType ~= 1 or player.gameState ~= 0 then return end
    C.bgStarted = true
    local src = rawget(_G, "bgSound")
    if player.mnb2SubGame == 99 then
        if specialEvent == "Cologne" then src = rawget(_G, "cologneBGSound")
        elseif specialEvent == "Halloween" then src = rawget(_G, "nightBgSound") end
    end
    if type(src) ~= "userdata" or not rawPlay then return end
    pcall(src.setLooping, src, true)
    pcall(rawPlay, src)
end

-- Client: the part of the map this window shows: x, y, width, height (QuarterMaster's camera can zoom).
function battle.screenPart()
    local cam = type(QM) == "table" and QM.Camera
    if type(cam) == "table" and type(cam.view) == "function" then
        local ok, x0, y0, x1, y1 = pcall(cam.view)
        if ok and tonumber(x0) and tonumber(y0) and tonumber(x1) and tonumber(y1) and x1 > x0 and y1 > y0 then
            return { floor(x0), floor(y0), floor(x1 - x0), floor(y1 - y0) }
        end
    end
    return { floor(tonumber(player.screenx) or 0), floor(tonumber(player.screeny) or 0), 1280, 720 }
end

function battle.clientUpdate(dt)
    if not C then return end
    battle.playSnaps() -- the updates whose time has come (playout buffer)
    if not C then return end
    if battle.inDebrief() then
        player.screenx, player.screeny = 0, 0 -- its timers and fades come from the host
        return
    end
    pcall(updateLoopVolumes) -- engines and tracks by distance from my camera
    local now = love.timer.getTime()
    -- a resync asked for that never came (the host not in its battle, the ask lost): the banner
    -- goes and the menu's Resync can be used again
    if C.resync and now - (C.resyncAskedAt or now) > battle.RESYNC_WAIT then
        C.resync = nil
        pcall(anounceStuff, "The host didn't send the battle: try Resync again")
        log("resync: no answer from the host in %d s", battle.RESYNC_WAIT)
    end
    -- which update I'm on and what my screen shows, a few times a second: the host lowers its rate if I
    -- fall behind, and sends what is near my screen first. At once when the camera jumped.
    local view = battle.screenPart()
    local told = C.viewTold
    local since = now - (C.lagSentAt or 0)
    local jumped = not told or abs(view[1] - told[1]) + abs(view[2] - told[2]) + abs(view[3] - told[3]) > 200
    if C.lastN and (since >= battle.LAG_REPORT or (jumped and since >= 0.1)) then
        C.lagSentAt, C.viewTold = now, view
        pcall(net.sendToHost, { t = "lag", n = C.lastN, m = motion.alive() and 1 or 0, v = view,
            l = net.lineLoss and floor(net.lineLoss() * 1000) / 1000 or nil })
    end
    for el, it in pairs(C.interp) do
        local a = math.min(1, (now - it.t0) / C.interval)
        for f, p in pairs(it) do
            if f ~= "t0" then
                if type(f) == "string" and f:find("[Rr]otation") then
                    el[f] = lerpAngle(p[1], p[2], a)
                else
                    el[f] = p[1] + (p[2] - p[1]) * a
                end
            end
        end
        if a >= 1 then C.interp[el] = nil end
    end
    if not C.hostPaused then
        -- the part of a second since missionTime last went up: 1.0's Omaha approach (sea, boats, fire,
        -- titles) is drawn by missionTime + gameClock (landingSequence.lua), and only the host's battle
        -- update counts gameClock: a teammate saw it move once a second
        if C.clockAt ~= player.missionTime then
            local passed = (tonumber(player.missionTime) or 0) - (tonumber(C.clockAt) or tonumber(player.missionTime) or 0)
            if player.gameType == 0 and not player.qmMode and passed > 0 and passed < 60 then C.fought = (C.fought or 0) + passed end
            C.clockAt, gameClock = player.missionTime, 0
        else
            gameClock = math.min(1, (tonumber(gameClock) or 0) + dt)
        end
        motion.update(dt, function(key)
            for k in pairs(INTERP) do
                local l = C.lists[k]
                if l and l.byKey[key] then return l.byKey[key] end
            end
        end)
        -- a German who slips out of sight fades by his `flagged` (holdTimer): counted down here
        for _, t in ipairs(player.deployedTroops or {}) do
            local f = t.flagged
            if type(f) == "number" and f > 0 then t.flagged = math.max(0.01, f - dt) end
            if (tonumber(t.confused) or 0) > 0 then
                for star, turn in pairs(STARS) do if type(t[star]) == "number" then t[star] = t[star] + math.rad(turn * dt) end end
            end
        end
        runCounts(C, dt)
    end
    safeCall(textCueUpdate, dt)
    safeCall(uiCueUpdate, dt)
    safeCall(iconCueUpdate, dt)
    safeCall(tipCueUpdate, dt)
    safeCall(buildingsUpdate, dt)
    safeCall(updateLight, dt)
    moveParticles(player.particles, dt, true)
    moveParticles(player.topParticles, dt)
    moveCircles(player.waterCircles, dt)
    moveCircles(player.mineCircles, dt)
    local okw, errw = pcall(weatherUpdate, dt)
    if not okw then log("weather: %s", tostring(errw)) end
    -- selection ring pulse (the game animates it in its battle update)
    if type(selectCircle) == "number" then
        if selectCircleUp == 1 then
            selectCircle = selectCircle + dt * 10
            if selectCircle >= 10 then selectCircleUp = 0 end
        else
            selectCircle = selectCircle - dt * 10
            if selectCircle <= 0 then selectCircleUp = 1 end
        end
    end
    -- the red ring on a retreating soldier pulses the same way (drawFiles.lua:1906-1915)
    if type(panicCircle) == "number" then
        if panicCircleUp == 1 then
            panicCircle = panicCircle + dt * 10
            if panicCircle >= 10 then panicCircleUp = 0 end
        else
            panicCircle = panicCircle - dt * 10
            if panicCircle <= 0 then panicCircleUp = 1 end
        end
    end
    safeCall(screenControl, dt)
end

-- ---------------------------------------------------------------- teammate's menu
-- Esc (or F10) opens a small menu over the host's battle, so a teammate can leave from
-- there. The battle goes on
-- behind it: it is the host's. Clicks are taken here while it is open (mnb_coop_main.lua).
battle.menuOpen = false
local MENU_W, MENU_ROW, MENU_GAP = 360, 44, 10
local MENU_ITEMS = {
    { id = "resume", text = "Back to the battle" },
    { id = "resync", text = "Resync with the host",
        tip = "Soldiers jumping or ignoring your orders? Gets the whole battle from the host again" },
    { id = "lobby", text = "Leave the battle (stay in the lobby)",
        tip = "Your soldiers stay in the host's battle; you join the next one" },
    { id = "quit", text = "Leave the co-op session", tip = "Disconnect from the host" },
}

local function menuRects()
    local sw, sh = love.graphics.getWidth(), love.graphics.getHeight()
    local h = #MENU_ITEMS * (MENU_ROW + MENU_GAP) - MENU_GAP
    local x, y = (sw - MENU_W) / 2, (sh - h) / 2 + 20
    local out = {}
    for i, it in ipairs(MENU_ITEMS) do
        out[i] = { it = it, x = x, y = y + (i - 1) * (MENU_ROW + MENU_GAP), w = MENU_W, h = MENU_ROW }
    end
    return out
end

-- teammate: the host has paused the battle
function battle.hostIsPaused() return C ~= nil and C.hostPaused == true end

function battle.openMenu(on)
    battle.menuOpen = on and C ~= nil or false
end

-- Client: throw this window's copy of the battle away and ask the host for the whole of it
-- again (onClientMessage "resync" above). The updates still waiting here are dropped when it
-- arrives (startView); the camera stays where it is. Returns true if it was asked.
function battle.requestResync(auto)
    if not C or battle.inDebrief() then return false end
    local now = love.timer.getTime()
    if C.resyncAskedAt and now - C.resyncAskedAt < battle.RESYNC_GAP then
        if not auto then pcall(anounceStuff, "Resync already asked: wait a few seconds") end
        return false
    end
    C.resyncAskedAt = now
    C.resync = { cx = player.screenx or 0, cy = player.screeny or 0,
        mx = player.masterScreenx or player.screenx or 0, my = player.masterScreeny or player.screeny or 0 }
    pcall(net.sendToHost, { t = "resync" })
    log("asked the host for the whole battle again")
    return true
end

-- Client, on an update with the host's fingerprint (applySnap): this copy matches it, or after
-- CHECK_MISSES misses in a row it resyncs by itself (option autoResync)
function battle.checkFingerprint(ck)
    if not C or C.resync or type(ck) ~= "number" or battle.inDebrief() then return end
    if fingerprint(player) == ck then
        C.ckMisses = 0
        return
    end
    C.ckMisses = (C.ckMisses or 0) + 1
    log("this copy doesn't match the host's battle (%d in a row)", C.ckMisses)
    if C.ckMisses < battle.CHECK_MISSES or not net.isOn("autoResync", true) then return end
    local now = love.timer.getTime()
    if C.autoResyncAt and now - C.autoResyncAt < battle.AUTO_GAP then return end
    if battle.requestResync(true) then
        C.autoResyncAt, C.ckMisses = now, 0
        pcall(anounceStuff, "Out of sync with the host: resyncing")
        log("out of sync: resyncing by itself")
    end
end

-- a click (release) while the menu is open; returns true (the click is the menu's)
function battle.menuClick(x, y)
    if not battle.menuOpen then return false end
    for _, r in ipairs(menuRects()) do
        if x >= r.x and x <= r.x + r.w and y >= r.y and y <= r.y + r.h then
            pcall(function() _G["weaponInspect" .. randNbr(5)]:clone():play() end)
            battle.menuOpen = false
            if r.it.id == "resync" then
                battle.requestResync()
            elseif r.it.id == "lobby" then
                battle.stopView("you left the battle; you'll join the host's next one")
            elseif r.it.id == "quit" then
                battle.stopView("you left")
                net.leave()
            end
            return true
        end
    end
    return true -- a click outside the buttons does nothing (the menu stays)
end

local function drawMenu()
    if not battle.menuOpen then return end
    love.graphics.push("all")
    love.graphics.origin()
    local sw, sh = love.graphics.getWidth(), love.graphics.getHeight()
    love.graphics.setColor(0, 0, 0, 0.55)
    love.graphics.rectangle("fill", 0, 0, sw, sh)
    local big = cardFont or largeFont or love.graphics.getFont()
    local small = nonoFont or love.graphics.getFont()
    local rects = menuRects()
    love.graphics.setFont(big)
    love.graphics.setColor(1, 0.85, 0.4, 1)
    love.graphics.printf("CO-OP", 0, rects[1].y - big:getHeight() - 16, sw, "center")
    local mx, my = love.mouse.getPosition()
    local tip
    for _, r in ipairs(rects) do
        local hot = mx >= r.x and mx <= r.x + r.w and my >= r.y and my <= r.y + r.h
        if hot then tip = r.it.tip end
        love.graphics.setColor(0.4, 0.4, 0.4, 0.95)
        love.graphics.rectangle("fill", r.x, r.y, r.w, r.h)
        love.graphics.setColor(hot and 0.6 or 0, hot and 0.1 or 0, hot and 0.1 or 0, 1)
        love.graphics.setLineWidth(2)
        love.graphics.rectangle("line", r.x, r.y, r.w, r.h)
        love.graphics.setFont(small)
        love.graphics.setColor(1, 1, 1, 1)
        love.graphics.printf(r.it.text, r.x, r.y + (r.h - small:getHeight()) / 2, r.w, "center")
    end
    if tip then
        local last = rects[#rects]
        love.graphics.setColor(0.85, 0.85, 0.85, 1)
        love.graphics.printf(tip, 0, last.y + last.h + 14, sw, "center")
    end
    love.graphics.pop()
end

-- Client: Esc, F10 or Space opens and closes the menu (QuarterMaster 2.x hands Esc on as
-- Space, the game's pause: mnb_coop_main.lua MENU_KEYS).
function battle.keypressed(key)
    if key ~= "escape" and key ~= "f10" and key ~= "space" then return end
    local sq = mnbCoop and mnbCoop.squad
    if sq and sq.give then sq.give = nil return end -- (first, an open give menu closes)
    battle.openMenu(not battle.menuOpen)
end

-- Client: the game's draw failed on the mirror (nil = this frame drew fine).
-- Each different error is logged once.
function battle.noteDrawError(err)
    if not C then return end
    if err == nil then
        C.drawError = nil
        return
    end
    local first = tostring(err):match("^[^\n]*") or "?"
    C.drawError = first
    -- shown as an error pop-up (mnb_coop_main), kept up while it keeps happening
    if mnbCoop and mnbCoop.toast then pcall(mnbCoop.toast, "error", "part of the battle could not be drawn: " .. first, true) end
    C.loggedErrors = C.loggedErrors or {}
    if not C.loggedErrors[first] then
        C.loggedErrors[first] = true
        print("[mnb_coop] drawing the host's battle failed: " .. tostring(err))
    end
end

-- ---- client: the D-Day landing intro (campaign day 1, drawFiles.lua:1450-1563)
-- The sea there is the window's background colour, set by the host's game when the boat
-- ride starts (urb_engine.lua:40176) and back to black on landing (drawFiles.lua:2174):
-- a teammate's window never ran that, so their sea was black. Their colour follows the
-- mirrored state instead. The start choices (difficulty, map cycle, read the brief) are
-- the host's to click (diffSelect1..6, urb_engine.lua:44452): a teammate sees the step's
-- empty frame instead of buttons they can't press, and a note that the host is choosing.
local SEA = { 28 / 255, 39 / 255, 49 / 255 }
local HOST_CHOICE = { [-3] = "difficulty", [-5] = "map cycle", [-7] = "whether to read the brief" }

-- A teammate's D-Day boat catching up (coop_campaign.lua "the D-Day boats") is one of the game's
-- placeables, which aren't smoothed between the host's updates as soldiers are: drawn here gliding
-- after where the host last put it. (A jump of more than 300 px is a new place: taken at once.)
local boatShown = setmetatable({}, { __mode = "k" })
local function glideBoats(dt)
    for _, b in ipairs(type(player.placeables) == "table" and player.placeables or {}) do
        if type(b) == "table" and b.coopBoat and type(b.x) == "number" then
            local s = boatShown[b]
            if not s then
                s = { shown = b.x, goal = b.x }
                boatShown[b] = s
            elseif b.x ~= s.shown then
                s.goal = b.x -- (the host's update wrote it)
            end
            if math.abs(s.goal - s.shown) > 300 then
                s.shown = s.goal
            else
                s.shown = s.shown + (s.goal - s.shown) * math.min(1, dt * 12)
            end
            b.x = s.shown
            -- (up and down with the waves too, on the way in)
            if type(b.y) == "number" then
                if not s.showny then s.showny, s.goaly = b.y, b.y elseif b.y ~= s.showny then s.goaly = b.y end
                s.showny = math.abs(s.goaly - s.showny) > 100 and s.goaly or s.showny + (s.goaly - s.showny) * math.min(1, dt * 12)
                b.y = s.showny
            end
        end
    end
end

function battle.beforeDraw()
    if not C or type(player) ~= "table" then return end
    local boatRide = player.gainz == 1 and player.landed == 0 and player.gameState == 0
    if boatRide then
        love.graphics.setBackgroundColor(SEA[1], SEA[2], SEA[3])
    else
        love.graphics.setBackgroundColor(0, 0, 0)
    end
    if player.gainz == 1 and player.gameState == 0 then pcall(glideBoats, love.timer.getDelta()) end
    C.hostChoosing = nil
    local step = tonumber(player.beachFade)
    if boatRide and step and HOST_CHOICE[step] then
        C.hostChoosing = HOST_CHOICE[step]
        player.beachFade = step + 1 -- the step before it draws nothing
        return function() player.beachFade = step end
    end
end

local BANNER_SHOWN = 5 -- seconds the "WATCHING" banner stays before fading (watchBanner = 2)

-- "Waiting for Ann to resync..." (or "Resyncing with the host..." on Ann's own window) at the
-- top of the screen while the battle holds for a resync (battle.RESYNC_HOLD_MAX)
function battle.drawResyncBanner(name, mine)
    if not name and not mine then return end
    love.graphics.push("all")
    love.graphics.origin()
    local sw = love.graphics.getWidth()
    local font = largeFont or love.graphics.getFont()
    local msg = mine and "Resyncing with the host..." or ("Waiting for " .. tostring(name) .. " to resync...")
    love.graphics.setFont(font)
    love.graphics.setColor(0, 0, 0, 1)
    for _, d in ipairs({ { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 } }) do
        love.graphics.printf(msg, d[1], 120 + d[2], sw, "center")
    end
    love.graphics.setColor(1, 0.85, 0.4, 1)
    love.graphics.printf(msg, 0, 120, sw, "center")
    love.graphics.pop()
end

-- host: the banner over its own battle while it holds
function battle.drawHostOverlay()
    if not H or (type(player) == "table" and player.gameState ~= 0) then return end
    local name = battle.resyncHolding()
    if name then battle.drawResyncBanner(name, false) end
end

function battle.drawOverlay()
    if not C then return end
    if C.resync then
        battle.drawResyncBanner(nil, true) -- asked, the whole battle not here yet
    elseif C.resyncWait then
        local me = net.seats[net.mySeat or 0]
        if not (me and me.name == C.resyncWait) then battle.drawResyncBanner(C.resyncWait, false) end
    end
    if C.hostChoosing then
        love.graphics.push("all")
        love.graphics.origin()
        love.graphics.setFont(largeFont or love.graphics.getFont())
        local msg = C.hostName .. " is choosing the " .. C.hostChoosing .. "..."
        if C.hostChoosing:sub(1, 7) == "whether" then msg = C.hostName .. " is choosing " .. C.hostChoosing .. "..." end
        love.graphics.setColor(0, 0, 0, 1)
        for _, d in ipairs({ { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 } }) do
            love.graphics.printf(msg, d[1], 85 + d[2], love.graphics.getWidth(), "center")
        end
        love.graphics.setColor(1, 1, 1, 1)
        love.graphics.printf(msg, 0, 85, love.graphics.getWidth(), "center")
        love.graphics.pop()
    end
    if C.hostPaused then
        -- the host paused (Esc): say so in the middle of the screen, the game's big font,
        -- over a dimmed battle (the game's own pause screen isn't drawn on a teammate's window)
        love.graphics.push("all")
        love.graphics.origin()
        local sw, sh = love.graphics.getWidth(), love.graphics.getHeight()
        love.graphics.setColor(0, 0, 0, 0.35)
        love.graphics.rectangle("fill", 0, 0, sw, sh)
        local big = largeFont or love.graphics.getFont()
        local small = nonoFont or love.graphics.getFont()
        local y = sh / 2 - big:getHeight()
        love.graphics.setFont(big)
        love.graphics.setColor(0, 0, 0, 1)
        for _, d in ipairs({ { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 } }) do
            love.graphics.printf("PAUSED", d[1], y + d[2], sw, "center")
        end
        love.graphics.setColor(1, 0.85, 0.4, 1)
        love.graphics.printf("PAUSED", 0, y, sw, "center")
        love.graphics.setFont(small)
        love.graphics.setColor(0.9, 0.9, 0.9, 1)
        love.graphics.printf(C.hostName .. " paused the game", 0, y + big:getHeight() + 6, sw, "center")
        love.graphics.pop()
    end
    if battle.inDebrief() and letters.reading() then return end -- (a letter home: nothing over it)
    -- (a draw error shows as an error pop-up, battle.noteDrawError)
    local font = nonoFont or love.graphics.getFont()
    local text = "WATCHING " .. C.hostName:upper() .. "'S BATTLE"
    local sub = "Esc: menu (resync, leave the battle or the session)"
    -- the banner in battle: option watchBanner, so it can be put away
    -- 1 always, 2 fades after a few seconds (default), 3 hidden. It always shows on the
    -- mission report (it says how to leave it).
    local alpha = 1
    if battle.inDebrief() then
        text = C.hostName:upper() .. "'S MISSION REPORT"
        sub = C.hostLeft and "The host has left the report. Back: return to the lobby"
            or "Back: return to the lobby whenever you like"
    else
        local mode = tonumber(net.option("watchBanner", 2)) or 2
        if battle.menuOpen then mode = 3 end
        if mode == 2 then
            local t = love.timer.getTime() - (C.viewStartAt or 0)
            alpha = math.max(0, math.min(1, BANNER_SHOWN + 1 - t))
        end
        if mode == 3 or alpha <= 0 then
            drawMenu()
            return
        end
    end
    love.graphics.push("all")
    love.graphics.origin()
    love.graphics.setFont(font)
    local w = math.max(font:getWidth(text), font:getWidth(sub)) + 24
    local x = (love.graphics.getWidth() - w) / 2
    love.graphics.setColor(0, 0, 0, 0.6 * alpha)
    love.graphics.rectangle("fill", x, 6, w, font:getHeight() * 2 + 14, 4)
    love.graphics.setColor(1, 0.85, 0.4, alpha)
    love.graphics.printf(text, x, 11, w, "center")
    love.graphics.setColor(0.85, 0.85, 0.85, alpha)
    love.graphics.printf(sub, x, 13 + font:getHeight(), w, "center")
    love.graphics.pop()
    drawMenu()
end

-- ---------------------------------------------------------------- save safety
-- While watching, no file outside coop/ may be written: the game saves from
-- many places and `player` is the host's mirror then.
local fs = love.filesystem
for _, name in ipairs({ "write", "append", "remove" }) do
    local real = fs[name]
    if type(real) == "function" then
        fs[name] = function(path, ...)
            if battle.viewing and not (type(path) == "string" and path:sub(1, 5) == "coop/") then
                log("blocked a %s to %s while watching", name, tostring(path))
                return true
            end
            return real(path, ...)
        end
    end
end

-- ---------------------------------------------------------------- wiring
net.onHostMessage = function(msg) return battle.onHostMessage(msg) end
net.onSeatJoined = function(seat) return battle.onSeatJoined(seat) end
net.onReset = function()
    if C then battle.stopView("disconnected") end
    if H then
        H = nil
        battle.hostActive, net.battleFlushes = false, nil
    end
end

-- for tests
battle._test = {
    capture = capture,
    newCaptureState = newCaptureState,
    fullMessage = fullMessage,
    pack = pack,
    applySnap = applySnap,
    mergeDelta = mergeDelta,
    applyDelta = applyDelta,
    sendUpdates = sendUpdates,
    host = function() return H end,
    seedLife = seedLife,
    playSounds = clientPlaySounds,
    runCounts = runCounts,
    startView = startView,
    viewState = viewState,
    DEL = DEL,
    setClient = function(c) C = c end,
    getClient = function() return C end,
    setHost = function(h) H = h end,
    getRunTime0 = function() return coopRunTime0 end, -- (the game's battle step behind the resync hold)
    setRunTime0 = function(f) coopRunTime0 = f end,
    scanSourceNames = scanSourceNames,
    updateRate = function(now) return updateRate(now) end,
    moveParticles = moveParticles,
    scanSpawns = function() return hostScanSpawns() end,
}

return battle
