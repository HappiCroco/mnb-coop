-- =============================================================================
-- THE TEAM PANEL (owner, 2026-12-25: a key for the leaderboards, "Maybe L", and the same "on the right
-- side of the pause, so that the client is able to see it and the host is also able to see it")
-- One row a player: kills, men standing, men lost, TP (Classic) and ping. In the order of the lobby, no
-- ranking: a team list, not a race for kills. L opens and closes it in a battle; it is always there
-- beside the host's pause menu, a teammate's Esc menu, and on teammates' windows while the host pauses.
-- Counted on the host, in this battle (from zero again when a saved one is carried on), and sent to the
-- teammates once a second.
-- A kill is the player's whose man hurt the enemy last: bullets, close combat, grenades and rockets, also
-- when he bleeds out later. What vehicles, planes and support calls kill is nobody's: they are the team's.
-- =============================================================================
local net = require("includes/mods/mnb_coop/coop_net")
local ui = require("includes/mods/mnb_coop/coop_ui")

local score = {}
score.KEY = "l" -- unused by the game, QuarterMaster and the rest of the co-op
score.open = false
score.rows = {} -- { seat, kills, men, lost, tp or false, ping or false }, as the panel shows them

local kills, lost = {}, {} -- by seat
local hurtBy = {}          -- enemy -> the seat that hurt him last
local mine = {}            -- a player's man -> his seat, while he lives
local running = false
local lastCount, lastSend = -10, -10

local function squad() return mnbCoop and mnbCoop.squad end
local function battle() return mnbCoop and mnbCoop.battle end
local function now() return love.timer.getTime() end

-- a battle with teammates in it, here or watched (not Recon's patrols: they have a screen of their own)
function score.active()
    local s, b = squad(), battle()
    if type(player) ~= "table" or player.gameState ~= 0 or player.reconTest == true then return false end
    return s ~= nil and s.active() and not (b and b.viewing and b.inDebrief())
end

local function counting() return net.role == "host" and net.playerCount() > 1 end

-- fn(...) may hurt `target`: if it does, he is `seat`'s from now on
function score.hit(target, seat, fn, ...)
    if not (counting() and type(seat) == "number" and type(target) == "table" and target.faction == "axis" and target.dead == 0) then
        return fn(...)
    end
    local health = tonumber(target.health) or 0
    local r = { fn(...) }
    if target.dead ~= 0 or (tonumber(target.health) or 0) < health then hurtBy[target] = seat end
    return unpack(r)
end

-- soldierHit(shooter's id, target's id) and cqc(attacker, defender). find: a soldier from the argument
function score.wrapHit(orig, find)
    return function(a, b, ...)
        if not counting() then return orig(a, b, ...) end
        local by, target = a, b
        if find then by, target = find(a), find(b) end
        return score.hit(target, squad().ownerOf(by), orig, a, b, ...)
    end
end

-- Host: who died, and what everyone has
function score.count()
    local s = squad()
    for t, seat in pairs(hurtBy) do
        if t.dead == 1 then
            kills[seat], hurtBy[t] = (kills[seat] or 0) + 1, nil
        end
    end
    -- (the fallen leave the game's list: they are counted from ours)
    for t, seat in pairs(mine) do
        if t.dead == 1 then lost[seat] = (lost[seat] or 0) + 1 end
    end
    mine = {}
    local men = {}
    for _, t in ipairs(player.deployedTroops) do
        local seat = t.dead ~= 1 and t.playerControlled == 1 and t.coopGone ~= 1 and s.ownerOf(t)
        if seat then
            mine[t] = seat
            if (tonumber(t.health) or 0) > 10 then men[seat] = (men[seat] or 0) + 1 end
        end
    end
    local pings, classic, rows = net.pings(), player.gameType == 1, {}
    for seat = 1, net.MAX_SEATS do
        if net.seats[seat] then
            local tp = classic and mnbCoop.wallet.get(seat)
            rows[#rows + 1] = { seat, kills[seat] or 0, men[seat] or 0, lost[seat] or 0, tp and math.floor(tp) or false,
                pings[seat] and math.floor(pings[seat].avg + 0.5) or false }
        end
    end
    score.rows = rows
end

-- Host, every frame
function score.hostUpdate()
    local fighting = type(player) == "table" and player.gameState == 0 and type(player.deployedTroops) == "table"
    if fighting and not running then score.reset() end
    running = fighting
    if not (fighting and counting() and score.active()) then return end
    local t = now()
    if t - lastCount < 0.25 then return end
    lastCount = t
    score.count()
    if t - lastSend < 1 then return end
    lastSend = t
    for seat = 2, net.MAX_SEATS do
        if net.seats[seat] then pcall(net.sendTo, seat, { t = "score", rows = score.rows }) end
    end
end

function score.reset()
    kills, lost, hurtBy, mine, score.rows, score.open = {}, {}, {}, {}, {}, false
    lastCount, lastSend = -10, -10
end

function score.forgetSeat(seat)
    kills[seat], lost[seat] = nil, nil
    for t, s in pairs(hurtBy) do if s == seat then hurtBy[t] = nil end end
    for t, s in pairs(mine) do if s == seat then mine[t] = nil end end
end

-- Teammate: the host's rows, only whole numbers of a sane size
function score.onHostMessage(msg)
    local rows = {}
    for i = 1, math.min(net.MAX_SEATS, type(msg.rows) == "table" and #msg.rows or 0) do
        local r, clean = msg.rows[i], {}
        for k = 1, 6 do
            local v = type(r) == "table" and tonumber(r[k])
            if v and v == v then clean[k] = math.floor(math.max(0, math.min(99999, v)))
            else clean[k] = k <= 4 and 0 end -- (TP and ping: false, a dash)
        end
        if clean[1] >= 1 and clean[1] <= net.MAX_SEATS then rows[#rows + 1] = clean end
    end
    score.rows = rows
end

function score.keypressed(key, _, again)
    if key ~= score.KEY or not score.active() then return false end
    if love.keyboard.isDown("lctrl", "rctrl", "lalt", "ralt") then return false end
    if not again then score.open = not score.open end
    return true
end

-- beside a menu: the host's pause (its first page), a teammate's Esc menu, or his window while the host pauses
local function besideMenu()
    local b = battle()
    if b.viewing then return b.menuOpen or b.hostIsPaused() end
    if pause ~= 1 or keyBoardShow == 1 then return false end
    local ok, menu = pcall(require, "includes/pauseMenu")
    return not (ok and type(menu) == "table" and type(menu.inOptions) == "function" and menu.inOptions())
end

function score.visible()
    if not score.active() or #score.rows == 0 then return false end
    if pause == 1 and not battle().viewing then return besideMenu() end -- (never over the options)
    return score.open or besideMenu()
end

local X, Y, W, ROW = 872, 112, 388, 34
local COLUMNS = { { "KILLS", 2, 160 }, { "MEN", 3, 212 }, { "LOST", 4, 262 }, { "TP", 5, 304 }, { "PING", 6, 378 } } -- (right edges)

function score.draw()
    if not score.visible() then return end
    local g = love.graphics
    local x, y = X, (mnbCoop.hud and mnbCoop.hud.visible()) and 250 or Y -- (under the network box)
    g.push("all")
    g.origin()
    g.setScissor()
    local h = 72 + #score.rows * ROW
    g.setColor(0, 0, 0, 0.45)
    g.rectangle("fill", x + 3, y + 4, W, h)
    ui.panel(x, y, W, h)
    ui.color(ui.RED)
    g.rectangle("fill", x + 1, y + 1, W - 2, 3)
    ui.line("THE TEAM", x + 14, y + 11, 220, "left", "mid", ui.GOLD)
    ui.line("L", x + W - 34, y + 11, 20, "right", "small", ui.FAINT)
    local classic = player.gameType == 1
    for _, c in ipairs(COLUMNS) do
        if c[2] ~= 5 or classic then ui.line(c[1], x + c[3] - 60, y + 42, 58, "right", "tiny", ui.SOFT) end
    end
    for i, r in ipairs(score.rows) do
        local top = y + 64 + (i - 1) * ROW
        local seat = net.seats[r[1]]
        ui.color(ui.LINE)
        g.rectangle("fill", x + 12, top - 2, W - 24, 1)
        local red, green, blue = squad().seatColor(r[1])
        g.setColor(red, green, blue, 1)
        g.rectangle("fill", x + 14, top + 6, 5, 20)
        ui.line(seat and seat.name or "Player " .. r[1], x + 26, top + 6, 92, "left", { "small", "tiny" },
            r[1] == squad().mySeat() and ui.GOLD or ui.TEXT)
        for _, c in ipairs(COLUMNS) do
            if c[2] ~= 5 or classic then
                local v = r[c[2]]
                ui.line(v and tostring(v) or c[2] == 6 and r[1] == 1 and "host" or "-", x + c[3] - 60, top + 6, 58, "right", "small",
                    v and ui.TEXT or ui.FAINT)
            end
        end
    end
    g.pop()
end

return score
