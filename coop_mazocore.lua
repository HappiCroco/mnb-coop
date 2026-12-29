-- =============================================================================
-- CO-OP MAZOCORE (DESIGN.md "Co-op Mazocore"; the owner's answers are there)
-- Game 1.0's Mazocore, one squad on a 400-mile map, with teammates. One shared run, kept on the host's PC in the co-op save
-- (coop_store.lua, part "mazocore"); the host's own Mazocore run is never touched.
--
--   THE SQUAD     Four men a player in the squad's slots, 1 up to player.coopMaz.target (the game's own "6" checks ask
--                 coopSquadMax: qm.toml). player.coopMaz.owners[slot] = whose, by his Steam id, so the run remembers its
--                 players. Whoever isn't here: his men stay, and the host commands them. Somebody new: four recruits.
--   THE ORDERS    The command being aimed (pendingCommand, recruiting, skill 1) is one in the game. Everybody has a bag with
--                 his own; it lies in the game's place while his order runs (maz.as).
--   THE STASH     Commands picked up are everybody's. A recruit goes into one of the slots of whoever clicked him.
--   THE GERMANS   A quarter more for each player past the first, as in the co-op campaign; Take Charge as often a player.
--   THE COPY      The world goes over the network like every battle (coop_battle.lua; the recentring: coop_motion.lua). A
--                 teammate's window draws it with the game's own code and has his own command being aimed.
-- =============================================================================
local net = require("includes/mods/mnb_coop/coop_net")
local store = require("includes/mods/mnb_coop/coop_store")
local campaign = require("includes/mods/mnb_coop/coop_campaign")
local battle = require("includes/mods/mnb_coop/coop_battle")
local squad = require("includes/mods/mnb_coop/coop_squad")

local maz = {
    SHARE = 4,     -- men a player
    MOST = 16,     -- slots at most: three players and one who left
    MEN = 0.25,    -- Germans more for each player past the first
    TITLE = "MAZOCORE",
    bags = {},     -- host: [seat] = the command he is aiming { pending, recruiting, skill, nbr }
    acting = nil,  -- host: whose order runs right now
    mine = {},     -- teammate: my own { recruiting }
}

local function M() return rawget(_G, "Mazocore") end
local function log(...) print("[mnb_coop] mazocore: " .. table.concat({ ... }, " ")) end
local function alive(s) return type(s) == "table" and s.dead ~= 1 and (tonumber(s.health) or 0) > 0 end
local function seatName(k) return net.seats[k] and net.seats[k].name or "Player " .. k end
local function notice(text) if mnbCoop and mnbCoop.notice then pcall(mnbCoop.notice, text) end end

function maz.ready()
    local m = M()
    return type(m) == "table" and type(m.start) == "function" and type(m.click) == "function" and type(m.Stream) == "table"
end

-- a co-op run is in `player`: the host's, or a teammate's copy of it
function maz.active(p)
    p = p or player
    return type(p) == "table" and type(p.mazocore) == "table" and type(p.coopMaz) == "table"
end
function maz.squadMax() return maz.active() and tonumber(player.coopMaz.target) or nil end

-- ---------------------------------------------------------------- whose slot
local function idOf(seat)
    if seat == 1 then return "host" end
    local s = net.seats[seat]
    return s and tostring(s.steamId or s.name) or nil
end
local function seatOf(id)
    if id == "host" then return 1 end
    for seat = 2, net.MAX_SEATS do if net.seats[seat] and idOf(seat) == id then return seat end end
    return nil
end
local function players() return net.role == "host" and math.max(1, net.playerCount()) or 1 end

