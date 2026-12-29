-- =============================================================================
-- MUD AND BLOOD CO-OP (step 2: watching the host's battle)
-- Up to 4 players. The host runs the real battle; the others see it live and
-- command their own soldiers (steps 2-3). Design: DESIGN.md in this folder.
--
-- This file wires the parts into the game:
--   coop_codec   safe data encoding (never runs received data as code)
--   coop_net     enet connection + lobby session
--   coop_profile Steam name/avatar, face, showcase, co-op settings file
--   coop_lobby   the Multiplayer page on the main menu
--   coop_score   the team panel (kills, men, TP, ping): L, and beside the pause menus
--   coop_letters the campaign's letters home, whole on a teammate's memorial and readable on the report
--   coop_hud     network stats panel (ping, up/down rates), option or Ctrl+F8
--   coop_campaign the co-op campaign: the game's campaign on its own save files
--   coop_settings the host's mod settings on teammates' windows during its battle
--   coop_store   those saves, in the one file QuarterMaster keeps with each save slot
--   coop_operations the campaign's sectors, difficulties and progress
--   coop_map     the campaign map, drawn
--   coop_ui      the co-op screens' look: header, tabs, buttons
--   coop_frontline each German goes by the squad nearest to him
--   coop_landing Omaha's two side boats are the teammates'
--   coop_battle  battle sync: the host's battle mirrored to clients (they watch)
--   coop_motion  everyone's positions in packets of their own, and orders seen at once
--   coop_squad   who owns which soldier: keys, rings, face frames, teammates' move orders
-- =============================================================================
local net = require("includes/mods/mnb_coop/coop_net")
local profile = require("includes/mods/mnb_coop/coop_profile")
local lobby = require("includes/mods/mnb_coop/coop_lobby")
local hud = require("includes/mods/mnb_coop/coop_hud")
local campaign = require("includes/mods/mnb_coop/coop_campaign")
local battle = require("includes/mods/mnb_coop/coop_battle")
local squad = require("includes/mods/mnb_coop/coop_squad")
local bring = require("includes/mods/mnb_coop/coop_bring") -- command abilities a player takes into a teammate's war
local defense = require("includes/mods/mnb_coop/coop_defense")
local wallet = require("includes/mods/mnb_coop/coop_wallet")
local score = require("includes/mods/mnb_coop/coop_score") -- the team panel: L, and beside the pause menus
local letters = require("includes/mods/mnb_coop/coop_letters") -- the campaign's letters home
local qmInput = require("includes/mods/mnb_coop/coop_qminput")
require("includes/mods/mnb_coop/coop_qmmenu") -- QuarterMaster's mod settings pages on game 1.0
local ribbons = require("includes/mods/mnb_coop/coop_ribbons")
local steam = require("includes/mods/mnb_coop/coop_steam")
local cheats = require("includes/mods/mnb_coop/coop_cheats") -- F6 test panel (option testCheats)

local modSettingsSync = require("includes/mods/mnb_coop/coop_settings") -- the host's mod settings in its battle
local ops = require("includes/mods/mnb_coop/coop_operations") -- the campaign's sectors and difficulties
local frontline = require("includes/mods/mnb_coop/coop_frontline") -- the Germans' front line, per squad
local comms = require("includes/mods/mnb_coop/coop_comms") -- pings, callout wheels, chat
local guard = require("includes/mods/mnb_coop/coop_guard") -- players can't hurt each other's soldiers
guard.install(squad)
local landing = require("includes/mods/mnb_coop/coop_landing") -- Omaha: the teammates in the game's two side boats
do
    local ok, err = pcall(landing.install)
    if not ok then print("[mnb_coop] Omaha's side boats: " .. tostring(err)) end
end
local recon = require("includes/mods/mnb_coop/coop_recon") -- co-op in cheeki's Recon, when that mod is on
local mazocore = require("includes/mods/mnb_coop/coop_mazocore") -- co-op Mazocore: one shared run
local gate = require("includes/mods/mnb_coop/coop_gate") -- the start screen: single player or multiplayer
gate.install()

net.cleanOp, net.cleanCard = ops.cleanBrief, campaign.cleanCard
net.sideMod = campaign.sideMod

mnbCoop = { settings = modSettingsSync, ops = ops, frontline = frontline, net = net, profile = profile, lobby = lobby, hud = hud, campaign = campaign, battle = battle,
    squad = squad, bring = bring, defense = defense, ribbons = ribbons, wallet = wallet, score = score, steam = steam, comms = comms, guard = guard, landing = landing, gate = gate, recon = recon, mazocore = mazocore, version = net.VERSION }
do
    local ok, err = pcall(mazocore.install)
    if not ok then print("[mnb_coop] mazocore: " .. tostring(err)) end
end

-- Steam's Join Game, invites and connections (coop_steam.lua). The game starts Steam in
-- love.load (main.lua:29), which runs after this file: so ours starts on the first frame.
lobby.steam = steam
net.steam = steam -- hosting and joining through Steam's relays ("steam:<id>")
local steamTried = false
local function startSteam()
    steamTried = true
    local ok, err = pcall(steam.init)
    if not ok then print("[mnb_coop] steam: " .. tostring(err)) end
    if not steam.ok then print("[mnb_coop] steam join off: " .. tostring(steam.why)) end
end

-- A Steam join (invite accepted, Join Game, or the game started by Steam for one): taken
-- once this machine is in the menus and not connected. Returns true when it is dealt with.
local function steamJoinNow(address)
    if battle.viewing or type(player) ~= "table" or player.gameState == 0 then return false end
    if net.role ~= "offline" then
        if net.role == "client" and lobby.address == address then return true end -- already there
        mnbCoop.notice("Steam join: leave this lobby first, then accept again")
        return true
    end
    if menuPage ~= 1 and menuPage ~= lobby.getPage() and menuPage ~= gate.getPage() then return false end -- (intro, other screens: wait)
    profile.loadSettings()
    lobby.address = address
    lobby.preview = nil
    menuPage = lobby.getPage()
    mouseOverText = ""
    if net.join(address) then
        profile.settings.lastAddress = address
        profile.saveSettings()
    end
    return true
end

-- Co-op ribbons (coop_ribbons.lua, ids 201+): pictures, names and texts become game globals,
-- and checkRibCondition hands our ids to the registry
ribbons.install()

-- Wave pace (qm.toml patch on the wave timer, urb_engine.lua:6084): the next wave comes at
-- 60 + the living Germans / this. The defense twins every wave, so twice as many Germans
-- stand around and waves (and their TP) would come slower than in the original; 1 elsewhere.
coopWavePace = defense.wavePace

-- Co-op Classic, defense layout (coop_defense.lua): the game's Classic set-up, wave
-- maker and German direction helpers, each wrapped; they only differ in a defense battle.
spawnMNB2Wave = defense.wrapWave(spawnMNB2Wave)
-- special waves (mnb2.lua:738-793): one side per wave, never doubled
for _, name in ipairs({ "mnb2CreateJagers", "mnb2CreateFJ", "mnb2CreateSS", "mnb2CreateWerBossWave", "mnb2CreateSpecialWeaponBossWave",
    "mnb2CreateGoliathBossWave", "mnb2CreatePanzerBossWave", "mnb2CreateSniperBossWave", "mnb2CreateAirDropBossWave",
    "mnb2CreateVolksBossWave", "mnb2CreateGrenadierBossWave", "mnb2CreateLuftBossWave", "mnb2CreateV1BossWave",
    "mnb2CreateFeldBossWave", "spawnCombinedForce" }) do -- (crowd control's Combined Force too, mnb2.lua:643)
    if type(rawget(_G, name)) == "function" then _G[name] = defense.wrapSpecial(_G[name]) end
end
moveForward = defense.wrapMoveForward(moveForward)
axisRetreat = defense.wrapRetreat(axisRetreat)
axisInFront = defense.wrapInFront(axisInFront)
axisAdvance = defense.wrapAdvance(axisAdvance)
alliedRetreat = defense.wrapAlliedRetreat(alliedRetreat) -- our shaken soldiers fall back to the radar, not left
-- German vehicles from both sides: each side's own German front, a left one's AI mirrored
-- (the vehicle AIs vehicleUpdate calls one vehicle at a time, ai.lua:4150-4182)
for _, name in ipairs({ "tankAI", "truckAI", "benzAI", "pumaAI", "bikeAI", "sdkfz2AI", "horseCartAI",
    "pak36AI", "stationaryAI" }) do
    if type(rawget(_G, name)) == "function" then _G[name] = defense.wrapVehicleAI(_G[name]) end
end
-- Several squads on the field: each German goes by the squad nearest to him, and downed
-- soldiers don't hold the front line (coop_frontline.lua)
alliedFrontLine = frontline.wrapFront(alliedFrontLine)
alliedFrontLine2 = frontline.wrapFront2(alliedFrontLine2)
for _, name in ipairs(frontline.AI) do
    if type(rawget(_G, name)) == "function" then _G[name] = frontline.wrapAI(_G[name]) end
end
-- ...and their driving rules (qm.toml patches in vehicleUpdate ask these)
coopVehicleBacks, coopVehicleBackSign, coopVehicleBackRot = defense.vehicleBacks, defense.vehicleBackSign, defense.vehicleBackRot
fjDrop = defense.wrapFjDrop(fjDrop)                         -- German paratroopers: both fronts
germanArtyPrefire = defense.wrapFrontStrike(germanArtyPrefire) -- front-line artillery: alternate fronts
preAirBurst = defense.wrapFrontStrike(preAirBurst)
-- the ready room's settings for a Classic battle: the map picked, and the difficulty's Germans
if type(rawget(_G, "createMNB2Map")) == "function" then createMNB2Map = defense.wrapMap(createMNB2Map) end
if type(rawget(_G, "spawnAxisTroops")) == "function" then spawnAxisTroops = defense.wrapSpawn(spawnAxisTroops) end
net.cleanClassic = defense.cleanPick
local coopPreMNB2 = preMNB2Admin
function preMNB2Admin(...)
    -- a new field, or a battle under way being loaded (mnb2.lua:7, 262)
    local fresh = not (type(player) == "table" and player.ui_gameStarted ~= 0 and player.ui_gameStarted ~= nil)
    -- a Classic battle, new (the deploy buttons, urb_engine.lua:8824-8914) or carried on
    -- (urb_engine.lua:40033), waits for every teammate's READY: the ready room opens and replays
    -- this call on START (the buttons set mnb2SubGame first, so the replay starts the same mode)
    local args = { n = select("#", ...), ... }
    -- (a new one with settings to pick always goes there, alone too; one carried on shows its own)
    local settings = defense.settable() and (fresh and "pick" or type(player.coopClassic) == "table" and defense.cleanPick(player.coopClassic)) or nil
    if not lobby.gate("CO-OP CLASSIC", function() preMNB2Admin(unpack(args, 1, args.n)) end, settings) then return end
    defense.begin(fresh)
    local result = coopPreMNB2(...)
    local ok, err = pcall(defense.afterSetup, fresh)
    if not ok then print("[mnb_coop] defense setup: " .. tostring(err)) end
    if type(player) == "table" and player.gameState == 0 then net.resetReady() end
    return result
end

-- A teammate who comes into a campaign battle with his co-op save closed opens it first: JOIN THE
-- FIGHT needs his roster (lobby.joinShown). That is everyone who joins straight into a battle, from
-- the lobby or a Steam join, like a player back after a crash (owner, 2026-12-21: no prompt on rejoin).
battle.beforeView = function(msg)
    if net.role ~= "client" or campaign.active or campaign.classic.active then return end
    local s = type(msg) == "table" and msg.s
    if type(s) == "table" and s.gameType == 0 and not s.mazocore then -- (a Mazocore run needs no save of his)
        local ok, why = campaign.enter()
        if not ok then print("[mnb_coop] joining the battle: your co-op save doesn't open (" .. tostring(why) .. ")") end
    end
end
-- a client that stops watching lands back in the lobby
battle.onStartView = modSettingsSync.battleStarts
battle.onFought = campaign.coolDown
battle.onStopView = function(why)
    local oks, errs = pcall(modSettingsSync.restore) -- this player's own mod settings again
    if not oks then print("[mnb_coop] mod settings: " .. tostring(errs)) end
    wallet.clientReset()
    local okb, errb = pcall(bring.stopView)
    if not okb then print("[mnb_coop] abilities taken along: " .. tostring(errb)) end
    score.reset()
    menuPage = lobby.page
    net.status = "Back in the lobby: " .. tostring(why)
    recon.onStopView() -- (a patrol that is over: its report, on Recon's table)
end

-- ---------------------------------------------------------------- network hooks
-- host: teammates' orders (coop_squad) and rosters (coop_campaign)
net.onClientMessage = function(seat, msg)
    return comms.onClientMessage(seat, msg) or battle.onClientMessage(seat, msg) or squad.onClientMessage(seat, msg) or wallet.onClientMessage(seat, msg)
        or campaign.onClientMessage(seat, msg) or lobby.onClientMessage(seat, msg) or recon.onClientMessage(seat, msg)
        or mazocore.onClientMessage(seat, msg)
end
-- client: mission results go to the co-op save, the rest is the battle view
local battleHostMessage = net.onHostMessage
net.onHostMessage = function(msg)
    if mazocore.onHostMessage(msg) then return end -- Take Charge is mine to aim, or not any more
    if campaign.onHostMessage(msg) then return end -- my soldiers, my map, my career
    if msg.t == "note" then return mnbCoop.notice((tostring(msg.text):gsub("%c", " "):sub(1, 200))) end -- why my pick can't start
    if msg.t == "prompt" then return squad.onPrompt(msg) end -- my armed skill/item (aiming cursor)
    if msg.t == "ui" then return squad.onUi(msg) end         -- my HUD menu page after a button
    if msg.t == "say" then return mnbCoop.onSay(msg) end     -- words of the battle for me alone, or where my window should look
    if msg.t == "wallet" then return wallet.onHostMessage(msg) end -- my own TP (Classic wallets)
    if msg.t == "score" then return score.onHostMessage(msg) end -- the team panel's rows
    if msg.t == "settings" then return modSettingsSync.onHostMessage(msg) end -- the host's mod settings
    if msg.t == "comm" then return comms.onHostMessage(msg) end -- a teammate's ping, callout or chat line
    return battleHostMessage(msg)
end
net.onWelcome = function() campaign.sendRoster() end -- my top soldiers to the host
net.onSystem = comms.system -- who joined or left, which mods are missing: in the chat
-- a teammate back in the lobby while the battle goes on (Recon says it itself, with whose men they are now)
net.onSeatWhere = function(seat, from, to)
    if from == "battle" and to ~= "battle" and battle.hostActive and player.gameState == 0 and not recon.on then
        net.announce(net.seats[seat].name .. " left the battle")
    end
end
net.onSeatLeft = function(seat)
    pcall(recon.onSeatLeft, seat)
    pcall(mazocore.onSeatLeft, seat)
    squad.forgetSeat(seat)
    modSettingsSync.forgetSeat(seat)
    wallet.forgetSeat(seat)
    score.forgetSeat(seat)
    campaign.onSeatLeft(seat)
end
local battleReset = net.onReset
net.onReset = function()
    battleReset()
    pcall(modSettingsSync.reset)
    pcall(comms.reset)
    campaign.friendRosters = {}
end

-- ---------------------------------------------------------------- pop-ups
-- Errors should show on screen, not only in the log. Two kinds:
--   notice: a co-op message (a refusal, "New war: ...") - 4 s
--   error:  something of ours failed (a Lua error caught by a pcall) - 10 s, with a count
-- Errors are caught where they're printed: every caught error of ours is printed as
-- "[mnb_coop] <what>: <file>:<line>: <message>", so the print hook below picks those
-- up (and nothing else), without touching each of the ~30 places.
local toasts = {}
mnbCoop.toasts = toasts
local TOAST_TIME = { notice = 4, error = 10 }

-- refresh = true: still happening (every frame): keep it up without counting
function mnbCoop.toast(kind, text, refresh)
    text = tostring(text):gsub("%s+", " ")
    if #text > 150 then text = text:sub(1, 147) .. "..." end
    local now = love.timer.getTime()
    for _, t in ipairs(toasts) do
        if t.text == text and t.kind == kind then
            t.at = now
            if not refresh then t.count = t.count + 1 end -- the same one again: a count
            return
        end
    end
    table.insert(toasts, 1, { kind = kind, text = text, at = now, count = 1 })
    while #toasts > 4 do table.remove(toasts) end
end

do
    local realPrint = print
    print = function(...)
        realPrint(...)
        local first = select(1, ...)
        if type(first) == "string" then
            local what, msg = first:match("^%[mnb_coop%] ([^:]+): (.-%.lua:%d+:.*)$")
            if what then pcall(mnbCoop.toast, "error", what .. ": " .. (msg:match("^[^\n]*") or msg)) end
        end
    end
end

local heldAt -- since when they wait for a letter home to be read (they lay over its date)
function mnbCoop.drawToasts()
    local now = love.timer.getTime()
    if letters.reading() then
        heldAt = heldAt or now
        return
    elseif heldAt then
        for _, t in ipairs(toasts) do t.at = math.min(now, t.at + now - heldAt) end
        heldAt = nil
    end
    for i = #toasts, 1, -1 do
        if now - toasts[i].at > TOAST_TIME[toasts[i].kind] then table.remove(toasts, i) end
    end
    if #toasts == 0 then return end
    local g = love.graphics
    g.push("all")
    g.origin()
    local font = nonoFont or g.getFont()
    g.setFont(font)
    local w, x, y = 460, g.getWidth() - 470, 60
    for _, t in ipairs(toasts) do
        local head = t.kind == "error" and ("CO-OP ERROR" .. (t.count > 1 and (" (x" .. t.count .. ")") or "")) or "CO-OP"
        local body = t.text .. (t.kind == "error" and "\nDetails: Mods/qm/log/latest.log" or "")
        local _, lines = font:getWrap(body, w - 20)
        local h = font:getHeight() * (#lines + 1) + 16
        local fade = math.min(1, (TOAST_TIME[t.kind] - (now - t.at)) / 0.5)
        g.setColor(0.08, 0.05, 0.05, 0.85 * fade)
        g.rectangle("fill", x, y, w, h, 4)
        if t.kind == "error" then g.setColor(0.85, 0.25, 0.2, fade) else g.setColor(0.85, 0.7, 0.3, fade) end
        g.rectangle("line", x, y, w, h, 4)
        g.print(head, x + 10, y + 6)
        g.setColor(0.92, 0.9, 0.86, fade)
        g.printf(body, x + 10, y + 6 + font:getHeight(), w - 20, "left")
        y = y + h + 8
    end
    g.pop()
end

-- a short message on the co-op banner (lobby.draw), and as a pop-up
function mnbCoop.notice(text)
    mnbCoop.noticeText, mnbCoop.noticeAt = text, love.timer.getTime()
    pcall(mnbCoop.toast, "notice", text)
    pcall(function() poop:clone():play() end)
end

-- Host, for other mods (German Side's doctrine): the battle's own words on one teammate's window, and where it should look.
function mnbCoop.sayTo(seat, text) pcall(net.sendTo, seat, { t = "say", text = tostring(text):sub(1, 200) }) end
function mnbCoop.lookSeat(seat, x) pcall(net.sendTo, seat, { t = "say", look = x }) end
function mnbCoop.onSay(msg)
    if type(player) ~= "table" or player.gameState ~= 0 then return end
    if type(msg.text) == "string" then pcall(anounceStuff, (msg.text:gsub("%c", " "):sub(1, 200)), "coopSay") end -- (the newest in place of the one before)
    local x = squad.coord(msg.look)
    if x then player.screenx, player.masterScreenx = math.max(0, x), math.max(0, x) end
end

-- called from the patched buttonUpdateMenu / drawState1 (see qm.toml)
function mnbCoop.registerMenuButtons()
    local okc, errc = pcall(campaign.update) -- back on the main menu = leave the co-op campaign
    if not okc then print("[mnb_coop] campaign: " .. tostring(errc)) end
    pcall(campaign.registerButtons) -- squad page switch
    local ok, err = pcall(lobby.registerButtons)
    if not ok then print("[mnb_coop] menu buttons: " .. tostring(err)) end
    local okg, errg = pcall(gate.registerButtons)
    if not okg then print("[mnb_coop] start screen buttons: " .. tostring(errg)) end
end

function mnbCoop.drawMenu()
    local ok, err = pcall(lobby.draw)
    if not ok then print("[mnb_coop] menu draw: " .. tostring(err)) end
    gate.draw()
    local okt, errt = pcall(campaign.drawSquadTags) -- GOING / HOME on the co-op Squad screen
    if not okt then print("[mnb_coop] squad tags: " .. tostring(errt)) end
    local okp, errp = pcall(campaign.drawSquadPage) -- SOLDIERS 7-n, with a squad above six
    if not okp then print("[mnb_coop] squad page: " .. tostring(errp)) end
    love.graphics.setColor(1, 1, 1, 1)
end

-- Game 1.0's main menu and its panels (Squad, Career, Options) are drawn by MainMenu.draw, and
-- drawState1 returns before the place where qm.toml calls drawMenu (drawFiles.lua: "if
-- MainMenu.active() then return MainMenu.draw() end"): drawn after it instead.
if type(MainMenu) == "table" and type(MainMenu.draw) == "function" then
    local coopMainMenuDraw = MainMenu.draw
    function MainMenu.draw(...)
        local r = { coopMainMenuDraw(...) }
        mnbCoop.drawMenu()
        return unpack(r)
    end
end
-- While co-op is open the game's main menu shows the co-op profile. Mazocore keeps one run of its
-- own (saveMazocore.lua) that co-op doesn't stand in for, and Trench shares Classic's save: both
-- stay closed until you leave co-op (Back in the Multiplayer lobby).
if type(MainMenu) == "table" and type(MainMenu.activate) == "function" then
    local coopMainMenuActivate = MainMenu.activate
    local CLOSED = { menu_mazocore = "Mazocore", menu_trench = "Trench" }
    function MainMenu.activate(id, ...)
        if id == "menu_mazocore" and net.role == "host" and net.playerCount() > 1 then -- (his own run is his alone)
            mnbCoop.notice("With teammates it starts from MAZOCORE in the Multiplayer lobby")
            return
        end
        if CLOSED[id] and (campaign.active or campaign.classic.active) then
            mnbCoop.notice(CLOSED[id] .. " isn't played in co-op: leave the Multiplayer lobby first")
            return
        end
        -- our own buttons on the game's panels (the tabs, the squad's other page, AT START): the panels
        -- only know theirs
        if type(id) == "string" and id:match("^coop") and type(rawget(_G, id .. "Button")) == "function" then
            local from = menuPage
            _G[id .. "Button"]()
            if menuPage ~= from then
                buttons = {}
                changeName = 0 -- (a soldier's name being typed stays as it was)
            end
            return
        end
        return coopMainMenuActivate(id, ...)
    end
end

-- two copies on one PC: the windows share the screen (coop_window.lua)
local window = require("includes/mods/mnb_coop/coop_window")

-- Other mods' looks-only work on a teammate's window (2026-12-14, for German Side): while
-- watching, this machine's game update (and every mod's update behind it) doesn't run, so a
-- mod that builds pictures or names there lists a function in the global extension table:
--   mnbCoopExtensions.watchFrame = { function(dt) ... end }
-- called every frame while watching, after the host's updates are applied. Looks only: the
-- battle is the host's.
local function runWatchExtensions(dt)
    local ext = rawget(_G, "mnbCoopExtensions")
    local list = type(ext) == "table" and ext.watchFrame
    if type(list) ~= "table" then return end
    for _, fn in ipairs(list) do
        if type(fn) == "function" then
            local ok, err = pcall(fn, dt)
            if not ok then print("[mnb_coop] a mod's teammate frame: " .. tostring(err)) end
        end
    end
end

-- ---------------------------------------------------------------- love hooks
-- ---- Test: find freezes (option hangHunt; 2026-12-20: the game stopped responding while watching
-- and on every join after, with nothing in the log). On: LuaJIT's compiler is off (compiled code
-- never calls a hook) and a hook looks at the clock every 200 000 steps of Lua. A frame that has run
-- 4 s prints where it is (and again at 9 s, 14 s). Nothing printed in a freeze: it is stuck outside
-- Lua (the graphics driver, Steam), which is worth knowing too.
local hunt = { on = false, start = os.clock(), told = 0, next = 4 }
local function huntHook()
    local spent = os.clock() - hunt.start
    if spent >= hunt.next and hunt.told < 3 then
        hunt.told, hunt.next = hunt.told + 1, spent + 5
        print(string.format("[mnb_coop] FREEZE: one frame has run %.0f s, it is here:%s", spent, debug.traceback("", 2)))
        pcall(io.stdout.flush, io.stdout)
    end
end
local function huntFrame()
    local want = net.isOn("hangHunt", false)
    if want ~= hunt.on then
        hunt.on = want
        if want then
            if jit then jit.off(); jit.flush() end
            debug.sethook(huntHook, "", 200000)
            print("[mnb_coop] freeze finder on (the game runs a little slower)")
        else
            debug.sethook()
            if jit then jit.on() end
            print("[mnb_coop] freeze finder off")
        end
    end
    hunt.start, hunt.told, hunt.next = os.clock(), 0, 4
end

-- On the way to Omaha the game asks for the difficulty (training or war) and the map cycle (shuffle or
-- in order), and the boats wait for the answers. In co-op both are settled: the difficulty in the
-- ready room, the map by the sector (shuffled, it would be somewhere else). War and in order. So from
-- the title card straight to "Troops ready?", with the game's brief, the host's: answered in their turn
-- they still took 16 seconds of waiting (steps -1 to -6; owner, 2026-12-24: "speed up the intro").
local function answerLanding()
    if player.gainz ~= 1 or player.landed ~= 0 or player.gameType == 1 then return end
    local step = tonumber(player.beachFade)
    if not step or step > -1 or step < -6 then return end
    local due = player.delayedAction
    for i = type(due) == "table" and #due or 0, 1, -1 do -- (the steps the game has on its clock)
        if type(due[i]) == "table" and due[i].action == "introProgress" then table.remove(due, i) end
    end
    player.learning, player.learningDays, player.shuffleMaps = 0, 0, 0
    player.beachFade = -7
end

local okFeedback, feedback = pcall(require, "includes/tacticalFeedback")
if not okFeedback or type(feedback) ~= "table" or type(feedback.update) ~= "function" then feedback = nil end

local coopUpdate = love.update
function love.update(dt, ...)
    pcall(huntFrame)
    net.update()
    pcall(lobby.updateRoom) -- teammates follow the host into and out of the ready room
    if not steamTried then startSteam() end
    if steam.ok then
        -- Join Game on the host while a seat is free; a join that came in, once the menus can take it
        local okst, errst = pcall(steam.update, net.role == "host" and lobby.inviteAddress() or nil,
            net.playerCount() < net.MAX_SEATS, steamJoinNow)
        if not okst then print("[mnb_coop] steam: " .. tostring(errst)) end
        -- OPEN GAMES: our lobby on Steam's list while hosting; the list while it shows
        local okg, errg = pcall(function() steam.updateGames(lobby.listCard(), lobby.browsing()) end)
        if not okg then print("[mnb_coop] open games: " .. tostring(errg)) end
    end
    local okq, errq = pcall(gate.update) -- after a waiting Steam join, which goes straight to its lobby
    if not okq then print("[mnb_coop] start screen: " .. tostring(errq)) end
    local okm, errm = pcall(modSettingsSync.hostUpdate) -- host: my mod settings to the teammates
    if not okm then print("[mnb_coop] mod settings: " .. tostring(errm)) end
    pcall(lobby.updatePresence) -- where I am, for the others' lobby cards
    pcall(lobby.updateJoin) -- the pre-join screen forgets a battle that is over
    local okw, errw = pcall(window.update)
    if not okw then print("[mnb_coop] window: " .. tostring(errw)) end
    local okr, errr = pcall(recon.update)
    if not okr then print("[mnb_coop] recon: " .. tostring(errr)) end
    local okz, errz = pcall(mazocore.update) -- (the host's run: whose man is whose, newcomers, teammates' commands)
    if not okz then print("[mnb_coop] mazocore: " .. tostring(errz)) end
    if battle.viewing then
        pcall(recon.beforeView)
        pcall(defense.aliasSprites) -- the defense radar's pictures
        -- watching: the host runs the battle, this machine only animates the mirror
        local held = comms.holdCamera() -- (typing in the chat: A and D don't scroll the field)
        local ok, err = pcall(battle.clientUpdate, dt)
        comms.releaseCamera(held)
        if not ok then print("[mnb_coop] watching: " .. tostring(err)) end
        if not battle.viewing then return end -- (the battle ended in this very frame)
        local oka, erra = pcall(recon.afterView, dt)
        if not oka then print("[mnb_coop] recon: " .. tostring(erra)) end
        local okc, errc = pcall(mazocore.clientFrame, dt)
        if not okc then print("[mnb_coop] mazocore here: " .. tostring(errc)) end
        runWatchExtensions(dt) -- other mods' looks (their pictures, names)
        pcall(wallet.clientApply) -- my own TP in the mirror, not the host's
        local okb, errb = pcall(bring.watch) -- one of my own abilities used: on my save at once
        if not okb then print("[mnb_coop] abilities taken along: " .. tostring(errb)) end
        if not battle.inDebrief() then
            pcall(squad.clientHud)   -- the game's HUD buttons, from this window's camera and menu page
        end
        pcall(squad.clientHover) -- the game's soldier card and tooltips on mouse-over (and the mission report's)
        -- 1.0's status line of the soldier under the mouse in the tactical view (F9): the game does it in
        -- its battle update (sessionServices.lua), which doesn't run here
        if feedback then pcall(feedback.update, player, dt) end
        return
    end
    if campaign.active then
        campaign.track() -- the game may have reloaded `player` from the (co-op) save
        pcall(campaign.retag)
    end
    if net.role == "host" then
        local oko, erro = pcall(squad.hostRunOrders) -- teammates' orders, before the game's frame
        if not oko then print("[mnb_coop] orders: " .. tostring(erro)) end
    end
    local okd, errd = pcall(defense.update) -- co-op defense: sides, and the radar
    if not okd then print("[mnb_coop] defense: " .. tostring(errd)) end
    local okw2, errw2 = pcall(wallet.hostUpdate) -- (first frame of a battle: the wallets start here)
    if not okw2 then print("[mnb_coop] wallets: " .. tostring(errw2)) end
    local held = comms.holdCamera() -- (typing in the chat: A and D don't scroll the field)
    local result = coopUpdate(dt, ...)
    comms.releaseCamera(held)
    if campaign.active then
        if type(player) == "table" and player.gameState == 0 then
            local okk, errk = pcall(campaign.watchCasualties) -- who fell this frame: final, and his player is told
            if not okk then print("[mnb_coop] casualties: " .. tostring(errk)) end
            answerLanding()
        end
        local okl, errl = pcall(campaign.updateLeavers) -- a leaver's soldiers walk off; newcomers come in
        if not okl then print("[mnb_coop] leavers: " .. tostring(errl)) end
    end
    local okb, errb = pcall(function() bring.hostUpdate() bring.watch() end)
    if not okb then print("[mnb_coop] abilities taken along: " .. tostring(errb)) end
    if net.role == "host" then
        local oks, errs = pcall(score.hostUpdate)
        if not oks then print("[mnb_coop] team panel: " .. tostring(errs)) end
        local ok, err = pcall(battle.hostUpdate, dt)
        if not ok then print("[mnb_coop] battle sync: " .. tostring(err)) end
    end
    return result
end

-- Co-op campaign squad: share the 6 soldiers out between the players before a mission starts, and
-- place soldiers 7+ once the game has set the mission up.
local coopGo = menu_goButton
function menu_goButton(...)
    -- a teammate connected to a host doesn't start battles of their own
    if net.role == "client" then
        mnbCoop.notice("Only the host starts missions")
        return
    end
    -- the host waits for every teammate's READY (the ready room, replaying GO on START);
    -- a mission that starts uses it up
    local args = { n = select("#", ...), ... }
    if not lobby.gate("CO-OP CAMPAIGN", function() menu_goButton(unpack(args, 1, args.n)) end) then return end
    if campaign.active then
        -- a battle under way is carried on with the squad that is in it; a new one gets everyone's
        campaign.resuming = campaign.underWay() or nil
        local ok, err = pcall(campaign.resuming and campaign.reseat or campaign.arrangeSquad)
        if not ok then print("[mnb_coop] squad: " .. tostring(err)) end
    end
    local r = { coopGo(...) }
    if campaign.active and not campaign.resuming and type(player) == "table" and player.gameState == 0 then
        pcall(campaign.ribbonStart) -- (Pocket Survivor's extra veterancy save)
        pcall(campaign.commandStart) -- (each player's command tree on his soldiers)
    end
    campaign.resuming = nil
    if type(player) == "table" and player.gameState == 0 then net.resetReady() end
    return unpack(r)
end

-- A new field's battle conditions, then the difficulty's share of Germans (coop_operations.lua).
local coopAffectBc = affectBc
function affectBc(...)
    local r = { coopAffectBc(...) }
    if campaign.active and type(player) == "table" and player.gameType ~= 1 then pcall(ops.addMen, player) end
    return unpack(r)
end

-- The game clears its NPCs the moment a mission is won (clearNPCs, urb_engine.lua:6749), in the
-- middle of its loop over the troops: soldiers who pulled out are NPCs then, and taking them out of
-- their squad slots shifted everyone after them (the loop then read past the end of the list, and
-- the slots no longer matched their players). They stay in their slots until the mission is settled.
local coopClearNPCs = clearNPCs
function clearNPCs(...)
    local okh, kept = false, nil
    if campaign.active then okh, kept = pcall(campaign.holdSlots) end
    local r = { pcall(coopClearNPCs, ...) }
    if okh and kept then pcall(campaign.releaseSlots, kept) end
    if not r[1] then error(r[2], 0) end
    return unpack(r, 2)
end

-- A new field filled with Germans (resetEnemies, urb_engine.lua:40436): a quarter more for each player
-- past the first (campaign.startMen; joining and leaving later: campaign.updateFight).
local coopResetEnemies = resetEnemies
function resetEnemies(...)
    -- a Hold starts on an empty field: its waves are the Germans (coop_campaign.lua, the Hold)
    local p = campaign.active and campaign.profile
    if type(p) == "table" and type(p.coopOp) == "table" and p.coopOp.hold and type(p.coopMission) == "table" then return end
    local okm, add = false, 0
    if campaign.active and type(player) == "table" and player.gameType ~= 1 then okm, add = pcall(campaign.startMen) end
    add = okm and tonumber(add) or 0
    if add <= 0 then return coopResetEnemies(...) end
    player.bcModAxisTroopBonus = (tonumber(player.bcModAxisTroopBonus) or 0) + add
    local r = { pcall(coopResetEnemies, ...) }
    player.bcModAxisTroopBonus = player.bcModAxisTroopBonus - add
    if not r[1] then error(r[2], 0) end
    return unpack(r, 2)
end

-- Tutorial tips (the map's tip bubbles) stay out of co-op battles unless the coopTips option
-- is on. The host makes them (checkCue, urb_engine.lua:43345; the alarm
-- kit's own at 49436) and they reach teammates in the battle updates, so the host's are enough.
local function noCoopTips()
    return (campaign.active or defense.wanted or defense.on or net.role ~= "offline")
        and not net.isOn("coopTips", false)
end
local coopCheckCue = checkCue
function checkCue(...)
    if noCoopTips() then return end
    return coopCheckCue(...)
end
local coopAlarmKit = deployAlarmKit
function deployAlarmKit(...)
    if not noCoopTips() or type(player) ~= "table" or type(player.tipCue) ~= "table" then
        return coopAlarmKit(...)
    end
    local n = #player.tipCue
    local r = { coopAlarmKit(...) }
    for i = #player.tipCue, n + 1, -1 do table.remove(player.tipCue, i) end
    return unpack(r)
end

local coopClassic = menu_classicButton
function menu_classicButton(...)
    if net.role == "client" then
        mnbCoop.notice("Only the host starts battles")
        return
    end
    -- (no READY here: picking a mode is free; the start itself waits in the ready room)
    -- the co-op Classic tile arms this; the game's own Classic button doesn't
    defense.wanted, defense.armed = defense.armed, false
    return coopClassic(...)
end

-- BACK on a mission-end page: the mission is settled (soldiers back on everyone's
-- roster, results sent) and, in co-op, the host lands in the Multiplayer lobby.
local coopBack = menu_backButton
function menu_backButton(...)
    local fromPage = menuPage
    local result = coopBack(...)
    if campaign.active and battle.DEBRIEF_PAGES[fromPage] then
        local ok, err = pcall(campaign.settleMission)
        if not ok then print("[mnb_coop] settle: " .. tostring(err)) end
        if menuPage == 1 then
            -- the campaign map: the next mission is picked there (by another game host: the lobby)
            menuPage = campaign.guest and lobby.getPage() or lobby.getHubPage()
            mouseOverText = ""
        end
    elseif defense.wanted and battle.DEBRIEF_PAGES[fromPage] then
        -- a co-op Classic battle is over: back to the Multiplayer screen
        defense.wanted, defense.on = false, false
        if menuPage ~= lobby.getPage() then
            menuPage = lobby.getPage()
            mouseOverText = ""
        end
    end
    return result
end

-- Battle HUD pass: number keys follow your own soldiers in co-op (coop_squad.lua).
local coopButtonEngine = buttonEngine
squad.setGameButtonEngine(coopButtonEngine) -- teammates build their HUD buttons with it
function buttonEngine(...)
    local close = bring.openMine()
    local result = coopButtonEngine(...)
    close()
    local ok, err = pcall(squad.hostAfterButtonEngine)
    if not ok then print("[mnb_coop] squad keys: " .. tostring(err)) end
    return result
end

-- Co-op Classic rules (12-soldier size control, double TP): every co-op defense battle,
-- solo too (the 6-man rule becomes 12 even alone), and any
-- Classic battle the host plays with teammates connected.
local function coopClassicRules()
    if type(player) ~= "table" or player.gameType ~= 1 then return false end
    return defense.on or (net.role == "host" and net.playerCount() > 1)
end
mnbCoop.coopClassicRules = coopClassicRules

-- Classic's big-squad punishment (size control, urb_engine.lua:6022) starts above this
-- many soldiers (qm.toml patch). The game's 6 is one player's; co-op Classic allows 6 a player for the
-- whole team, at least 12 (12 for three players too until 1.12.2). The most players this battle has
-- had count: one who leaves doesn't get the others punished for his men. Campaign: its squad size.
local sizeBattle, sizePlayers = nil, 0
function coopSizeLimit()
    if coopClassicRules() then
        if sizeBattle ~= player.deployedTroops then sizeBattle, sizePlayers = player.deployedTroops, 0 end
        sizePlayers = math.max(sizePlayers, net.playerCount())
        return math.max(12, 6 * sizePlayers)
    end
    return coopSquadMax and coopSquadMax() or 6
end

-- TP income in co-op Classic. With teammates connected, every player has their own wallet and
-- giveTp's full amount goes into each one (coop_wallet.lua), not doubled. Alone (a solo
-- defense) it is the old rule: one pool, double. The cap (20 + ribbons,
-- giveTp at mnb2.lua:894) is not raised. giveTp is the game's one income path (waves, taunts,
-- loot, special waves); the sitrep bonus (ai.lua:6157), directive TP Surge and withdrawal
-- refunds add to player.tp directly: whichever wallet sits in it then (see coop_wallet.lua).
local coopGiveTp = giveTp
function giveTp(nbr, ...)
    if type(nbr) == "number" then
        if wallet.active() then
            local before = type(player) == "table" and player.tp or nil
            local r = { wallet.giveTp(coopGiveTp, nbr, ...) }
            pcall(ribbons.afterGiveTp, before, nbr) -- the wallet in player.tp gets the ribbon's +2 too
            return unpack(r)
        elseif coopClassicRules() then
            nbr = nbr * 2
        end
    end
    local before = type(player) == "table" and player.tp or nil
    local result = coopGiveTp(nbr, ...)
    -- Two-Front War ribbon: +2 to the cap, put back after the game's own clamp
    pcall(ribbons.afterGiveTp, before, nbr)
    return result
end

-- A face click on the host doesn't open a teammate's soldier's promotion panel: they choose.
iconClick = squad.wrapIconClick(iconClick)

-- Looks (gore, sparks, smoke puffs, trail drops) are made on each machine, not sent whole
-- (coop_battle.lua, TRAIL / WHOLE / seedable); the particle updates are counted for it.
addParticle = battle.wrapAddParticle(addParticle)
particleUpdate = battle.wrapParticleUpdate(particleUpdate)
topParticleUpdate = battle.wrapParticleUpdate(topParticleUpdate)

-- The co-op campaign's XP (coop_campaign.lua): the difficulty's level cap, and assist XP for the
-- other players' soldiers near whoever makes a hit (shots: soldierHit, close combat: cqc).
giveXp = campaign.wrapGiveXp(giveXp)
groupXp = campaign.wrapGroupXp(groupXp)
cqc = campaign.wrapHit(cqc)
soldierHit = campaign.wrapHit(soldierHit, function(id)
    local i = convertedId(id)
    return i and player.deployedTroops[i]
end)
-- ... and whose kill it is, for the team panel (coop_score.lua; blasts: coop_guard.lua)
cqc = score.wrapHit(cqc)
soldierHit = score.wrapHit(soldierHit, function(id)
    local i = convertedId(id)
    return i and player.deployedTroops[i]
end)

-- weaponFiring (urb_engine.lua:9607) measures the shot only when targetPointer > 0, then
-- compares the distance anyway: a soldier aiming at a troop whose id is 0 or below crashed
-- the host (urb_engine.lua:9865 "compare number with nil"). Such a shot
-- is skipped (the soldier picks a new target) and logged once, to find who has that id.
-- (Found 2026-12-22: teammates' soldiers, coop_campaign.lua goodId. Kept as a safety net.)
local coopWeaponFiring = weaponFiring
local loggedBadTarget = false
function weaponFiring(idz, ...)
    local t = type(player) == "table" and type(player.deployedTroops) == "table" and player.deployedTroops[idz]
    if type(t) == "table" and (tonumber(t.targetPointer) or 0) <= 0 then
        if not loggedBadTarget then
            loggedBadTarget = true
            local who = {}
            for _, o in ipairs(player.deployedTroops) do
                if type(o) == "table" and (tonumber(o.id) or 0) <= 0 then
                    who[#who + 1] = string.format("%s/%s id=%s squad=%s seat=%s owner=%s twin=%s", tostring(o.name), tostring(o.faction),
                        tostring(o.id), tostring(o.coopSquad), tostring(o.coopSeat), tostring(o.coopOwner), tostring(o.coopSide))
                end
            end
            print(string.format("[mnb_coop] skipped a shot at target %s by %s (%s); troops with id <= 0: %s",
                tostring(t.targetPointer), tostring(t.name), tostring(t.faction), #who > 0 and table.concat(who, "; ") or "none"))
        end
        t.targetPointer = 0 -- (the game's "no target", ai.lua:2730)
        return
    end
    -- a gunner (MG) switches to a random entry of his targetOpportunities inside weaponFiring
    -- (urb_engine.lua:9673) after the check above: an entry of 0 or below crashed the same line
    -- again (fixed in 1.2.1). Those entries go; with none left he keeps his target.
    if type(t) == "table" and t.spec == "gunner" and type(t.targetOpportunities) == "table" then
        local opp, bad = t.targetOpportunities, false
        for i = #opp, 1, -1 do
            if (tonumber(opp[i]) or 0) <= 0 then table.remove(opp, i) bad = true end
        end
        if #opp == 0 then opp[1] = t.targetPointer end
        if bad and not loggedBadTarget then
            loggedBadTarget = true
            print(string.format("[mnb_coop] gunner %s (%s) had a target id <= 0 among his targets; dropped",
                tostring(t.name), tostring(t.faction)))
        end
    end
    -- The Original Six award gives every Allied shot +2 per Original Six man on the field (ogCount,
    -- urb_engine.lua:9940, counted by numberOfOGs). With teammates that would be everyone's: up to
    -- twelve men, +24. A soldier counts his own player's only, at most six, as alone
    -- (plans/front-line.md topic 1).
    if type(t) == "table" and t.faction == "allied" and campaign.active and net.playerCount() > 1 then
        local owner = squad.ownerOf(t)
        local n = 0
        for _, o in ipairs(player.deployedTroops) do
            if type(o) == "table" and o.faction == "allied" and type(o.awards) == "table" and squad.ownerOf(o) == owner then
                for _, a in ipairs(o.awards) do
                    if type(a) == "table" and a.name == "Original Six" then n = n + 1 break end
                end
            end
        end
        ogCount = math.min(6, n)
    end
    return coopWeaponFiring(idz, ...)
end

-- Career XP for the teammates (coop_campaign.lua sendCareer): the gain the game's own
-- end-of-battle bookkeeping gave the host goes to each teammate too.
local coopPostMission = postMissionAdmin
function postMissionAdmin(...)
    local before = type(player) == "table" and tonumber(player.experience) or nil
    local won = type(player) == "table" and player.ui_mapReset == 1 -- (the game's own sign of a win, urb_engine.lua:39185)
    if won and campaign.active and player.gameType ~= 1 then
        local okm, errm = pcall(campaign.patrolMedals)
        if not okm then print("[mnb_coop] patrol medals: " .. tostring(errm)) end
    end
    local r = { coopPostMission(...) }
    if campaign.active and before and type(player) == "table" and player.gameType ~= 1 then
        pcall(campaign.sendCareer, "campaign", (tonumber(player.experience) or 0) - before)
        -- the sector on the map, and everyone's soldiers: settled now, not when the host leaves the report
        local ok, err = pcall(campaign.missionOver, won)
        if not ok then print("[mnb_coop] mission over: " .. tostring(err)) end
    end
    return unpack(r)
end

local coopPostMNB2 = postMNB2Mission
function postMNB2Mission(...)
    local p = type(player) == "table" and player or {}
    local before, wave, sub = tonumber(p.mnb2Experience), tonumber(p.currentWave) or 0, p.mnb2SubGame
    local side = p.gsSide -- (German Side: the career this battle was)
    local r = { coopPostMNB2(...) } -- (it ends on the campaign profile, with the Classic stats copied in)
    if campaign.classic.active and before and sub ~= 8 and type(player) == "table" then
        pcall(campaign.sendCareer, "classic", (tonumber(player.mnb2Experience) or 0) - before, wave, side)
    end
    return unpack(r)
end

local coopPreGame = preGameAdmin
function preGameAdmin(...)
    local dday = campaign.active and player.gainz == 1 and player.landed == 0
    -- D-Day hands out new perks and rifles; veterans keep their own
    local okv, veterans = pcall(function() return dday and campaign.stashVeterans() or nil end)
    local result = coopPreGame(...)
    if okv and veterans then pcall(campaign.restoreVeterans, veterans) end
    if campaign.active then
        local ok, err = pcall(campaign.placeExtras, dday)
        if not ok then print("[mnb_coop] squad placement: " .. tostring(err)) end
    end
    return result
end

-- Key and mouse handlers go in through qmInput.wrap (coop_qminput.lua): QuarterMaster 1.8 has its own in
-- front and installs them twice, and a plain love.* swap made a click loop forever (stack overflow).
local coopKeypressed -- the handler ours passes on to (the game's)
-- keys a teammate may use while watching: they only change that machine's view
-- (main.lua: f9 tactical view 7861, tab faces 8493, f3/f4 window 7886-7894)
local VIEW_KEYS = { f9 = true, tab = true, f3 = true, f4 = true }
-- a teammate's menu over the host's battle (only while watching one: battle.viewing).
-- Space too: QuarterMaster 2.x binds Escape to the game's pause and hands it on as "space"
-- (its input layer is in front of ours), so on a teammate's window Esc arrived as Space and
-- the menu never opened (1.3.4). A teammate can't pause the host's battle anyway.
local MENU_KEYS = { escape = true, f10 = true, space = true }
-- the page the game draws for a teammate's second screen of soldiers on the report (coop_campaign.lua)
local coopDrawState1 = drawState1
function drawState1(...)
    local swapped = campaign.viewSwap()
    local r = { coopDrawState1(...) }
    if swapped then campaign.viewUnswap() end
    return unpack(r)
end
-- Esc (or Space, see above) leaves the mission report, as its Back does. The game has no key for it. True if it was that.
local function leftReport(key)
    if key ~= "escape" and key ~= "space" or menuPage ~= 4 and menuPage ~= 5 then return false end
    if type(player) ~= "table" or player.gameState == 0 or not (battle.viewing or campaign.active) or letters.reading() then return false end
    if campaign.reportTime() < 1 then return true end -- (still pressed from the battle)
    if battle.viewing then battle.leaveReport() else menu_backButton() end
    return true
end
local function onKeypressed(key, ...)
    if comms.wantsKeyboard() then return comms.keypressed(key) end -- the chat line is open: every key is its
    if lobby.wantsKeyboard() then return lobby.keypressed(key) end
    local okk, usedk = pcall(comms.keypressed, key) -- Enter: chat; Z / C / V: the callout wheels
    if not okk then print("[mnb_coop] comms: " .. tostring(usedk)) end
    if okk and usedk then return end
    if hud.keypressed(key) then return end
    if cheats.keypressed(key) then return end -- F6: the test cheat panel
    if score.keypressed(key, ...) then return end -- L: the team panel
    -- G: give TP to the next player (Classic wallets, coop_wallet.lua)
    if key == wallet.GIVE_KEY and wallet.keypressed(key) then return end
    if leftReport(key) then return end
    if battle.viewing then
        -- teammate in the host's battle: own selection keys, own view keys, Esc for the menu
        if letters.key(key) then return end -- (a letter home open on the report)
        if mazocore.clientKey(key) then return end -- (a command being aimed: put away)
        if MENU_KEYS[key] then return battle.keypressed(key) end
        local ok, used = pcall(squad.clientKeypressed, key)
        if ok and used then return end
        if VIEW_KEYS[key] then
            -- the game's own handler: these keys only change this machine's view
            battle.localSound = true
            local okv, errv = pcall(coopKeypressed, key, ...)
            battle.localSound = false
            if not okv then print("[mnb_coop] view key: " .. tostring(errv)) end
            return
        end
        if key == "r" then pcall(fadeAllRoofs) return end -- the game's R, without its menu reset
        return battle.keypressed(key)
    end
    if key == "h" and net.role == "host" and squad.active() and type(player) == "table" and player.gameState == 0 then
        return squad.withOnly(squad.mySeat(), coopKeypressed, key, ...) -- H halts your own soldiers only
    end
    return coopKeypressed(key, ...)
end
coopKeypressed = qmInput.wrap("keypressed", function() return onKeypressed end)

local coopKeyreleased
local function onKeyreleased(key, ...)
    local okk, usedk = pcall(comms.keyreleased, key) -- a callout wheel's key let go: its callout
    if okk and usedk then return end
    if battle.viewing then
        pcall(squad.clientKeyreleased, key)
        return
    end
    if not coopKeyreleased then return end
    if (key == "lalt" or key == "ralt") and net.role == "host" and squad.active() then
        return squad.withOwnWaypoints(squad.mySeat(), coopKeyreleased, key, ...) -- teammates' waypoints wait for them
    end
    return coopKeyreleased(key, ...)
end
coopKeyreleased = qmInput.wrap("keyreleased", function() return onKeyreleased end)
-- teammates' H and Alt release are run through the game's own key handlers
squad.setGameKeys(coopKeypressed, coopKeyreleased)

-- Game 1.0's pause menu (pauseMenu.lua) has its own SAVE & RETURN TO MAIN MENU (pause_option): it
-- saves the battle, to be carried on later, and puts the profile back. With teammates in the battle
-- everyone lands in the lobby: their view ends with the battle. (Until 1.9.0 it was refused with
-- teammates in, for a BACK TO LOBBY entry of ours that 1.0's menu never lets you click.)
local coopPauseOption = pause_optionButton
function pause_optionButton(...)
    local together = net.role == "host" and net.playerCount() > 1 and type(player) == "table" and player.gameState == 0
    local left = coopPauseOption(...)
    if left == false or not together then return left end -- (false: it couldn't be saved, the battle stays open)
    pause = 0
    menuPage = lobby.getPage()
    mouseOverText = ""
    net.status = "The battle is saved; everyone is back in the lobby"
    return left
end

-- ... and says where it goes
local okPause, pauseMenu = pcall(require, "includes/pauseMenu")
if okPause and type(pauseMenu) == "table" and type(pauseMenu.draw) == "function" then
    local coopPauseDraw = pauseMenu.draw
    function pauseMenu.draw(...)
        if net.role ~= "offline" or campaign.active or campaign.classic.active then
            for _, b in ipairs(buttons) do
                if b.label == "pause_option" and b.title then b.title = "SAVE & RETURN TO CO-OP" end
            end
        end
        return coopPauseDraw(...)
    end
end

local coopDraw = love.draw
local fallbackBg = nil

-- Loot crates and ground pieces are drawn by their picture's global name, unchecked
-- (drawFiles.lua:172 lootables, the deco loop). One another mod made (German Side's Beute crate,
-- loot_Beute) can be in a battle while that mod isn't loaded here: the host has it and a teammate
-- doesn't, or a saved battle is carried on without it (crash 2026-12-20). For the frame, reading
-- such a name gives a clear picture (said once in the log). It is never stored: a mod that makes
-- its picture during the draw (checking rawget(_G, name) == nil) still does, and wins.
local blankPicture, toldMissing = nil, {}
local function stubMissingPictures()
    if type(player) ~= "table" or player.gameState ~= 0 then return nil end
    local missing = nil
    for _, list in ipairs({ player.lootables, player.deco }) do
        for _, e in ipairs(type(list) == "table" and list or {}) do
            local name = type(e) == "table" and e.name
            if type(name) == "string" and rawget(_G, name) == nil then
                missing = missing or {}
                missing[name] = true
            end
        end
    end
    if not missing then return nil end
    if not blankPicture then
        blankPicture = love.graphics.newCanvas(1, 1)
        love.graphics.push("all")
        love.graphics.setCanvas(blankPicture)
        love.graphics.clear(0, 0, 0, 0)
        love.graphics.pop()
    end
    local mt = getmetatable(_G)
    local had = mt ~= nil
    mt = mt or {}
    local oldIndex = mt.__index
    mt.__index = function(t, k)
        if missing[k] then
            if not toldMissing[k] then
                toldMissing[k] = true
                print("[mnb_coop] no picture for '" .. tostring(k) .. "' (the mod that made it isn't loaded here): drawn as nothing")
            end
            return blankPicture
        end
        if type(oldIndex) == "function" then return oldIndex(t, k) end
        if type(oldIndex) == "table" then return oldIndex[k] end
        return nil
    end
    if not had then setmetatable(_G, mt) end
    return function()
        mt.__index = oldIndex
        if not had then setmetatable(_G, nil) end
    end
end

function love.draw(...)
    hunt.start, hunt.told, hunt.next = os.clock(), 0, 4 -- (the freeze finder: the draw is a frame of its own)
    -- the battle's background picture (the game sets `bg` when a battle starts) must never be
    -- missing when a battle frame is drawn: drawState0 draws it unchecked (drawFiles.lua:56)
    if type(player) == "table" and player.gameState == 0 and rawget(_G, "bg") == nil then
        if not fallbackBg then
            local okb, img = pcall(love.graphics.newImage, "sprites/bg.png")
            fallbackBg = okb and img or nil
        end
        if fallbackBg then bg = fallbackBg end
    end
    local okm, unstub = pcall(stubMissingPictures)
    local close = bring.openMine() -- (my own abilities in the row)
    if battle.viewing then
        -- the host's battle drawn with the game's code: a missing piece must not
        -- crash the teammate's game, it shows as a message and goes in the log once
        local okb, restore = pcall(battle.beforeDraw)
        love.graphics.push("all")
        local args = { ... }
        local ok, err = xpcall(function() return coopDraw(unpack(args)) end, debug.traceback)
        love.graphics.pop()
        if okm and unstub then unstub() end
        if okb and restore then restore() end
        battle.noteDrawError(not ok and err or nil)
    else
        coopDraw(...)
        if okm and unstub then unstub() end
    end
    close()
    local okr, errr = pcall(function() bring.drawBattle() bring.drawCareer() end)
    if not okr then print("[mnb_coop] abilities taken along: " .. tostring(errr)) end
    local okf, errf = pcall(squad.drawFaceFrames)
    if not okf then print("[mnb_coop] face frames: " .. tostring(errf)) end
    local okg, errg = pcall(squad.drawGive) -- the give-a-soldier menu (Classic with teammates)
    if not okg then print("[mnb_coop] give menu: " .. tostring(errg)) end
    if not battle.viewing then pcall(battle.drawHostOverlay) end -- "Waiting for Ann to resync..."
    if battle.viewing then
        pcall(squad.drawClientBox)
        local okv, errv = pcall(battle.drawOverlay)
        if not okv then print("[mnb_coop] watching overlay: " .. tostring(errv)) end
        local okj, errj = pcall(lobby.drawJoin) -- the pre-join screen: no soldiers of mine in it yet
        if not okj then print("[mnb_coop] pre-join: " .. tostring(errj)) end
    end
    local oks, errs = pcall(score.draw) -- the team panel
    if not oks then print("[mnb_coop] team panel: " .. tostring(errs)) end
    local okm2, errm2 = pcall(comms.draw) -- pings, callouts, the wheel, chat
    if not okm2 then print("[mnb_coop] comms: " .. tostring(errm2)) end
    local ok, err = pcall(hud.draw)
    if not ok then print("[mnb_coop] stats panel: " .. tostring(err)) end
    local okc, errc = pcall(cheats.draw)
    if not okc then print("[mnb_coop] cheat panel: " .. tostring(errc)) end
    pcall(mnbCoop.drawToasts) -- error and notice pop-ups, on top of everything
end

-- A double click on one of our buttons: the second click lands on the page the first one opened. On
-- CLASSIC that is the mode select, whose event card lies right under our tab: it started a battle at
-- once (2026-12-21). For a moment after a click changed the page, another click on the same spot does
-- nothing. Only on the same spot: going quickly from tab to tab lost clicks (2026-12-22).
local PAGE_REST, SAME_SPOT = 0.45, 15
local pageChangedAt, pageChangedX, pageChangedY, restPress = -10, 0, 0, false
local function inMenus() return type(player) == "table" and player.gameState ~= 0 end

local coopMousepressed
local function onMousepressed(x, y, button, ...)
    recon.reached = true -- (Recon's own handler, in front of ours, didn't want this click)
    restPress = inMenus() and love.timer.getTime() - pageChangedAt < PAGE_REST
        and math.abs(x - pageChangedX) < SAME_SPOT and math.abs(y - pageChangedY) < SAME_SPOT
    if restPress then return end
    local okc, usedc = pcall(cheats.mousepressed, x, y, button)
    if okc and usedc then return end -- (the test cheat panel, or placing an item)
    local okp, usedp = pcall(comms.mousepressed, x, y, button) -- the middle button's ping; an open wheel
    if okp and usedp then return end
    if battle.viewing then
        if battle.menuOpen then return end -- the teammate's Esc menu takes the click (on release)
        local okj, usedj = pcall(lobby.joinPress, x, y)
        if okj and usedj then return end -- (the pre-join screen's, on release)
        pcall(squad.clientMousepressed, x, y, button)
        return
    end
    local okd, used = pcall(campaign.squadPress, x, y, button) -- right-drag a Squad card
    if okd and used then return end
    if squad.give then return end -- the give menu takes the click (on release)
    if coopMousepressed then return coopMousepressed(x, y, button, ...) end
end
coopMousepressed = qmInput.wrap("mousepressed", function() return onMousepressed end)

local coopTextinput = love.textinput
function love.textinput(t, ...)
    if comms.wantsKeyboard() then return comms.textinput(t) end
    if lobby.wantsKeyboard() then return lobby.textinput(t) end
    if coopTextinput then return coopTextinput(t, ...) end
end

local coopMousereleased
local function onMousereleased(x, y, button, ...)
    recon.reached = true
    if restPress then -- (that press was not taken: nor is its release)
        restPress = false
        return
    end
    local okc, usedc = pcall(cheats.mousereleased, x, y, button)
    if okc and usedc then return end
    local okp, usedp = pcall(comms.mousereleased, x, y, button)
    if not okp then print("[mnb_coop] comms: " .. tostring(usedp)) end
    if okp and usedp then return end
    if battle.viewing then
        if battle.menuOpen then
            pcall(battle.menuClick, x, y)
            return
        end
        local okj, usedj = pcall(lobby.joinClick, x, y)
        if not okj then print("[mnb_coop] pre-join: " .. tostring(usedj)) end
        if okj and usedj then return end
        local ok, err = pcall(squad.clientMousereleased, x, y, button)
        if not ok then print("[mnb_coop] order: " .. tostring(err)) end
        return
    end
    local okd, used = pcall(campaign.squadRelease, x, y, button) -- drop of a Squad card (swap)
    if okd and used then return end
    local okb, usedb = pcall(bring.click, x, y, button) -- the Career page: an ability to take into a teammate's war
    if not okb then print("[mnb_coop] career: " .. tostring(usedb)) end
    if okb and usedb then return end
    if menuPage == lobby.page then lobby.mousereleased(x, y) end
    -- giving a soldier (Classic with teammates): the open menu takes any click; a right-click
    -- on one of your own soldiers opens it (anything else is the game's right-click)
    if squad.give then
        pcall(squad.giveClick, x, y)
        return
    end
    if button == 2 and (tonumber(dragingIcon) or 0) ~= 1 then -- (not the end of a face drag)
        local okg, opened = pcall(squad.openGive, x, y)
        if okg and opened then return end
    end
    pcall(squad.hostBeforeRelease, button) -- faces only reorder inside your own group
    local page = menuPage
    local close = bring.openMine()
    local r = { coopMousereleased(x, y, button, ...) }
    close()
    if menuPage ~= page and inMenus() then pageChangedAt, pageChangedX, pageChangedY = love.timer.getTime(), x, y end
    return unpack(r)
end
coopMousereleased = qmInput.wrap("mousereleased", function() return onMousereleased end)
-- teammates' move orders are replayed through the game's own release handler
squad.setGameRelease(coopMousereleased)

local coopQuit = love.quit
function love.quit(...)
    battle.stopView("quit") -- the real `player` must be back before the game saves it
    net.shutdown()
    pcall(steam.shutdown) -- no Join Game left on a closed game
    local result
    if coopQuit then result = coopQuit(...) end -- the game saves here (co-op files if co-op campaign is on)
    pcall(campaign.onQuitAfterGameSaved)
    return result
end

print("[mnb_coop] co-op " .. net.VERSION .. " loaded")
return mnbCoop
