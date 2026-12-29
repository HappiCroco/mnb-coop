-- =============================================================================
-- COMMAND ABILITIES A PLAYER TAKES ALONG INTO A TEAMMATE'S WAR (1.20.0; owner, 2026-12-29: "clients should be able to
-- bring 2-3 command abilities; to mark them they right click on the career screen")
-- A battle has the abilities of the war it is fought in. Whoever else is in it marks up to bring.MOST of his own on the
-- Career page, and finds them in his row in that battle, in front of the war's. Nobody else sees or uses them.
--   on his own profile   skill[slot].coopBring = true
--   to the host          bring.marked(p) with his roster (coop_campaign.lua)          checked there: bring.clean
--   in the battle        player.coopBrought["2"] = { who, skill = { { slot, id, name, rarity, use, timer }, ... } }: made and counted
--                        down by the host, and in the mirror like the rest of `player`
--   the game itself      only knows player.skill. bring.open(seat) puts that player's row in its place (his own in front, then the
--                        war's: the same tables, so a timer set in it stays set) and returns what puts it back. Open while his
--                        order runs on the host, and on his own window while it makes its buttons, draws and takes clicks
--   used                 written on his own save the moment his window sees it, so leaving a battle doesn't bring it back
-- =============================================================================
local net = require("includes/mods/mnb_coop/coop_net")
local ui = require("includes/mods/mnb_coop/coop_ui")
local bring = {}

bring.MOST = 3
local MENU_ONLY = { [10] = true, [12] = true } -- (rerolls: of the briefing, of a promotion; no use in a battle)
local BLUE = { 0.45, 0.72, 1 }

local function mod() return rawget(_G, "mnbCoop") or {} end
local function german() -- German Side's numbers in place of the game's clocks (script_warWaits.lua)
    local g = rawget(_G, "germanSide")
    return type(g) == "table" and type(g.waits) == "table" and type(g.inGermanCampaign) == "function" and g or nil
end
local function whole(v, lo, hi)
    v = tonumber(v) or lo
    return v >= lo and math.floor(math.min(v, hi)) or lo
end
local function owned(s) return type(s) == "table" and (tonumber(s.id) or 0) > 0 end

-- ---------------------------------------------------------------- marking them
function bring.count(p)
    local n = 0
    for _, s in ipairs(type(p) == "table" and type(p.skill) == "table" and p.skill or {}) do
        if owned(s) and s.coopBring == true then n = n + 1 end
    end
    return n
end

-- true, or false and why not
function bring.toggle(p, slot)
    local s = type(p) == "table" and type(p.skill) == "table" and p.skill[slot]
    if not owned(s) then return false end
    if s.coopBring then
        s.coopBring = nil
        return true
    end
    if MENU_ONLY[s.id] then return false, "That one can't be used in a battle" end
    if bring.count(p) >= bring.MOST then return false, "You can bring " .. bring.MOST .. ". Right click one to leave it at home" end
    s.coopBring = true
    return true
end