-- the slots of one player: { slot, ... }
function maz.slotsOf(seat)
    local out, id = {}, nil
    if not maz.active() then return out end
    if battle.viewing then -- (a teammate's copy: by the men themselves, he doesn't know the others' ids)
        for i = 1, player.coopMaz.target do
            local t = player.deployedTroops[i]
            if t and t.coopSeat == seat then out[#out + 1] = i end
        end
        return out
    end
    id = idOf(seat)
    for i = 1, player.coopMaz.target do if player.coopMaz.owners[i] == id then out[#out + 1] = i end end
    return out
end

local function recruit()
    local s = {}
    createAlliedSoldier(s)
    s.perks = { randNbr(21) }
    pcall(assignNextPerk, s)
    s.playerControlled, s.npc, s.health, s.maxHealth = 1, 0, s.health or 100, s.maxHealth or 100
    return s
end

-- man s into slot i, at x, y; whoever stood there (an NPC, a German) goes to the end of the list
local function put(i, s, id, x, y)
    local troops = player.deployedTroops
    if troops[i] ~= nil then troops[#troops + 1] = troops[i] end
    troops[i] = s
    s.x, s.y, s.targetx, s.targety = x, y, x, y
    s.selected, s.shortcut = false, 0
    player.coopMaz.owners[i] = id
    player.coopMaz.target = math.max(player.coopMaz.target, i)
end

-- A fresh run: the game has made its six. Four a player: two of them go home when the host is alone, or more come.
local function deal()
    local p = player
    p.coopMaz = { target = 0, owners = {}, names = {} }
    local seats = {}
    for seat = 1, net.role == "host" and net.MAX_SEATS or 1 do if seat == 1 or net.seats[seat] then seats[#seats + 1] = seat end end
    local want = #seats * maz.SHARE
    for i = 6, want + 1, -1 do table.remove(p.deployedTroops, i) end
    for i = 1, want do
        local id = idOf(seats[math.ceil(i / maz.SHARE)])
        if i > 6 then
            local mate = p.deployedTroops[(i - 1) % 6 + 1]
            local s = recruit()
            s.state, s.rotation = mate.state, mate.rotation
            put(i, s, id, mate.x + randNbr(40) - 20, math.max(40, math.min(680, mate.y + 25 + randNbr(20))))
        else
            p.coopMaz.owners[i] = id
            p.coopMaz.target = i
        end
    end
    log(want .. " men for " .. #seats .. " player(s)")
end

-- somebody who has no slot in this run yet: four recruits, coming up from behind the squad
local function enlist(seat)
    local p, id = player, idOf(seat)
    local rear = math.huge
    for i = 1, p.coopMaz.target do local t = p.deployedTroops[i] if alive(t) then rear = math.min(rear, t.x) end end
    if rear == math.huge then return end
    local n = 0
    for i = 1, maz.MOST do
        local free = i > p.coopMaz.target
        if not free then -- (a full run: the slots of somebody who isn't here and whose man fell)
            local t = p.deployedTroops[i]
            free = p.coopMaz.target + maz.SHARE - n > maz.MOST and not alive(t) and not seatOf(p.coopMaz.owners[i])
        end
        if free and n < maz.SHARE then
            n = n + 1
            local s = recruit()
            local floor = tonumber(p.mazocore.floor) or 0
            put(i, s, id, math.max(floor + 40, rear - 220 - (n % 2) * 40), 150 + n * 90)
            s.targetx = math.max(floor + 60, rear - 40)
        end
    end
    if n == 0 then
        if not p.coopMaz.full then net.announce("There is no room in the squad for " .. seatName(seat) .. " right now") end
        p.coopMaz.full = true
        return
    end
    p.coopMaz.full = nil
    net.announce(n .. " recruits have come up for " .. seatName(seat))
end

-- ---------------------------------------------------------------- one command being aimed, for each player
local function takeBag()
    local p, m = player, player.mazocore
    return { pending = m.pendingCommand, recruiting = m.recruiting, skill = p.skill[1], nbr = playerSkillNbr }
end
local function layBag(b)
    local p, m = player, player.mazocore
    m.pendingCommand, m.recruiting = b.pending, b.recruiting
    p.skill[1] = b.skill or { id = 0, name = "", rarity = 0, use = 0, timer = 0 }
    playerSkillNbr = b.nbr or 0
end

-- Runs fn as that player's: his command in the game's place, and what the game says goes to him.
function maz.as(seat, fn, ...)
    if not maz.active() or seat == 1 or battle.viewing then return fn(...) end
    local own, say = takeBag(), anounceStuff
    layBag(maz.bags[seat] or {})
    maz.acting = seat
    local function tell(text) pcall(mnbCoop.sayTo, seat, text) end -- (by name: see runMove in coop_squad.lua)
    anounceStuff = tell
    local r = { pcall(fn, ...) }
    pcall(M().reconcile, player) -- (used: one less in the stash)
    anounceStuff, maz.acting = say, nil
    local now = takeBag()
    if not maz.bags[seat] or maz.bags[seat].recruiting ~= now.recruiting then
        pcall(net.sendTo, seat, { t = "maz", rec = now.recruiting == true })
    end
    maz.bags[seat] = now
    layBag(own)
    if not r[1] then error(r[2], 0) end
    return unpack(r, 2)
end

local function mySeat() return maz.acting or squad.mySeat() end
local function vacant(seat)
    for _, i in ipairs(maz.slotsOf(seat)) do if not alive(player.deployedTroops[i]) then return i end end
end

-- ---------------------------------------------------------------- a teammate's orders (host)
local queue = {}
function maz.onClientMessage(seat, msg)
    if msg.t ~= "maz" then return false end
    if maz.active() and player.gameState == 0 and #queue < 16 then
        local id = tonumber(msg.id)
        if msg.k == "use" and id and id == math.floor(id) and id >= 1 and id <= 35 or msg.k == "rec" and id or msg.k == "cancel" then
            queue[#queue + 1] = { seat = seat, k = msg.k, id = id }
        end
    end
    return true
end

local function runOrder(o)
    local m = M()
    if o.k == "cancel" then
        squad.dropPrompt(o.seat)
        return maz.as(o.seat, m.cancel, player)
    end
    squad.withPrompt(o.seat, function()
        maz.as(o.seat, function()
            if o.k == "use" then
                m.use(player, o.id)
            else
                local index = convertedId(o.id)
                if not index or index < 1 or not m.recruit(player, index) then
                    anounceStuff("Choose an allied NPC within 300 pixels of your squad. A dead slot is required.")
                end
            end
        end)
    end)
end

-- each man carries whose he is (coop_squad.lua reads it)
local function tag()
    local c = player.coopMaz
    for i = 1, c.target do
        local t = player.deployedTroops[i]
        if type(t) == "table" then t.coopSquad, t.coopSeat = 1, seatOf(c.owners[i]) or 0 end -- (0: the host's to command, squad.ownerOf)
    end
    for i = c.target + 1, #player.deployedTroops do -- (a dead man whose slot was taken)
        local t = player.deployedTroops[i]
        if t.coopSquad == 1 then t.coopSquad, t.coopSeat = nil, nil end
    end
end

-- ---------------------------------------------------------------- every frame, the host
function maz.update()
    local m = M()
    if not maz.ready() then return end
    m.lootRules.takeCharge.chance = 5
    if net.role == "client" or not maz.active() then
        if #queue > 0 then queue = {} end
        if next(maz.bags) then maz.bags = {} end
        return
    end
    m.lootRules.takeCharge.chance = 5 * players()
    if player.gameState ~= 0 then return end
    local c = player.coopMaz
    for seat = 2, net.role == "host" and net.MAX_SEATS or 1 do
        local s = net.seats[seat]
        if s then
            c.names[idOf(seat)] = s.name
            -- (new here: once he looks at the battle)
            if s.where == "battle" and #maz.slotsOf(seat) == 0 and player.landed == 1 then enlist(seat) end
        end
    end
    tag()
    if pause ~= 0 or #queue == 0 then return end
    local list = queue
    queue = {}
    for _, o in ipairs(list) do
        if net.seats[o.seat] then
            local ok, err = pcall(runOrder, o)
            if not ok then log("order: " .. tostring(err)) end
        end
    end
    tag()
end

function maz.onSeatLeft(seat)
    maz.bags[seat] = nil
    if maz.active() and player.gameState == 0 and net.role == "host" then net.announce(seatName(1) .. " commands the men who stay behind") end
end

-- Soldier i to that player: the slot changes hands, for one where a man of his fell (so nobody ends up with more slots)
function maz.give(i, to)
    local c = player.coopMaz
    if i > c.target then return false end
    local from, other = c.owners[i], vacant(to)
    if not other then return false, "no room" end
    c.owners[i], c.owners[other] = idOf(to), from
    return true
end

-- ---------------------------------------------------------------- the run: begun, carried on, left
-- { miles, finished } of the run in the co-op save, or nil
local seen
function maz.saved()
    local stamp = store.stamp()
    if not seen or seen.stamp ~= stamp then
        local p = store.has("mazocore") and store.table("mazocore") or nil
        local m = type(p) == "table" and p.mazocore
        seen = { stamp = stamp, run = type(m) == "table" and { miles = (tonumber(m.distance) or 0) / 10000, finished = m.finished ~= nil } or nil }
    end
    return seen.run
end

-- the lobby's tile (host, or alone): the game's own Mazocore page, on the co-op's run
function maz.open()
    if not maz.ready() then return end
    if campaign.active then campaign.exit() end
    campaign.classic.exit()
    campaign.mazocoreOn = true
    maz.bags = {}
    M().open()
end

-- (the words of that page, qm.toml)
function coopMazForce() return campaign.mazocoreOn and maz.SHARE .. " SOLDIERS EACH" or nil end

-- back in the lobby, with the player's own profile in place
function maz.close()
    campaign.mazocoreOn = false
    maz.bags, seen = {}, nil
    menuPage, mouseOverText = mnbCoop.lobby.getPage(), ""
end

-- (SAVE & RETURN in the pause menu is the game's: its Mazocore page, where CONTINUE goes on with everybody and Back leads to the lobby)

-- ---------------------------------------------------------------- a teammate's window
function maz.onHostMessage(msg)
    if msg.t ~= "maz" then return false end
    maz.mine.recruiting = msg.rec == true
    return true
end

-- every frame while watching, after the host's update is in
function maz.clientFrame(dt)
    if not maz.active() then
        maz.mine.recruiting = nil
        if maz.sounding then
            maz.sounding = nil
            pcall(M().DayNight.releaseAudio)
            pcall(M().Weather.releaseAudio)
        end
        return
    end
    local m = player.mazocore
    m.recruiting, m.pendingCommand = maz.mine.recruiting or nil, nil -- (the host's is his own)
    if type(m.weather) == "table" then -- (rain and snow fall on every screen by themselves)
        maz.rain = ((maz.rain or tonumber(m.weather.visualTime) or 0) + (tonumber(dt) or 0)) % 7200
        m.weather.visualTime = maz.rain
    end
    maz.sounding = true
    battle.localSound = true
    pcall(M().DayNight.mixAudio, player)
    pcall(M().Weather.mixAudio, player)
    battle.localSound = false
end

-- A click on the copy: the game's own code says what it is on, and the host is asked to do it. True if it was Mazocore's.
function maz.clientClick(x, y, button)
    if not maz.active() or player.gameState ~= 0 then return false end
    local m, order = M(), nil
    local use, recruitNow, cancel, say = m.use, m.recruit, m.cancel, anounceStuff
    m.use = function(_, id) order = { k = "use", id = id } return true end
    m.recruit = function(p, index)
        if not m.recruitSlot(p, index) then return false end
        order = { k = "rec", id = p.deployedTroops[index].id }
        return true
    end
    m.cancel = function() order = { k = "cancel" } maz.mine.recruiting = nil end
    local ok, used = pcall(m.click, x, y, button)
    m.use, m.recruit, m.cancel = use, recruitNow, cancel
    if not ok then log("click: " .. tostring(used)) return false end
    if order then net.sendToHost({ t = "maz", k = order.k, id = order.id }) end
    return used == true
end

-- Esc or Backspace while a command is aimed: that is put away, nothing else happens
function maz.clientKey(key)
    if key ~= "escape" and key ~= "backspace" or not maz.active() then return false end
    if not maz.mine.recruiting and (tonumber(mousePrompt) or 0) == 0 then return false end
    maz.mine.recruiting = nil
    mousePrompt = 0
    net.sendToHost({ t = "maz", k = "cancel" })
    return true
end

-- ---------------------------------------------------------------- our side of the game's functions
function maz.install()
    if not maz.ready() then return end
    local m = M()

    -- Start and continue wait for everybody's READY; then the squad is dealt out
    local start = m.start
    function m.start(resume, ...)
        if not campaign.mazocoreOn then return start(resume, ...) end
        local args = { n = select("#", ...), ... }
        if not mnbCoop.lobby.gate(maz.TITLE, function() m.start(resume, unpack(args, 1, args.n)) end) then return end
        maz.starting = not (resume and m.saved and not m.saved.mazocore.finished)
        local fresh = maz.starting
        local r = { pcall(start, resume, ...) }
        maz.starting = nil
        if not r[1] then error(r[2], 0) end
        maz.bags = {}
        if fresh or not player.coopMaz then deal() end
        maz.update()
        ProfileStore.save("saveMazocore.lua", player)
        net.resetReady()
        return unpack(r, 2)
    end

    local leave = m.leave
    function m.leave(...)
        local r = { leave(...) }
        if campaign.mazocoreOn and r[1] ~= false then maz.close() end
        return unpack(r)
    end

    local finish = m.finish
    function m.finish(p, victory, ...)
        local coop, miles = maz.active(p), (tonumber(p.mazocore.distance) or 0) / 10000
        local r = { finish(p, victory, ...) }
        if coop then net.announce(("%s after %.2f miles"):format(victory and "The end of the war! Your squad got there" or "The squad's war is over", miles)) end
        return unpack(r)
    end

    -- Take Charge: a slot of your own, not anybody's
    local use = m.use
    function m.use(p, id, ...)
        if id ~= 29 or not maz.active(p) then return use(p, id, ...) end
        if pause ~= 0 or p.landed ~= 1 or (p.mazocore.commands[29] or 0) <= 0 then return false end
        if not vacant(mySeat()) then
            m.reconcile(p)
            m.cancel(p)
            anounceStuff("Your squad is full. Wounded men still hold their places.")
            return false
        end
        return use(p, id, ...)
    end
    local recruitSlot = m.recruitSlot
    function m.recruitSlot(p, index, ...)
        if not maz.active(p) then return recruitSlot(p, index, ...) end
        if not p.mazocore.recruiting or (p.mazocore.commands[29] or 0) <= 0 then return nil end
        local man = p.deployedTroops[index]
        if not alive(man) or man.health <= 10 or man.faction ~= "allied" or man.playerControlled == 1 then return nil end
        local seat = mySeat()
        local free = vacant(seat)
        if not free then return nil end
        local own = false
        for _, i in ipairs(maz.slotsOf(seat)) do own = own or alive(p.deployedTroops[i]) end
        for i = 1, p.coopMaz.target do -- (nobody of yours left standing: near anybody's will do)
            local t = p.deployedTroops[i]
            if alive(t) and (not own or t.coopSeat == seat or t.coopSeat == 0 and seat == 1) and (t.x - man.x) ^ 2 + (t.y - man.y) ^ 2 <= 300 ^ 2 then return free end
        end
        return nil
    end

    -- more Germans, and somebody to recruit for every player
    local S, C = m.Stream, m.Conditions
    local chunk = S.chunk
    function S.chunk(p, left, ...)
        if not maz.active(p) or players() < 2 then return chunk(p, left, ...) end
        local first = #p.deployedTroops + 1
        local r = { true, chunk(p, left, ...) }
        -- (out of what the game has just put there: it stops at 65 Germans alive, whoever is playing)
        local n = 0
        for i = first, #p.deployedTroops do if p.deployedTroops[i].faction == "axis" then n = n + 1 end end
        local more = math.floor(n * maz.MEN * (players() - 1) + love.math.random())
        local sector = S.sector((p.mazocore.offset or 0) + left)
        local q = more > 0 and C.profile(p, sector)
        for _ = 1, more do
            spawnAxisTroops(left + 350 + randNbr(S.chunkSize - 600), 80 + randNbr(560), "")
            C.enemy(p, p.deployedTroops[#p.deployedTroops], q, sector)
        end
        if math.floor(((p.mazocore.offset or 0) + left) / S.chunkSize) % 4 == 0 then
            for _ = 2, players() do
                createGI(left + 500 + randNbr(500), 150 + randNbr(420), "")
                local man = p.deployedTroops[#p.deployedTroops]
                man.mazocoreWaiting, man.patrolTimer, man.seeksCover = true, 60, 1
            end
        end
        return unpack(r, 2)
    end
    local enemies = resetEnemies
    function resetEnemies(...)
        if not maz.starting then return enemies(...) end
        local add = math.floor(30 * maz.MEN * (players() - 1) + 0.5)
        player.bcModAxisTroopBonus = (tonumber(player.bcModAxisTroopBonus) or 0) + add
        local r = { pcall(enemies, ...) }
        player.bcModAxisTroopBonus = player.bcModAxisTroopBonus - add
        if not r[1] then error(r[2], 0) end
        return unpack(r, 2)
    end
end

return maz
