-- =============================================================================
-- CO-OP IN RECON (plans/recon.md; owner, 2026-12-24: "one lua file called coop_recon.lua, and have it active if
-- the user has Recon enabled")
-- Recon is cheeki's Vietnam mod. Nothing of it is copied or changed here: this file looks into it while it runs.
--
--   THE DOOR      Recon's own tables (session, R, squad, HELI, RADIO...) are locals of its one file. They are
--                 reached through the functions it put in love.update and love.draw (debug.getupvalue). Without
--                 every name in NEED the file stays asleep: "this Recon version isn't supported yet".
--   THE BAGS      Recon has one Huey, one landing zone, one radio, one fire order. Every player has a bag with his
--                 own; they take turns in Recon's tables (use, each).
--   THE ALARM     Recon's one number for the whole map (R.tension) becomes one a player, by who asks or where the
--                 noise was. Heard within REACH px.
--   THE COPY      The battle itself (soldiers, sounds, particles) goes to teammates the way every battle does
--                 (coop_battle.lua). What only Recon knows goes here: its tables as a graph, only what changed. The
--                 jungle is grown from the mission's seed on every PC; only the trees that fell are sent.
--   THE HANDS     A teammate's keys and clicks on Recon's things are run on the host by Recon's own handlers, with
--                 his bag, camera and selection in place.
--   THE END       Every player's own Recon writes his report, on his own career, from what the host counted.
-- =============================================================================
local codec = require("includes/mods/mnb_coop/coop_codec")
local net = require("includes/mods/mnb_coop/coop_net")
local battle = require("includes/mods/mnb_coop/coop_battle")
local orders = require("includes/mods/mnb_coop/coop_squad")

local recon = {
    on = false,       -- host: a patrol with teammates
    watching = false, -- teammate: the host's patrol on this window
    MEN = 3,          -- Rangers a player (cheeki: "to keep it balanced")
    REACH = 2520,     -- how far a noise gives you away: one square of Recon's sector map
    RATE = 1 / 15,    -- seconds between two updates of Recon's own state
}

local function log(...) print("[mnb_coop] recon: " .. table.concat({ ... }, " ")) end
local function num(v, d) return type(v) == "number" and v or d end
local function notice(text) if mnbCoop and mnbCoop.notice then pcall(mnbCoop.notice, text) end end
local function seatName(k) return net.seats[k] and net.seats[k].name or ("Player " .. k) end
local function seated(k) return k == 1 or net.seats[k] ~= nil end

-- ---------------------------------------------------------------- the door
local NEED = { "session", "R", "squad", "HELI", "JUNGLE", "RADIO", "WEATHER", "CLOCK", "REPORT", "ZOOM", "desk", "BOARD",
    "start", "leave", "pendingStart", "pendingLeave", "captured", "DEPLOY", "onPress", "onRelease", "patrolKey", "originalKeys",
    "getPosition", "MAP" }
local NEED_IN = { HELI = { "update", "updateGuns", "protect", "draw", "drawDust", "drawSmoke", "boardCheck", "start", "carry", "updateSound", "stopSound" },
    RADIO = { "update", "operator", "reset" }, JUNGLE = { "ensurePlan", "update", "wreck", "lzClear", "updateDebris" },
    squad = { "deployment", "copyOnto", "equip", "weaponTag", "useItem", "trackSpots", "checkMissionOver", "notReady" },
    ["squad.QRF"] = { "update", "alert", "explosion", "hueyDown", "hueyWaits", "watchShots" }, ["squad.VC"] = { "brain", "update" },
    ["squad.STEALTH"] = { "covert", "update" }, ["squad.ROE"] = { "allows" }, ["squad.OPS"] = { "update", "assess", "foot" },
    ["squad.SAVE"] = { "tick", "save" } }
local cells = {} -- name -> { function, index }: where Recon keeps it
local D = {}     -- its tables, by name
local state      -- nil: not looked yet; false: not there or not supported; true

local function get(name)
    local _, v = debug.getupvalue(cells[name][1], cells[name][2])
    return v
end
local function set(name, v) debug.setupvalue(cells[name][1], cells[name][2], v) end
-- one that has the same name in two places: the one this function uses
local function usedBy(fn, name)
    for i = 1, 200 do
        local n, v = debug.getupvalue(fn, i)
        if not n then return nil end
        if n == name then return v end
    end
end

-- every private name of Recon's file, through the functions the game now calls (other mods may stand in front)
local function look()
    local mark = rawget(_G, "QM_ReconYMax")
    local source = debug.getinfo(mark, "S").source
    local queue, seen, at = {}, {}, 1
    local function add(fn, depth)
        if type(fn) == "function" and not seen[fn] and depth <= 7 then
            seen[fn] = true
            queue[#queue + 1] = { fn, depth }
        end
    end
    local h = love.handlers or {}
    for _, fn in ipairs({ mark, love.update, love.draw, love.keypressed, h.keypressed, h.mousepressed, h.mousereleased, h.wheelmoved }) do add(fn, 0) end
    while queue[at] do
        local fn, depth = queue[at][1], queue[at][2]
        at = at + 1
        local ours = debug.getinfo(fn, "S").source == source
        for i = 1, 200 do
            local n, v = debug.getupvalue(fn, i)
            if not n then break end
            if ours and n ~= "" and not cells[n] then cells[n] = { fn, i } end
            if ours and n == "squad" and type(v) == "table" then add(v.deployment, depth + 1) end
            add(v, depth + 1)
        end
    end
    -- the mouse as Recon asks for it
    for i = 1, 20 do
        local n = debug.getupvalue(love.mouse.getPosition, i)
        if not n then break end
        if n == "getPosition" then cells.getPosition = { love.mouse.getPosition, i } end
    end
end

local function part(path)
    local a, b = path:match("^(%w+)%.(%w+)$")
    local t = D[a or path]
    if b then t = type(t) == "table" and t[b] end
    return t
end

local install -- (below: our side of its functions)
-- looked for once, on the first frame: by then every mod has put itself in place
function recon.ready()
    if state ~= nil then return state end
    if type(rawget(_G, "QM_ReconYMax")) ~= "function" then state = false return false end
    state = false
    local ok, err = pcall(look)
    local missing = not ok and tostring(err) or nil
    for _, n in ipairs(NEED) do
        if not missing and not cells[n] then missing = n end
        if cells[n] then D[n] = get(n) end
    end
    for path, names in pairs(NEED_IN) do
        local t = not missing and part(path)
        for _, n in ipairs(names) do
            if not missing and (type(t) ~= "table" or type(t[n]) ~= "function") then missing = path .. "." .. n end
        end
    end
    if missing then
        recon.unsupported = true
        log("this Recon version isn't supported yet (" .. missing .. " isn't there)")
        return false
    end
    ok, err = pcall(install)
    if not ok then
        recon.unsupported = true
        log("couldn't start: " .. tostring(err))
        return false
    end
    state = true
    log("found, co-op patrols are on")
    return true
end

-- ---------------------------------------------------------------- the bags
local bags, cur = {}, 1
local seats = { 1 } -- the seats in the patrol
local SEAT = {
    HELI = function(k, v) return type(v) ~= "function" and not tostring(k):match("^%u") end,
    RADIO = { battery = 1, channel = 1, cooldowns = 1, lines = 1, logOpen = 1, mode = 1, open = 1, power = 1, rtxDrain = 1, sp = 1, successes = 1,
        t0 = 1, busy = 1, popup = 1, press = 1, cobra = 1, escorts = 1, cobraMarks = 1, air = 1, bird = 1, strike = 1, logCache = 1, logFirst = 1,
        spectreShell = 1 },
    ROE = { mode = 1, open = 1 },
    R = { mainLZ = 1, mapOpen = 1, totalOvert = 1, wasOvert = 1, qrf = 1 },
    MED = { armed = 1 },
    SES = { formation = 1, scatter = 1, c4Aim = 1, camera = 1, cameraBox = 1, confirmLeave = 1, leavePress = 1 },
    -- the search under way: Recon has one for the whole patrol, so a second player couldn't search meanwhile, and a teammate's
    -- window, where Recon's clocks stand still, held its first one for good and refused the next (a player, 2026-12-27)
    SPOT = { job = 1 },
}
local function seatTable(name)
    if name == "SPOT" then return D.squad.SPOT end
    if name == "ROE" then return D.squad.ROE end
    if name == "MED" then return D.squad.MED end
    if name == "SES" then return get("session") or {} end
    return D[name]
end
local function seatKeys(name, t)
    local out, rule = {}, SEAT[name]
    for k, v in pairs(t) do
        if type(rule) == "function" and rule(k, v) or type(rule) == "table" and rule[k] then out[k] = v end
    end
    return out
end
-- the one in Recon's tables now, into his bag (it stays in them too)
local function park()
    local bag = { captured = get("captured") }
    for name in pairs(SEAT) do bag[name] = seatKeys(name, seatTable(name)) end
    bags[cur] = bag
    return bag
end
local function load(seat)
    local bag = bags[seat]
    for name in pairs(SEAT) do
        local t = seatTable(name)
        for k in pairs(seatKeys(name, t)) do t[k] = nil end
        for k, v in pairs(bag[name] or {}) do t[k] = v end
    end
    set("captured", bag.captured or {})
    cur = seat
end
local function use(seat)
    if cur == seat or not bags[seat] then return end
    park()
    load(seat)
end
local told = {} -- (an error that comes back every frame: said once)
local function each(fn, ...)
    local home, r = cur, nil
    for _, k in ipairs(seats) do
        if k == home or bags[k] then
            use(k)
            local ok, v = pcall(fn, ...)
            if not ok and not told[v] then
                told[v] = true
                log("seat " .. k .. ": " .. tostring(v))
            end
            if k == home then r = v end
        end
    end
    use(home)
    return r
end
-- runs fn while only the men of the seat in place are "yours"
local function only(fn, ...)
    local hidden = {}
    for _, t in ipairs(player.deployedTroops or {}) do
        if t.playerControlled == 1 and (t.coopSeat or 1) ~= cur then
            hidden[#hidden + 1] = t
            t.playerControlled = 0
        end
    end
    local r = { pcall(fn, ...) }
    for _, t in ipairs(hidden) do t.playerControlled = 1 end
    if not r[1] then error(r[2], 0) end
    return unpack(r, 2)
end
local function active() return recon.on or recon.watching end

-- ---------------------------------------------------------------- the alarm
local alarm, who = {}, nil
local function near(seat, x, y)
    for _, t in ipairs(player.deployedTroops or {}) do
        if t.playerControlled == 1 and (t.coopSeat or 1) == seat and type(t.x) == "number"
            and (t.x - x) ^ 2 + (t.y - y) ^ 2 < recon.REACH ^ 2 then return true end
    end
    return false
end
local function readAlarm()
    if who and who.mute then return 0 end
    if not who or who.seat then return alarm[who and who.seat or cur] or 0 end
    local most = 0
    for _, k in ipairs(seats) do
        if (alarm[k] or 0) > most and near(k, who.x, who.y) then most = alarm[k] end
    end
    return most
end
local function writeAlarm(v)
    if who and who.mute then return end
    v = num(v, 0)
    if not who or who.seat then alarm[who and who.seat or cur] = v return end
    for _, k in ipairs(seats) do if near(k, who.x, who.y) then alarm[k] = v end end
end
local function asking(w, fn, ...)
    local was = who
    who = w
    local r = { pcall(fn, ...) }
    who = was
    if not r[1] then error(r[2], 0) end
    return unpack(r, 2)
end
local function splitAlarm()
    for _, k in ipairs(seats) do alarm[k] = alarm[k] or 0 end
    rawset(D.R, "tension", nil)
    setmetatable(D.R, { __index = function(_, k) if k == "tension" then return readAlarm() end end,
        __newindex = function(t, k, v) if k == "tension" then writeAlarm(v) else rawset(t, k, v) end end })
end
local function joinAlarm()
    setmetatable(D.R, nil)
    rawset(D.R, "tension", alarm[1] or 0)
    alarm, who = {}, nil
end
-- whose noise it was, for the men who come to look: the nearest player's
local function whose(x, y)
    local best, far = cur, nil
    for _, t in ipairs(player.deployedTroops or {}) do
        if t.playerControlled == 1 and type(t.x) == "number" then
            local d = (t.x - x) ^ 2 + (t.y - y) ^ 2
            if not far or d < far then best, far = t.coopSeat or 1, d end
        end
    end
    return best
end

-- ---------------------------------------------------------------- the copy: tables over the network
-- Every table gets a number; a record is { key = value } with a letter in front of what isn't plain:
-- s text, o another table, m a soldier (his id), t a tree, i a picture (its global name), c something that is the
-- same in every copy of Recon (where it stands), n a number as a key. Only what changed goes out.
local GONE = "\1"
-- each window's own (a sound that plays here, a picture made here, the map open or not)
local OWN = { loop = 1, loopName = 1, soundCheck = 1, paused = 1, mapOpen = 1, logCache = 1, logFirst = 1 }
local SHARED -- (install)
local consts, constAt = {}, {}  -- table <-> path
local pictures = {}             -- image -> global name
local trees, treeAt = {}, {}    -- the jungle as it was grown: number <-> object

local function learnConstants()
    local queue, at = {}, 1
    -- (what changes during a patrol is no constant: the bags' and the shared keys)
    local moving = {}
    for name in pairs(SEAT) do
        local t = seatTable(name)
        for _, v in pairs(seatKeys(name, t)) do if type(v) == "table" then moving[v] = true end end
    end
    for _, s in pairs(SHARED) do
        for k in pairs(s.keys) do
            local v = s.table()[k]
            if type(v) == "table" then moving[v] = true end
        end
    end
    local function add(t, path, depth)
        if type(t) == "table" and not consts[t] and not moving[t] and next(t) ~= nil then
            consts[t], constAt[path] = path, t
            if depth < 5 then queue[#queue + 1] = { t, path, depth } end
        end
    end
    for _, name in ipairs({ "R", "HELI", "RADIO", "WEATHER", "CLOCK", "REPORT", "ZOOM", "BOARD" }) do add(D[name], name, 0) end
    add(D.squad, "squad", 0)
    while queue[at] do
        local t, path, depth = queue[at][1], queue[at][2], queue[at][3]
        at = at + 1
        local keys = {}
        for k in pairs(t) do if type(k) == "string" or type(k) == "number" then keys[#keys + 1] = k end end
        table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
        for _, k in ipairs(keys) do add(t[k], path .. "/" .. tostring(k), depth + 1) end
    end
    for name, v in pairs(_G) do
        if type(name) == "string" and type(v) == "userdata" and type(v.typeOf) == "function" and v:typeOf("Image") then
            if not pictures[v] or name < pictures[v] then pictures[v] = name end
        end
    end
end

local out -- host: { ids =, next =, sent = { [id] = record } }
local function isMan(t) return t.faction ~= nil and t.weapon ~= nil and t.id ~= nil end
local function pack1(v, later)
    local tv = type(v)
    if tv == "number" then
        if v ~= v or v == math.huge or v == -math.huge then return 0 end
        return math.floor(v * 100 + 0.5) / 100
    elseif tv == "boolean" then return v
    elseif tv == "string" then return #v <= 600 and "s" .. v or nil
    elseif tv == "userdata" then return pictures[v] and "i" .. pictures[v] or nil
    elseif tv == "table" then
        if consts[v] then return "c" .. consts[v] end
        if isMan(v) then return "m" .. tostring(v.id) end
        if treeAt[v] then return "t" .. treeAt[v] end
        local id = out.ids[v]
        if not id then
            out.next = out.next + 1
            id = out.next
            out.ids[v] = id
        end
        if later then later[#later + 1] = v end
        return "o" .. id
    end
end
local function record(t, later, root)
    local rec = {}
    for k, v in pairs(t) do
        local key = type(k) == "number" and "n" .. k or type(k) == "string" and not (root and OWN[k]) and "s" .. k
            or type(k) == "table" and pack1(k, later) or nil
        if key then rec[key] = pack1(v, later) end
    end
    return rec
end
local function changes(roots)
    local msg, seen, later, at = nil, {}, {}, 1
    local function put(id, t)
        seen[id] = true
        local rec, old = record(t, later, type(id) == "string"), out.sent[id]
        local d
        for k, v in pairs(rec) do if not old or old[k] ~= v then d = d or {} d[k] = v end end
        for k in pairs(old or {}) do if rec[k] == nil then d = d or {} d[k] = GONE end end
        out.sent[id] = rec
        if d or not old then msg = msg or {} msg[id] = d or {} end
    end
    for name, t in pairs(roots) do put("#" .. name, t) end
    while later[at] and at < 8000 do
        local t = later[at]
        at = at + 1
        local id = out.ids[t]
        if not seen[id] then put(id, t) end
    end
    for id in pairs(out.sent) do if not seen[id] then out.sent[id] = nil end end
    return msg
end

-- teammate: the other way round
local come -- { objs =, raw = { [id] = record }, men = { [id] = { [key] = the man's id } } }
local function unpack1(v, id, key)
    if type(v) ~= "string" then return v end
    local kind, rest = v:sub(1, 1), v:sub(2)
    if kind == "s" then return rest
    elseif kind == "n" then return tonumber(rest)
    elseif kind == "i" then
        local img = rawget(_G, rest)
        return type(img) == "userdata" and img or nil
    elseif kind == "c" then return constAt[rest]
    elseif kind == "t" then return trees[tonumber(rest)]
    elseif kind == "m" then
        if id then
            come.men[id] = come.men[id] or {}
            come.men[id][key] = rest
        end
        return come.byId[rest]
    elseif kind == "o" then
        local n = tonumber(rest)
        if not n then return nil end
        come.objs[n] = come.objs[n] or {}
        return come.objs[n]
    end
end
local function targetOf(id)
    if type(id) == "number" then
        come.objs[id] = come.objs[id] or {}
        return come.objs[id]
    end
    local seat, name = tostring(id):match("^#(%d)(%u+)$")
    if seat then
        seat = tonumber(seat)
        if not SEAT[name] or seat > net.MAX_SEATS then return nil end
        bags[seat] = bags[seat] or {}
        bags[seat][name] = bags[seat][name] or {}
        return bags[seat][name], SEAT[name]
    end
    if id == "#META" then return come.meta end
    local s = SHARED[tostring(id):sub(2)]
    if s then return s.table(), s.keys end
end
local function apply(id, rec)
    local t, keys = targetOf(id)
    if not t then return end
    local men = come.men[id]
    for k, v in pairs(rec) do
        local key = unpack1(k)
        local allowed = key ~= nil and (type(id) == "number" or id == "#META" or type(keys) == "function" and type(t[key]) ~= "function"
            or type(keys) == "table" and keys[key] ~= nil) and not (type(id) == "string" and OWN[key])
        if allowed then
            if men then men[key] = nil end
            if v == GONE then t[key] = nil else t[key] = unpack1(v, id, key) end
        end
    end
end
local asTheHostSays
local function takeIn(msg)
    if type(msg.o) ~= "table" or not come then return end
    if msg.full then come.objs, come.raw, come.men = {}, {}, {} end
    park()
    for id, rec in pairs(msg.o) do
        if type(rec) == "table" then
            local raw = come.raw[id] or {}
            come.raw[id] = raw
            for k, v in pairs(rec) do if v == GONE then raw[k] = nil else raw[k] = v end end
            apply(id, rec)
        end
    end
    load(cur)
    if msg.full then asTheHostSays() end
end
-- what this window's own click changed on the copy, put back to what the host says
function asTheHostSays()
    if not come then return end
    park()
    for id, rec in pairs(come.raw) do
        local seat, name = tostring(id):match("^#(%d)(%u+)$")
        local bag = seat and bags[tonumber(seat)]
        if bag and bag[name] then
            for k in pairs(bag[name]) do if not OWN[k] and rec["s" .. tostring(k)] == nil then bag[name][k] = nil end end
        end
        apply(id, rec)
    end
    load(cur)
end

-- plain values only, for a man or a mission sent over
local function plain(v, depth, count)
    count = count or { 0 }
    local tv = type(v)
    if tv == "number" then return v == v and v or 0 end
    if tv == "string" then return v:sub(1, 200) end
    if tv == "boolean" then return v end
    if tv ~= "table" or (depth or 0) > 4 then return nil end
    local t = {}
    for k, x in pairs(v) do
        count[1] = count[1] + 1
        if count[1] > 1500 then break end
        if type(k) == "number" or type(k) == "string" then t[k] = plain(x, (depth or 0) + 1, count) end
    end
    return t
end

local function broadcast(msg)
    msg.t = "rcn"
    local data = battle.pack(msg)
    recon.lastBytes = #data
    net.broadcastRaw(data, 1)
end

-- ---------------------------------------------------------------- before the patrol
-- The host clicks a mission on his table: everyone gets its map, and picks his own landing zone. The patrol starts
-- when all have.
recon.brief = nil  -- teammate: the mission the host picked
recon.picks = {}   -- host: seat -> { lz =, men = }
recon.told = nil   -- host: the seed teammates were told about
recon.gone = {}    -- host: seat -> he left this patrol but is still in the lobby: no report for him

local function together() return net.role ~= "offline" and net.role ~= "connecting" and net.playerCount() >= 2 end
recon.together = together
local function onTable() return type(player) == "table" and player.gameState ~= 0 and menuPage == 1 end

local function setMission(b)
    local R = D.R
    R.selMission = { kind = b.kind, goal = b.goal, name = b.name, seed = b.seed, structures = b.structures, nx = 0.5, ny = 0.5 }
    R.objective = { kind = b.kind, goal = b.goal, name = b.name, seed = b.seed }
    if not (R.plan and R.plan.seed == b.seed) then R.plan = nil end
    D.JUNGLE.ensurePlan()
    R.plan.hour = b.hour
    if type(b.intel) == "table" then R.plan.intel = b.intel end
end
local function grown() return #D.JUNGLE.canopy * 100000 + #D.JUNGLE.ground end -- the same number where the same Recon is

local function cleanBrief(m)
    local kinds = {}
    for _, k in ipairs(D.BOARD.types) do kinds[k] = true end
    if type(m) ~= "table" or not kinds[m.kind] or not num(m.seed) then return nil end
    return { kind = m.kind, goal = num(m.goal, 1), name = tostring(m.name):sub(1, 60), seed = m.seed, structures = type(m.structures) == "table" and plain(m.structures) or nil,
        hour = num(m.hour, 7) % 24, intel = plain(m.intel) }
end

local function waitingFor()
    local out = {}
    for k = 2, net.MAX_SEATS do if net.seats[k] and not recon.picks[k] then out[#out + 1] = seatName(k) end end
    return out
end

local function hostBefore()
    local desk, R = D.desk, D.R
    local picked = onTable() and (desk.screen == "deploy" or recon.mine or get("pendingStart")) and R.selMission or nil
    if picked and recon.told ~= picked.seed then
        recon.told, recon.picks, recon.mine = picked.seed, {}, nil
        recon.brief = { kind = picked.kind, goal = picked.goal, name = picked.name, seed = picked.seed, structures = picked.structures,
            hour = R.plan and R.plan.hour or 7, intel = plain(R.plan and R.plan.intel) }
        broadcast({ k = "brief", m = recon.brief, grown = grown() })
    elseif not picked and recon.told then
        recon.told, recon.picks, recon.brief = nil, {}, nil
        broadcast({ k = "cancel" })
    end
    if recon.mine and #waitingFor() == 0 then set("pendingStart", true) end
end

local start0, leave0
local hostStart, clientReady
-- Recon starts a patrol here (its own update calls it)
local function coopStart()
    if not together() then return start0() end
    set("pendingStart", false)
    if net.role == "client" then return clientReady() end
    if #waitingFor() > 0 then
        recon.mine = true
        D.desk.screen = nil
        return
    end
    recon.mine = nil
    return hostStart()
end

function clientReady()
    if not recon.brief then return notice("The host picks the mission") end
    local lz, men = D.R.plan and D.R.plan.lz, {}
    recon.refs = {}
    for i, ref in ipairs(D.squad.deployment(player)) do
        if i <= recon.MEN then
            men[i], recon.refs[i] = plain(ref), ref
        end
    end
    net.sendToHost({ t = "rcn", k = "ready", lz = lz and { x = lz.x, y = lz.y } or nil, men = men, grown = grown() })
    recon.waiting = true
end

-- ---------------------------------------------------------------- the patrol, on the host
local meta -- what teammates need to know of the ground: { seed, kind..., gone = {}, dead = {} }

local function cleanMan(m)
    if type(m) ~= "table" then return nil end
    local c = plain(m)
    for k, top in pairs({ health = 200, maxHealth = 200, skill = 150, level = 100, maxMorale = 200, speed = 100 }) do
        if c[k] ~= nil then c[k] = math.max(0, math.min(top, num(c[k], 0))) end
    end
    c.name = tostring(c.name or "Ranger"):gsub("%c", " "):sub(1, 40)
    c.dead = 0
    return c
end

local function addMen(seat, pick)
    local p, squad, HELI = player, D.squad, D.HELI
    local men, session = {}, get("session")
    local foot = squad.OPS.foot()
    local at = foot and D.R.footAt or pick.lz
    for i = 1, math.min(recon.MEN, #pick.men) do
        local ref = pick.men[i]
        local d = {}
        createAlliedSoldier(d)
        d.faction, d.playerControlled, d.dead, d.selected = "allied", 1, 0, false
        squad.copyOnto(d, ref)
        if type(d.weapon) == "table" then pcall(weaponCreator, d.weapon, squad.weaponTag(ref)) end
        local ok, err = pcall(squad.equip, d, ref)
        if not ok then log("equipment of " .. tostring(ref.name) .. ": " .. tostring(err)) end
        d.coopSquad, d.coopSeat = 1, seat
        local taken = {}
        for _, t in ipairs(p.deployedTroops) do taken[t.id or 0] = true end
        while (tonumber(d.id) or 0) <= 0 or taken[d.id] do d.id = randNbr(9999999999) end
        d.x, d.y = at.x + (i - 2) * 40 + (foot and seat * 90 - 90 or 0), at.y + (foot and 60 or 0)
        d.targetx, d.targety, d.morale, d.shortcut = d.x, d.y, d.maxMorale or d.morale, i
        local n = 0
        for k, t in ipairs(p.deployedTroops) do if t.playerControlled == 1 then n = k end end
        table.insert(p.deployedTroops, n + 1, d)
        men[i] = d
        session.refs[#session.refs + 1] = { field = d, ref = ref, seat = seat }
    end
    local R = D.R
    use(seat)
    R.mainLZ = foot and bags[1].R.mainLZ or { x = pick.lz.x, y = pick.lz.y }
    if not foot then
        local all = p.deployedTroops
        p.deployedTroops = men
        local ok, err = pcall(HELI.start, p, pick.lz)
        p.deployedTroops = all
        if not ok then log("Huey of seat " .. seat .. ": " .. tostring(err)) HELI.active = false end
    end
    use(1)
    -- nobody waiting for him right where he comes down
    for i = #p.deployedTroops, 1, -1 do
        local t = p.deployedTroops[i]
        if t.faction ~= "allied" and type(t.x) == "number" and (t.x - at.x) ^ 2 + (t.y - at.y) ^ 2 < 1100 ^ 2 then table.remove(p.deployedTroops, i) end
    end
end

local function numberTrees()
    trees, treeAt = {}, {}
    for _, list in ipairs({ D.JUNGLE.canopy, D.JUNGLE.ground }) do
        for _, o in ipairs(list) do trees[#trees + 1] = o treeAt[o] = #trees end
    end
end
-- from here on the patrol is everyone's to see: which trees of the seed are gone already
local function openToAll(b)
    meta = { gone = {}, dead = {}, alarm = alarm, seats = seats }
    for key, v in pairs(b) do meta[key] = v end
    for i, o in ipairs(trees) do if o.dead then meta.gone[#meta.gone + 1] = i end end
    out = { ids = setmetatable({}, { __mode = "k" }), next = 0, sent = {} }
    recon.needFull, recon.sendAt = true, 0
end
-- a teammate connects to a patrol the host started alone: he watches, and brings men to the next one
local function openLate()
    local R, m = D.R, D.R.selMission
    if not (R.plan and m and m.seed) then return end
    seats, bags, cur, alarm = { 1 }, {}, 1, { R.tension }
    for _, pair in ipairs(get("session").refs or {}) do
        pair.seat = 1
        pair.field.coopSquad, pair.field.coopSeat = 1, 1
    end
    numberTrees()
    recon.on = true
    splitAlarm()
    openToAll({ kind = m.kind, goal = m.goal, name = m.name, seed = m.seed, structures = m.structures, hour = R.plan.hour, intel = plain(R.plan.intel) })
end

function hostStart()
    local JUNGLE, HELI, RADIO, R, squad = D.JUNGLE, D.HELI, D.RADIO, D.R, D.squad
    JUNGLE.ensurePlan()
    numberTrees()
    local b = recon.brief
    b.hour, b.intel = R.plan.hour or b.hour, plain(R.plan.intel) -- (the host may have changed the hour since)
    seats, bags, cur, alarm = { 1 }, {}, 1, {}
    local idle = seatKeys("HELI", HELI)
    start0()
    local session = get("session")
    if not (session and session.started) then return end
    recon.told, recon.brief = nil, nil

    -- the host's three (Recon makes four men), and what each of the others starts with
    local p, mine = player, {}
    for _, pair in ipairs(session.refs) do pair.seat = 1 mine[pair.field] = true end
    for i = #p.deployedTroops, 1, -1 do
        local t = p.deployedTroops[i]
        if t.playerControlled == 1 and t.faction == "allied" then
            if mine[t] then t.coopSquad, t.coopSeat = 1, 1 else table.remove(p.deployedTroops, i) end
        end
    end
    for i = #(HELI.troops or {}), 1, -1 do if not mine[HELI.troops[i]] then table.remove(HELI.troops, i) end end
    if HELI.carried then HELI.carry() end
    local first = session.refs[1] and session.refs[1].field
    R.footAt = first and { x = first.x, y = first.y } or R.mainLZ
    park()
    for k = 2, net.MAX_SEATS do
        local pick = net.seats[k] and recon.picks[k]
        if pick then
            seats[#seats + 1] = k
            local fresh = {}
            for key, v in pairs(bags[1].RADIO) do fresh[key] = v end
            fresh.cooldowns, fresh.lines, fresh.sp = {}, {}, {}
            local q = {}
            for key, v in pairs(R.qrf or {}) do q[key] = v end
            local heli = {}
            for key, v in pairs(idle) do
                heli[key] = v
                if type(v) == "table" then -- (his own list, not the host's)
                    heli[key] = {}
                    for i, x in pairs(v) do heli[key][i] = x end
                end
            end
            heli.active, heli.carried, heli.troops, heli.pending, heli.loop, heli.loopName = false, nil, {}, nil, nil, nil
            bags[k] = { HELI = heli, RADIO = fresh, ROE = { mode = "return", open = false }, MED = {}, SES = {}, captured = {},
                R = { totalOvert = 0, wasOvert = false, mapOpen = false, qrf = R.qrf and q or nil } }
        end
    end
    recon.on = true
    splitAlarm()
    for _, k in ipairs(seats) do
        if k ~= 1 then
            local ok, err = pcall(addMen, k, recon.picks[k])
            if not ok then log("men of seat " .. k .. ": " .. tostring(err)) use(1) end
        end
    end
    R.footAt = nil
    pcall(D.REPORT.begin, session.refs)
    openToAll(b)
    recon.picks = {}
    log("a patrol of " .. #seats .. " players")
end

local function roots()
    park()
    local list = { META = meta }
    for _, k in ipairs(seats) do
        for name in pairs(SEAT) do if bags[k] and bags[k][name] then list[k .. name] = bags[k][name] end end
    end
    for name, s in pairs(SHARED) do
        local t, some = s.table(), {}
        for key in pairs(s.keys) do some[key] = t[key] end
        list[name] = some
    end
    -- who carries whom (the fields point from man to man: not for the battle's own copy)
    local carry = {}
    for _, t in ipairs(player.deployedTroops) do if type(t.reconCarry) == "table" and t.id then carry[tostring(t.id)] = t.reconCarry end end
    meta.carry = carry
    return list
end
local function sendState()
    local now = love.timer.getTime()
    if now < (recon.sendAt or 0) or not together() then return end
    recon.sendAt = now + recon.RATE
    local full = recon.needFull
    if full then out.sent, recon.needFull = {}, false end
    local o = changes(roots())
    if o then broadcast({ k = "rg", o = o, full = full or nil }) end
end

-- the host's list of ground things holds the jungle round the host's own camera: not the others' business
local plainHostUpdate = battle.hostUpdate
function battle.hostUpdate(dt)
    if not recon.on or type(player) ~= "table" or player.gameState ~= 0 then return plainHostUpdate(dt) end
    local all, list = player.deco, {}
    for _, d in ipairs(all or {}) do if not d.reconJungle then list[#list + 1] = d end end
    player.deco = list
    local ok, err = pcall(plainHostUpdate, dt)
    player.deco = all
    if not ok then error(err, 0) end
    ok, err = pcall(sendState)
    if not ok then log("state: " .. tostring(err)) end
end

-- what a teammate did on his window, by Recon's own handlers
local function replay(seat, o)
    local p, ZOOM, session = player, D.ZOOM, get("session")
    if not session or not session.started or rawget(_G, "pause") == 1 or not bags[seat] then return end
    local cam = { p.screenx, p.screeny, p.masterScreenx, p.masterScreeny, ZOOM.z }
    local ids, chosen = {}, {}
    for _, id in ipairs(o.ids) do ids[id] = true end
    for _, t in ipairs(p.deployedTroops) do
        chosen[t] = t.selected
        t.selected = ids[t.id] == true and orders.ownerOf(t) == seat
    end
    use(seat)
    p.screenx, p.screeny, p.masterScreenx, p.masterScreeny, ZOOM.z = o.cx, o.cy, o.cx, o.cy, o.z
    ZOOM.gen = num(ZOOM.gen, 0) + 1
    local mouse, keys = get("getPosition"), get("originalKeys")
    set("getPosition", function() return o.mx, o.my end)
    set("originalKeys", nil)
    local ok, err = pcall(function()
        if o.a == "key" then get("patrolKey")(o.key, o.key, false)
        elseif o.a == "press" then get("onPress")(o.mx, o.my, o.b)
        else get("onRelease")(o.mx, o.my, o.b) end
    end)
    set("getPosition", mouse)
    set("originalKeys", keys)
    use(1)
    p.screenx, p.screeny, p.masterScreenx, p.masterScreeny, ZOOM.z = cam[1], cam[2], cam[3], cam[4], cam[5]
    ZOOM.gen = ZOOM.gen + 1
    for t, was in pairs(chosen) do t.selected = was end
    if not ok then log("teammate's " .. tostring(o.a) .. ": " .. tostring(err)) end
end
local queue = {}

-- A teammate's order (coop_squad.lua): their own window asks Recon first about every click, but on a copy that lacks what only
-- the host has (an enemy's head, squad.VC, stays here: a takedown was never seen as one and became a walk, players,
-- 2026-12-27). So the host asks its Recon again, with their men; true: it was Recon's, and nobody walks.
function recon.tryClick(o)
    local p, session = player, state and get("session")
    if not recon.on or not session or not session.started or rawget(_G, "pause") == 1 or not bags[o.seat] then return false end
    local ZOOM = D.ZOOM
    local cam = { p.screenx, p.screeny, p.masterScreenx, p.masterScreeny, ZOOM.z }
    local chosen, ids = {}, {}
    for _, id in ipairs(o.ids) do ids[id] = true end
    for _, t in ipairs(p.deployedTroops) do
        chosen[t] = t.selected
        t.selected = ids[t.id] == true and orders.ownerOf(t) == o.seat
    end
    use(o.seat)
    local mx, my = 100, 100 -- (a corner of the screen no panel of Recon's lies on)
    local cx, cy = o.x - mx, o.y - my
    p.screenx, p.screeny, p.masterScreenx, p.masterScreeny, ZOOM.z = cx, cy, cx, cy, 1
    ZOOM.gen = num(ZOOM.gen, 0) + 1
    local mouse = get("getPosition")
    set("getPosition", function() return mx, my end)
    local ok, took = pcall(get("onPress"), mx, my, o.button)
    if ok and took == true then pcall(get("onRelease"), mx, my, o.button) end
    set("getPosition", mouse)
    use(1)
    p.screenx, p.screeny, p.masterScreenx, p.masterScreeny, ZOOM.z = cam[1], cam[2], cam[3], cam[4], cam[5]
    ZOOM.gen = ZOOM.gen + 1
    for t, was in pairs(chosen) do t.selected = was end
    if not ok then log("teammate's click: " .. tostring(took)) end
    return ok and took == true
end

local REMOTE = { r = 1, ["5"] = 1, ["6"] = 1, p = 1, x = 1, v = 1, escape = 1, backspace = 1 }
local function remoteKey(key) return REMOTE[key] or D.squad.ITEM_KEYS[key] or D.squad.MED.KEYS[key] end

-- Everything a player's own report needs, counted here for his men.
local function resultFor(seat, aborted)
    local squad, R, RADIO, session = D.squad, D.R, D.RADIO, get("session")
    local refs = {}
    for _, pair in ipairs(session.refs) do if pair.seat == seat then refs[#refs + 1] = pair end end
    local ob = R.objective or { kind = "recon", goal = 0 }
    local met, bonus, cover, kills = squad.OPS.assess(player, ob, refs)
    local r = { k = "end", met = met and true or false, bonus = bonus and true or false, cover = num(cover, 0), kills = num(kills, 0), aborted = aborted or nil,
        objective = plain(ob), mission = {}, totals = plain(squad.SPOT.totals), hvt = plain(squad.HVT.done), men = {},
        spotted = 0, spottedAlive = 0, killed = 0, killedSeen = 0,
        radio = num(RADIO.successes, 0) } -- (his bag is in place)
    for k, v in pairs(R.mission or {}) do if type(v) ~= "table" and type(v) ~= "userdata" then r.mission[k] = plain(v) end end
    for _, t in ipairs(player.deployedTroops) do
        if t.faction ~= "allied" then
            local dead, seen = num(t.dead, 0) ~= 0 or num(t.health, 1) <= 0, t.reconSpotted or num(t.flagged, 0) > 0
            if seen then r.spotted = r.spotted + 1 end
            if seen and not dead then r.spottedAlive = r.spottedAlive + 1 end
            if dead then r.killed = r.killed + 1 end
            if dead and seen then r.killedSeen = r.killedSeen + 1 end
        end
    end
    for i, pair in ipairs(refs) do
        local f, copy = pair.field, {}
        for k, v in pairs(f) do if k ~= "reconSeat" and k ~= "reconCarry" and k ~= "reconCarriedBy" and k ~= "weapon" then copy[k] = plain(v) end end
        r.men[i] = { field = copy, lost = num(pair.lost, 0), walked = num(pair.walked, 0), base = plain(pair.base) }
    end
    return r
end

local function hostEnd()
    local session = get("session")
    if session and session.started then
        park()
        for _, k in ipairs(seats) do
            if k ~= 1 and net.seats[k] and not recon.gone[k] then
                use(k)
                local ok, r = pcall(resultFor, k, session.aborted)
                use(1)
                if ok then
                    r.t = "rcn"
                    net.sendRawTo(k, battle.pack(r), 1)
                else log("result of seat " .. k .. ": " .. tostring(r)) end
            end
        end
        local mine = {}
        for _, pair in ipairs(session.refs) do if pair.seat == 1 then mine[#mine + 1] = pair end end
        for _, k in ipairs(seats) do if k ~= 1 and bags[k] then use(k) pcall(D.HELI.stopSound) end end
        use(1)
        session.refs = mine
    end
    recon.on, recon.gone = false, {}
    joinAlarm()
    seats, bags, out, meta, queue, trees, treeAt = { 1 }, {}, nil, nil, {}, {}, {}
end

local function coopLeave()
    if recon.watching then return end -- (his report comes with the host's word that it is over)
    if recon.on then
        local ok, err = pcall(hostEnd)
        if not ok then log("end: " .. tostring(err)) recon.on = false pcall(joinAlarm) end
    end
    return leave0()
end

-- ---------------------------------------------------------------- the patrol, on a teammate's window
local rawDeco, glide = nil, {}
local function watchStart()
    local m = come and come.meta
    if not m or not m.seed or recon.watching or not battle.viewing then return end
    local real = come.real
    local field = player
    recon.brief, recon.waiting = nil, nil
    player = real -- (Recon plans with the player's own profile)
    local ok, err = pcall(setMission, m)
    player = field
    if not ok then
        come.meta.seed = nil
        return log("the ground: " .. tostring(err))
    end
    local JUNGLE = D.JUNGLE
    trees, treeAt = {}, {}
    for _, list in ipairs({ JUNGLE.canopy, JUNGLE.ground }) do for _, o in ipairs(list) do trees[#trees + 1] = o end end
    for _, i in pairs(m.gone or {}) do if trees[i] then trees[i].dead = true end end
    come.fell = 0
    seats, cur = {}, 1 -- (without men in it: the host's Huey and radio to look at)
    for _, k in ipairs(m.seats or {}) do
        seats[#seats + 1] = k
        if k == net.mySeat then cur = k end
    end
    local session = { profile = real, globals = {}, sounds = {}, refs = {}, started = true, smokeBudget = 0 }
    set("session", session)
    for name, v in pairs(usedBy(start0, "layout") or {}) do
        session.globals[#session.globals + 1] = { key = name, original = rawget(_G, name) }
        rawset(_G, name, v)
    end
    pcall(usedBy(start0, "silenceChatter") or function() end) -- (the voices are his men's, not the Germans')
    pcall(D.CLOCK.takeSky, session)
    for name, img in pairs(D.squad.GREEN or {}) do
        session.globals[#session.globals + 1] = { key = name, original = rawget(_G, name) }
        rawset(_G, name, img)
    end
    pcall(D.squad.AMMO.aliases, session)
    recon.watching = true
    splitAlarm()
    bags = {}
    -- (now that the trees are here: everything again, from what has come so far)
    for id, rec in pairs(come.raw) do apply(id, rec) end
    bags[cur] = bags[cur] or {}
    bags[cur].captured = {}
    load(cur)
    D.WEATHER.start(m.intel and m.intel.weather)
    D.ZOOM.reset()
    -- the camera on my landing zone while my men come in, on my men after that
    local x, y
    if D.HELI.active and D.HELI.mission == "insert" and D.R.mainLZ then x, y = D.R.mainLZ.x, D.R.mainLZ.y end
    for _, t in ipairs(player.deployedTroops) do if not x and t.playerControlled == 1 and t.coopSeat == cur then x, y = t.x, t.y end end
    if x then
        x, y = D.ZOOM.clampCam(x - 640, y - 360)
        player.screenx, player.masterScreenx, player.screeny, player.masterScreeny = x, x, y, y
    end
    log("watching the host's patrol")
end

local function watchStop()
    if not recon.watching then return end
    recon.watching = false
    local session = get("session")
    for _, k in ipairs(seats) do use(k) pcall(D.HELI.stopSound) end
    for name in pairs(SEAT) do
        local t = seatTable(name)
        for k in pairs(seatKeys(name, t)) do if name ~= "HELI" then t[k] = nil end end
    end
    D.HELI.active, D.HELI.carried, D.HELI.troops, D.HELI.pending = false, nil, {}, nil
    joinAlarm()
    for _, e in ipairs(session and session.globals or {}) do rawset(_G, e.key, e.original) end
    for name, source in pairs(session and session.sounds or {}) do rawset(_G, name, source) end
    set("session", nil)
    pcall(D.WEATHER.stop)
    pcall(D.JUNGLE.clear)
    pcall(D.ZOOM.reset)
    pcall(D.RADIO.reset)
    D.squad.ROE.mode, D.squad.ROE.open = "return", false
    D.R.plan, D.R.mapOpen, D.R.selMission, D.R.objective, D.R.rivers, D.R.road, D.R.clockMin = nil, false, nil, nil, {}, nil, nil
    D.R.tracks, D.R.traps, D.R.flares, D.R.mission, D.R.note = {}, {}, {}, nil, nil
    seats, bags, cur, trees, treeAt, rawDeco, glide = { 1 }, {}, 1, {}, {}, nil, {}
end

-- his own Recon writes the report: the same end of a mission as alone, with what the host counted
local function finish(r)
    local refs = recon.refs or {}
    recon.refs, recon.waiting, recon.brief = nil, nil, nil
    if r.aborted then return notice("The host called the patrol off. Your Rangers are back at base") end
    if #refs == 0 or player.gameState == 0 then return end
    local profile, squad, R, RADIO = player, D.squad, D.R, D.RADIO
    local pairs_ = {}
    for i, ref in ipairs(refs) do
        local m = type(r.men) == "table" and r.men[i]
        if type(m) == "table" and type(m.field) == "table" then
            local f = m.field
            f.faction = "allied"
            pairs_[#pairs_ + 1] = { field = f, ref = ref, lost = num(m.lost, 0), walked = num(m.walked, 0), base = type(m.base) == "table" and m.base or {} }
        end
    end
    local field = { deployedTroops = {}, gameState = 0 }
    local function foes(n, seen, dead)
        for _ = 1, math.max(0, math.min(500, n)) do
            field.deployedTroops[#field.deployedTroops + 1] = { faction = "axis", reconSpotted = seen or nil, dead = dead and 1 or 0, health = dead and 0 or 1 }
        end
    end
    local seenDead = num(r.killedSeen, 0)
    foes(num(r.spottedAlive, 0), true, false)
    foes(seenDead, true, true)
    foes(num(r.killed, 0) - seenDead, false, true)
    R.objective = type(r.objective) == "table" and r.objective or { kind = "recon", goal = 0 }
    R.mission = type(r.mission) == "table" and r.mission or {}
    R.mission.cover, R.mission.coverN = R.mission.cover or {}, num(R.mission.coverN, 0)
    R.mission.time, R.mission.quiet = num(R.mission.time, 0), num(R.mission.quiet, 0)
    profile.reconMission = R.objective.name or profile.reconMission
    for k, v in pairs(type(r.totals) == "table" and r.totals or {}) do if type(squad.SPOT.totals[k]) == "number" then squad.SPOT.totals[k] = num(v, 0) end end
    squad.HVT.done = type(r.hvt) == "table" and r.hvt or nil
    RADIO.successes = num(r.radio, 0)
    local assess, board = squad.OPS.assess, profile.reconBoard
    squad.OPS.assess = function() return r.met == true, r.bonus == true, num(r.cover, 0), num(r.kills, 0) end
    set("session", { profile = profile, globals = {}, sounds = {}, refs = pairs_, started = true, aborted = r.aborted == true or nil })
    player = field
    local ok, err = pcall(leave0)
    squad.OPS.assess = assess
    player = profile
    set("session", nil)
    profile.reconBoard = board -- (the mission was the host's: his board is used up, not mine)
    if not ok then log("report: " .. tostring(err)) end
    pcall(squad.SAVE.save, "co-op patrol over")
    menuPage = 1
    mouseOverText = ""
end

-- before and after the battle's own frame on a teammate's window
local composed, whoseDeco = nil, nil
function recon.beforeView()
    if recon.watching and rawDeco and whoseDeco == player then player.deco = rawDeco end
end
local function openCopy()
    come = { objs = {}, raw = {}, men = {}, byId = {}, meta = {}, real = battle.realPlayer() }
end
function recon.afterView(dt)
    if not state then return end
    if battle.viewing and type(player) == "table" and player.reconTest and not (come and come.raw["#META"])
        and love.timer.getTime() > (recon.askedAt or 0) + 2 then
        recon.askedAt = love.timer.getTime()
        if not come then openCopy() end
        net.sendToHost({ t = "rcn", k = "need" })
    end
    if come and not recon.watching then watchStart() end
    if not recon.watching then return end
    local JUNGLE, HELI = D.JUNGLE, D.HELI
    -- men in Recon's tables are the battle's own
    come.byId = {}
    for _, t in ipairs(player.deployedTroops) do
        if t.id then come.byId[tostring(t.id)] = t end
        t.reconCarry, t.reconCarriedBy = nil, nil
    end
    park()
    for id, keys in pairs(come.men) do
        local t = targetOf(id)
        for key, man in pairs(t and keys or {}) do t[key] = come.byId[man] end
    end
    for id, b in pairs(come.meta.carry or {}) do
        local a = come.byId[id]
        if a and type(b) == "table" then a.reconCarry, b.reconCarriedBy = b, a end
    end
    for k, v in pairs(come.meta.alarm or {}) do alarm[k] = v end
    -- trees that fell since
    local dead = come.meta.dead or {}
    while dead[come.fell + 1] do
        come.fell = come.fell + 1
        local o = trees[dead[come.fell]]
        if o and not o.dead then
            o.dead = true
            pcall(JUNGLE.wreck, o)
        end
    end
    -- the Hueys glide between two updates, each as loud as it is from here
    for _, k in ipairs(seats) do
        local h, rec = bags[k] and bags[k].HELI, come.raw["#" .. k .. "HELI"]
        if h and rec and h.active and num(rec.sx) then
            local g = glide[k]
            if not g or math.abs(g.x - rec.sx) + math.abs(g.y - rec.sy) > 900 then
                g = { x = rec.sx, y = rec.sy, r = num(rec.sheading, 0) }
                glide[k] = g
            end
            local a = math.min(1, dt * 10)
            g.x, g.y = g.x + (rec.sx - g.x) * a, g.y + (rec.sy - g.y) * a
            g.r = g.r + ((num(rec.sheading, 0) - g.r + math.pi) % (2 * math.pi) - math.pi) * a
            h.x, h.y, h.heading, h.rotorT = g.x, g.y, g.r, num(h.rotorT, 0) + dt
            h.soundCheck, h.dust, h.troops = num(h.soundCheck, 0), h.dust or {}, h.troops or {}
            if h.carried then
                h.carried = {}
                for _, t in pairs(h.troops) do h.carried[t] = true end
            end
        else glide[k] = nil end
    end
    load(cur)
    battle.localSound = true
    each(function() if HELI.active then HELI.updateSound(player, dt) else HELI.stopSound() end end)
    battle.localSound = false
end
-- the ground round this camera, on top of what the battle has (Recon's own update asks for it)
local function groundHere(f, p, dt)
    rawDeco = p.deco
    if whoseDeco ~= p then
        whoseDeco, composed = p, nil
        D.JUNGLE.lastWin = nil
    end
    f(p, dt)
    if p.deco ~= rawDeco then composed = p.deco elseif composed then p.deco = composed end
end

-- ---------------------------------------------------------------- messages
function recon.onHostMessage(msg)
    if msg.t ~= "rcn" then return false end
    if msg.k == "brief" then
        if not recon.ready() then
            net.sendToHost({ t = "rcn", k = "no" })
            notice("The host is starting a Recon patrol. You need the Recon mod for it")
            return true
        end
        local b = cleanBrief(msg.m)
        if not b or battle.viewing or type(player) ~= "table" or player.gameState == 0 then return true end
        local campaign = mnbCoop and mnbCoop.campaign
        if campaign then
            if campaign.active then campaign.exit() end
            campaign.classic.exit()
        end
        menuPage, mouseOverText = 1, ""
        recon.brief, recon.waiting = b, nil
        set("DEPLOY", recon.MEN)
        pcall(D.squad.SAVE.tick, 0)
        setMission(b)
        if msg.grown ~= grown() then
            recon.brief = nil
            net.sendToHost({ t = "rcn", k = "no", other = true })
            notice("Your Recon isn't the same version as the host's")
            return true
        end
        D.desk.screen, D.desk.notice = "deploy", nil
    elseif msg.k == "cancel" then
        if recon.brief then
            recon.brief, recon.waiting = nil, nil
            if D.desk.screen == "deploy" then D.desk.screen = nil end
            notice("The host is picking another mission")
        end
    elseif msg.k == "rg" then
        if not come and battle.viewing and msg.full and recon.ready() then openCopy() end
        if come and (msg.full or come.raw["#META"]) then
            local ok, err = pcall(takeIn, msg)
            if not ok then log("state: " .. tostring(err)) end
        end
    elseif msg.k == "end" then
        if battle.viewing then recon.result = msg elseif state then finish(msg) end
    end
    return true
end
battle.onOther = recon.onHostMessage

function recon.onClientMessage(seat, msg)
    if msg.t ~= "rcn" then return false end
    if not recon.ready() then return true end
    if msg.k == "ready" and recon.brief and type(msg.men) == "table" then
        if msg.grown ~= grown() then return notice(seatName(seat) .. " has another version of Recon") or true end
        local men = {}
        for i = 1, math.min(recon.MEN, #msg.men) do men[#men + 1] = cleanMan(msg.men[i]) end
        local lz = type(msg.lz) == "table" and { x = num(msg.lz.x, 0), y = num(msg.lz.y, 0) } or nil
        if not D.squad.OPS.foot() and not (lz and D.JUNGLE.lzClear(lz.x, lz.y)) then
            lz = D.R.plan.lz or { x = D.JUNGLE.findLZ(D.R.mapW / 2, D.R.mapH / 2) }
            if lz[1] then lz = { x = lz[1], y = lz[2] } end
        end
        if #men > 0 then
            recon.picks[seat] = { lz = lz, men = men }
            notice(seatName(seat) .. " is ready")
        end
    elseif msg.k == "no" then
        notice(seatName(seat) .. (msg.other and " has another version of Recon" or " doesn't have the Recon mod"))
    elseif msg.k == "need" then
        recon.needFull = true
    elseif msg.k == "left" and recon.on then
        recon.onSeatLeft(seat)
        recon.gone[seat] = true
        notice(seatName(seat) .. " left the patrol. Their Rangers are yours now")
    elseif msg.k == "in" and recon.on and #queue < 32 then
        local o = { a = msg.a, key = type(msg.key) == "string" and msg.key:sub(1, 12) or nil, b = msg.b == 2 and 2 or 1, ids = {}, seat = seat,
            mx = math.max(0, math.min(1280, num(msg.mx, 0))), my = math.max(0, math.min(720, num(msg.my, 0))),
            cx = math.max(-5000, math.min(20000, num(msg.cx, 0))), cy = math.max(-5000, math.min(20000, num(msg.cy, 0))),
            z = math.max(0.2, math.min(3, num(msg.z, 1))) }
        for i = 1, math.min(12, type(msg.ids) == "table" and #msg.ids or 0) do o.ids[i] = num(msg.ids[i]) end
        if o.a == "key" and o.key and remoteKey(o.key) or o.a == "press" or o.a == "release" then queue[#queue + 1] = o end
    end
    return true
end

-- ---------------------------------------------------------------- every frame
function recon.update()
    if not recon.ready() then return end
    if together() then set("DEPLOY", recon.MEN) elseif not recon.on then set("DEPLOY", 4) end
    if net.role == "host" and together() and not recon.on then
        local ok, err = pcall(hostBefore)
        if not ok then log("before: " .. tostring(err)) end
    elseif recon.told then
        recon.told, recon.picks, recon.brief, recon.mine = nil, {}, nil, nil
    end
    if net.role ~= "client" and recon.waiting then recon.waiting, recon.brief = nil, nil end
    if net.role == "host" and together() and not recon.on then
        local session = get("session")
        if session and session.started and not session.aborted then
            local ok, err = pcall(openLate)
            if not ok then log("open late: " .. tostring(err)) end
        end
    end
    -- the table's map, on a teammate's PC, is the host's mission
    if net.role == "client" and recon.brief and onTable() and D.desk.screen == "deploy" and (D.R.selMission or {}).seed ~= recon.brief.seed then
        setMission(recon.brief)
    end
    if recon.on and #queue > 0 then
        local list = queue
        queue = {}
        for _, o in ipairs(list) do if net.seats[o.seat] then replay(o.seat, o) end end
    end
end

-- the view is over (the host's patrol ended, or this player left it)
function recon.onStopView()
    local r = recon.result
    recon.result = nil
    -- he left it from the menu, still in the lobby: the host takes his men, or the patrol could never end
    if recon.watching and not r and net.role == "client" then net.sendToHost({ t = "rcn", k = "left" }) end
    if state then pcall(watchStop) end
    come, composed, rawDeco, whoseDeco, recon.askedAt = nil, nil, nil, nil, nil
    if r and state then
        local ok, err = pcall(finish, r)
        if not ok then log("report: " .. tostring(err)) end
    end
end

-- a teammate left: his men are the host's now (his Huey flies on empty)
function recon.onSeatLeft(seat)
    recon.picks[seat] = nil
    if not recon.on then return end
    for _, t in ipairs(player.deployedTroops or {}) do if t.coopSeat == seat then t.coopSeat = 1 end end
end

-- on the table, and while waiting: who isn't there yet
function recon.draw()
    if not state or not onTable() or type(D.desk) ~= "table" then return end
    local g = love.graphics
    local lobby = mnbCoop and mnbCoop.lobby
    if not D.desk.screen and not D.desk.notice and lobby then pcall(lobby.draw) end
    pcall(mnbCoop.drawToasts) -- (Recon draws its table over ours)
    if not together() then return end
    local text
    if net.role == "client" then
        text = recon.waiting and "Waiting for the others" or recon.brief and D.desk.screen == "deploy" and "Pick your own landing zone. You bring three Rangers"
            or not D.desk.screen and (recon.brief and "Operation " .. recon.brief.name .. ": open the map and pick your landing zone"
                or "The host picks the mission. Pick and equip your three Rangers")
    elseif recon.mine then text = "Waiting for " .. table.concat(waitingFor(), " and ") .. " to pick a landing zone"
    elseif recon.brief and D.desk.screen == "deploy" then text = "Pick your landing zone. Your teammates pick theirs"
    elseif not D.desk.screen then text = "Three Rangers each. Pick a mission on the map" end
    if not text then return end
    g.push("all")
    g.origin()
    g.setFont(rawget(_G, "nonoFont") or g.getFont())
    local w = g.getFont():getWidth(text) + 40
    local x, y = 988 - w / 2, 681 -- (between our button and Mods, under Recon's table and its map)
    g.setColor(0.08, 0.09, 0.06, 0.9)
    g.rectangle("fill", x, y, w, 30)
    g.setColor(0.71, 0.66, 0.44, 1)
    g.rectangle("line", x, y, w, 30)
    g.setColor(1, 0.94, 0.8, 1)
    g.printf(text, x, y + 15 - g.getFont():getHeight() / 2, w, "center")
    g.pop()
end

-- RECON in the lobby
function recon.open()
    if not recon.ready() then return end
    local campaign = mnbCoop.campaign
    if campaign.active then campaign.exit() end
    campaign.classic.exit()
    menuPage, mouseOverText = 1, ""
end

-- ---------------------------------------------------------------- our side of Recon's functions
function install()
    local HELI, RADIO, CLOCK, squad, R, JUNGLE, REPORT = D.HELI, D.RADIO, D.CLOCK, D.squad, D.R, D.JUNGLE, D.REPORT
    SHARED = {
        SHR = { table = function() return R end, keys = { clockMin = 1, flares = 1, tracks = 1, traps = 1, enemyTracks = 1, note = 1, signalMod = 1, vcHeat = 1, mission = 1 } },
        OPS = { table = function() return squad.OPS end, keys = { main = 1, sites = 1, elapsed = 1 } },
        SPO = { table = function() return squad.SPOT end, keys = { entries = 1, order = 1, totals = 1 } },
        STR = { table = function() return squad.STRUCT end, keys = { live = 1, bodies = 1 } },
        VIL = { table = function() return squad.VILLAGE end, keys = { list = 1 } },
        HVT = { table = function() return squad.HVT end, keys = { target = 1, done = 1, team = 1, zsu = 1, huntT = 1 } },
        SHS = { table = function() return get("session") or {} end, keys = { charges = 1, planting = 1, heRounds = 1, guides = 1 } },
    }
    learnConstants()
    start0, leave0 = get("start"), get("leave")
    set("start", coopStart)
    set("leave", coopLeave)

    local function wrap(t, name, make) if type(t) == "table" and type(t[name]) == "function" then t[name] = make(t[name]) end end
    -- every player's Huey, radio and alarm in turn
    for _, name in ipairs({ "update", "updateGuns", "protect", "drawDust", "drawSmoke" }) do
        wrap(HELI, name, function(f) return function(...)
            if not active() then return f(...) end
            return each(f, ...)
        end end)
    end
    wrap(HELI, "draw", function(f) return function(aircraft, ...)
        if aircraft or not active() then return f(aircraft, ...) end
        local home = cur
        return each(function()
            f()
            if cur ~= home and (RADIO.cobra or RADIO.escorts) then RADIO.COBRA.draw() end -- (Recon draws this player's own)
        end)
    end end)
    wrap(RADIO, "update", function(f) return function(...)
        if not active() then return f(...) end
        return each(f, ...)
    end end)
    -- what only concerns one's own men
    for _, e in ipairs({ { HELI, "boardCheck" }, { RADIO, "operator" }, { squad, "useItem" }, { squad.Orders, "group" }, { squad.Orders, "click" },
        { squad.Orders, "launch" }, { squad.Orders, "arm" }, { squad.KNIFE, "click" }, { squad.TRAPS, "click" }, { squad.PHOTO, "arm" }, { squad.PHOTO, "click" },
        { squad.VC, "clickTrack" }, { squad.SPOT, "click" }, { squad.VILLAGE, "click" }, { squad.MED, "arm" } }) do
        wrap(e[1], e[2], function(f) return function(...)
            if not active() then return f(...) end
            return only(f, ...)
        end end)
    end
    wrap(squad.ROE, "allows", function(f) return function(dude)
        local seat = active() and dude.coopSeat
        if not seat or seat == cur or not bags[seat] then return f(dude) end
        local mode = squad.ROE.mode
        squad.ROE.mode = bags[seat].ROE and bags[seat].ROE.mode or mode
        local r = f(dude)
        squad.ROE.mode = mode
        return r
    end end)
    -- the alarm, by who asks and where it was
    for _, name in ipairs({ "explosion", "hueyDown", "hueyWaits" }) do
        wrap(squad.QRF, name, function(f) return function(x, y)
            if not recon.on or type(x) ~= "number" then return f(x, y) end
            return asking({ x = x, y = y }, f, x, y)
        end end)
    end
    wrap(squad.QRF, "alert", function(f) return function(x, y)
        if not recon.on or type(x) ~= "number" then return f(x, y) end
        local home = cur
        use(whose(x, y))
        f(x, y)
        use(home)
    end end)
    wrap(squad.TRAPS, "trigger", function(f) return function(p, tr, a)
        if not recon.on then return f(p, tr, a) end
        return asking({ x = a.x, y = a.y }, f, p, tr, a)
    end end)
    wrap(squad.VC, "brain", function(f) return function(p, s, ...)
        if not recon.on then return f(p, s, ...) end
        return asking(s, f, p, s, ...)
    end end)
    wrap(squad.SPOT, "range", function(f) return function(a, ...)
        if not recon.on then return f(a, ...) end
        return asking({ seat = a.coopSeat or 1 }, f, a, ...)
    end end)
    for _, name in ipairs({ "los2", "los3" }) do
        local f = rawget(_G, name)
        if type(f) == "function" then
            _G[name] = function(shooter, ...)
                if not recon.on or type(shooter) ~= "table" or type(shooter.x) ~= "number" or shooter.faction == "allied" then return f(shooter, ...) end
                return asking(shooter, f, shooter, ...)
            end
        end
    end
    -- the reinforcements: a clock for each player, their men out of one pool; every shot from where it was fired
    local oneMan -- the field with one man in it, while Recon counts his shots
    wrap(squad.VC, "underFire", function(f) return function(p, a)
        return f(p == oneMan and player or p, a)
    end end)
    wrap(squad.QRF, "update", function(f) return function(p, dt)
        if not recon.on then return f(p, dt) end
        local QRF = squad.QRF
        for _, t in ipairs(p.deployedTroops) do
            local w = t.weapon
            if type(w) == "table" and type(w.ammo) == "number" then
                if t.reconLastAmmo and w.ammo < t.reconLastAmmo and type(t.x) == "number" then
                    oneMan = setmetatable({ deployedTroops = { t } }, { __index = p })
                    local ok, err = pcall(asking, { x = t.x, y = t.y }, QRF.watchShots, oneMan)
                    if not ok then log("shots: " .. tostring(err)) end
                    oneMan = nil
                end
                t.reconLastAmmo = w.ammo
            end
        end
        pcall(squad.AMMO.update, p)
        local shots, ammo, least = QRF.watchShots, squad.AMMO.update, nil
        QRF.watchShots, squad.AMMO.update = function() end, function() end
        each(function()
            asking({ seat = cur }, f, p, dt)
            if R.qrf then least = math.min(least or R.qrf.pool, R.qrf.pool) end
        end)
        QRF.watchShots, squad.AMMO.update = shots, ammo
        each(function() if R.qrf and least then R.qrf.pool = least end end)
    end end)
    -- nobody's Huey is left behind: the mission waits for the others that are on their way
    local function holdLeave()
        if not get("pendingLeave") then return end
        for _, k in ipairs(seats) do
            local h = k == cur and HELI or bags[k] and bags[k].HELI
            if h and h.active and h.mission ~= "insert" and not (k == cur and h.phase == "dustoff" and h.troops and #h.troops == 0) then
                set("pendingLeave", false)
            end
        end
    end
    -- the mission: with the Huey that is down, or the radio that relays
    wrap(squad.OPS, "update", function(f) return function(p, dt)
        if not recon.on then return f(p, dt) end
        local seat, main = 1, squad.OPS.main
        park()
        for _, k in ipairs(seats) do
            local b = bags[k]
            if b.HELI.active and b.HELI.phase == "wait" and b.HELI.mission == "extract" or b.RADIO.mode == 3 then seat = k end
        end
        local was = main and main.done
        use(seat)
        f(p, dt)
        if main and main.kind == "deep" then holdLeave() end
        use(1)
        -- Deep Recon calls its one Huey: everyone's comes
        if main and main.kind == "deep" and main.done and not was then
            for _, k in ipairs(seats) do
                use(k)
                if not HELI.active then pcall(HELI.call, p, "extract") end
            end
            use(1)
        end
    end end)
    wrap(HELI, "finish", function(f) return function(...)
        f(...)
        if recon.on then holdLeave() end
    end end)
    -- support comes back for everyone, a minute a minute
    wrap(CLOCK, "update", function(f) return function(p, dt)
        if not recon.on then return f(p, dt) end
        local was = R.clockMin
        f(p, dt)
        local passed = was and R.clockMin and (R.clockMin - was) % 1440 or 0
        if passed <= 0 or passed > 60 then return end
        for _, k in ipairs(seats) do
            local cool = k ~= cur and bags[k] and bags[k].RADIO and bags[k].RADIO.cooldowns
            for key, left in pairs(cool or {}) do cool[key] = left > passed + 1e-7 and left - passed or nil end
        end
    end end)
    wrap(JUNGLE, "wreck", function(f) return function(o, ...)
        if recon.on and meta and treeAt[o] then meta.dead[#meta.dead + 1] = treeAt[o] end
        return f(o, ...)
    end end)
    -- the other players' searches go on too (with nobody on the field, so nothing is looked at twice)
    wrap(squad.SPOT, "update", function(f) return function(p, dt)
        if not recon.on then return f(p, dt) end
        f(p, dt)
        local home, nobody = cur, setmetatable({ deployedTroops = {} }, { __index = p })
        for _, k in ipairs(seats) do
            local job = k ~= home and bags[k] and bags[k].SPOT and bags[k].SPOT.job
            if job then
                use(k)
                if squad.SPOT.entries and not squad.SPOT.entries[job.o] then
                    squad.SPOT.job = nil -- (what was being searched is gone)
                else
                    local ok, err = pcall(f, nobody, dt)
                    if not ok then log("search of seat " .. k .. ": " .. tostring(err)) squad.SPOT.job = nil end
                end
                use(home)
            end
        end
    end end)
    -- a teammate's window shows the battle: none of Recon's own may run there
    for _, e in ipairs({ { HELI, "update" }, { HELI, "updateGuns" }, { HELI, "protect" }, { RADIO, "update" }, { CLOCK, "update" }, { squad.SPOT, "update" },
        { squad.VC, "update" }, { squad.QRF, "update" }, { squad.TRAPS, "update" }, { squad.MED, "update" }, { squad.Orders, "update" },
        { squad.VILLAGE, "update" }, { squad.HVT, "update" }, { squad.STRUCT, "update" }, { squad.OPS, "update" }, { squad.PHOTO, "update" },
        { squad.Guides, "update" }, { squad, "checkMissionOver" }, { squad, "trackSpots" }, { REPORT, "track" } }) do
        wrap(e[1], e[2], function(f) return function(...)
            if recon.watching then return end
            return f(...)
        end end)
    end
    -- (in any battle of the host's: `player` is his there, not this player's career)
    for _, name in ipairs({ "tick", "save" }) do
        wrap(squad.SAVE, name, function(f) return function(...)
            if battle.viewing then return true end
            return f(...)
        end end)
    end
    wrap(JUNGLE, "update", function(f) return function(p, dt)
        if not recon.watching then return f(p, dt) end
        groundHere(f, p, dt)
    end end)
    for _, e in ipairs({ { R, "updateRiverSound" }, { D.WEATHER, "update" }, { JUNGLE, "updateDebris" } }) do
        wrap(e[1], e[2], function(f) return function(...)
            if not recon.watching then return f(...) end
            battle.localSound = true
            local ok, err = pcall(f, ...)
            battle.localSound = false
            if not ok then error(err, 0) end
        end end)
    end
    -- fields that point from man to man, or that only the enemy's own head needs
    battle.hostOnly({ "vc", "reconSeat", "reconCarry", "reconCarriedBy", "reconAmmoSeen", "reconLastAmmo", "reconScanTimer", "reconNoiseT", "reconPX", "reconPY",
        "reconStepX", "reconStepY", "reconDiscoveryTimer", "reconTrackExperience", "reconFiredAt", "reconSuppNoise" })
    battle.ownSounds = { reconChopperDistant = true, reconChopperClose = true, reconChopperVeryClose = true, riverSound = true,
        thunder1 = true, thunder2 = true, thunder3 = true, thunder4 = true }

    -- a teammate's hands
    local h = love.handlers
    local press, release, key = h.mousepressed, h.mousereleased, h.keypressed
    local function selected()
        local ids = {}
        for _, t in ipairs(player.deployedTroops or {}) do if t.selected and t.id and orders.ownerOf(t) == net.mySeat then ids[#ids + 1] = t.id end end
        return ids
    end
    local function send(a, k, x, y, b)
        net.sendToHost({ t = "rcn", k = "in", a = a, key = k, mx = x, my = y, b = b, cx = player.screenx, cy = player.screeny, z = D.ZOOM.z, ids = selected() })
    end
    local MAP, mapPress = D.MAP, false
    local function rawMouse() return get("getPosition")() end
    h.mousepressed = function(x, y, b, ...)
        if not recon.watching or battle.menuOpen then return press(x, y, b, ...) end
        -- (recon.reached: the click went past Recon to the co-op's own handling, mnb_coop_main.lua)
        recon.reached, mapPress = false, false
        local mapWas = R.mapOpen
        press(x, y, b, ...)
        if not recon.reached and b <= 2 then
            if mapWas and not RADIO.press and x >= MAP.px and x <= MAP.px + MAP.pw and y >= MAP.py and y <= MAP.py + MAP.ph then
                mapPress = true -- (the map is this window's own)
                return
            end
            local mx, my = rawMouse()
            send("press", nil, mx, my, b)
            asTheHostSays()
            set("captured", { [b] = true })
        end
    end
    h.mousereleased = function(x, y, b, ...)
        if not recon.watching or battle.menuOpen then return release(x, y, b, ...) end
        recon.reached = false
        release(x, y, b, ...)
        if recon.watching and not recon.reached and b <= 2 and not mapPress then
            local mx, my = rawMouse()
            send("release", nil, mx, my, b)
            asTheHostSays()
        end
        mapPress = false
    end
    h.keypressed = function(k, scan, rep, ...)
        if not recon.watching then return key(k, scan, rep, ...) end
        local comms, lobby = mnbCoop and mnbCoop.comms, mnbCoop and mnbCoop.lobby
        local typing = comms and comms.wantsKeyboard and comms.wantsKeyboard() or lobby and lobby.wantsKeyboard and lobby.wantsKeyboard()
        if not typing and not battle.menuOpen then
            if k == "m" then
                if not rep then R.mapOpen = not R.mapOpen end
                return
            end
            if k == "k" then return end
            k = (k == "kp5" or k == "kp6") and k:sub(3) or k
            local session = get("session")
            local armed = session.formation or session.scatter or session.c4Aim or session.camera or squad.MED.armed or RADIO.open
            if remoteKey(k) and (k ~= "escape" and k ~= "backspace" or armed) then
                if not rep then
                    local mx, my = rawMouse()
                    send("key", k, mx, my)
                end
                return
            end
        end
        -- (everything else is the co-op's and the game's: Recon looks away)
        local session = get("session")
        set("session", nil)
        local ok, err = pcall(key, k, scan, rep, ...)
        if recon.watching then set("session", session) end
        if not ok then error(err, 0) end
    end
    -- before Recon's own: it saves the career of whoever `player` is
    local quit = love.quit
    love.quit = function(...)
        if battle.viewing then pcall(battle.stopView, "quit") end
        return quit and quit(...)
    end
    -- Recon stands still while it asks "End this mission?": the teammates' connection must not
    local frame, draw = love.update, love.draw
    love.update = function(...)
        local session = recon.on and get("session")
        if session and session.confirmLeave then pcall(net.update) end
        return frame(...)
    end
    love.draw = function(...)
        draw(...)
        local ok, err = pcall(recon.draw)
        if not ok then log("table: " .. tostring(err)) end
    end
end

-- (tests)
recon._ = { D = D, get = get, set = set, use = use, bags = function() return bags end, alarm = function() return alarm end, seats = function() return seats end,
    come = function() return come end, seat = function() return cur end }
return recon
