-- =============================================================================
-- THE HOST'S MOD SETTINGS, WHILE IN THE HOST'S BATTLE (1.5.0)
-- The host runs the battle, so the host's mod settings are its rules. Some mods also build
-- buttons, prices and tooltips from them on each player's own window (Happi Tweaks' weapon
-- chests): with other settings a teammate would see things the host refuses.
--
-- So a teammate's window uses the host's values while it shows the host's battle, and its own
-- again after. They are laid OVER the player's own and never saved: QuarterMaster keeps two
-- tables, QM.settings (live, what mods read) and QM.Menu.savedSettings (what it writes to
-- disk). Only the live one is touched here. If the game crashes in the battle, the disk has
-- the player's own settings, and the next start reads those.
--
-- Not taken over: settings about the player's own view or PC (PERSONAL below, or a mod's own
-- list: "coopOwn": ["optionId", ...] in its mod.json, "coop": "any" for the whole mod), mods
-- the teammate doesn't have, and values the teammate's copy of the mod doesn't know. A mod's
-- `set` function is not called: what one does (files, other options) can't be undone for sure.
-- =============================================================================
local net = require("includes/mods/mnb_coop/coop_net")
local modcheck = require("includes/mods/mnb_coop/coop_mods")

local settings = {}

local function ids(text)
    local out = {}
    for id in text:gmatch("%S+") do out[id] = true end
    return out
end
-- true: the whole mod is each player's own
settings.PERSONAL = {
    mnb_coop = true, perfkit = true, turbo = true, save_guard = true, true_sight = true,
    ["nono-lens"] = true, loveconsole = true, cheats = true,
    wayfinder = ids("async_paths"),
    ["happi-fixes"] = ids("rightCtrlFix treeGhosts parrySprites ribbonPages"),
    happiTweaks = ids("section smartAnnouncements ribbonTracker vcPace squadEye messageLog spreadCues"),
}

settings.host = nil -- teammate: the host's values, { modId = { optionId = value } }

local function menu()
    local qm = rawget(_G, "QM")
    local m = type(qm) == "table" and rawget(qm, "Menu")
    if type(m) == "table" and type(m.optionsByMod) == "table" and type(m.savedSettings) == "table"
        and type(qm.settings) == "table" then return m, qm end
end

local function personal(modId, optId, own)
    local p = settings.PERSONAL[modId]
    if p == true or optId == "debug" then return true end
    if type(p) == "table" and p[optId] then return true end
    own = own and own[modId]
    return own == true or type(own) == "table" and own[optId] == true
end

local function kindOf(opt) return opt.option_type or opt.type end