function bring.marked(p)
    local out = {}
    for slot, s in ipairs(type(p) == "table" and type(p.skill) == "table" and p.skill or {}) do
        if owned(s) and s.coopBring == true and not MENU_ONLY[s.id] and #out < bring.MOST then
            out[#out + 1] = { slot = slot, id = s.id, rarity = s.rarity, use = s.use, timer = s.timer }
        end
    end
    return out
end

-- (part of the roster's stamp, coop_campaign.lua: a change is sent again)
function bring.stamp(p)
    local out = {}
    for _, s in ipairs(bring.marked(p)) do out[#out + 1] = table.concat({ s.slot, s.id, tostring(s.rarity), tostring(s.use), math.ceil(tonumber(s.timer) or 0) }, ":") end
    return table.concat(out, ",")
end

-- a list from the network: only what the game itself makes
function bring.clean(list)
    local out, taken = {}, {}
    for i = 1, math.min(bring.MOST, type(list) == "table" and #list or 0) do
        local s = type(list[i]) == "table" and list[i] or {}
        local slot, id = whole(s.slot, 0, 12), whole(s.id, 0, 1000)
        local name = id > 0 and rawget(_G, "skillText_" .. id)
        if name and slot > 0 and not taken[slot] and not MENU_ONLY[id] then
            taken[slot] = true
            out[#out + 1] = { slot = slot, id = id, name = name, rarity = whole(s.rarity, 1, 5), use = whole(s.use, 0, 10), timer = whole(s.timer, 0, 3600) }
        end
    end
    return out
end

-- ---------------------------------------------------------------- that player's row in the game's place
local function listOf(seat)
    local b = type(player) == "table" and player.gameState == 0 and player.coopBrought
    local e = type(b) == "table" and seat and b[tostring(seat)]
    return type(e) == "table" and type(e.skill) == "table" and #e.skill > 0 and e.skill or nil
end
local function nothing() end
local opened -- { p, raw, view }

function bring.open(seat)
    if opened then -- (inside another: his row is there already. Or an error left it there: put back first)
        if opened.p == player and player.skill == opened.view and opened.seat == seat then return nothing end
        if opened.p.skill == opened.view then opened.p.skill = opened.raw end
        opened = nil
    end
    local own = listOf(seat)
    if not own or type(player.skill) ~= "table" then return nothing end
    local view = {}
    for _, s in ipairs(own) do view[#view + 1] = s end
    for _, s in ipairs(player.skill) do view[#view + 1] = s end
    local mine = { p = player, raw = player.skill, view = view, seat = seat }
    opened, player.skill = mine, view
    return function()
        if mine.p.skill == mine.view then mine.p.skill = mine.raw end
        if opened == mine then opened = nil end
    end
end
function bring.with(seat, fn, ...)
    local close = bring.open(seat)
    local results = { pcall(fn, ...) }
    close()
    if not results[1] then error(results[2], 0) end
    return unpack(results, 2)
end
local function mySeat()
    local squad = mod().squad
    return squad and squad.mySeat and squad.mySeat() or net.mySeat
end
function bring.openMine() return bring.open(mySeat()) end

-- ---------------------------------------------------------------- the host: who brings what, and its clocks
local battleOf, lastTime, looked

local function gather(p)
    local campaign = mod().campaign
    local here = {}
    for _, d in ipairs(type(p.deployedTroops) == "table" and p.deployedTroops or {}) do
        if d.playerControlled == 1 and d.coopSeat then here[d.coopSeat] = true end
    end
    for seat = 1, net.MAX_SEATS do
        if here[seat] and net.seats[seat] and not campaign.ownsTheWar(seat) then
            local key, who = tostring(seat), campaign.personIn(seat) or "seat " .. seat
            local e = p.coopBrought[key]
            if not e or e.who ~= who then
                local old -- (back in another seat: what he used stays used)
                for k, o in pairs(p.coopBrought) do if o.who == who then old = k end end
                if old then
                    p.coopBrought[key], p.coopBrought[old] = p.coopBrought[old], e
                else
                    local fr = campaign.friendRosters[seat]
                    local list
                    if seat == 1 then list = campaign.own and bring.clean(bring.marked(campaign.own)) else list = fr and fr.bring end
                    if list then
                        local copy = {}
                        for i, s in ipairs(list) do copy[i] = {} for k, v in pairs(s) do copy[i][k] = v end end
                        p.coopBrought[key] = { who = who, skill = copy }
                    end
                end
            end
        end
    end
end

-- after the game's frame (mnb_coop_main.lua)
function bring.hostUpdate()
    local campaign = mod().campaign
    local p = campaign and campaign.active and player or nil
    local fighting = net.role == "host" and type(p) == "table" and p.gameState == 0 and p.gameType == 0 and type(p.coopMission) == "table"
    if not fighting then
        if type(p) == "table" and p.coopBrought and not (mod().battle and mod().battle.viewing) then p.coopBrought = nil end
        battleOf = nil
        return
    end
    if battleOf ~= p.coopMission then p.coopBrought, battleOf, lastTime, looked = {}, p.coopMission, tonumber(p.missionTime) or 0, nil end
    local now = tonumber(p.missionTime) or 0
    if looked ~= now then
        looked = now
        gather(p)
    end
    local passed = now - lastTime
    lastTime = now
    local g = german()
    for seat, e in pairs(p.coopBrought) do
        if g and g.inGermanCampaign(p) then
            -- (a number, by the doctrine of the one who brought it)
            local s = type(p.gsSeats) == "table" and p.gsSeats[seat] or {}
            g.waits.settle({ gameType = 0, gsCampaign = p.gsCampaign, gsUnit = s.unit or p.gsUnit, gsWar = s.war, rank = p.rank, skill = e.skill })
        elseif passed > 0 and passed < 60 then
            for _, s in ipairs(e.skill) do s.timer = math.max(0, (tonumber(s.timer) or 0) - passed) end
        end
    end
end

-- ---------------------------------------------------------------- his own save
-- Every frame of a battle in a teammate's war, on his window (the host's own too, when he is the guest)
local seen = {} -- slot -> { id, timer, use }
local function onOwn(fn)
    local campaign = mod().campaign
    if campaign then campaign.withProfile(fn) end
end
local function write(p, slot, s)
    local mine = type(p.skill) == "table" and p.skill[slot]
    if not owned(mine) or mine.id ~= s.id then return end
    mine.timer, mine.use, mine.gsWait, mine.gsReady = whole(s.timer, 0, 3600), whole(s.use, 0, 10), nil, nil
    local g = german()
    if g and g.inGermanCampaign(p) then g.waits.settle(p) end
end
function bring.watch()
    local list = listOf(mySeat())
    if not list then
        if net.role == "host" then seen = {} end -- (a watcher's goes in bring.stopView, after the report)
        return
    end
    for _, s in ipairs(list) do
        local slot, timer = tonumber(s.slot) or 0, tonumber(s.timer) or 0
        local was = seen[slot]
        if not was or was.id ~= s.id then
            local campaign = mod().campaign
            local own = campaign and (campaign.own or campaign.profile)
            local mine = type(own) == "table" and type(own.skill) == "table" and own.skill[slot]
            was = { id = s.id, timer = owned(mine) and mine.id == s.id and (tonumber(mine.timer) or 0) + 60 or timer }
        end
        seen[slot] = { id = s.id, timer = timer, use = s.use }
        if timer > was.timer + 1 then onOwn(function(p) write(p, slot, s) end) end
    end
end
-- he stops watching. His own clocks have just been taken down by the whole battle (campaign.coolDown), one used in the middle of it too
function bring.stopView()
    local list = seen
    seen = {}
    if not next(list) then return end
    onOwn(function(p)
        local g = german()
        if g and g.inGermanCampaign(p) then return end -- (numbers: a mission takes them down, not the seconds)
        for slot, s in pairs(list) do write(p, slot, s) end
    end)
end

-- ---------------------------------------------------------------- the Career page
local function page() -- this player's own co-op career on the screen
    local campaign = mod().campaign
    return campaign and campaign.active and not campaign.guest and type(player) == "table" and player.gameState ~= 0
        and menuPage == 2 and (tonumber(rawget(_G, "assessDetail")) or 0) == 0 and type(player.skill) == "table"
end
local function slotAt(x, y)
    for _, b in ipairs(type(buttons) == "table" and buttons or {}) do
        local slot = type(b) == "table" and tonumber(tostring(b.label):match("^menu_skill(%d+)$"))
        if slot and x > b.X and x < b.X + b.width and y > b.Y and y < b.Y + b.height then return slot, b end
    end
end
local function sound(name)
    local s = rawget(_G, name)
    if s and s.clone then pcall(function() s:clone():play() end) end
end

-- a right click on one of his abilities; true: it was ours
function bring.click(x, y, button)
    if button ~= 2 or not page() then return false end
    local slot = slotAt(x, y)
    if not slot or not owned(player.skill[slot]) then return false end
    local ok, why = bring.toggle(player, slot)
    if ok then
        sound("iconGood")
        mod().campaign.save()
    else
        sound("iconBad")
        if why and mod().notice then mod().notice(why) end
    end
    return true
end

local function men(x, y, s) -- (two men side by side, as on German Side's doctrine map: it goes to the team)
    local g = love.graphics
    for _, o in ipairs({ { 3.2, -0.6, 0.8 }, { -2.6, 0, 1 } }) do
        g.setColor(0.03, 0.035, 0.035, 1)
        g.circle("fill", x + o[1] * s, y + (o[2] - 3.4) * s, 3.4 * s * o[3], 16)
        g.arc("fill", x + o[1] * s, y + (o[2] + 5.4) * s, 5.7 * s * o[3], math.pi, 2 * math.pi, 16)
        ui.color(BLUE, o[3] == 1 and 1 or 0.7)
        g.circle("fill", x + o[1] * s, y + (o[2] - 3.4) * s, 2.5 * s * o[3], 16)
        g.arc("fill", x + o[1] * s, y + (o[2] + 5) * s, 4.6 * s * o[3], math.pi, 2 * math.pi, 16)
    end
end

function bring.drawCareer()
    if not page() then return end
    local any = false
    for _, s in ipairs(player.skill) do any = any or owned(s) end
    if not any then return end
    love.graphics.push("all")
    for _, b in ipairs(type(buttons) == "table" and buttons or {}) do
        local slot = type(b) == "table" and tonumber(tostring(b.label):match("^menu_skill(%d+)$"))
        local s = slot and player.skill[slot]
        if owned(s) and s.coopBring then
            ui.color(BLUE)
            love.graphics.setLineWidth(2)
            love.graphics.rectangle("line", b.X, b.Y, b.width, b.height)
            men(b.X + b.width - 12, b.Y + 13, 1.25)
        end
    end
    local mx, my = love.mouse.getPosition()
    local slot = slotAt(mx, my)
    local s = slot and player.skill[slot]
    local words = "In a teammate's war: " .. bring.count(player) .. " of " .. bring.MOST .. " come along"
    if owned(s) then
        words = MENU_ONLY[s.id] and "Can't come along to a teammate's war" or s.coopBring and "Right click: leave it at home"
            or "Right click: bring it to a teammate's war"
    end
    men(916, 463, 1.05)
    ui.line(words, 930, 455, 292, "left", { "small", "tiny" }, BLUE)
    love.graphics.pop()
end

-- ---------------------------------------------------------------- in the battle: a blue ring round his own
function bring.drawBattle()
    local list = listOf(mySeat())
    if not list or player.gameType ~= 0 or rawget(_G, "showFaces") ~= 1 then return end
    local g = rawget(_G, "germanSide")
    local row = type(g) == "table" and type(g.abilityRow) == "function" and tonumber(g.abilityRow()) or 0 -- (its crossed swords beside them)
    love.graphics.push("all")
    love.graphics.setLineWidth(2)
    ui.color(BLUE)
    for i in ipairs(list) do love.graphics.circle("line", 1260 - (1 + row + i) * 50, 690, 22, 32) end
    love.graphics.pop()
end

return bring
