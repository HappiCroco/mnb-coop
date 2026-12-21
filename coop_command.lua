-- =============================================================================
-- COMMAND: THE PLAYER'S OWN TREE (1.9.0)
-- The co-op campaign's soldiers level up, the player didn't: his career ribbons help in Classic,
-- not here. So the player (the commander, not his men) gets points to spend on a tree.
--
-- Points come from the XP his soldiers earn in co-op campaign battles: one per XP_PER_POINT,
-- counted as it is given (assist XP and the difficulty's and the front's rates in it; the home
-- soldiers' share and grunts' XP not), so the campaign that can't be farmed pays it. Points earned
-- stay with the career: a new war keeps the tree, a new career starts it again.
-- Four branches of four nodes. Every rank costs one point (owner, 2026-12-20: "more options, make
-- the points more worth": a point is one clear step, and points come slowly). A node deeper in a
-- branch opens once the branch has GATE points per row above it; the last row is a one-rank
-- capstone. At most CAP points can be in use, so a player picks a build. Respec is free, between
-- missions.
--
-- What the nodes do: the in-battle ones are buffs the game itself adds up (pin resist, aim %,
-- damage %, damage taken, reaction, spotting: urb_engine.lua:28105-28160 rebuilds the soldier's
-- fields from his buffs once a second) or a few fields the campaign reads (grunts, saves, the
-- radio, healing, XP; coop_campaign.lua). Each player's tree only touches his own soldiers and
-- grunts, so a veteran with a full tree in a newbie's battle changes nothing for the newbie.
-- Saved on the co-op profile: p.coopCommand = { earned, bank, ranks = { [id] = rank }, last }.
-- =============================================================================
local ui = require("includes/mods/mnb_coop/coop_ui")

local command = {}

-- Off for 1.8.3 (owner, 2026-12-20: "disable command screen for now"; the design may change): no
-- COMMAND tab, no points banked, every tree reads as empty, so nothing it gives reaches a battle.
-- Ranks already on a save are kept, untouched, for the day it comes back. Tests turn it on.
command.ENABLED = false

command.XP_PER_POINT = 50
command.CAP = 18
command.GATE = 2 -- (points in the branch per row above a node)

command.BRANCHES = {
    { name = "COMMAND", text = "Your squad and grunts" },
    { name = "LOGISTICS", text = "Between missions" },
    { name = "FIREPOWER", text = "Your men in the fight" },
    { name = "SUPPORT", text = "Holding on" },
}

-- ranks: what each rank gives, in all, short (the card); about: the tooltip's sentence.
-- buff: buff fields per rank for each of his soldiers (spec: only that job); the rest is read by the
-- campaign through the functions below.
command.NODES = {
    { id = "grunt", branch = 1, tier = 1, name = "Extra Grunt", icon = "spec_rifle",
        about = "Alone, more grunts come with your four.", ranks = { "+1 grunt when alone", "+2 grunts when alone" } },
    { id = "picked", branch = 1, tier = 2, name = "Picked Men", icon = "offensivePostureIcon",
        about = "Your grunts aim better than your squad's middle man.", ranks = { "Grunts aim +4", "Grunts aim +8", "Grunts aim +12" } },
    { id = "hardened", branch = 1, tier = 3, name = "Hardened Grunts", icon = "defensivePostureIcon",
        about = "Your grunts come with veterancy saves of their own.", ranks = { "Grunts: 1 veterancy save", "Grunts: 2 veterancy saves" } },
    { id = "oldHands", branch = 1, tier = 4, name = "Old Hands", icon = "heroism",
        about = "Each battle, every one of your soldiers gets one more veterancy save.", ranks = { "+1 veterancy save each battle" } },

    { id = "hospital", branch = 2, tier = 1, name = "Field Hospital", icon = "supplyIcon",
        about = "After a mission, your wounded heal.", ranks = { "Wounded heal 25 after a mission", "Wounded heal 50 after a mission" } },
    { id = "drill", branch = 2, tier = 2, name = "Home Drill", icon = "rangerTraining",
        about = "Men left at home get more of the field's average XP than the usual half.", ranks = { "Home men: 3/4 of the XP", "Home men: all of the XP" } },
    { id = "recruits", branch = 2, tier = 3, name = "Better Recruits", icon = "sargeIcon",
        about = "A recruit taking a fallen man's place aims better.", ranks = { "Recruits aim +5", "Recruits aim +10" } },
    { id = "training", branch = 2, tier = 4, name = "Field Training", icon = "sitRepIcon",
        about = "Your soldiers earn more XP in co-op campaign battles (and so do your points).", ranks = { "+15% XP for your soldiers" } },

    { id = "marks", branch = 3, tier = 1, name = "Marksmanship", icon = "spec_sniper", buff = { skillBonus = { 4, 8, 12 } },
        about = "Your soldiers hit more often.", ranks = { "Aim +4%", "Aim +8%", "Aim +12%" } },
    { id = "reflex", branch = 3, tier = 2, name = "Quick Reactions", icon = "fiftyIcon", buff = { reactionBonus = { 10, 20 } },
        about = "Your soldiers react faster to what they see.", ranks = { "React 10% faster", "React 20% faster" } },
    { id = "eyes", branch = 3, tier = 3, name = "Sharp Eyes", icon = "radarIcon", buff = { detectBonus = { 10, 20 } },
        about = "Your soldiers spot the enemy from farther away.", ranks = { "Spot 10% farther", "Spot 20% farther" } },
    { id = "hitters", branch = 3, tier = 4, name = "Heavy Hitters", icon = "spec_gunner", buff = { damageBonus = { 10 } },
        about = "Your soldiers' hits do more damage.", ranks = { "+10% damage" } },

    { id = "radio", branch = 4, tier = 1, name = "Radio Drill", icon = "radioProceeduresIcon",
        about = "Your comms men get their calls through more often.", ranks = { "Comms +10 on calls", "Comms +20 on calls" } },
    { id = "steady", branch = 4, tier = 2, name = "Steady Nerves", icon = "holdFast", buff = { pinResist = { 10, 20 } },
        about = "Your soldiers are pinned down less often.", ranks = { "Pin resist +10", "Pin resist +20" } },
    { id = "medics", branch = 4, tier = 3, name = "Combat Medics", icon = "spec_medic", buff = { healBonus = { 50, 100 } }, spec = "medic",
        about = "Your medics heal more.", ranks = { "Medics heal x1.5", "Medics heal x2" } },
    { id = "vests", branch = 4, tier = 4, name = "Flak Vests", icon = "barricadeIcon", buff = { damageResist = { 10 } },
        about = "Your soldiers take less damage from everything.", ranks = { "-10% damage taken" } },
}

command.byId = {}
for _, n in ipairs(command.NODES) do command.byId[n.id] = n end

function command.rank(ranks, id)
    return type(ranks) == "table" and tonumber(ranks[id]) or 0
end

-- points in branch b on rows above `tier`
local function above(ranks, b, tier)
    local n = 0
    for _, m in ipairs(command.NODES) do
        if m.branch == b and m.tier < tier then n = n + command.rank(ranks, m.id) end
    end
    return n
end
command.above = above

-- the points a node's row asks for in its branch
function command.gate(n) return command.GATE * (n.tier - 1) end

-- ---------------------------------------------------------------- the state
-- A ranks table with only nodes that exist, ranks they have and rows that are open (from a save or
-- the network). Rows are checked top down, so a dropped node closes the ones under it too.
function command.clean(t)
    local out = {}
    if type(t) ~= "table" then return out end
    for tier = 1, 4 do
        for _, n in ipairs(command.NODES) do
            local r = tonumber(t[n.id])
            if n.tier == tier and r and r >= 1 and above(out, n.branch, tier) >= command.gate(n) then
                out[n.id] = math.min(#n.ranks, math.floor(r))
            end
        end
    end
    return out
end

-- A tree from another machine with the points it says it earned: its ranks, or none at all if
-- they spend more than those points (and the cap) allow (security pass 2026-12-21).
function command.claimed(t, earned)
    local ranks = command.clean(t)
    local can = math.min(command.CAP, math.max(0, math.floor(tonumber(earned) or 0)))
    if command.spent(ranks) > can then return {} end
    return ranks
end

function command.state(p)
    if type(p) ~= "table" then return { earned = 0, bank = 0, ranks = {} } end
    local c = p.coopCommand
    if type(c) ~= "table" then
        c = {}
        p.coopCommand = c
    end
    c.earned = math.max(0, math.floor(tonumber(c.earned) or 0))
    c.bank = math.max(0, tonumber(c.bank) or 0)
    c.ranks = command.clean(c.ranks)
    return c
end

function command.ranks(p)
    if not command.ENABLED or type(p) ~= "table" or type(p.coopCommand) ~= "table" then return {} end
    return command.clean(p.coopCommand.ranks)
end

function command.spent(ranks)
    local n = 0
    for id, r in pairs(type(ranks) == "table" and ranks or {}) do
        if command.byId[id] then n = n + r end
    end
    return n
end

-- points that can still be spent: earned and not in use, and under the cap
function command.free(p)
    local c = command.state(p)
    local spent = command.spent(c.ranks)
    return math.max(0, math.min(c.earned, command.CAP) - spent), spent, c.earned
end

-- Can node `id` get one more rank? true, or false and why (short, for the tooltip).
function command.canBuy(p, id)
    local n = command.byId[id]
    if not n then return false, "No such order" end
    local c = command.state(p)
    local r = command.rank(c.ranks, id)
    if r >= #n.ranks then return false, "Fully trained" end
    local have = above(c.ranks, n.branch, n.tier)
    if have < command.gate(n) then
        return false, ("Needs %d points in %s above it (%d now)"):format(command.gate(n), command.BRANCHES[n.branch].name, have)
    end
    local spent = command.spent(c.ranks)
    if spent >= command.CAP then return false, ("At most %d points in use: respec to change"):format(command.CAP) end
    if spent >= c.earned then return false, "No point to spend: your soldiers' XP earns them" end
    return true
end

function command.buy(p, id)
    local ok, why = command.canBuy(p, id)
    if not ok then return false, why end
    local c = command.state(p)
    c.ranks[id] = command.rank(c.ranks, id) + 1
    return true
end

function command.respec(p)
    local c = command.state(p)
    if next(c.ranks) == nil then return false end
    c.ranks = {}
    return true
end

-- XP his soldiers earned: into the bank, whole points out of it. Returns the points gained.
function command.credit(p, xp)
    xp = tonumber(xp)
    if not command.ENABLED or type(p) ~= "table" or not xp or xp ~= xp or xp <= 0 or xp == math.huge then return 0 end
    local c = command.state(p)
    c.bank = c.bank + math.min(xp, 100000)
    local gained = math.floor(c.bank / command.XP_PER_POINT)
    c.bank = c.bank - gained * command.XP_PER_POINT
    c.earned = math.min(100000, c.earned + gained) -- (a ceiling: the host sends the XP)
    if gained > 0 then c.last = gained end
    return gained
end

-- ---------------------------------------------------------------- what the nodes do
-- (asked by the campaign with the ranks of the soldier's own player)
function command.grunts(ranks) return command.rank(ranks, "grunt") end
function command.gruntAim(ranks) return 4 * command.rank(ranks, "picked") end
function command.gruntSaves(ranks) return command.rank(ranks, "hardened") end
function command.extraSaves(ranks) return command.rank(ranks, "oldHands") end
function command.heal(ranks) return 25 * command.rank(ranks, "hospital") end
function command.homeShare(ranks) return 0.5 + 0.25 * command.rank(ranks, "drill") end
function command.recruitAim(ranks) return 5 * command.rank(ranks, "recruits") end
function command.xpBonus(ranks) return 0.15 * command.rank(ranks, "training") end
function command.radio(ranks) return 10 * command.rank(ranks, "radio") end

-- the buff fields his tree gives soldier t (by job): { field = amount }, or nil
function command.buffFor(t, ranks)
    local out
    for _, n in ipairs(command.NODES) do
        local r = command.rank(ranks, n.id)
        if n.buff and r > 0 and (not n.spec or (type(t) == "table" and t.spec == n.spec)) then
            for field, per in pairs(n.buff) do
                out = out or {}
                out[field] = (out[field] or 0) + (per[math.min(r, #per)] or 0)
            end
        end
    end
    return out
end

-- A soldier of this player, at the start of a battle or as he comes into one: his veterancy
-- save, his comms bonus, and one buff (marked coopCommand, taken off when he goes home:
-- command.strip). `fresh`: the game has just set his saves, so Old Hands adds its own.
local BUFF_FIELDS = { "pinResist", "holdFastBonus", "damageResist", "penetration", "softSkinBonus", "burstBonus", "coneBonus",
    "detectBonus", "damageBonus", "incineration", "bulkBonus", "healBonus", "hawkEye", "headShot", "flamer", "observing",
    "stealth", "reactionBonus", "skillBonus", "moveBonus", "extinguishBonus", "defenseBonus" }

function command.applyStart(t, ranks, fresh)
    if type(t) ~= "table" then return end
    command.strip(t)
    if fresh then t.save = (tonumber(t.save) or 0) + command.extraSaves(ranks) end
    if t.spec == "comms" and command.radio(ranks) > 0 then t.coopRadio = command.radio(ranks) end
    local give = command.buffFor(t, ranks)
    if give then
        if type(t.buff) ~= "table" then t.buff = {} end
        local b = { buffType = "Command", buffTimer = 999, coopCommand = true }
        for _, k in ipairs(BUFF_FIELDS) do b[k] = give[k] or 0 end
        t.buff[#t.buff + 1] = b
    end
end

-- what applyStart put on a soldier, off again (he goes home, or to another player's battle)
function command.strip(t)
    if type(t) ~= "table" then return t end
    t.coopRadio = nil
    if type(t.buff) == "table" then
        for i = #t.buff, 1, -1 do
            if type(t.buff[i]) == "table" and t.buff[i].coopCommand then table.remove(t.buff, i) end
        end
    end
    return t
end

-- ---------------------------------------------------------------- the screen
-- (drawn by the lobby: TOP 146 .. BOTTOM 668)
local COL = { x = 64, w = 270, step = 294 }
local NODE = { y = 262, h = 84, step = 96 }
local RESPEC = { x = 1062, y = 160, w = 140, h = 32 }

local function nodeRect(n)
    return COL.x + (n.branch - 1) * COL.step, NODE.y + (n.tier - 1) * NODE.step, COL.w, NODE.h
end
command.nodeRect = nodeRect
command.RESPEC = RESPEC

function command.tip(p, n, locked)
    local r = command.rank(command.ranks(p), n.id)
    local lines = { n.name .. "  " .. r .. "/" .. #n.ranks, n.about }
    for k, t in ipairs(n.ranks) do lines[#lines + 1] = (k <= r and "+ " or "  ") .. "Rank " .. k .. ": " .. t end
    if r < #n.ranks then
        local ok, why = command.canBuy(p, n.id)
        if locked then ok, why = false, "Not while a mission is under way" end
        lines[#lines + 1] = ok and "Click: 1 point" or why
    end
    return table.concat(lines, "\n")
end

local function image(name)
    local img = rawget(_G, name)
    return type(img) == "userdata" and img or nil
end

function command.draw(p, locked)
    local c = command.state(p)
    local free, spent = command.free(p)
    -- points
    ui.panel(COL.x, 152, 1216 - COL.x, 70)
    ui.line(tostring(free), COL.x + 16, 162, 80, "left", "title", free > 0 and ui.GOLD or ui.SOFT)
    ui.line(free == 1 and "POINT TO SPEND" or "POINTS TO SPEND", COL.x + 96, 162, 260, "left", "mid", ui.TEXT)
    ui.line(("%d earned, %d of %d in use"):format(c.earned, spent, command.CAP), COL.x + 96, 188, 300, "left", "small", ui.SOFT)
    -- the bank: XP to the next point
    local bx, by, bw = COL.x + 420, 182, 360
    ui.line(("Next point: %d / %d XP"):format(math.floor(c.bank), command.XP_PER_POINT), bx, by - 22, bw, "left", "small", ui.SOFT)
    ui.color(ui.RAISED)
    love.graphics.rectangle("fill", bx, by, bw, 12)
    ui.color(ui.GOLD)
    love.graphics.rectangle("fill", bx, by, math.floor(bw * math.min(1, c.bank / command.XP_PER_POINT)), 12)
    ui.color(ui.LINE)
    love.graphics.rectangle("line", bx + 0.5, by + 0.5, bw - 1, 11)
    ui.line("Your soldiers' XP in co-op campaign battles", bx, by + 16, bw, "left", "tiny", ui.FAINT)
    ui.button(RESPEC.x, RESPEC.y, RESPEC.w, RESPEC.h, command.respecArmed and "SURE?" or "RESPEC",
        { off = locked or spent == 0, on = command.respecArmed, size = { "small", "tiny" } })
    ui.line(locked and "Not during a mission" or "Free, between missions", RESPEC.x, RESPEC.y + 36, RESPEC.w, "center", "tiny", ui.FAINT)

    -- the branches: name, and the points in each
    for b, br in ipairs(command.BRANCHES) do
        local x = COL.x + (b - 1) * COL.step
        local inIt = above(c.ranks, b, 99)
        ui.line(br.name, x, 250 - 2 - ui.font("mid"):getHeight(), COL.w, "left", "mid", ui.TEXT)
        ui.line(inIt > 0 and (inIt .. " pt" .. (inIt == 1 and "" or "s")) or br.text, x, 250 - ui.font("small"):getHeight(), COL.w,
            "right", "small", inIt > 0 and ui.GOLD or ui.FAINT)
    end
    for _, n in ipairs(command.NODES) do
        local x, y, w, h = nodeRect(n)
        local r = command.rank(c.ranks, n.id)
        local can = not locked and command.canBuy(p, n.id)
        local open = above(c.ranks, n.branch, n.tier) >= command.gate(n)
        -- the line down from the row above
        if n.tier > 1 then
            ui.color(open and ui.GOLD or ui.LINE, open and 0.8 or 1)
            love.graphics.rectangle("fill", x + 31, y - (NODE.step - NODE.h), 3, NODE.step - NODE.h)
        end
        local hot = ui.hovered(x, y, w, h)
        local alpha = (r > 0 or open) and 1 or 0.42
        local full = r >= #n.ranks
        ui.color(r > 0 and ui.RAISED or ui.PANEL)
        love.graphics.rectangle("fill", x, y, w, h)
        love.graphics.setLineWidth(full and 2 or 1)
        ui.color(full and ui.GOLD or (hot and can) and ui.HOT or can and ui.GREEN or ui.LINE)
        love.graphics.rectangle("line", x + 0.5, y + 0.5, w - 1, h - 1)
        love.graphics.setLineWidth(1)
        ui.icon(image(n.icon), x + 10, y + 10, 44, 44, nil, alpha)
        ui.line(n.name, x + 64, y + 8, w - 72, "left", { "mid", "small" }, r > 0 and ui.TEXT or ui.SOFT, alpha)
        ui.pips(x + 64, y + 34, r, #n.ranks, ui.GOLD, 10)
        if not open then
            ui.line(("needs %d in branch"):format(command.gate(n)), x + 130, y + 33, w - 140, "right", "tiny", ui.FAINT)
        elseif n.tier == 4 then
            ui.line("capstone", x + 130, y + 33, w - 140, "right", "tiny", ui.GOLD, alpha)
        end
        -- what it gives now, or what its next rank would
        ui.line(r > 0 and n.ranks[r] or n.ranks[1], x + 64, y + 50, w - 72, "left", "tiny", r > 0 and ui.SOFT or ui.FAINT, alpha)
        if r > 0 and not full then ui.line("next: " .. n.ranks[r + 1], x + 64, y + 66, w - 72, "left", "tiny", ui.FAINT, alpha) end
    end
    ui.line(("A point for every %d XP your soldiers earn; each rank costs one. Deeper rows open with %d points per row in their branch. At most %d in use: pick a build.")
        :format(command.XP_PER_POINT, command.GATE, command.CAP), COL.x, 644, 1216 - COL.x, "center", { "small", "tiny" }, ui.FAINT)
end

-- the buttons: addButton(x, y, w, h, name, tip), as the lobby gives it
function command.register(addButton, p, locked)
    for _, n in ipairs(command.NODES) do
        local x, y, w, h = nodeRect(n)
        addButton(x, y, w, h, "coopCmd_" .. n.id, command.tip(p, n, locked))
    end
    addButton(RESPEC.x, RESPEC.y, RESPEC.w, RESPEC.h, "coopCmdRespec",
        locked and "Not while a mission is under way" or "Take every point back, for free. Click twice.")
end

return command