-- a checkbox may hold true/false or 1/0 (QuarterMaster's own rule)
local function same(a, b)
    if type(a) == "boolean" then a = a and 1 or 0 end
    if type(b) == "boolean" then b = b and 1 or 0 end
    return a == b
end
settings.same = same

-- May `v`, from the host, stand in this option? By this machine's own definition of it.
local function fits(opt, v)
    local kind, t = kindOf(opt), type(v)
    if t ~= "boolean" and t ~= "number" and t ~= "string" then return false end
    if t == "number" and (v ~= v or v == math.huge or v == -math.huge) then return false end
    if type(opt.options) == "table" and #opt.options > 0 then
        for _, o in ipairs(opt.options) do if same(o, v) then return true end end
        return false
    end
    if kind == "checkbox" or type(opt.default) == "boolean" then return t == "boolean" or v == 0 or v == 1 end
    if t ~= "number" or type(opt.default) ~= "number" then return false end
    return not (tonumber(opt.min) and v < tonumber(opt.min)) and not (tonumber(opt.max) and v > tonumber(opt.max))
end

local NO_VALUE = { submenu = true, button = true, text = true }

-- ---------------------------------------------------------------- host
-- What the host sends: every setting of its mods that isn't personal.
function settings.mine()
    local m, qm = menu()
    local out = {}
    if not m then return out end
    local own = modcheck.ownOptions()
    for modId, data in pairs(m.optionsByMod) do
        local live = qm.settings[modId]
        for _, opt in ipairs(type(live) == "table" and type(data) == "table" and data.options or {}) do
            local v = live[opt.id]
            if type(opt.id) == "string" and not NO_VALUE[kindOf(opt)] and v ~= nil and type(v) ~= "table"
                and not personal(modId, opt.id, own) then
                out[modId] = out[modId] or {}
                out[modId][opt.id] = v
            end
        end
    end
    return out
end

local function signature(t)
    local parts = {}
    for modId, opts in pairs(t) do
        for id, v in pairs(opts) do parts[#parts + 1] = modId .. "\0" .. id .. "\0" .. tostring(v) end
    end
    table.sort(parts)
    return table.concat(parts, "\1")
end

-- Every frame: to each new teammate at once, and to all when the host changes one.
local told = {}      -- seat -> the signature they have
local nextLook = 0
function settings.forgetSeat(seat) if seat then told[seat] = nil else told = {} end end
function settings.hostUpdate()
    if net.role ~= "host" then
        if next(told) then told = {} end
        return
    end
    local now = love.timer.getTime()
    if now < nextLook then return end
    nextLook = now + 1
    local mine, sig
    for seat = 2, net.MAX_SEATS do
        if net.seats[seat] then
            if not mine then mine = settings.mine() sig = signature(mine) end
            if told[seat] ~= sig then
                told[seat] = sig
                net.sendTo(seat, { t = "settings", mods = mine })
            end
        end
    end
end

-- ---------------------------------------------------------------- teammate
-- The host's settings that differ from this player's own: { { modId, opt, mine, theirs, name }, ... }
function settings.differences()
    local m = menu()
    local out = {}
    if not m or type(settings.host) ~= "table" then return out end
    local own = modcheck.ownOptions()
    for modId, data in pairs(m.optionsByMod) do
        local theirs = settings.host[modId]
        if type(theirs) == "table" and type(data) == "table" then
            for _, opt in ipairs(data.options or {}) do
                local v = theirs[opt.id]
                if v ~= nil and not NO_VALUE[kindOf(opt)] and not personal(modId, opt.id, own) and fits(opt, v) then
                    local mine = settings.ownValue(modId, opt)
                    if not same(mine, v) then
                        out[#out + 1] = { modId = modId, opt = opt, mine = mine, theirs = v, name = tostring(data.name or modId) }
                    end
                end
            end
        end
    end
    table.sort(out, function(a, b)
        if a.name ~= b.name then return a.name < b.name end
        return tostring(a.opt.id) < tostring(b.opt.id)
    end)
    return out
end

-- "Squad Tactics: Squad Size Limit 12 (yours 6)"
local function shown(opt, v)
    for i, o in ipairs(type(opt.options) == "table" and opt.options or {}) do
        if same(o, v) then return tostring(type(opt.labels) == "table" and opt.labels[i] or o) end
    end
    if type(v) == "boolean" or kindOf(opt) == "checkbox" then return same(v, true) and "on" or "off" end
    return tostring(v)
end
function settings.lines(limit)
    local diffs, out = settings.differences(), {}
    for i, d in ipairs(diffs) do
        if i > limit then
            out[#out + 1] = "... and " .. (#diffs - limit) .. " more"
            break
        end
        out[#out + 1] = d.name .. ": " .. tostring(d.opt.label or d.opt.id) .. " " .. shown(d.opt, d.theirs)
            .. " (yours " .. shown(d.opt, d.mine) .. ")"
    end
    return out
end

-- While the host's are on, what was there: live = { { modId, id, v, saved }, ... } (QM.settings),
-- flat and mirror = { name -> { v } } (modSettings, and the battle's `player`, kept in `on`)
local over = nil

-- This player's own value, whether or not the host's is over it.
function settings.ownValue(modId, opt)
    if over then
        for _, e in ipairs(over.live) do
            if e.modId == modId and e.id == opt.id then
                if e.v == nil then return opt.default end
                return e.v
            end
        end
    end
    local _, qm = menu()
    local live = qm and qm.settings[modId]
    local v
    if type(live) == "table" then v = live[opt.id] end
    if v == nil then return opt.default end
    return v
end

function settings.active() return over ~= nil end

-- QuarterMaster also keeps each value under a few names in `modSettings` and, as option_<name>, on
-- `player` (the mirror here, thrown away after the battle). It works the names out itself.
local function flatNames(qm)
    local t = {}
    if type(qm.syncToPlayer) == "function" then pcall(qm.syncToPlayer, t) end
    return t
end

function settings.restore()
    if not over then return end
    local was = over
    over = nil
    local m, qm = menu()
    if not m then return end
    for _, e in ipairs(was.live) do
        local live, saved = qm.settings[e.modId], m.savedSettings[e.modId]
        saved = type(saved) == "table" and saved[e.id]
        if type(live) == "table" then
            -- (changed for good meanwhile, by a mod's own key: that is this player's newest choice)
            if saved ~= e.saved then live[e.id] = saved else live[e.id] = e.v end
        end
    end
    local flat = rawget(_G, "modSettings")
    if type(flat) == "table" then
        for name, e in pairs(was.flat) do flat[name] = e.v end
    end
    -- (only if the battle goes on; after it the mirror is gone and `player` is the real one)
    if was.on ~= nil and was.on == player then
        for key, e in pairs(was.mirror) do player[key] = e.v end
    end
end

-- Lays the host's values over this player's. Again while on: from the player's own.
function settings.apply()
    settings.restore()
    local m, qm = menu()
    if not m or not net.isOn("hostSettings", true) then return 0 end
    local diffs = settings.differences()
    if #diffs == 0 then return 0 end
    local before = flatNames(qm)
    over = { live = {}, flat = {}, mirror = {}, on = type(player) == "table" and player or nil }
    for _, d in ipairs(diffs) do
        qm.settings[d.modId] = qm.settings[d.modId] or {}
        local live, saved = qm.settings[d.modId], m.savedSettings[d.modId]
        local v = d.theirs
        -- in the form this machine keeps it (true or 1)
        if type(d.mine) == "boolean" and type(v) == "number" then v = v ~= 0 end
        if type(d.mine) == "number" and type(v) == "boolean" then v = v and 1 or 0 end
        over.live[#over.live + 1] = { modId = d.modId, id = d.opt.id, v = live[d.opt.id],
            saved = type(saved) == "table" and saved[d.opt.id] }
        live[d.opt.id] = v
    end
    local after, flat = flatNames(qm), rawget(_G, "modSettings")
    for key, v in pairs(after) do
        if before[key] ~= v then
            local name = key:match("^option_(.+)$")
            if name and type(flat) == "table" then
                over.flat[name] = { v = flat[name] }
                flat[name] = v
            end
            if over.on then
                over.mirror[key] = { v = player[key] }
                player[key] = v
            end
        end
    end
    return #diffs
end

-- The host's battle opens or closes on this window.
function settings.battleStarts()
    local again = over ~= nil -- (a resync: said already)
    local n = settings.apply()
    if n > 0 and not again and mnbCoop and mnbCoop.notice then
        mnbCoop.notice("Playing with the host's mod settings (" .. n .. (n == 1 and " differs" or " differ") .. " from yours)")
    end
end

function settings.onHostMessage(msg)
    local clean = {}
    if type(msg.mods) == "table" then
        for modId, opts in pairs(msg.mods) do
            if type(modId) == "string" and type(opts) == "table" then
                clean[modId] = {}
                for id, v in pairs(opts) do
                    if type(id) == "string" and type(v) ~= "table" then clean[modId][id] = v end
                end
            end
        end
    end
    settings.host = clean
    if mnbCoop and mnbCoop.battle and mnbCoop.battle.viewing then settings.apply() end
end

function settings.reset()
    settings.restore()
    settings.host = nil
    settings.forgetSeat()
end

return settings
