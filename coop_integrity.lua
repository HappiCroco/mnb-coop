-- =============================================================================
-- FAIR PLAY: WHAT A TEAMMATE'S SAVE CLAIMS, CHECKED BY THE HOST (1.8.4)
-- Every player's co-op save is on his own PC, so the host can't know what really happened in it:
-- an edited save can claim anything (owner, 2026-12-21: "someone can just give their multiplayer
-- units every single ribbon"). The host checks what it can:
--   * what the game itself never makes: campaign XP above 100 (sanityCheck, urb_engine.lua:21331),
--     a level his XP doesn't reach (giveXp, 14694-14732: one per 10 XP, 11 at 100), more perks
--     than promotions (one at the start, urb_engine.lua:40226; one per promotion, perkSelectButton
--     207-210), the win-point ribbons out of order or above his win points (coop_ribbons.lua TIERS);
--   * a soldier the host saw die in its own battle, alive again (deaths are final in co-op);
--   * a Steam id the Steam connection doesn't back (coop_net hostCard: "verified").
-- What it finds is a flag, not a block: the player's lobby card says so, with the reasons, for
-- everyone to see, and the host decides (option refuseEdited, off: such a player is sent away).
-- A patient cheater can still make a save that agrees with itself; only a server that keeps
-- everyone's saves could stop that. The aim: nobody can harm anyone's game or save, and plain
-- edits show. The host's own save is never checked (his game, his rules: the owner edits his).
-- =============================================================================
local integrity = {}

integrity.MAX_REASONS = 6
integrity.MAX_XP = 100       -- a campaign soldier's XP tops out here
integrity.MAX_LEVEL = 11
integrity.KEEP_FALLEN = 80   -- soldiers remembered dead, per player
integrity.KEEP_PLAYERS = 40  -- players remembered

local function add(out, text)
    if #out < integrity.MAX_REASONS then out[#out + 1] = text end
end

local function nameOf(t)
    return type(t.name) == "string" and t.name:gsub("%c", " "):sub(1, 24) or "a soldier"
end

-- What can't be true of soldier t as a teammate's save sent it (before the host cleans it up).
function integrity.soldier(t, out)
    out = out or {}
    if type(t) ~= "table" then return out end
    local xp, level = tonumber(t.xp) or 0, tonumber(t.level) or 1
    if xp ~= xp then xp = 0 end
    if level ~= level then level = 1 end
    local who = nameOf(t)
    if xp > integrity.MAX_XP then
        add(out, ("%s: %d XP (a campaign soldier stops at %d)"):format(who, math.floor(math.min(xp, 1e9)), integrity.MAX_XP))
    end
    local reach = math.min(integrity.MAX_LEVEL, math.floor(math.max(0, math.min(xp, integrity.MAX_XP)) / 10) + 1)
    if level > reach then add(out, ("%s: level %d with %d XP (that XP makes level %d)"):format(who, math.floor(math.min(level, 1e9)), math.floor(math.max(0, math.min(xp, 1e9))), reach)) end
    local perks = type(t.perks) == "table" and #t.perks or 0
    local promos = math.max(1, math.min(level, integrity.MAX_LEVEL))
    if perks > promos then add(out, ("%s: %d perks at level %d (one to start, one per promotion)"):format(who, perks, promos)) end
    return out
end

-- The win-point ribbons (ribbons.TIERS: { id, points }): each needs the ones below it and its
-- points. `ribs`: ids; `points`: his diffPoints, or nil if his co-op doesn't send them (older).
function integrity.ribbons(ribs, points, tiers, names, out)
    out = out or {}
    local has = {}
    for _, id in ipairs(type(ribs) == "table" and ribs or {}) do has[tonumber(id) or -1] = true end
    points = tonumber(points)
    local function name(id) return type(names) == "function" and names(id) or ("ribbon " .. id) end
    for k, tier in ipairs(type(tiers) == "table" and tiers or {}) do
        if has[tier[1]] then
            for j = 1, k - 1 do
                if not has[tiers[j][1]] then
                    add(out, ("%s without %s, which comes first"):format(name(tier[1]), name(tiers[j][1])))
                    break
                end
            end
            if points and points == points and points < tier[2] then
                add(out, ("%s with %d win points (it takes %d)"):format(name(tier[1]), math.floor(math.max(0, points)), tier[2]))
            end
        end
    end
    return out
end

-- ---------------------------------------------------------------- the soldiers seen die
-- Kept on the host's own co-op save (p.coopSeenFallen = { [steamId] = { [coopUid] = name } }).
function integrity.sawFall(p, steamId, uid, name)
    if type(p) ~= "table" or type(steamId) ~= "string" or type(uid) ~= "string" then return end
    local seen = type(p.coopSeenFallen) == "table" and p.coopSeenFallen or {}
    p.coopSeenFallen = seen
    if seen[steamId] == nil then
        local n = 0
        for _ in pairs(seen) do n = n + 1 end
        if n >= integrity.KEEP_PLAYERS then seen[next(seen)] = nil end
    end
    local list = type(seen[steamId]) == "table" and seen[steamId] or {}
    seen[steamId] = list
    if list[uid] == nil then
        local n = 0
        for _ in pairs(list) do n = n + 1 end
        if n >= integrity.KEEP_FALLEN then list[next(list)] = nil end
    end
    list[uid] = type(name) == "string" and name:sub(1, 24) or "?"
end

-- His soldiers (a list of soldier tables) that this host saw die.
function integrity.backFromDead(p, steamId, soldiers, out)
    out = out or {}
    local list = type(p) == "table" and type(p.coopSeenFallen) == "table" and p.coopSeenFallen[steamId]
    if type(list) ~= "table" then return out end
    for _, s in ipairs(type(soldiers) == "table" and soldiers or {}) do
        local uid = type(s) == "table" and s.coopUid
        if type(uid) == "string" and list[uid] then
            add(out, ("%s died in this host's battle, and is back"):format(nameOf(s)))
        end
    end
    return out
end

-- ---------------------------------------------------------------- a whole roster message
-- `msg`: the "roster" as it came (soldiers not cleaned yet); `p`: the host's own co-op save;
-- `R`: the ribbons module. Returns the reasons (empty: nothing found).
function integrity.roster(msg, steamId, p, R)
    local out = {}
    if type(msg) ~= "table" then return out end
    local soldiers = {}
    for _, e in ipairs(type(msg.soldiers) == "table" and msg.soldiers or {}) do
        if type(e) == "table" and type(e.soldier) == "table" then soldiers[#soldiers + 1] = e.soldier end
        if #soldiers >= 6 then break end
    end
    for _, s in ipairs(soldiers) do integrity.soldier(s, out) end
    if type(R) == "table" then
        local stats = type(msg.stats) == "table" and msg.stats or {}
        integrity.ribbons(msg.ribs, stats.diffPoints, R.TIERS, function(id)
            local d = R.byId and R.byId[id]
            return d and d.name or ("ribbon " .. id)
        end, out)
    end
    if type(steamId) == "string" then integrity.backFromDead(p, steamId, soldiers, out) end
    return out
end

-- The lines for a lobby card's tooltip: the save's flags and, joined by address, the unchecked id.
function integrity.tipLines(card)
    local lines = {}
    if type(card) ~= "table" then return lines end
    if card.verified == false then lines[#lines + 1] = "Joined by address: their Steam id isn't checked" end
    if type(card.flags) == "table" and #card.flags > 0 then
        lines[#lines + 1] = "Their co-op save looks edited:"
        for _, f in ipairs(card.flags) do lines[#lines + 1] = "  " .. f end
    end
    return lines
end

return integrity
