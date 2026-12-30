-- =============================================================================
-- CO-OP SCREENS (remade for 1.6.0)
-- "Multiplayer" on the main menu's bottom bar opens them. Three screens of our own, drawn
-- over the whole window with one header (coop_ui.lua has the look):
--   LOBBY       who is here, connecting, and the two modes
--   CAMPAIGN    the map of the front: pick a sector and a difficulty (coop_operations, coop_map)
--   READY ROOM  the mission, who everyone brings, READY and START
-- The header also lies over the game's own screens while co-op is open (Career, Squad, the
-- Classic modes), with the same tabs, so you can go from any of them to any other.
--
-- Buttons are the game's own Button objects (hit zones + tooltips); drawing is ours.
-- qm.toml calls lobby.registerButtons() just before the menu's mouse-over pass and
-- lobby.draw() just before the menu tooltip is drawn (our screens draw their own tooltip).
-- =============================================================================
local net = require("includes/mods/mnb_coop/coop_net")
local profile = require("includes/mods/mnb_coop/coop_profile")
local campaign = require("includes/mods/mnb_coop/coop_campaign")
local modcheck = require("includes/mods/mnb_coop/coop_mods")
local ops = require("includes/mods/mnb_coop/coop_operations")
local map = require("includes/mods/mnb_coop/coop_map")
local ui = require("includes/mods/mnb_coop/coop_ui")

local lobby = {}

lobby.page = nil    -- menuPage number of the lobby
lobby.hubPage = nil -- ... of the campaign map
lobby.roomPage = nil -- ... of the ready room
lobby.bottomX = nil -- where "Multiplayer" sits on the main menu bar
lobby.fieldFocus = false
lobby.address = nil -- address typed to JOIN
lobby.lanIp = nil
lobby.flash = nil   -- short confirmation shown in the connection panel ("Copied")
lobby.flashAt = -10
lobby.steam = nil   -- coop_steam, set by mnb_coop_main

-- ---------------------------------------------------------------- places on the screens
-- The top bar, the same on every co-op screen, the game's own (Classic, Squad, Career) and the options:
-- 1.0's panels' own bar (menuChrome.lua: 77 high, the logo up to 295), with our tabs and the party in it.
local BAR_H, TABS_X = 77, 296
local CHIP = { x = 1242 - 3 * 62 + 6, y = 9, w = 56, h = 58, step = 62 } -- the party, small, top right (the lobby has the big cards)
local TITLE_Y = 92 -- our own screens' name, under the bar
-- lobby
local CARD = { x = 40, y = ui.TOP, w = 258, h = 336, step = 270, lead = 270, leadH = 28 } -- lead: the game host strip
local CONN = { x = 860, y = ui.TOP, w = 380, h = 336 }
-- OPEN GAMES lies over seats 2 and 3 while you aren't in a lobby
local GAMES = { x = CARD.x + CARD.step, y = CARD.y, w = 2 * CARD.step - 12, h = CARD.h, rows = 6, rowY = 80, rowH = 40, step = 42 }
local FIELD = { x = CONN.x + 20, y = CONN.y + 62, w = CONN.w - 40, h = 34 }
local MODE = { y = 498, h = 170, camp = 40, classic = 650, w = 590, photo = 170 }
-- cheeki's Recon is on: three modes (coop_recon.lua)
local function withRecon()
    local yes = mnbCoop and mnbCoop.recon and mnbCoop.recon.ready() == true
    local maz = mnbCoop and mnbCoop.mazocore and mnbCoop.mazocore.ready() == true -- (game 1.0's: coop_mazocore.lua)
    MODE.recon, MODE.maz = nil, nil
    if yes and maz then MODE.w, MODE.classic, MODE.maz, MODE.recon, MODE.photo = 288, 344, 648, 952, 84
    elseif yes or maz then
        MODE.w, MODE.classic, MODE.photo = 390, 445, 110
        MODE[yes and "recon" or "maz"] = 850
    else MODE.w, MODE.classic, MODE.photo = 590, 650, 170 end
    return yes
end
-- (German Side) the lobby's one switch, for the campaign and Classic both, under their tiles
local SIDE = { us = { 726, 678, 150, 34 }, german = { 884, 678, 150, 34 } }
-- "a Classic battle is under way", over the lobby (lobby.ask)
local ASK = { x = 430, y = 220, w = 420, h = 262 }
local ASK_BUTTONS = { { id = "coopAskCarryOn", y = 96 }, { id = "coopAskNew", y = 146 }, { id = "coopAskCancel", y = 196 } }
-- RESET CO-OP DATA, over the lobby too (lobby.wipe): its button is beside Back
local WIPE = { x = 320, y = 150, w = 640, h = 396, open = { x = 140, y = 685, w = 160, h = 28 }, rowY = 92, step = 78, button = { x = 484, w = 132, h = 40 },
    back = { x = 24, y = 336, w = 592, h = 38 } }
local WIPE_ROWS = {
    { kind = "classic", label = "CLASSIC", what = "Rank, records, Classic ribbons and the battle under way", done = "Co-op Classic starts over" },
    { kind = "campaign", label = "CAMPAIGN", what = "The map, your soldiers, rank, abilities and co-op ribbons", done = "The co-op campaign starts over" },
    { kind = "all", label = "EVERYTHING", what = "Classic and campaign: as if you had never played co-op", done = "All co-op data is reset" },
}
-- campaign map
local AREA = { x = 40, y = ui.TOP, w = 212, h = 74, step = 82 }
local MAP = { x = 264, y = ui.TOP, w = 590, h = 522 }
local INFO = { x = 866, y = ui.TOP, w = 374, h = 522 }
local DIFF = { x = INFO.x + 16, y = INFO.y + 276, w = 65, h = 34, step = 69 }
local DEPLOY = { x = INFO.x + 16, y = INFO.y + 466, w = INFO.w - 32, h = 42 }
local HOLD = { x = DEPLOY.x, y = DEPLOY.y, w = 150, h = DEPLOY.h } -- (encircled: HOLD beside DEPLOY)
local RESTART = { x = 40, y = 594, w = 103, h = 34, sx = 109, sy = 40 }
-- ready room
local BRIEF = { x = 40, y = ui.TOP, w = 300, h = 522 }
local ROW = { x = 352, y = ui.TOP, w = 888, h = 146, step = 154 }
local SOLDIER = { x = 208, y = 10, w = 104, h = 126, step = 111 } -- inside a row
local BIG = { x = 352, y = 612, w = 888, h = 56 }

local function click()
    pcall(function() _G["weaponInspect" .. randNbr(5)]:clone():play() end)
end

local function port()
    local p = net.option("port", net.DEFAULT_PORT)
    return tonumber(p) or net.DEFAULT_PORT
end

local function flash(text)
    lobby.flash, lobby.flashAt = text, love.timer.getTime()
end

local function notice(text)
    if mnbCoop and mnbCoop.notice then mnbCoop.notice(text) end
end

-- Classic is the server host's to start; a campaign mission is the game host's (net.leader)
local function canStart() return net.role == "host" or net.role == "offline" end
local function leading() return net.role == "offline" or net.role ~= "connecting" and net.leader == net.mySeat end
local function roomOp() return lobby.room and lobby.room.op or net.op end
local function starting() if roomOp() then return leading() end return canStart() end -- START in the ready room is mine
local function seatName(i) return net.seats[i] and net.seats[i].name or "the host" end

-- ---------------------------------------------------------------- the address
-- The address box holds the address to JOIN, or, while hosting, the address to SHARE.
local function fieldText()
    if net.role == "host" then return profile.settings.shareAddress or "" end
    return lobby.address or ""
end

local function setFieldText(text)
    if net.role == "host" then
        profile.settings.shareAddress = text
        profile.saveSettings()
    else
        lobby.address = text
    end
end

-- What a teammate should type to reach this host: the pasted playit address, else our LAN address.
local function baseAddress()
    local s = profile.settings.shareAddress or ""
    if s ~= "" then return s end
    -- hosting through Steam: "steam:<id>" reaches us from anywhere, no tunnel needed
    local sa = net.steamAddress and net.steamAddress()
    if sa then return sa end
    return (lobby.lanIp or "127.0.0.1") .. ":" .. port()
end

-- The join code rides along after a "#", so teammates paste one thing and are let in.
local function shareAddress()
    return baseAddress() .. (net.joinCode and ("#" .. net.joinCode) or "")
end
lobby.shareAddress = shareAddress
-- What Steam's Join Game and invites carry (coop_steam.lua): the Steam address when we host
-- through Steam (works from anywhere), else the address friends would type.
function lobby.inviteAddress()
    local sa = net.steamAddress and net.steamAddress()
    if sa then return sa .. (net.joinCode and ("#" .. net.joinCode) or "") end
    return shareAddress()
end

-- ---------------------------------------------------------------- open games (coop_steam.lua)
-- Not in a lobby: the list shows. Hosting through Steam: our lobby is on it (option listLobby).
local function showGames() return net.role == "offline" or net.role == "connecting" end

function lobby.browsing()
    return menuPage ~= nil and menuPage == lobby.page and net.role == "offline"
end

-- our Steam id while hosting through Steam (only those lobbies can be on the list), or nil
local function listedAs()
    if net.role ~= "host" then return nil end
    local sa = net.steamAddress and net.steamAddress()
    return sa and sa:match("^steam:(%d+)$")
end
local function listMode() return tonumber(net.option("listLobby", 1)) or 1 end

-- OPEN, LOCKED and HIDDEN in the HOSTING panel: the same setting as in the options, for this lobby from
-- the next frame on (coop_steam.updateGames sends what changed). Who is in stays in.
local LISTING = {
    { mode = 1, label = "OPEN", said = "Open: anyone can join from OPEN GAMES",
        tip = "In everyone's OPEN GAMES: anyone can join." },
    { mode = 2, label = "LOCKED", said = "Locked: joining from OPEN GAMES needs the code",
        tip = "In everyone's OPEN GAMES, but joining needs the join code.\nPlayers already in stay. NEW CODE shuts out whoever had the old one." },
    { mode = 0, label = "HIDDEN", said = "Hidden: not in OPEN GAMES",
        tip = "Not in OPEN GAMES. Your teammates come by Steam invite,\nJoin Game, or the address you send them." },
}
local function setListing(l)
    if not listedAs() or listMode() == l.mode then return end
    click()
    local menu = lobby.modMenu()
    if menu and type(menu.setOptionValue) == "function" then
        local def = { id = "listLobby", type = "cycle" }
        for _, o in ipairs(type(menu.optionsByMod) == "table" and menu.optionsByMod.mnb_coop or {}) do
            if type(o) == "table" and o.id == "listLobby" then def = o end
        end
        pcall(menu.setOptionValue, "mnb_coop", def, l.mode)
    end
    if listMode() ~= l.mode then return flash("Set it in OPTIONS: List my lobby in OPEN GAMES") end
    if l.mode == 2 and not net.joinCode then net.newJoinCode() end -- (join codes are off in the options: a lock needs one)
    flash(l.said)
end
for _, l in ipairs(LISTING) do
    _G["coopListing" .. l.mode .. "Button"] = function() setListing(l) end
end

-- the keys our Steam lobby carries (coop_steam.readCard reads them), or nil: not listed
function lobby.listCard()
    local sid, mode = listedAs(), listMode()
    if not sid or mode == 0 then return nil end
    local me = net.seats[1] or {}
    local locked = mode == 2 and net.joinCode ~= nil
    return {
        mnb_coop = "1", v = net.VERSION, host = sid, name = tostring(me.name or "Host"),
        n = tostring(net.playerCount()), max = tostring(net.MAX_SEATS), where = tostring(me.where or "lobby"),
        locked = locked and "1" or "0", code = (not locked and net.joinCode) or "",
    }
end

local function games()
    return lobby.steam and lobby.steam.games or {}
end

-- what a row says about joining: tag, colour, tooltip line
local function gameState(g)
    if not g.same then return "v" .. g.v, ui.FAINT, "Needs Co-op " .. g.v .. " (you have " .. net.VERSION .. ")" end
    if g.full then return "FULL", ui.FAINT, "Every seat is taken" end
    if g.locked then return "CODE", ui.GOLD, "Locked: click, then type the join code the host gave you" end
    return "JOIN", ui.GREEN, "Click to join"
end

local function gameTip(g)
    local where = net.WHERE[g.where]
    local lines = { g.name, where and where[2] or "", g.n .. " of " .. g.max .. " players",
        g.ping and ("Ping about " .. math.floor(g.ping) .. " ms") or "Ping unknown" }
    lines[#lines + 1] = select(3, gameState(g))
    return table.concat(lines, "\n")
end

local function gameClick(k)
    local g = games()[k]
    if not g or net.role ~= "offline" then return end
    if not g.same then return flash("Needs Co-op " .. g.v .. ": you have " .. net.VERSION) end
    if g.full then return flash("That game is full") end
    if g.locked then
        click()
        lobby.address, lobby.fieldFocus = "steam:" .. g.host .. "#", true
        net.status = "Locked: type the join code " .. g.name .. " gave you after the #, then press Enter"
        return
    end
    lobby.address = "steam:" .. g.host .. (g.code and ("#" .. g.code) or "")
    coopJoinButton()
end
for k = 1, GAMES.rows do
    _G["coopGame" .. k .. "Button"] = function() gameClick(k) end
end

function coopGamesRefreshButton()
    if not (lobby.steam and lobby.steam.findGames) then return end
    click()
    if not lobby.steam.findGames() and not lobby.steam.looking then flash("Open games need Steam") end
end

local function clipboardAddress()
    return (love.system.getClipboardText() or ""):gsub("[^%w%.%-:_#]", ""):sub(1, 64)
end

-- ---------------------------------------------------------------- page numbers
-- The mod menu: QuarterMaster 1.8's built-in QM.Menu, else the old standalone GMenu (QM 1.4).
-- Both hand out page numbers (allocatePage) and have the Mod Options screen (PAGE_MOD_OPTIONS,
-- modList, activeModIndex). Nil without either.
local function modMenu()
    local qm = rawget(_G, "QM")
    local m = type(qm) == "table" and rawget(qm, "Menu")
    if type(m) == "table" then return m end
    local gm = rawget(_G, "GMenu")
    if type(gm) == "table" then return gm end
end
lobby.modMenu = modMenu

local function page(field, name, fallback)
    if lobby[field] then return lobby[field] end
    local menu = modMenu()
    lobby[field] = menu and menu.allocatePage and menu.allocatePage("mnb_coop", name, nil, nil) or fallback
    return lobby[field]
end
function lobby.getPage() return page("page", "lobby", 140) end
-- The campaign map. While the co-op save is open, every screen that would go back to the
-- main menu comes here or to the lobby instead (lobby.backPage).
function lobby.getHubPage() return page("hubPage", "hub", 141) end
function lobby.getRoomPage() return page("roomPage", "room", 142) end
-- the command tree (coop_command.lua), on the co-op profile
function lobby.getCommandPage() return page("commandPage", "command", 143) end
-- the unit a player's Germans belong to (German Side draws it: script_coopWar.lua)
function lobby.getUnitPage() return page("unitPage", "unit", 145) end -- (144: coop_gate.lua)
-- his doctrine in a German war: the same map as in a war alone (German Side: script_doctrineCoop.lua, script_doctrinePage.lua)
function lobby.getDoctrinePage() return page("doctrinePage", "doctrine", 146) end
local function doctrine() -- German Side's part in it, nil without (an older version, the American war)
    local g = campaign.wantedSide() == "german" and campaign.germans()
    return g and type(g.drawDoctrine) == "function" and g or nil
end

-- the game's own screens our header lies over while co-op is open: Career, Squad, the
-- ability cards, the Classic modes
local GAME_PAGES = { [2] = "career", [3] = "squad", [7] = "career", [13] = "classic" }

-- which of our screens shows: "lobby", "campaign", "room", "game" (a game's one with our bar),
-- "options" (QuarterMaster's page of co-op settings, opened from our tab), or nil
local function screen()
    if menuPage == nil then return nil end
    if menuPage == lobby.page then return "lobby" end
    if menuPage == lobby.roomPage then return "room" end
    if campaign.active and menuPage == lobby.hubPage then return "campaign" end
    if campaign.active and menuPage == lobby.commandPage then return "command" end
    if campaign.active and menuPage == lobby.unitPage then return "unit" end
    if campaign.active and menuPage == lobby.doctrinePage then return "doctrine" end
    local menu = lobby.optionsFrom and modMenu()
    if menu and menuPage == menu.PAGE_MOD_OPTIONS then return "options" end
    -- (game 1.0's panels: our tabs' clicks go through MainMenu.activate, mnb_coop_main.lua)
    if GAME_PAGES[menuPage] and (campaign.active or campaign.classic.active) then return "game" end
end

-- Where the game's "back to the main menu" goes while co-op is open (coop_campaign.lua): the
-- screen Career or Squad was opened from.
lobby.returnPage = nil
function lobby.backPage()
    return lobby.returnPage or lobby.getHubPage()
end

-- ---------------------------------------------------------------- the ready room
-- READY is asked when it means something. A campaign mission always starts from here (who
-- goes is picked here too); a Classic mode comes here only while a teammate isn't ready.
-- Everyone is pulled onto this page (net.stage rides on the lobby update), teammates press
-- READY, the host presses START.
-- host: { title, back = page to return to, start = what START runs, op = the campaign mission }
lobby.room = nil
lobby.pick = nil -- the soldier card clicked first, for a swap (index in campaign.PRIORITY)

-- Host about to start something called `title`: true if it may go now (offline, alone, or
-- every teammate ready). Otherwise the ready room opens with `retry`, and it returns false.
-- classic: "pick" for a new Classic battle with settings (TYPE, MAP, DIFFICULTY: coop_defense.lua): the room
-- always opens then, alone too, or they could not be picked. A table: a battle carried on, with its own.
function lobby.gate(title, retry, classic)
    if lobby.passing then return true end -- (START was pressed in the room: this is its start)
    local pick = classic == "pick" and (net.role == "host" or net.role == "offline")
    if not pick and (net.role ~= "host" or net.allReady()) then return true end
    lobby.room = { title = title, back = menuPage, start = retry, classic = classic }
    lobby.tellSettings() -- (with the room, not an update later)
    net.setStage(title)
    menuPage = lobby.getRoomPage()
    mouseOverText = ""
    return false
end

local function closeRoom(to)
    lobby.room, lobby.pick = nil, nil
    net.setStage(nil)
    if to then menuPage = to end
    mouseOverText = ""
end

-- START on a campaign mission: the game's own start, on the sector and difficulty picked.
function lobby.launch(op)
    if not campaign.active or type(player) ~= "table" then return end
    if not campaign.underWay() then
        campaign.settleMission() -- (a mission the game was closed on)
        if op.war then op.war.players = net.role == "host" and net.playerCount() or 1 end
        ops.prepare(player, op.sector, op.diff, op.hold, op.war, op.hardcore)
    end
    menu_goButton()
end

-- The mission goes to the ready room. hold: a Hold (only while encircled); war: a German war's mission
-- (ops.offer), sector and diff are its own.
function lobby.openRoom(sector, diff, hold, war)
    local p = campaign.profile
    if not canStart() or not leading() or not campaign.active or type(p) ~= "table" then return false end
    local resume = campaign.underWay(p)
    if resume and type(p.coopOp) == "table" then sector, diff, hold = p.coopOp.sector, p.coopOp.diff, p.coopOp.hold end
    if not ops.sector(sector) then return false, "No such sector" end
    if not resume and ops.warOf(p) and not war then return false, "Pick one of the three missions" end
    if not resume and not war and not ops.playable(p, sector) then return false, ops.whyNot(p, sector) end
    if hold and not resume and not ops.encircled(p) then return false, "A Hold is for a war that is encircled" end
    local closed = not resume and campaign.closedFor(diff)
    if closed then return false, closed end
    local op = ops.brief(p, sector, diff, resume, hold, war)
    net.resetReady() -- a READY is for the mission it was given to
    lobby.room = { title = "CAMPAIGN", back = lobby.getHubPage(), op = op, start = function() lobby.launch(op) end }
    lobby.pick, lobby.squadsAt = nil, nil
    net.setStage("CAMPAIGN", op)
    menuPage = lobby.getRoomPage()
    mouseOverText = ""
    return true
end

-- ---------------------------------------------------------------- the game host
-- The server host's side of a teammate being the game host (coop_campaign.lua, THE GAME HOST). His
-- machine asks; everything is checked and started here.

-- DEPLOY on his map: the ready room opens for everyone. Returns why not, or nil.
local function openFor(seat, msg)
    local battle = mnbCoop and mnbCoop.battle
    if lobby.room then return "The ready room is open already" end
    if type(player) ~= "table" or player.gameState == 0 then return seatName(1) .. " is in a battle" end
    if battle and battle.DEBRIEF_PAGES[menuPage] then return seatName(1) .. " is still reading the battle report" end
    if not campaign.enter() then return seatName(1) .. "'s co-op save doesn't open" end
    local sheet = campaign.cleanSheet(msg.sheet)
    if not sheet then return "Your campaign didn't arrive, try again" end
    if campaign.noteFlags(seat, "sheet", campaign.sheetFlags(msg.sheet)) then return nil end -- (sent away: refuseEdited)
    local saved = campaign.guestSave(campaign.personIn(seat))
    if not (saved and campaign.underWay(saved) and type(saved.coopOp) == "table") then saved = nil end
    local sector, diff, hold = tonumber(msg.sector), tonumber(msg.diff), msg.hold == true
    if saved then sector, diff, hold = saved.coopOp.sector, saved.coopOp.diff, saved.coopOp.hold end
    -- (a German war: the mission he picked says where and how hard)
    local war = not saved and campaign.warSide == "german" and ops.cleanOffer(msg.war) or nil
    -- (a German war has six difficulties, the campaign's own five: BRUTAL is the last a war pays by here; its own
    -- level stays in war.level)
    if war then sector, diff, hold = ops.sectorOf(war.map), math.min(tonumber(war.level) or 2, 4), false end
    if not saved and not war and campaign.warSide == "german" and ops.germanWar() then return "No such mission" end
    if not ops.sector(sector) or not ops.DIFFS[diff or 0] then return "No such mission" end
    if not saved then
        if not war and not ops.playable(sheet, sector) then return ops.whyNot(sheet, sector) end
        if hold and not ops.encircled(sheet) then return "A Hold is for a war that is encircled" end
        local closed = campaign.closedFor(diff)
        if closed then return closed end
    end
    local op = ops.brief(saved or sheet, sector, diff, saved ~= nil, hold, war)
    net.resetReady()
    lobby.room = { title = "CAMPAIGN", back = lobby.getPage(), op = op, saved = saved, leader = seat, start = function()
        if not campaign.openGuest(seat, sheet) then return notice("That campaign couldn't be opened") end
        lobby.launch(op)
    end }
    lobby.pick, lobby.squadsAt, lobby.fieldFocus = nil, nil, false
    net.setStage("CAMPAIGN", op)
    lobby.returnPage = lobby.getPage()
    menuPage = lobby.getRoomPage()
    mouseOverText = ""
end

-- Hardcore D-Day (ops.canHardcore): the game host's switch in the ready room, off for every new mission
local function canHardcore(op) return op and not op.resume and ops.canHardcore(op.sector, op.hold, op.war) end
local function flipHardcore()
    local op = lobby.room and lobby.room.op
    if not canHardcore(op) then return end
    op.hardcore = not op.hardcore or nil
    net.resetReady() -- a READY is for the battle it was given to
end
function coopHardcoreButton()
    if not starting() or not canHardcore(roomOp()) then return end
    click()
    if net.role == "client" then return net.sendToHost({ t = "hardcore" }) end
    flipHardcore()
end

-- Messages of the game host. True if it was one (also when it came too late to matter).
function lobby.onClientMessage(seat, msg)
    local t = msg.t
    if t ~= "deploy" and t ~= "start" and t ~= "cancel" and t ~= "abandon" and t ~= "hardcore" then return false end
    if seat ~= net.leader then return true end
    local room, why = lobby.room, nil
    if t == "deploy" then
        why = openFor(seat, msg)
    elseif t == "start" and room and room.op then
        why = lobby.startRoom()
    elseif t == "hardcore" then
        flipHardcore()
    elseif t == "cancel" and room and room.op then
        lobby.cancelRoom()
    elseif t == "abandon" and not room and type(player) == "table" and player.gameState ~= 0 and not campaign.guest then
        campaign.abandonGuest(seat)
    end
    if why then net.sendTo(seat, { t = "note", text = why }) end
    return true
end

-- The server host's pick, on the lobby's cards.
function lobby.canLead(i)
    return net.role == "host" and not net.stage and net.playerCount() > 1 and net.seats[i] ~= nil and net.leader ~= i
end
for i = 1, 4 do
    _G["coopLead" .. i .. "Button"] = function()
        if not lobby.canLead(i) then return end
        click()
        net.setLeader(i)
        notice(i == 1 and "Your own campaign is played again" or seatName(i) .. " is the game host: missions are played on their campaign")
    end
end

-- The battle under way that the map is about: this player's own, or, for the game host on a
-- teammate's server, the one kept there. Returns { sector, diff } or nil, and true if it is kept there.
function lobby.battleUnderWay()
    local p = campaign.profile
    if type(p) == "table" and campaign.underWay(p) then return type(p.coopOp) == "table" and p.coopOp or {}, false end
    if net.role == "client" and leading() and net.resume then return net.resume, true end
end

-- The side co-op Classic plays: the host's pick (a teammate sees the host's), or nil without
-- German Side, or with one too old to draw its button here. Then there is no switch.
function lobby.side()
    local gs = rawget(_G, "germanSide")
    if type(gs) ~= "table" or type(gs.drawSideButton) ~= "function" then return nil end
    if net.role == "client" then return net.side end
    return campaign.side()
end

-- Host: who keeps everyone from playing as the Germans, in words, or nil. (Whoever comes later without the mod isn't let in
-- while they are picked: coop_net.lua, the hello.)
function lobby.sideBlock()
    if net.role ~= "host" then return nil end
    local out = {}
    for seat = 2, net.MAX_SEATS do
        local gap, needs = nil, nil
        if net.seats[seat] then gap, needs = net.sideGap(net.sideMods[seat]) end
        if gap then
            out[#out + 1] = seatName(seat) .. (gap == "version" and " has German Side " .. net.sideMods[seat] .. ", you have " .. needs
                or " doesn't have the German Side mod")
        end
    end
    return #out > 0 and table.concat(out, ". ") or nil
end

local saidBlock = -99
local function sideClick(side)
    if net.role == "client" or net.role == "connecting" or lobby.room or lobby.side() == side then return end
    local block = side == "german" and lobby.sideBlock()
    if block then
        notice(block)
        if love.timer.getTime() - saidBlock > 10 then -- (in everyone's chat, so he knows what to get)
            saidBlock = love.timer.getTime()
            net.announce("Playing as the Germans needs the same German Side mod for everyone. " .. block, 2)
        end
        return
    end
    if campaign.chooseSide(side) then
        click()
        net.setSide(side)
    end
end
function coopSide_usButton() sideClick("us") end
function coopSide_germanButton() sideClick("german") end

-- The Classic settings (coop_defense.lua SETTINGS) as this window shows them: the rows and the pick. The host sees his
-- own (in the room for a battle carried on: that one's), a teammate the host's. Nil when there are none to show.
function lobby.classicSettings()
    local d = mnbCoop and mnbCoop.defense
    if type(d) ~= "table" or not d.SETTINGS then return nil end
    if net.role == "client" then return net.classic and d.SETTINGS, net.classic end
    local room = lobby.room and lobby.room.classic
    return d.SETTINGS, type(room) == "table" and room or d.pick()
end

-- whether the room's card shows them, and whether they can be changed here
local function settingsShown()
    if net.role == "client" then return net.classic ~= nil and net.classic.room == true, false end
    local classic = lobby.room and lobby.room.classic
    return classic ~= nil, classic == "pick"
end

-- the teammates' copy (host)
function lobby.tellSettings()
    local rows, pick = lobby.classicSettings()
    if rows then net.setClassic(pick, (settingsShown())) end
end

local function stepSetting(k, by)
    local _, mine = settingsShown()
    if not mine then return end
    click()
    mnbCoop.defense.step(k, by)
    net.resetReady() -- a READY is for the battle it was given to
end
for k = 1, 3 do
    _G["coopSetBack" .. k .. "Button"] = function() stepSetting(k, -1) end
    _G["coopSetNext" .. k .. "Button"] = function() stepSetting(k, 1) end
end

-- Every frame: teammates follow the host's ready room in and out; a host who lost the lobby leaves it.
function lobby.updateRoom()
    -- a Hold in the ready room: everyone brings all six (campaign.share)
    local rop = roomOp()
    campaign.holding = (menuPage == lobby.getRoomPage() and type(rop) == "table" and rop.hold) or nil
    if net.role == "host" then
        -- (the main menu's switch picks the side here too: with somebody in the lobby who can't, back to the Americans)
        local block = campaign.side() == "german" and not lobby.room and lobby.sideBlock()
        if block and campaign.chooseSide("us") then notice("Back to the U.S. Army. " .. block) end
        net.setSide(campaign.side())
        lobby.tellSettings()
        local now = love.timer.getTime()
        if not campaign.guest and now - (lobby.resumeAt or -10) > 1 then
            -- a battle of the game host's kept here: his map offers it
            lobby.resumeAt = now
            local saved = net.leader ~= 1 and campaign.guestSave(campaign.personIn(net.leader))
            local op = saved and campaign.underWay(saved) and saved.coopOp
            net.setResume(type(op) == "table" and ops.brief(saved, op.sector, op.diff, true) or nil)
        end
    end
    -- Back on the mod options opened from OPTIONS: to the lobby, not the main menu
    if lobby.optionsFrom then
        local menu = modMenu()
        if menuPage == 1 then
            menuPage = lobby.optionsFrom
            mouseOverText = ""
            lobby.optionsFrom = nil
        elseif not (menu and menuPage == menu.PAGE_MOD_OPTIONS) then
            lobby.optionsFrom = nil
        end
    end
    local room = lobby.getRoomPage()
    local battle = mnbCoop and mnbCoop.battle
    if battle and battle.viewing then return end -- the battle has begun (or a report is still open)
    if lobby.room then
        if net.role ~= "host" and not ((lobby.room.op or lobby.room.classic) and net.role == "offline") then
            closeRoom(lobby.room.back)
        elseif lobby.room.leader and lobby.room.leader ~= net.leader then
            lobby.cancelRoom() -- the game host left: his mission goes with him
        elseif menuPage ~= room then
            -- the host left the room another way (Back, Esc, the main menu): it's closed for
            -- everyone, nobody stays in it, and the READYs given in it are gone (otherwise the
            -- next start goes straight through, skipping the ready)
            closeRoom(nil)
            net.resetReady()
        elseif lobby.room.op and love.timer.getTime() - (lobby.squadsAt or 0) > 0.25 then
            lobby.squadsAt = love.timer.getTime()
            lobby.squads = campaign.goingCards(lobby.room.saved)
            net.setSquads(lobby.squads)
        end
        return
    end
    if net.role == "client" and net.stage then
        if menuPage ~= room and not (type(player) == "table" and player.gameState == 0) then
            lobby.fieldFocus, lobby.pick = false, nil
            if net.op and not campaign.active then campaign.enter() end -- your soldiers are picked here
            lobby.returnPage = lobby.getPage()
            menuPage = room
            mouseOverText = ""
        end
    elseif menuPage == room then
        -- the host started or cancelled (or we left): back to the lobby, or, for the game host, the map
        menuPage = net.role == "client" and leading() and campaign.active and lobby.getHubPage() or lobby.getPage()
        mouseOverText = ""
    end
end

function coopRoomReadyButton()
    click()
    net.setReady(not net.myReady())
end

-- The room's mission starts (host). Returns why not, or nil.
function lobby.startRoom()
    local room = lobby.room
    if not net.readyToStart() then return "Waiting for " .. table.concat(net.notReady(), ", ") .. " to press READY" end
    -- (someone may have joined since the mission was picked)
    local closed = room.op and not room.op.resume and campaign.closedFor(room.op.diff)
    if closed then return closed end
    click()
    local starter = net.seats[net.starter()]
    if starter then starter.ready = true end -- (START is their READY, for the game's own start further on)
    closeRoom(room.back)
    lobby.passing = true
    local ok, err = pcall(room.start)
    lobby.passing = false
    if not ok then print("[mnb_coop] start from the ready room: " .. tostring(err)) end
end

function coopRoomStartButton()
    if not starting() then return end
    if net.role == "client" then -- the game host, on a teammate's server
        local missing = net.notReady()
        if #missing > 0 then return notice("Waiting for " .. table.concat(missing, ", ") .. " to press READY") end
        click()
        return net.sendToHost({ t = "start" })
    end
    if not lobby.room then return end
    local ready = net.allReady()
    local why = lobby.startRoom()
    if why and ready then notice(why) end -- (net.readyToStart names who's missing itself)
end

function lobby.cancelRoom()
    local room = lobby.room
    closeRoom(room and room.back or lobby.getPage())
    net.resetReady()
end

function coopRoomCancelButton()
    click()
    if net.role == "client" then return net.sendToHost({ t = "cancel" }) end
    lobby.cancelRoom()
end

-- Who goes: click one of yours who is going and one who stays home, and they trade places. A
-- soldier at home clicked on his own takes the last going one's place.
local function cardClick(k)
    local op = lobby.room and lobby.room.op or net.op
    if not op or op.resume or not campaign.active or campaign.underWay() then return end
    local share = campaign.share()
    local function goes(n) return n <= share end
    click()
    if not lobby.pick and goes(k) then
        lobby.pick = k
        return
    end
    local other = lobby.pick or share
    lobby.pick = nil
    if other == k then return end
    if goes(other) == goes(k) then
        lobby.pick = k
        return
    end
    campaign.swapCards(campaign.PRIORITY[other], campaign.PRIORITY[k])
    lobby.squadsAt = nil -- shown at once
end
for k = 1, 6 do _G["coopSoldier" .. k .. "Button"] = function() cardClick(k) end end

-- ---------------------------------------------------------------- the campaign map
lobby.area, lobby.sector, lobby.diffPick = 1, 1, 2
lobby.view = nil -- what the map shows now; it glides to the area's own view

local function openMap()
    local p = campaign.profile
    local op = type(p.coopOp) == "table" and p.coopOp or nil
    lobby.sector = campaign.underWay(p) and op and op.sector or ops.current(p)
    lobby.diffPick = op and ops.DIFFS[op.diff] and op.diff or lobby.diffPick
    lobby.area = ops.sector(lobby.sector).area
    lobby.view = nil
end

for i in ipairs(ops.AREAS) do
    _G["coopArea" .. i .. "Button"] = function()
        click()
        lobby.area = i
        -- the area's first sector still to be won, else its first
        local pickOne
        for k, s in ipairs(ops.SECTORS) do
            if s.area == i and (not pickOne or (not ops.secured(campaign.profile, k) and ops.secured(campaign.profile, pickOne))) then pickOne = k end
        end
        lobby.sector = pickOne
    end
end
for i in ipairs(ops.SECTORS) do
    _G["coopSector" .. i .. "Button"] = function()
        click()
        lobby.sector = i
    end
end
for d in ipairs(ops.DIFFS) do
    _G["coopDiff" .. d .. "Button"] = function()
        click()
        lobby.diffPick = d
    end
end

-- Tactical Advantage: new battle conditions for the difficulty picked (ops.reroll)
local REROLL = { x = INFO.x + 182, y = INFO.y + 408, w = INFO.w - 198, h = 36 }
function coopRerollButton()
    local p = campaign.profile
    if type(p) ~= "table" or lobby.battleUnderWay() then return end
    if ops.reroll(p, lobby.diffPick) then
        pcall(function() buffSound:clone():play() end)
        campaign.save()
    else
        local _, _, why = ops.rerollState(p, lobby.diffPick)
        if why then notice(why) end
    end
end

local function deploy(hold, war)
    if not leading() then return notice(seatName(net.leader) .. " picks the missions") end
    if net.role == "client" then
        -- the game host on a teammate's server: that machine opens the ready room and plays the battle
        local p = campaign.profile
        if type(p) ~= "table" then return end
        if campaign.underWay(p) then return notice("You left a battle of your own: give it up, or host a lobby to carry it on") end
        if not net.resume and not war then
            if not ops.playable(p, lobby.sector) then return notice(ops.whyNot(p, lobby.sector)) end
            local closed = campaign.closedFor(lobby.diffPick)
            if closed then return notice(closed) end
        end
        click()
        campaign.sendRoster() -- (the soldiers as they are now)
        return net.sendToHost({ t = "deploy", sector = lobby.sector, diff = lobby.diffPick, sheet = campaign.sheet(p), hold = hold or nil,
            war = war })
    end
    local ok, why = lobby.openRoom(war and ops.sectorOf(war.map) or lobby.sector, war and math.min(tonumber(war.level) or 2, 4) or lobby.diffPick, hold, war)
    if ok then click() elseif why then notice(why) end
end

function coopDeployButton() deploy(false) end

-- (plans/front-line.md topic 7) Encircled: HOLD beside DEPLOY, the only way out of the pocket.
function lobby.holdShown(p)
    return type(p) == "table" and ops.encircled(p) and not lobby.battleUnderWay() and ops.playable(p, lobby.sector)
end

function coopHoldButton()
    if not lobby.holdShown(campaign.profile) then return end
    deploy(true)
end

-- A German war (German Side; owner, 2026-12-24): three missions to choose from instead of the map, as in a war alone.
for k = 1, 3 do
    _G["coopWarTake" .. k .. "Button"] = function()
        local offer = not lobby.battleUnderWay() and ops.offer(campaign.profile, k)
        if offer then deploy(false, offer) end
    end
end

-- three others, for a day and some ground (your own war, so only when it is the one being played)
function coopWarWaitButton()
    local p, g = campaign.profile, ops.germanWar()
    if not g or not ops.warOf(p) or not leading() or lobby.battleUnderWay() then return end
    local ok, days = g.wait(p)
    if ok then
        click()
        if tonumber(days) and days > 0 then notice(days .. (days == 1 and " day has" or " days have") .. " passed. Your men drilled through it") end
        ops.warOf(p)
        campaign.save()
    end
end

-- the four restarts, behind one button there
lobby.startOver = false
function coopStartOverButton()
    click()
    lobby.startOver = not lobby.startOver
end

-- giving up a battle under way takes two clicks within 3 seconds
function coopAbandonButton()
    click()
    if not lobby.restartArmed("abandon") then
        lobby.restartKind, lobby.restartAt = "abandon", love.timer.getTime()
        return
    end
    lobby.restartKind = nil
    local _, there = lobby.battleUnderWay()
    if there then return net.sendToHost({ t = "abandon" }) end
    campaign.abandon()
end

-- The four restarts (campaign.restart). Each needs two clicks within 3 seconds.
lobby.RESTARTS = {
    { kind = "war", label = "New war", done = "New war: the map starts over, your career and soldiers came along",
        tip = "Back to Omaha Beach: every sector has to be won again.\nYour career, ribbons and soldiers stay.\nAfter a war won, the Germans of the next are a step tougher on every difficulty." },
    { kind = "career", label = "New career", done = "New career: rank, abilities and ribbons start over",
        tip = "Your rank, XP, commander abilities, ribbons and co-op Classic rank start over.\nThe map and your soldiers stay." },
    { kind = "squad", label = "New squad", done = "New squad: six new rookies",
        tip = "Six new rookies replace your soldiers.\nThe map and your career stay." },
    { kind = "fresh", label = "Fresh start", done = "Fresh start: everything starts over",
        tip = "Everything starts over: the map, your career, your Classic rank and your soldiers." },
}
lobby.restartKind, lobby.restartAt = nil, 0

function lobby.restartArmed(kind)
    return lobby.restartKind == kind and love.timer.getTime() - lobby.restartAt < 3
end

local function restartClick(r)
    click()
    if not lobby.restartArmed(r.kind) then
        lobby.restartKind, lobby.restartAt = r.kind, love.timer.getTime()
        return
    end
    lobby.restartKind = nil
    local ok, why = campaign.restart(r.kind)
    notice(ok and r.done or (r.label .. ": " .. tostring(why)))
    if ok then
        menuPage, lobby.startOver = lobby.getHubPage(), false
        openMap()
    end
    mouseOverText = ""
end
for _, r in ipairs(lobby.RESTARTS) do
    _G["coopRestart_" .. r.kind .. "Button"] = function() restartClick(r) end
end

-- ---------------------------------------------------------------- tabs
-- { id, label, tooltip } in order. The tab of the screen that shows is lit.
local function tabs()
    local out = {
        { "lobby", "LOBBY", "Who is here, and the two modes" },
        { "campaign", "CAMPAIGN", campaign.wantedSide() == "german" and "The front, and the three missions to choose from"
            or "The map of the front: pick the next mission" },
        { "unit", "UNIT", "The German unit your soldiers belong to" },
        { "doctrine", "DOCTRINE", "The map of your unit: points from missions, for steps that help your men" },
        { "classic", "CLASSIC", canStart() and "Co-op Classic: pick a mode" or "The host starts Classic", not canStart() },
        { "squad", "SQUAD", "Your six soldiers: gear, perks, names" },
        { "command", "COMMAND", "Your own tree: points from your soldiers' XP" },
        { "career", "CAREER", "Your co-op career: ranks, ribbons and records,\ncampaign and Classic together" },
        { "options", "OPTIONS", "Co-op settings" },
    }
    local shown = {}
    for _, t in ipairs(out) do
        -- (the command tree is switched off for now: coop_command.lua; units are a German war's)
        if not (t[1] == "command" and not campaign.command.ENABLED) and not (t[1] == "unit" and campaign.wantedSide() ~= "german")
            and not (t[1] == "doctrine" and not doctrine()) then
            shown[#shown + 1] = t
        end
    end
    return shown
end

-- the game's menu kit (trenchUI.lua) and its top bar (menuChrome.lua); false without them
local kit, chrome
local function gameKit()
    if kit == nil then
        local ok, a = pcall(require, "includes/trenchUI")
        local okc, b = pcall(require, "includes/menuChrome")
        kit = ok and okc and type(a) == "table" and type(b) == "table" and type(a.text) == "function"
            and type(b.brand) == "function" and type(b.back) == "function" and a or false
        chrome = kit and b
    end
    return kit
end
local function tabFont() return gameKit() and kit.font(20) or ui.font("mid") end

local function tabRects()
    local font, x, out = tabFont(), TABS_X, {}
    for _, t in ipairs(tabs()) do
        local w = font:getWidth(t[2]) + 30
        out[#out + 1] = { id = t[1], label = t[2], tip = t[3], off = t[4], x = x, y = 0, w = w, h = BAR_H }
        x = x + w
    end
    return out
end

-- With the tabs there, the game's panels don't need their RETURN TO MNB (the lobby's Back leaves co-op).
function lobby.hidesBack() return screen() == "game" and menuPage ~= 7 end
if gameKit() then
    local back = chrome.back
    function chrome.back(...)
        if lobby.hidesBack() then return false end
        return back(...)
    end
end

function coopTab_lobbyButton()
    if screen() == "lobby" then return end
    click()
    menuPage = lobby.getPage()
    mouseOverText = ""
end
function coopTab_campaignButton() if screen() ~= "campaign" then coopCampaignButton() end end
function coopTab_classicButton() if menuPage ~= 13 then coopClassicButton() end end
function coopTab_careerButton() coopCareerButton() end
function coopTab_squadButton() coopSquadButton() end
function coopTab_unitButton() if screen() ~= "unit" then coopUnitButton() end end
function coopTab_doctrineButton() if screen() ~= "doctrine" then coopDoctrineButton() end end
function coopTab_commandButton() if screen() ~= "command" then coopCommandButton() end end
function coopTab_optionsButton() coopOptionsButton() end

-- ---------------------------------------------------------------- the party's cards
local seatCard, isMe -- defined with the drawing code below

local function seatTip(i)
    local s = seatCard(i)
    if not s then return net.role == "host" and "An open seat" or "" end
    local lines = { s.name }
    local show = profile.showcaseText(s.show)
    if show ~= "" then lines[#lines + 1] = show end
    if s.ping and not isMe(i) then lines[#lines + 1] = "Ping " .. math.floor(s.ping) .. " ms" end
    if net.role ~= "offline" and s.where and net.WHERE[s.where] then lines[#lines + 1] = net.WHERE[s.where][2] end
    if net.leader ~= 1 and i == 1 then lines[#lines + 1] = "Server host: everyone is connected to them, and the battles run on their PC" end
    if net.leader ~= 1 and i == net.leader then lines[#lines + 1] = "Game host: missions are played on their campaign, and they pick them" end
    -- the mod check: the host sees each teammate's differences, a teammate sees theirs on the host's card
    local diffs = lobby.modDiffsFor(i)
    if diffs then
        lines[#lines + 1] = modcheck.summary(diffs)
        for _, l in ipairs(modcheck.lines(diffs, 6)) do lines[#lines + 1] = "  " .. l end
    end
    -- what the host's fair-play checks found (coop_integrity.lua), for everyone to see
    if (not isMe(i) or s.flags) and campaign.integrity then
        for _, l in ipairs(campaign.integrity.tipLines(s)) do lines[#lines + 1] = l end
    end
    -- a teammate, on the host's card: the host's mod settings that count in its battle
    local sync = mnbCoop and mnbCoop.settings
    if net.role == "client" and i == 1 and sync and net.isOn("hostSettings", true) then
        local oks, list = pcall(sync.lines, 6)
        if oks and #list > 0 then
            lines[#lines + 1] = "The host's mod settings, used in its battle:"
            for _, l in ipairs(list) do lines[#lines + 1] = "  " .. l end
        end
    end
    if s.mod then lines[#lines + 1] = "Moderator: can mute players and remove them" end
    -- (the host's count of this player's blasts that would have hurt another player's men: coop_guard.lua)
    local guard = net.role == "host" and mnbCoop and mnbCoop.guard
    local stopped = guard and guard.blocked[i] or 0
    if stopped > 0 then lines[#lines + 1] = "Blasts that would have hit a teammate's men, stopped: " .. stopped end
    if s.muted then lines[#lines + 1] = "Muted: their chat isn't passed on" end
    if isMe(i) then
        lines[#lines + 1] = "Click to change what your card shows"
    elseif lobby.canModerate(i) then
        lines[#lines + 1] = "Click for moderation (moderator, mute, remove)"
    end
    return table.concat(lines, "\n")
end

-- ---------------------------------------------------------------- moderation (1.9.0)
-- The host and moderators (coop_net.lua, net.isModerator) click another player's card: a small
-- menu on it. MODERATOR (the host only), MUTE / UNMUTE, REMOVE (two clicks). In a battle the same
-- is typed in the chat: /kick, /mute, /unmute, /mod NAME (coop_comms.lua).
function lobby.canModerate(i)
    if isMe(i) or i == 1 or not net.seats[i] or not net.isModerator(net.mySeat) then return false end
    return net.role == "host" or not net.seats[i].mod
end

local function cardMenuItems(i)
    local s = net.seats[i]
    if not s then return {} end
    local items = {}
    if net.role == "host" then items[#items + 1] = { "coopCardMod", s.mod and "NOT A MODERATOR" or "MAKE MODERATOR" } end
    items[#items + 1] = { "coopCardMute", s.muted and "UNMUTE CHAT" or "MUTE CHAT" }
    local armed = lobby.kickArm == i and love.timer.getTime() - (lobby.kickArmAt or 0) < 3
    items[#items + 1] = { "coopCardKick", armed and "CLICK AGAIN: REMOVE" or "REMOVE FROM LOBBY", armed }
    return items
end

local function cardMenuRect(i)
    local n = #cardMenuItems(i)
    return CARD.x + (i - 1) * CARD.step + 12, CARD.y + 40, CARD.w - 24, n * 36 + 8
end

local function cardMenuHovered()
    local i = lobby.cardMenu
    if not i then return false end
    local x, y, w, h = cardMenuRect(i)
    return ui.hovered(x, y, w, h)
end

function coopCardModButton()
    local i = lobby.cardMenu
    if not (i and net.seats[i]) then return end
    click()
    net.setModerator(i, not net.seats[i].mod)
end

function coopCardMuteButton()
    local i = lobby.cardMenu
    if not (i and net.seats[i]) then return end
    click()
    net.sendModAction(net.seats[i].muted and "unmute" or "mute", i)
end

function coopCardKickButton()
    local i = lobby.cardMenu
    if not (i and net.seats[i]) then return end
    click()
    -- removing a player takes two clicks within 3 seconds
    if lobby.kickArm == i and love.timer.getTime() - (lobby.kickArmAt or 0) < 3 then
        lobby.kickArm, lobby.cardMenu = nil, nil
        net.sendModAction("kick", i)
    else
        lobby.kickArm, lobby.kickArmAt = i, love.timer.getTime()
    end
end

local function seatClick(i)
    if lobby.canModerate(i) then
        if lobby.cardMenu == i and cardMenuHovered() then return end -- (a click on the menu, under it the card)
        click()
        lobby.cardMenu = lobby.cardMenu ~= i and i or nil
        lobby.kickArm = nil
        return
    end
    if isMe(i) then
        click()
        profile.loadSettings()
        profile.nextShowcase()
        lobby.preview = nil
        net.refreshCard()
    elseif net.role == "host" and lobby.steam and lobby.steam.ok then
        coopInviteButton() -- an open seat
    end
end
for i = 1, 4 do
    _G["coopSeat" .. i .. "Button"] = function() seatClick(i) end
    _G["coopChip" .. i .. "Button"] = function() end -- (the small ones in the header only tell)
end

-- ---------------------------------------------------------------- the connection panel
-- Its buttons, by state: { label name, text, tooltip, x, y, w, h, look }. Places are inside CONN.
local function connButtons()
    local x, w, half = 20, CONN.w - 40, (CONN.w - 48) / 2
    if net.role == "host" then
        local list = {
            { "coopCopy", "COPY ADDRESS", "Copy the address above to send it to your teammates (Ctrl+C)", x, 176, half, 36 },
            (profile.settings.shareAddress or "") == ""
            and { "coopPaste", "USE ANOTHER", "Share another address instead: paste your playit.gg one\nfrom the clipboard (Ctrl+V)", x + half + 8, 176, half, 36 }
            or { "coopLocal", "USE MY OWN", "Back to this game's own address", x + half + 8, 176, half, 36 },
            { "coopLeave", "CLOSE LOBBY", "Close the lobby; everyone is disconnected", x + half + 8, 218, half, 36 },
        }
        if net.joinCode then
            list[#list + 1] = { "coopNewCode", "NEW CODE", "Make a new join code. Players already in stay;\nanyone with the old address can't join any more.", x, 218, half, 36 }
        end
        if listedAs() then
            local mode = listMode()
            for k, l in ipairs(LISTING) do
                list[#list + 1] = { "coopListing" .. l.mode, l.label, l.tip, x + (k - 1) * 116, 122, 108, 28, { on = mode == l.mode } }
            end
        end
        list[#list + 1] = (lobby.steam and lobby.steam.ok)
            and { "coopInvite", "INVITE A FRIEND", "Steam's invite window: friends who accept join this lobby.\n" ..
                "They also see Join Game on you in their Steam friends list.\nNo address, no port, no playit.gg.", x, 270, w, 46, { primary = true } }
            or { "coopHelp", "HOW TO PLAY ONLINE", "Steam isn't available here. Run playit.gg, make a UDP tunnel to port " .. port() ..
                ",\npaste its address with USE ANOTHER, then COPY ADDRESS and send it.", x, 270, w, 46 }
        return list
    elseif net.role == "client" then
        return { { "coopLeave", "LEAVE LOBBY", "Leave this lobby", x, 270, w, 46 } }
    elseif net.role == "connecting" then
        return { { "coopLeave", "CANCEL", "Stop connecting", x, 270, w, 46 } }
    end
    return {
        { "coopJoin", "JOIN", "Join the host whose address is in the box above (Enter)", x, 106, half, 36 },
        { "coopPaste", "PASTE", "Paste the host's address from the clipboard (Ctrl+V)", x + half + 8, 106, half / 2 - 4, 36 },
        { "coopClear", "CLEAR", "Empty the address box", x + half + 12 + half / 2, 106, half / 2 - 4, 36 },
        { "coopHost", "HOST A LOBBY", "Open a lobby for up to " .. net.MAX_SEATS .. " players. Your Steam friends can join from\n" ..
            "their friends list; others need your address (UDP port " .. port() .. ").", x, 270, w, 46, { primary = true } },
    }
end

-- ---------------------------------------------------------------- buttons
-- Each label X maps to the global function XButton() (the game's convention).
local function addButton(x, y, w, h, label, tip)
    buttons[#buttons + 1] = Button.new(x, y, w, h, label, "active", true, tip or "")
end

local function sectorAt(i)
    local s, view = ops.SECTORS[i], lobby.view or map.VIEWS[lobby.area]
    return map.point(MAP.x, MAP.y, MAP.w, MAP.h, view, s.lon, s.lat)
end

-- the box of Classic setting k on the room's card: its left half is one back, its right half one on
local SET = { y = 322, h = 34, step = 42, label = 96 }
local function settingBox(k)
    local down = lobby.side() and 10 or 0 -- (German Side's line is above them)
    return BRIEF.x + 16 + SET.label, BRIEF.y + SET.y + down + (k - 1) * SET.step, BRIEF.w - 32 - SET.label, SET.h
end

local function registerRoom()
    local op = lobby.room and lobby.room.op or net.op
    if op and campaign.active and not op.resume then
        local me = 0
        for i = 1, net.MAX_SEATS do
            if seatCard(i) then
                me = me + 1
                if isMe(i) then break end
            end
        end
        local y = ROW.y + (me - 1) * ROW.step
        local share = campaign.share()
        for k = 1, 6 do
            local s = campaign.cardSoldier(campaign.profile, campaign.PRIORITY[k])
            if type(s) == "table" then
                addButton(ROW.x + SOLDIER.x + (k - 1) * SOLDIER.step, y + SOLDIER.y, SOLDIER.w, SOLDIER.h, "coopSoldier" .. k,
                    tostring(s.name) .. ", level " .. tostring(s.level or 1) ..
                    (k <= share and "\nGoes. Click him, then one who stays home, to swap them" or "\nStays home (half the XP). Click to send him instead"))
            end
        end
    end
    for k, id in ipairs(op and op.bc or {}) do
        addButton(BRIEF.x + 16, BRIEF.y + 318 + (lobby.briefDown or 0) + (k - 1) * 44, BRIEF.w - 32, 40, "coopNothing", tostring(rawget(_G, "conditionText_" .. id) or ""))
    end
    if canHardcore(op) or op and op.hardcore then
        addButton(BRIEF.x + 16, BRIEF.y + 474, BRIEF.w - 32, 34, starting() and canHardcore(op) and "coopHardcore" or "coopNothing",
            "More Germans, real mortars, maybe tanks. No extra XP")
    end
    local _, mine = settingsShown()
    for k = 1, mine and 3 or 0 do
        local x, y, w, h = settingBox(k)
        addButton(x, y, w / 2, h, "coopSetBack" .. k)
        addButton(x + w / 2, y, w / 2, h, "coopSetNext" .. k)
    end
    if starting() then
        addButton(BIG.x, BIG.y, BIG.w, BIG.h, "coopRoomStart", net.allReady() and "Start for everyone" or "Waits for every teammate's READY")
    else
        addButton(BIG.x, BIG.y, BIG.w, BIG.h, "coopRoomReady", net.myReady() and "Take back your ready" or "Tell the others you are ready")
    end
    if starting() or canStart() then
        addButton(40, 684, 90, 30, "coopRoomCancel", "Back to choosing; nobody starts")
    else
        addButton(40, 684, 160, 30, "coopLeave", "Leave this lobby")
    end
end

-- A German war's page (German Side draws the cards and the front: script_coopWar.lua): three missions, and along the
-- bottom the restarts, today's conditions and ASK FOR OTHERS.
local WAR = { y = 682, h = 30, over = { x = 136, w = 124 }, bc = { x = 392, step = 36 }, reroll = { x = 508, w = 130 }, ask = { x = 1040, w = 200 },
    box = { x = 340, y = 236, w = 600, h = 220 }, menu = { x = 136, y = 552, w = 250, h = 118 } }
local function restartAt(i) return WAR.menu.x + 12 + (i - 1) % 2 * 115, WAR.menu.y + 38 + math.floor((i - 1) / 2) * 37, 109, 32 end
local WAR_TIP = "The war starts over: day 1, the front in Normandy.\nYour career, ribbons and soldiers stay."

local function registerWar(p, war)
    local g, B = ops.germanWar(), WAR.box
    addButton(40, 684, 80, 30, "coopHubBack", "Back to the lobby")
    addButton(WAR.over.x, WAR.y, WAR.over.w, WAR.h, "coopStartOver", "A new war, career or squad")
    if lobby.startOver then -- (over the cards: nothing under it can be pressed)
        for i, r in ipairs(lobby.RESTARTS) do
            local x, y, w, h = restartAt(i)
            addButton(x, y, w, h, "coopRestart_" .. r.kind, lobby.restartArmed(r.kind) and ("Click again: " .. r.label:upper() .. " now")
                or ((r.kind == "war" and WAR_TIP or r.tip) .. "\nThe old save is kept as a backup."))
        end
        return
    end
    if lobby.battleUnderWay() then
        addButton(B.x + 40, B.y + 150, 250, 42, "coopDeploy", "To the ready room, with everyone in the lobby")
        addButton(B.x + 310, B.y + 150, 250, 42, "coopAbandon",
            "It counts as lost: the front moves toward Berlin.\nWho fell stays dead, the others come home.")
        return
    end
    if war.over then
        addButton(B.x + 175, B.y + 150, 250, 42, "coopRestart_war", WAR_TIP)
        return
    end
    for k, id in ipairs(ops.shown(war.bc)) do
        addButton(WAR.bc.x + (k - 1) * WAR.bc.step, WAR.y, 32, 32, "coopNothing",
            tostring(rawget(_G, "conditionTitle_" .. id) or "") .. "\n" .. tostring(rawget(_G, "conditionText_" .. id) or ""))
    end
    local skill, _, why = ops.rerollState(p, lobby.diffPick)
    if skill then
        addButton(WAR.reroll.x, WAR.y, WAR.reroll.w, WAR.h, "coopReroll", "Tactical Advantage: new conditions for today" .. (why and ("\n" .. why) or ""))
    end
    if not leading() then return end
    for k = 1, 3 do
        local x, y, w, h = g.cardButton(k)
        addButton(x, y, w, h, "coopWarTake" .. k, "")
    end
    addButton(WAR.ask.x, WAR.y, WAR.ask.w, WAR.h, "coopWarWait", "Three other missions.\n" .. (g.askWords and g.askWords(p) or "A day passes and they gain some ground."))
end

local function registerMap()
    local p = campaign.profile
    local war = ops.warOf(p)
    if war then return registerWar(p, war) end
    for i, name in ipairs(ops.AREAS) do
        addButton(AREA.x, AREA.y + (i - 1) * AREA.step, AREA.w, AREA.h, "coopArea" .. i, "Look at " .. name:lower():gsub("^%l", string.upper))
    end
    for i, s in ipairs(ops.SECTORS) do
        local x, y = sectorAt(i)
        if s.area == lobby.area and map.inside(MAP.x, MAP.y, MAP.w, MAP.h, x, y) then
            addButton(x - 16, y - 16, 32, 32, "coopSector" .. i, "")
        end
    end
    local under = lobby.battleUnderWay()
    if not under then
        for d, D in ipairs(ops.DIFFS) do
            local names = {}
            for k, id in ipairs(ops.shown(ops.conditions(p, lobby.sector, d))) do names[k] = tostring(rawget(_G, "conditionTitle_" .. id) or "") end
            addButton(DIFF.x + (d - 1) * DIFF.step, DIFF.y, DIFF.w, DIFF.h, "coopDiff" .. d,
                D.text .. "\n" .. ops.xpText(d) .. ".\nConditions: " .. table.concat(names, ", ") .. (D.finished and "\n" .. (campaign.closedFor(d) or "Open: everyone here has won the war once.") or ""))
        end
        for k, id in ipairs(ops.shown(ops.conditions(p, lobby.sector, lobby.diffPick))) do
            addButton(INFO.x + 16 + (k - 1) * 50, INFO.y + 404, 44, 44, "coopNothing",
                tostring(rawget(_G, "conditionTitle_" .. id) or "") .. "\n" .. tostring(rawget(_G, "conditionText_" .. id) or ""))
        end
        local skill, _, why = ops.rerollState(p, lobby.diffPick)
        if skill and ops.playable(p, lobby.sector) then
            addButton(REROLL.x, REROLL.y, REROLL.w, REROLL.h, "coopReroll",
                "Tactical Advantage: new conditions for " .. ops.diff(lobby.diffPick).name .. (why and ("\n" .. why) or ""))
        end
    else
        addButton(DEPLOY.x, DEPLOY.y - 48, DEPLOY.w, 36, "coopAbandon",
            "The battle is over for everyone: who fell stays dead, the others come home,\nand you can pick another mission.")
    end
    if lobby.holdShown(p) then
        addButton(HOLD.x, HOLD.y, HOLD.w, HOLD.h, "coopHold", "Hold: dig in where you are and beat three heavy waves.\nEveryone brings all six. A win breaks out of the pocket.")
        addButton(HOLD.x + HOLD.w + 8, DEPLOY.y, DEPLOY.w - HOLD.w - 8, DEPLOY.h, "coopDeploy", "Push on: a mission in the pocket, the Germans at your flanks")
    else
        addButton(DEPLOY.x, DEPLOY.y, DEPLOY.w, DEPLOY.h, "coopDeploy", leading() and "To the ready room, with everyone in the lobby" or (seatName(net.leader) .. " picks the missions"))
    end
    for i, r in ipairs(lobby.RESTARTS) do
        addButton(RESTART.x + ((i - 1) % 2) * RESTART.sx, RESTART.y + math.floor((i - 1) / 2) * RESTART.sy, RESTART.w, RESTART.h,
            "coopRestart_" .. r.kind, lobby.restartArmed(r.kind) and ("Click again: " .. r.label:upper() .. " now")
            or (r.tip .. "\nThe old save is kept as a backup."))
    end
    addButton(40, 684, 80, 30, "coopHubBack", "Back to the lobby")
end

local function registerLobby()
    if showGames() then
        local list = games()
        for k = 1, math.min(#list, GAMES.rows) do
            addButton(GAMES.x + 8, GAMES.y + GAMES.rowY + (k - 1) * GAMES.step, GAMES.w - 16, GAMES.rowH, "coopGame" .. k, gameTip(list[k]))
        end
        if lobby.steam and lobby.steam.lobbies then
            addButton(GAMES.x + GAMES.w - 112, GAMES.y + 14, 96, 28, "coopGamesRefresh", "Look again now (the list also updates by itself)")
        end
    end
    for i = 1, showGames() and 1 or net.MAX_SEATS do
        local x, strip = CARD.x + (i - 1) * CARD.step, lobby.canLead(i)
        addButton(x, CARD.y, CARD.w, strip and CARD.lead - 4 or CARD.h, "coopSeat" .. i, seatTip(i))
        if strip then
            addButton(x + 12, CARD.y + CARD.lead, CARD.w - 24, CARD.leadH, "coopLead" .. i, i == 1
                and "Play your own campaign again"
                or "Play " .. seatName(i) .. "'s campaign: their map, their picks, their abilities and ribbons.\nThe battle still runs on your PC, and everyone stays connected to you.")
        end
    end
    -- a moderation menu open on a card
    if lobby.cardMenu and not (showGames() and lobby.cardMenu > 1) and lobby.canModerate(lobby.cardMenu) then
        local x, y, w = cardMenuRect(lobby.cardMenu)
        for k, item in ipairs(cardMenuItems(lobby.cardMenu)) do
            addButton(x + 4, y + 4 + (k - 1) * 36, w - 8, 32, item[1], "")
        end
    else
        lobby.cardMenu = nil
    end
    if net.role == "host" or net.role == "offline" then
        addButton(FIELD.x, FIELD.y, FIELD.w, FIELD.h, "coopField", net.role == "host"
            and "The address your teammates type. COPY ADDRESS adds the join code."
            or "The host's address: steam:<numbers>#CODE, an IP (192.168.0.10:47913) or a playit.gg one.\nCtrl+V pastes, Enter joins.")
    end
    for _, b in ipairs(connButtons()) do addButton(CONN.x + b[4], CONN.y + b[5], b[6], b[7], b[1], b[3]) end
    if lobby.side() then
        for side, b in pairs(SIDE) do
            addButton(b[1], b[2], b[3], b[4], "coopSide_" .. side, not canStart() and "The host picks the side"
                or side == "german" and lobby.sideBlock() and lobby.sideBlock():gsub("%. ", "\n") .. "\nEveryone needs it, in the same version"
                or side == "german" and "Campaign and Classic as the Germans, with your German co-op career"
                or "Campaign and Classic as the U.S. Army, with your American co-op career")
        end
    end
    if withRecon() then
        addButton(MODE.recon, MODE.y, MODE.w, MODE.h, "coopRecon", canStart()
            and "Patrols in Vietnam: three Rangers and a Huey each"
            or "Your Rangers: pick and equip three. " .. seatName(1) .. " picks the mission")
    end
    if MODE.maz then
        addButton(MODE.maz, MODE.y, MODE.w, MODE.h, "coopMazocore", canStart()
            and "One run for everyone, four soldiers each, saved on this PC. Your own Mazocore run stays as it is"
            or "One run for everyone, four soldiers each. " .. seatName(1) .. " starts it")
    end
    addButton(MODE.classic, MODE.y, MODE.w, MODE.h, "coopClassic", canStart()
        and "Pick a Classic mode" or "The host starts the battle. You'll be pulled in when it begins.")
    addButton(MODE.camp, MODE.y, MODE.w, MODE.h, "coopCampaign", leading()
        and "The map of the front. Your own campaign is not touched."
        or "Look at your own map. " .. seatName(net.leader) .. " picks the missions; what you win with them counts on it.")
    addButton(40, 684, 80, 30, "coopBack", "Back to the main menu")
    addButton(WIPE.open.x, WIPE.open.y, WIPE.open.w, WIPE.open.h, "coopWipeOpen", "Start your co-op Classic career, campaign or both over")
end

-- the command tree's screen (coop_command.lua): its nodes, RESPEC and Back
local function registerCommand()
    addButton(40, 684, 80, 30, "coopCommandBack", "Back")
    campaign.command.register(addButton, campaign.commandProfile(), campaign.commandLocked())
end

local function registerUnit()
    addButton(40, 684, 80, 30, "coopUnitBack", "Back")
    local g = campaign.germans()
    if not g then return end
    g.register(addButton, "coopUnitPick_")
    addButton(968, 668, 274, 46, "coopUnitJoin", "")
end

local function registerDoctrine()
    local g = doctrine()
    if g then g.registerDoctrine(addButton) end
end

-- Game 1.0's main menu (mainMenu.lua): MULTIPLAYER stands under MOD SETTINGS and KEYBINDS
-- (coop_qmmenu.lua, ENTRIES), the same size and with the same gap.
local MAIN_TILE = { x = 610, y = 680, w = 156, h = 32 }
local function newMainMenu()
    local mm = rawget(_G, "MainMenu")
    return type(mm) == "table" and type(mm.active) == "function" and mm.active() and menuPage == 1
end

function lobby.registerButtons()
    if menuPage == 1 and newMainMenu() then
        lobby.bottomX = nil
        addButton(MAIN_TILE.x, MAIN_TILE.y, MAIN_TILE.w, MAIN_TILE.h, "coopOpen", "Play together: host or join a co-op lobby")
        return
    end
    if menuPage == 1 then
        -- "Multiplayer" goes right of whatever is on the bottom bar (Quit, the mod menu, ...)
        local right = 50
        for _, b in ipairs(buttons) do
            if b.Y and b.Y >= 680 and b.Y <= 690 and b.X + b.width > right then right = b.X + b.width end
        end
        lobby.bottomX = right + 25
        addButton(lobby.bottomX, 686, 150, 30, "coopOpen", "Play together: host or join a co-op lobby")
        return
    end
    local at = screen()
    if at ~= "lobby" or not canStart() then lobby.ask = nil end
    if at ~= "lobby" or lobby.ask then lobby.wipe = nil end
    if not at then return end
    if lobby.wipe then
        for k, r in ipairs(WIPE_ROWS) do
            if lobby.wipeHas(r.kind) then addButton(WIPE.x + WIPE.button.x, WIPE.y + WIPE.rowY + (k - 1) * WIPE.step + 10, WIPE.button.w, WIPE.button.h, "coopWipe_" .. r.kind) end
        end
        addButton(WIPE.x + WIPE.back.x, WIPE.y + WIPE.back.y, WIPE.back.w, WIPE.back.h, "coopWipeBack")
        return
    end
    if lobby.ask then -- (the question over the lobby: nothing under it can be clicked)
        for _, b in ipairs(ASK_BUTTONS) do addButton(ASK.x + 24, ASK.y + b.y, ASK.w - 48, 40, b.id) end
        return
    end
    if lobby.hidesBack() then
        for i = #buttons, 1, -1 do if buttons[i].label == "menu_back" then table.remove(buttons, i) end end
    end
    if at ~= "room" then
        for _, t in ipairs(tabRects()) do addButton(t.x, t.y, t.w, t.h, t.off and "coopNothing" or ("coopTab_" .. t.id), t.tip) end
    end
    if at ~= "lobby" then
        for i = 1, net.MAX_SEATS do
            if seatCard(i) and net.role ~= "offline" and net.role ~= "connecting" then addButton(CHIP.x + (i - 1) * CHIP.step, CHIP.y, CHIP.w, CHIP.h, "coopChip" .. i, seatTip(i):gsub("\nClick[^\n]*$", "")) end
        end
    end
    if at == "lobby" then registerLobby()
    elseif at == "campaign" then registerMap()
    elseif at == "room" then registerRoom()
    elseif at == "unit" then registerUnit()
    elseif at == "doctrine" then registerDoctrine()
    elseif at == "command" then registerCommand() end
end

-- ---------------------------------------------------------------- click handlers
-- globals, called by the game's Button.click
function coopOpenButton()
    click()
    profile.loadSettings()
    lobby.address = lobby.address or profile.settings.lastAddress
    lobby.lanIp = lobby.lanIp or net.lanAddress()
    lobby.preview = nil
    menuPage = lobby.getPage()
    mouseOverText = ""
end

function coopBackButton()
    click()
    lobby.fieldFocus = false
    if campaign.active then campaign.exit() end -- leaving the lobby = back to your own save
    campaign.classic.exit() -- same for the co-op Classic profile
    menuPage = 1
    mouseOverText = ""
end

function coopHubBackButton()
    click()
    mouseOverText = ""
    menuPage = lobby.getPage() -- the lobby; Back there leaves co-op
end

function coopHostButton()
    click()
    lobby.fieldFocus = false
    net.hostGame(port(), net.isOn("joinCode", true))
end

function coopJoinButton()
    click()
    lobby.fieldFocus = false
    if (lobby.address or "") == "" then
        lobby.fieldFocus = true
        net.status = "Type or paste the host's address first"
        return
    end
    if net.join(lobby.address) then
        profile.settings.lastAddress = lobby.address
        profile.saveSettings()
    end
end

function coopLeaveButton()
    click()
    net.leave()
end

function coopNothingButton() end
function coopHelpButton() end

function coopFieldButton()
    lobby.fieldFocus = true
end

function coopCopyButton()
    click()
    love.system.setClipboardText(shareAddress())
    flash("Copied: send it to your teammates")
end

function coopPasteButton()
    click()
    local clip = clipboardAddress()
    if clip == "" then
        flash("Clipboard is empty")
        return
    end
    setFieldText(clip)
    flash("Pasted")
end

function coopNewCodeButton()
    click()
    net.newJoinCode()
    flash("New code: " .. net.joinCode)
end

function coopLocalButton()
    click()
    setFieldText("")
    flash("This game's own address")
end

function coopClearButton()
    click()
    setFieldText("")
end

function coopInviteButton()
    click()
    local ok, why = false, "Steam isn't available"
    if lobby.steam then ok, why = lobby.steam.openInvite(lobby.inviteAddress()) end
    if not ok then flash("Steam invite: " .. tostring(why)) end
end

function coopCampaignButton()
    -- anyone opens their own map; only the host (or offline) starts missions
    click()
    lobby.fieldFocus = false
    local ok, why = campaign.enter()
    if not ok then
        net.status = "Co-op campaign: " .. tostring(why)
        return
    end
    mouseOverText = ""
    lobby.returnPage = lobby.getHubPage()
    menuPage = lobby.getHubPage()
    openMap()
end

-- Career and Squad: the game's own screens on the co-op profile. Back returns to our screen
-- they were opened from.
local function openOnCoop(open)
    click()
    lobby.fieldFocus = false
    local at = screen()
    local from = at == "lobby" and lobby.getPage() or at == "campaign" and lobby.getHubPage() or lobby.returnPage or lobby.getPage()
    local ok, why = campaign.enter() -- (already open on the map)
    if not ok then
        net.status = "Co-op career: " .. tostring(why)
        return
    end
    mouseOverText = ""
    lobby.returnPage = from
    open()
end
function coopCareerButton() openOnCoop(menu_careerButton) end
function coopSquadButton() openOnCoop(menu_squadButton) end

-- ---------------------------------------------------------------- the unit (German Side)
lobby.unitPick = nil -- the tile clicked, not yet joined
function coopUnitButton()
    openOnCoop(function()
        lobby.unitPick = campaign.unit() or "wehr"
        menuPage = lobby.getUnitPage()
    end)
end
function coopUnitBackButton()
    click()
    mouseOverText = ""
    menuPage = lobby.backPage()
end
function coopUnitJoinButton()
    if not lobby.unitPick or lobby.unitPick == campaign.unit() then return end
    click()
    local why = campaign.chooseUnit(lobby.unitPick)
    if why then return notice(why) end
    local g = campaign.germans()
    notice("Your soldiers are " .. g.name(lobby.unitPick) .. " now. The others wait for you")
end
for _, id in ipairs({ "wehr", "volks", "vg", "jager", "feld", "fj", "luft", "brand", "ss" }) do -- (script_war.lua W.UNITS)
    _G["coopUnitPick_" .. id .. "Button"] = function()
        click()
        lobby.unitPick = id
    end
end
-- ---------------------------------------------------------------- his doctrine (German Side): this player's own save, also while a teammate's campaign is played here
function coopDoctrineButton()
    openOnCoop(function()
        local g = doctrine()
        if not g then return end
        g.doctrineShown(function() return screen() == "doctrine" end) -- (the mouse wheel on its map)
        g.openDoctrine(campaign.commandProfile())
        menuPage = lobby.getDoctrinePage()
    end)
end
function coopDoctrineBackButton()
    click()
    mouseOverText = ""
    menuPage = lobby.backPage()
end
function coopDoctrineMapButton()
    local g = doctrine()
    if not g then return end
    local x, y = love.mouse.getPosition()
    if g.doctrineClick(campaign.commandProfile(), x, y) == true then -- (learned, or given back)
        click()
        campaign.withProfile(function() end) -- (saved)
        campaign.sendRoster() -- (the host plays it)
    end
end

-- the side changed under an open screen
function campaign.onSide()
    lobby.savedFor, lobby.unitPick, lobby.startOver = nil, campaign.unit(), false
    if (menuPage == lobby.unitPage or menuPage == lobby.doctrinePage) and menuPage ~= nil and campaign.warSide ~= "german" then menuPage = lobby.getHubPage() end
    if menuPage == lobby.hubPage then openMap() end
end

-- ---------------------------------------------------------------- the command tree (1.9.0)
-- coop_command.lua: this player's own tree, on his co-op save. Back returns where it was opened from.
local command = campaign.command

function coopCommandButton()
    openOnCoop(function()
        command.respecArmed = nil
        menuPage = lobby.getCommandPage()
    end)
end

function coopCommandBackButton()
    click()
    command.respecArmed = nil
    mouseOverText = ""
    menuPage = lobby.backPage()
end

for _, n in ipairs(command.NODES) do
    _G["coopCmd_" .. n.id .. "Button"] = function()
        local ok, why = campaign.commandBuy(n.id)
        if ok then click() else flash(tostring(why)) end
        command.respecArmed = nil
        mouseOverText = ""
    end
end

function coopCmdRespecButton()
    if campaign.commandLocked() then return flash("Not while a mission is under way") end
    if not command.respecArmed then
        click()
        command.respecArmed = true
        return
    end
    command.respecArmed = nil
    if campaign.commandRespec() then
        click()
        flash("Every point is back: spend them again")
    end
end

-- Co-op Classic (coop_defense.lua): the game's Classic, with the defense layout
local function openClassic()
    if not canStart() then return notice("Only the host starts battles") end
    -- READY is asked once the host picks a mode (the ready room, lobby.gate). A battle under
    -- way in the co-op Classic save is carried on at once, with no mode to pick: so it is
    -- asked here, before it starts (otherwise it skips the ready).
    if campaign.classic.battleUnderWay() and not lobby.gate("CO-OP CLASSIC (carry on)", openClassic) then return end
    if campaign.active then pcall(campaign.exit) end -- Classic has its own save
    -- co-op Classic runs on its own Classic profile (coop/classic), never the real one
    local ok, why = campaign.classic.enter()
    if not ok then return notice("Co-op Classic: " .. tostring(why)) end
    click()
    mouseOverText = ""
    lobby.fieldFocus = false
    if mnbCoop and mnbCoop.defense then mnbCoop.defense.armed = true end
    menu_classicButton()
end

-- The game drops you straight into a Classic battle left half way: ask first (over the lobby).
lobby.ask = nil -- { wave, sure = a first click on NEW BATTLE }
function coopClassicButton()
    if not canStart() then return notice("Only the host starts battles") end
    local under, save = campaign.classic.battleUnderWay()
    if not under then return openClassic() end
    click()
    lobby.fieldFocus = false
    lobby.ask = { wave = tonumber(save.currentWave) or 0 }
    menuPage = lobby.getPage()
    mouseOverText = ""
end

function coopMazocoreButton()
    if not canStart() then return notice("Only the host starts a Mazocore run") end
    if lobby.side() == "german" then return notice("Mazocore is played as the U.S. Army: pick it below first") end
    click()
    lobby.fieldFocus = false
    mnbCoop.mazocore.open()
end

function coopReconButton()
    click()
    lobby.fieldFocus = false
    mnbCoop.recon.open()
end

function coopAskCarryOnButton()
    lobby.ask = nil
    openClassic()
end

function coopAskNewButton()
    if not lobby.ask then return end
    if not lobby.ask.sure then
        click()
        lobby.ask.sure = true
        return
    end
    lobby.ask = nil
    if not campaign.classic.giveUp() then return notice("The co-op Classic save couldn't be written") end
    openClassic()
end

function coopAskCancelButton()
    click()
    lobby.ask = nil
end

-- RESET CO-OP DATA (campaign.wipe). Two clicks within 3 seconds each, like the restarts.
lobby.wipe = nil -- { info = campaign.wipeInfo() } while the box is open
function lobby.wipeHas(kind)
    local info = lobby.wipe and lobby.wipe.info or {}
    if kind == "all" then return (info.classic or info.campaign) ~= nil end
    return info[kind] ~= nil
end

function coopWipeOpenButton()
    local why = campaign.wipeLocked()
    if why then return notice(why) end
    click()
    lobby.fieldFocus, mouseOverText = false, ""
    lobby.wipe = { info = campaign.wipeInfo() }
end

function coopWipeBackButton()
    click()
    lobby.wipe, lobby.restartKind = nil, nil
end

for _, r in ipairs(WIPE_ROWS) do
    _G["coopWipe_" .. r.kind .. "Button"] = function()
        if not lobby.wipe then return end
        click()
        if not lobby.restartArmed("wipe" .. r.kind) then
            lobby.restartKind, lobby.restartAt = "wipe" .. r.kind, love.timer.getTime()
            return
        end
        lobby.restartKind = nil
        local ok, why = campaign.wipe(r.kind)
        notice(ok and r.done or ("Reset: " .. tostring(why)))
        lobby.savedFor, lobby.preview = nil, nil
        net.refreshCard()
        lobby.wipe = { info = campaign.wipeInfo() }
    end
end

function coopOptionsButton()
    click()
    local menu = modMenu()
    if not (menu and menu.modList and menu.PAGE_MOD_OPTIONS) then
        return notice("Update QuarterMaster (1.8 or newer) to change co-op options")
    end
    local found = false
    for i, id in ipairs(menu.modList) do
        if id == "mnb_coop" then menu.activeModIndex = i found = true end
    end
    if not found then
        -- the menu is there but didn't take our config.lua: say so (the log has QM's reason)
        print("[mnb_coop] options: the mod menu has no mnb_coop entry (config.lua not loaded)")
        return notice("The mod menu didn't load the co-op options (see QuarterMaster's log)")
    end
    -- its Back goes to the main menu: from here it comes back to our screen (lobby.updateRoom)
    local at = screen()
    local from = at == "campaign" and lobby.getHubPage() or lobby.getPage()
    menuPage = menu.PAGE_MOD_OPTIONS
    lobby.optionsFrom = from
    lobby.returnPage = from -- (with the co-op save open, campaign.update asks this)
    mouseOverText = ""
end

-- ---------------------------------------------------------------- keyboard
function lobby.wantsKeyboard()
    return lobby.fieldFocus and menuPage == lobby.page
end

function lobby.textinput(t)
    local text = fieldText()
    if #text < 64 and t:match("^[%w%.%-:_#]+$") then setFieldText(text .. t) end
end

-- what a key does in the address field (only while it has the focus: lobby.wantsKeyboard; a table: coop_comms.lua CHAT_KEYS)
local FIELD_KEYS = { backspace = "rub", c = "copy", v = "paste", ["return"] = "join", kpenter = "join", escape = "leave", tab = "leave" }

function lobby.keypressed(key)
    local text, act = fieldText(), FIELD_KEYS[key]
    local ctrl = love.keyboard.isDown("lctrl") or love.keyboard.isDown("rctrl")
    if act == "rub" then
        setFieldText(text:sub(1, -2))
    elseif act == "copy" and ctrl and net.role == "host" then
        coopCopyButton()
    elseif act == "paste" and ctrl then
        setFieldText((text .. clipboardAddress()):sub(1, 64))
    elseif act == "join" then
        lobby.fieldFocus = false
        if net.role == "offline" then coopJoinButton() end
    elseif act == "leave" then
        lobby.fieldFocus = false
    end
end

function lobby.mousereleased(x, y)
    if lobby.fieldFocus and not (x > FIELD.x and x < FIELD.x + FIELD.w and y > FIELD.y and y < FIELD.y + FIELD.h) then
        lobby.fieldFocus = false
    end
end

-- ---------------------------------------------------------------- mod check
-- Which differences a card shows: the host sees each teammate's; a teammate sees theirs on the
-- host's card (they never see other teammates' mod lists). nil = nothing to show.
function lobby.modDiffsFor(i)
    if net.role == "host" and i ~= 1 then return net.modDiffs[i] end
    if net.role == "client" and i == 1 then return net.modDiffs[1] end
    return nil
end

-- ---------------------------------------------------------------- where everyone is
-- Each player's place goes on their card for the others (net.WHERE): a teammate reading the
-- battle report or sorting their squad isn't just "missing". Sent when it changes, and
-- again every few seconds (a lost or early one fixes itself).
function lobby.whereAmI()
    local battle = mnbCoop and mnbCoop.battle
    if battle and battle.viewing then return battle.inDebrief() and "report" or "battle" end
    if battle and battle.hostActive then
        return (type(player) == "table" and player.gameState ~= 0) and "report" or "battle"
    end
    if menuPage == lobby.page then return "lobby" end
    if lobby.roomPage and menuPage == lobby.roomPage then return "room" end
    if campaign.active then return "campaign" end
    if type(player) == "table" and player.gameType == 1 then return "classic" end
    return "menu"
end

lobby.whereSent, lobby.whereSentAt = nil, 0
function lobby.updatePresence()
    if net.role ~= "host" and net.role ~= "client" then
        lobby.whereSent = nil
        return
    end
    local w = lobby.whereAmI()
    local now = love.timer.getTime()
    if w ~= lobby.whereSent or now - lobby.whereSentAt > 4 then
        lobby.whereSent, lobby.whereSentAt = w, now
        net.setWhere(w)
    end
end

-- ---------------------------------------------------------------- drawing: the party
-- The card shown in seat i: the lobby's, or our own preview while offline.
function seatCard(i)
    if net.role == "offline" or net.role == "connecting" then
        if i ~= 1 then return nil end
        if not lobby.preview then
            local bytes = profile.avatarBytes()
            lobby.preview = {
                name = profile.name(),
                show = profile.showcase(),
                face = profile.face(),
                avatar = profile.imageFromBytes(bytes, "me")
            }
        end
        return lobby.preview
    end
    return net.seats[i]
end

function isMe(i)
    return i == net.mySeat or ((net.role == "offline" or net.role == "connecting") and i == 1)
end

local function seatColor(i)
    local c = net.SEAT_COLORS[i] or { 200, 200, 200 }
    return { math.min(1, c[1] / 255 * 1.35), math.min(1, c[2] / 255 * 1.35), math.min(1, c[3] / 255 * 1.35) }
end

local function drawAvatar(s, x, y, size)
    ui.color({ 0.03, 0.03, 0.03 })
    love.graphics.rectangle("fill", x, y, size, size)
    love.graphics.setColor(1, 1, 1, 1)
    if s.avatar then
        love.graphics.draw(s.avatar, x, y, 0, size / s.avatar:getWidth(), size / s.avatar:getHeight())
    else
        local g = campaign.wantedSide() == "german" and campaign.germans() -- (as the Germans: a German officer)
        if not (g and g.drawCommander and g.drawCommander(s.face, x + size * 0.04, y + size * 0.12, size * 0.92)) then
            profile.drawFace(s.face, x + size * 0.04, y + size * 0.12, size * 0.92)
        end
    end
end

-- what a player is doing, for their card: text, colour
local function seatState(i, s)
    if net.role == "offline" or net.role == "connecting" then return "not in a lobby", ui.FAINT end
    if net.stage and i ~= net.starter() then
        if s.ready then return "READY", ui.GREEN end
        return "NOT READY", ui.SOFT
    end
    local where = s.where and net.WHERE[s.where]
    return where and where[1] or "", ui.SOFT
end

-- a mod difference worth a look (coop_mods.lua): orange to check, red serious
local function drawModFlag(i, x, y)
    local worst = modcheck.worst(lobby.modDiffsFor(i))
    if worst < 2 then return end
    ui.color(worst >= 3 and ui.HOT or ui.GOLD)
    love.graphics.rectangle("fill", x, y, 18, 18)
    ui.line("!", x, y, 18, "center", "small", ui.BG)
end

-- the host's fair-play checks found something on this player's save (coop_integrity.lua)
local function drawEditFlag(i, x, y)
    local s = seatCard(i)
    if not (s and s.flags) then return end
    ui.color(ui.HOT)
    love.graphics.rectangle("fill", x, y, 18, 18)
    ui.line("?", x, y, 18, "center", "small", ui.BG)
end

local function drawChips()
    for i = 1, net.MAX_SEATS do
        local s = seatCard(i)
        local x, y = CHIP.x + (i - 1) * CHIP.step, CHIP.y
        if s and net.role ~= "offline" and net.role ~= "connecting" then
            drawAvatar(s, x, y, CHIP.w)
            ui.color(seatColor(i))
            love.graphics.rectangle("fill", x, y + CHIP.h - 3, CHIP.w, 3)
            if net.stage and i ~= net.starter() and s.ready then
                ui.color(ui.GREEN)
                love.graphics.setLineWidth(2)
                love.graphics.rectangle("line", x + 1, y + 1, CHIP.w - 2, CHIP.h - 2)
                love.graphics.setLineWidth(1)
            end
            drawModFlag(i, x + CHIP.w - 18, y)
            drawEditFlag(i, x, y)
        end
    end
end

-- ---------------------------------------------------------------- drawing: header and footer
local TITLE = { lobby = "LOBBY", campaign = "THE FRONT", room = "READY ROOM", career = "CAREER", squad = "YOUR SQUAD", classic = "CLASSIC",
    command = "COMMAND", unit = "YOUR UNIT" }

-- The bar, with the tab `id` lit as 1.0 lights a panel's name. `over`: on a panel of the game, which has
-- drawn the bar, the logo and its own name already.
local function drawBar(id, over)
    ui.color(ui.HEADER)
    if over then
        love.graphics.rectangle("fill", TABS_X - 6, 0, 1280 - TABS_X + 6, BAR_H)
        kit.line(TABS_X - 6, 76, 1280, 76, kit.edge) -- (the bar's edge, where its lit name was)
    else
        love.graphics.rectangle("fill", 0, 0, 1280, BAR_H)
        if gameKit() then chrome.brand(true) end
    end
    if id ~= "lobby" then drawChips() end -- (the lobby has the big cards)
    if id == "room" then return end -- (START or Cancel first)
    local font = tabFont()
    for _, t in ipairs(tabRects()) do
        local on = t.id == id
        local hot = not t.off and ui.hovered(t.x, t.y, t.w, t.h)
        if on and kit then
            kit.fade(t.x, 76, t.w, -76, kit.red, 151)
            kit.rect(t.x, 73, t.w, 4, kit.brass)
        elseif on then
            ui.color(ui.RED)
            love.graphics.rectangle("fill", t.x, 73, t.w, 4)
        end
        love.graphics.setFont(font)
        ui.color(t.off and ui.FAINT or (on or hot) and ui.TEXT or ui.SOFT)
        love.graphics.printf(t.label, t.x, 25, t.w, "center")
    end
end

-- our own screens: the bar, and the screen's name under it
local function drawHeader(id)
    drawBar(id)
    local title = TITLE[id] or ""
    ui.line(title, 40, TITLE_Y, 500, "left", { "title", "big" }, ui.TEXT)
    if id == "room" then
        local op = lobby.room and lobby.room.op or net.op
        ui.line((op and not op.resume and "Pick who goes" or "Get set") .. (starting() and ", then START." or ", then press READY. " .. seatName(net.starter()) .. " starts it."),
            40 + ui.font("title"):getWidth(title) + 24, TITLE_Y + 14, 800, "left", "mid", ui.SOFT)
    end
end

-- what the mouse is on in the bar, for the game's panels (they draw no tooltip of ours)
local function barTip()
    for _, t in ipairs(tabRects()) do if ui.hovered(t.x, t.y, t.w, t.h) then return t.tip end end
    if net.role == "offline" or net.role == "connecting" then return end
    for i = 1, net.MAX_SEATS do
        if seatCard(i) and ui.hovered(CHIP.x + (i - 1) * CHIP.step, CHIP.y, CHIP.w, CHIP.h) then
            return (seatTip(i):gsub("\nClick[^\n]*$", ""))
        end
    end
end

local function drawFooter(back, backW, right)
    ui.color(ui.LINE)
    love.graphics.rectangle("fill", 40, 676, 1200, 1)
    ui.line(back, 40, 683, 300, "left", "big", ui.hovered(40, 684, backW, 30) and ui.HOT or ui.TEXT)
    if right then ui.line(right, 440, 690, 800, "right", "small", ui.SOFT) end
end

-- the command tree's screen (coop_command.lua draws the tree)
local function drawCommand()
    campaign.command.draw(campaign.commandProfile(), campaign.commandLocked())
    drawFooter("Back", 80)
end

-- ---------------------------------------------------------------- drawing: the lobby
local function drawSeat(i)
    local x, y, w, h = CARD.x + (i - 1) * CARD.step, CARD.y, CARD.w, CARD.h
    local s = seatCard(i)
    if not s then
        ui.color(ui.PANEL, 0.45)
        love.graphics.rectangle("fill", x, y, w, h)
        local invite = net.role == "host" and lobby.steam and lobby.steam.ok
        local hot = invite and ui.hovered(x, y, w, h)
        ui.color(hot and ui.HOT or ui.LINE, hot and 1 or 0.7)
        love.graphics.setLineWidth(1)
        love.graphics.rectangle("line", x + 0.5, y + 0.5, w - 1, h - 1)
        ui.line("OPEN SEAT", x, y + h / 2 - 26, w, "center", "big", hot and ui.TEXT or ui.FAINT)
        ui.line(invite and "click to invite a friend" or net.role == "offline" and "host a lobby to fill it" or "waiting for a teammate",
            x, y + h / 2 + 8, w, "center", "small", ui.FAINT)
        return
    end
    ui.panel(x, y, w, h, ui.hovered(x, y, w, h) and ui.RAISED or nil)
    ui.color(seatColor(i))
    love.graphics.rectangle("fill", x, y, w, 5)
    drawAvatar(s, x + (w - 112) / 2, y + 20, 112)
    ui.line(s.name, x + 12, y + 138, w - 24, "center", { "big", "mid", "small" })
    local online = net.role ~= "offline" and net.role ~= "connecting"
    local tag = isMe(i) and "YOU" or "TEAMMATE"
    if online and i == 1 then tag = net.leader == 1 and "HOST" or "SERVER HOST"
    elseif online and i == net.leader then tag = "GAME HOST" end
    ui.line(tag, x, y + 170, w, "center", "small", online and i == net.leader and net.leader ~= 1 and ui.GOLD or ui.SOFT)
    local img = profile.showcaseImage(s.show)
    if img then ui.icon(img, x + w / 2 - 34, y + 192, 68, 42) end
    local show = profile.showcaseText(s.show)
    if show ~= "" then ui.line((show:match("^[^\n]*")), x + 10, y + 238, w - 20, "center", { "small", "tiny" }, ui.SOFT) end
    if lobby.canLead(i) then
        ui.button(x + 12, y + CARD.lead, w - 24, CARD.leadH, i == 1 and "PLAY MY CAMPAIGN" or "MAKE GAME HOST", { size = { "small", "tiny" } })
    elseif online and net.playerCount() > 1 and i == net.leader then
        ui.line(i == net.mySeat and "Your campaign is played" or "Their campaign is played", x, y + CARD.lead + 5, w, "center", "small", ui.GOLD)
    end
    local state, color = seatState(i, s)
    if s.ping and not isMe(i) then state = state .. "   " .. math.floor(s.ping) .. " ms" end
    ui.color({ 0.05, 0.046, 0.042 }, 0.8)
    love.graphics.rectangle("fill", x + 1, y + h - 33, w - 2, 32)
    ui.line(state, x, y + h - 26, w, "center", "small", color)
    drawModFlag(i, x + w - 26, y + 14)
    drawEditFlag(i, x + 8, y + 14)
    if s.mod or s.muted then
        -- (a moderator wears a gold tag; a muted player a grey one)
        local label = s.mod and "MOD" or "MUTED"
        local tw = s.mod and 44 or 62
        ui.color(s.mod and ui.GOLD or ui.LINE)
        love.graphics.rectangle("fill", x + (w - tw) / 2, y + 120, tw, 16)
        ui.line(label, x + (w - tw) / 2, y + 120, tw, "center", "tiny", ui.BG)
    end
    if lobby.cardMenu == i then
        local mx, my, mw, mh = cardMenuRect(i)
        ui.panel(mx, my, mw, mh, ui.HEADER)
        for k, item in ipairs(cardMenuItems(i)) do
            ui.button(mx + 4, my + 4 + (k - 1) * 36, mw - 8, 32, item[2], { primary = item[3], size = { "small", "tiny" } })
        end
    end
end

local function drawConnection()
    local x, y, w = CONN.x, CONN.y, CONN.w
    ui.panel(x, y, w, CONN.h)
    local hosting, off = net.role == "host", net.role == "offline"
    ui.heading(hosting and "HOSTING" or off and "JOIN A LOBBY" or net.role == "client" and "CONNECTED" or "CONNECTING", x + 20, y + 16, w - 40)
    ui.line(hosting and "Your address" or off and "The host's address" or "Host", x + 20, y + 42, w - 40, "left", "small", ui.FAINT)

    local editable = hosting or off
    ui.color({ 0.04, 0.037, 0.034 })
    love.graphics.rectangle("fill", FIELD.x, FIELD.y, FIELD.w, FIELD.h)
    ui.color((lobby.fieldFocus or (editable and ui.hovered(FIELD.x, FIELD.y, FIELD.w, FIELD.h))) and ui.HOT or ui.LINE)
    love.graphics.setLineWidth(1)
    love.graphics.rectangle("line", FIELD.x + 0.5, FIELD.y + 0.5, FIELD.w - 1, FIELD.h - 1)
    local text, color = fieldText(), ui.TEXT
    if not editable then text = net.seats[1] and net.seats[1].name or lobby.address or "" end
    if text == "" and not lobby.fieldFocus then
        text, color = hosting and baseAddress() or "click, type or paste", hosting and ui.TEXT or ui.FAINT
    end
    if lobby.fieldFocus and math.floor(love.timer.getTime() * 2) % 2 == 0 then text = text .. "|" end
    -- long addresses (playit ones) show their end, which is the part you're typing
    local font = ui.font("mid")
    if font:getWidth(text) > FIELD.w - 20 then font = ui.font("small") end
    local cut = false
    while #text > 1 and font:getWidth((cut and "..." or "") .. text) > FIELD.w - 20 do text, cut = text:sub(2), true end
    ui.line((cut and "..." or "") .. text, FIELD.x + 10, FIELD.y + (FIELD.h - font:getHeight()) / 2, FIELD.w - 16, "left",
        font == ui.font("mid") and "mid" or "small", color)

    local status = net.status
    if lobby.flash and love.timer.getTime() - lobby.flashAt < 2 then status = lobby.flash end
    if hosting then
        local codeText = net.joinCode and "Join code " .. net.joinCode .. " (the copied address has it)" or "No join code: anyone with the address can join"
        if listedAs() then -- (OPEN, LOCKED, HIDDEN between the two lines)
            ui.line(status, x + 20, y + 101, w - 40, "left", { "small", "tiny" }, ui.SOFT)
            local mode = listMode()
            if mode == 1 then codeText = "In OPEN GAMES: anyone can join"
            elseif mode == 2 and net.joinCode then codeText = "In OPEN GAMES, with the join code " .. net.joinCode
            elseif mode == 0 then codeText = "Not in OPEN GAMES" .. (net.joinCode and ". Join code " .. net.joinCode or "") end
        else
            ui.para(status, x + 20, y + 104, w - 40, "left", "small")
        end
        ui.line(codeText .. (net.blocked > 0 and ("   turned away: " .. net.blocked) or ""), x + 20, y + (listedAs() and 153 or 146), w - 40, "left", { "small", "tiny" }, ui.FAINT)
    elseif off then
        ui.para(status == "Offline" and "Or pick one in OPEN GAMES, accept a friend's Steam invite, or Join Game on them in your Steam friends list." or status,
            x + 20, y + 152, w - 40, "left", "small")
        ui.heading("OR OPEN YOUR OWN", x + 20, y + 236, w - 40)
    else
        ui.para(status, x + 20, y + 108, w - 40, "left", "small")
        if net.role == "client" then
            ui.para(leading() and "You are the game host: your campaign is played. Open CAMPAIGN, pick a sector and a difficulty, and DEPLOY takes everyone to the ready room.\n\n" ..
                "The battle runs on " .. seatName(1) .. "'s PC."
                or "When a mission is picked you are taken to the ready room, where you choose your soldiers and press READY.\n\n" ..
                "Until then the tabs above are yours: your map, your squad, your career.", x + 20, y + 136, w - 40, "left", "small", ui.FAINT)
        end
    end
    for _, b in ipairs(connButtons()) do ui.button(x + b[4], y + b[5], b[6], b[7], b[2], b[8]) end
end

-- The mode's photo. Game 1.0 no longer loads the old menu's icons: its own mode photos there.
local PHOTOS = { campaign = { "campaingIcon1", "ui/menuCampaign.jpg" }, classic = { "classicIcon1", "ui/menuTrench.jpg" },
    mazocore = { "coopMazocorePhoto", "ui/squadLostPic.png" } } -- (the game's own picture for it, mainMenu.lua)
local photos = {}
local function modePhoto(mode)
    local old = rawget(_G, PHOTOS[mode][1])
    if old then return old end
    if photos[mode] == nil then
        local ok, img = pcall(love.graphics.newImage, PHOTOS[mode][2], { mipmaps = true })
        photos[mode] = ok and img or false
    end
    return photos[mode] or nil
end

local function drawMode(x, img, title, lines, enabled, hotW)
    local y, w, h = MODE.y, MODE.w, MODE.h
    local hot = enabled and ui.hovered(x, y, hotW or w, h)
    ui.panel(x, y, w, h, hot and ui.RAISED or nil)
    local tx = MODE.photo + 32
    ui.picture(img, x + 12, y + 12, MODE.photo, h - 24, hot and ui.HOT or ui.RED, enabled and 1 or 0.5, 0.7)
    ui.line(title, x + tx, y + 20, 200, "left", { "title", "big" }, hot and ui.HOT or (enabled and ui.TEXT or ui.FAINT))
    for k, l in ipairs(lines) do
        ui.line(l, x + tx, y + 68 + (k - 1) * 24, (hotW or w) - tx - 14, "left", { "mid", "small", "tiny" }, k == 1 and ui.SOFT or ui.FAINT)
    end
end

-- the co-op save for the Campaign tile's lines, read once while it isn't open
local function campaignLines()
    local p = campaign.active and campaign.profile or nil
    if not p then
        local now = campaign.store.stamp() .. campaign.warPart() -- (the switch may be turned while it shows)
        if lobby.savedFor ~= now then lobby.savedFor, lobby.saved = now, campaign.store.table(campaign.warPart()) end
        p = lobby.saved
    else
        lobby.savedFor = nil
    end
    local g = campaign.wantedSide() == "german" and campaign.germans()
    if type(p) ~= "table" then
        return g and { "Cut off in Normandy: fight your way home", "Six rookies are waiting" } or { "A new war, from Omaha Beach", "Six rookies are waiting" }
    end
    local n, total = ops.securedCount(p)
    if g and not campaign.underWay(p) then
        local day, with = g.tile(p)
        return { day or "Hold them as long as you can", with or "With the " .. g.name(p.gsUnit) }
    end
    if g then return { "A battle is under way", (g.tile(p)) or "" } end
    if campaign.underWay(p) then
        local s = type(p.coopOp) == "table" and ops.sector(p.coopOp.sector)
        return { "A battle is under way" .. (s and ": " .. s.name or ""), n .. " of " .. total .. " sectors secured" }
    end
    return { "Next: " .. ops.sector(ops.current(p)).name, n .. " of " .. total .. " sectors secured" }
end

local function pingColor(ms)
    if not ms then return ui.FAINT end
    return ms < 120 and ui.GREEN or ms < 220 and ui.GOLD or ui.HOT
end

local function drawGames()
    local x, y, w = GAMES.x, GAMES.y, GAMES.w
    ui.panel(x, y, w, GAMES.h)
    ui.heading("OPEN GAMES", x + 20, y + 16, w - 150)
    local st, list = lobby.steam, games()
    local can = st and st.lobbies
    if can then ui.button(x + w - 112, y + 14, 96, 28, st.looking and "LOOKING" or "REFRESH", { size = { "small", "tiny" } }) end
    ui.line(can and (#list > GAMES.rows and (#list .. " games, the best " .. GAMES.rows .. " shown") or "Lobbies hosted through Steam: click one to join")
        or "", x + 20, y + 42, w - 40, "left", "small", ui.FAINT)
    local cols = { { "HOST", 16, 190 }, { "DOING", 214, 110 }, { "PLAYERS", 330, 66 }, { "PING", 400, 60 } }
    if can and #list > 0 then
        for _, c in ipairs(cols) do ui.line(c[1], x + 8 + c[2], y + 62, c[3], "left", "tiny", ui.FAINT) end
    end
    for k = 1, math.min(#list, GAMES.rows) do
        local g = list[k]
        local rx, ry, rw = x + 8, y + GAMES.rowY + (k - 1) * GAMES.step, w - 16
        local tag, color = gameState(g)
        local open = tag == "JOIN" or tag == "CODE"
        local hot = open and net.role == "offline" and ui.hovered(rx, ry, rw, GAMES.rowH)
        ui.color(hot and ui.RAISED or ui.BG, hot and 1 or 0.55)
        love.graphics.rectangle("fill", rx, ry, rw, GAMES.rowH)
        local ty = ry + 12
        ui.line(g.name, rx + cols[1][2], ry + 10, cols[1][3], "left", { "mid", "small", "tiny" }, open and ui.TEXT or ui.FAINT)
        local where = net.WHERE[g.where]
        ui.line(where and where[1] or "", rx + cols[2][2], ty, cols[2][3], "left", { "small", "tiny" }, open and ui.SOFT or ui.FAINT)
        ui.line(g.n .. " / " .. g.max, rx + cols[3][2], ty, cols[3][3], "left", "small", open and ui.SOFT or ui.FAINT)
        ui.line(g.ping and (math.floor(g.ping) .. " ms") or "?", rx + cols[4][2], ty, cols[4][3], "left", "small", open and pingColor(g.ping) or ui.FAINT)
        ui.line(tag, rx + rw - 78, ty, 66, "right", { "small", "tiny" }, hot and ui.HOT or color)
    end
    if #list == 0 then
        local text
        if not st or not st.ok then
            text = "Open games need Steam: start the game from Steam." .. (st and st.why and ("\n(" .. st.why .. ")") or "")
        elseif not st.lobbies then
            text = "This copy of Steam can't list games."
        elseif st.gamesWhy then
            text = "Couldn't get the list: " .. st.gamesWhy .. ". REFRESH tries again."
        elseif st.looking and not st.gamesAt then
            text = "Looking for games..."
        else
            text = "No open games right now.\n\nHost a lobby: it shows here for everyone with the co-op mod, no friend request needed."
        end
        ui.para(text, x + 40, y + 120, w - 80, "center", "small", ui.FAINT)
    end
end

local function drawLobby()
    if showGames() then
        drawSeat(1)
        drawGames()
    else
        for i = 1, net.MAX_SEATS do drawSeat(i) end
    end
    drawConnection()
    local lines = campaignLines()
    if not leading() then lines[3] = seatName(net.leader) .. " picks the missions" end
    drawMode(MODE.camp, modePhoto("campaign"),"CAMPAIGN", lines, true)
    local picked = lobby.side()
    local rows, pick = lobby.classicSettings()
    drawMode(MODE.classic, modePhoto("classic"),"CLASSIC", { rows and rows[1][pick.type][1] or "Defend the middle",
        canStart() and "Waves until you break" or "The host starts it" }, canStart())
    if MODE.maz then
        local run = net.role ~= "client" and mnbCoop.mazocore.saved() or nil
        drawMode(MODE.maz, modePhoto("mazocore"), "MAZOCORE", { run and not run.finished and ("A run is under way: %.1f miles"):format(run.miles) or "One squad, 400 miles",
            canStart() and "Four soldiers each" or "The host starts it" }, canStart())
    end
    if MODE.recon then
        drawMode(MODE.recon, rawget(_G, "reconIntelPhoto2"), "RECON", { "Patrols in Vietnam", "A Huey and three Rangers each" }, true)
    end
    if picked then
        ui.line("Play as", SIDE.us[1] - 80, SIDE.us[2] + 9, 70, "right", "small", ui.SOFT)
        local blocked = lobby.sideBlock() ~= nil
        for side, b in pairs(SIDE) do
            local off = side == "german" and blocked
            germanSide.drawSideButton(side, b[1], b[2], b[3], b[4], side == picked,
                canStart() and not off and ui.hovered(b[1], b[2], b[3], b[4]), off and 90 or 255, side == "german" and "Germans" or nil, ui.font("mid"), 10)
        end
    end
    drawFooter("Back", 80, "Co-op " .. net.VERSION)
    ui.line("Reset co-op data", WIPE.open.x, WIPE.open.y + 5, WIPE.open.w, "left", "small",
        not lobby.wipe and ui.hovered(WIPE.open.x, WIPE.open.y, WIPE.open.w, WIPE.open.h) and ui.HOT or ui.SOFT)
    if lobby.wipe then
        love.graphics.setColor(0, 0, 0, 0.75)
        love.graphics.rectangle("fill", 0, 0, 1280, 720)
        ui.panel(WIPE.x, WIPE.y, WIPE.w, WIPE.h)
        ui.color(ui.RED)
        love.graphics.rectangle("fill", WIPE.x, WIPE.y, WIPE.w, 4)
        ui.line("RESET CO-OP DATA", WIPE.x + 24, WIPE.y + 20, WIPE.w - 48, "left", { "big", "mid" })
        ui.line("Only co-op, only this save slot. Your own campaign and Classic stay as they are.", WIPE.x + 24, WIPE.y + 56, WIPE.w - 48, "left", "small", ui.SOFT)
        for k, r in ipairs(WIPE_ROWS) do
            local y = WIPE.y + WIPE.rowY + (k - 1) * WIPE.step
            local has, armed = lobby.wipeHas(r.kind), lobby.restartArmed("wipe" .. r.kind)
            ui.color(ui.LINE)
            love.graphics.rectangle("fill", WIPE.x + 24, y, WIPE.w - 48, 1)
            ui.line(r.label, WIPE.x + 24, y + 8, 440, "left", "mid", has and ui.TEXT or ui.FAINT)
            ui.line(r.what, WIPE.x + 24, y + 32, 450, "left", { "small", "tiny" }, ui.SOFT)
            if r.kind ~= "all" then
                ui.line(lobby.wipe.info[r.kind] or "Nothing saved yet", WIPE.x + 24, y + 51, 450, "left", { "small", "tiny" }, has and ui.GOLD or ui.FAINT)
            end
            ui.button(WIPE.x + WIPE.button.x, y + 10, WIPE.button.w, WIPE.button.h, armed and "SURE?" or "RESET", { on = armed, off = not has })
        end
        ui.button(WIPE.x + WIPE.back.x, WIPE.y + WIPE.back.y, WIPE.back.w, WIPE.back.h, "BACK")
    end
    if lobby.ask then
        love.graphics.setColor(0, 0, 0, 0.7)
        love.graphics.rectangle("fill", 0, 0, 1280, 720)
        ui.panel(ASK.x, ASK.y, ASK.w, ASK.h)
        ui.color(ui.RED)
        love.graphics.rectangle("fill", ASK.x, ASK.y, ASK.w, 4)
        ui.line("A CLASSIC BATTLE IS UNDER WAY", ASK.x + 24, ASK.y + 22, ASK.w - 48, "center", { "big", "mid", "small" })
        ui.line("You left it at wave " .. lobby.ask.wave, ASK.x + 24, ASK.y + 58, ASK.w - 48, "center", "small", ui.SOFT)
        local labels = { "CARRY ON", lobby.ask.sure and "SURE? IT WILL BE LOST" or "NEW BATTLE", "BACK" }
        for k, b in ipairs(ASK_BUTTONS) do
            ui.button(ASK.x + 24, ASK.y + b.y, ASK.w - 48, 40, labels[k], { primary = k == 1, on = k == 2 and lobby.ask.sure })
        end
    end
end

-- ---------------------------------------------------------------- drawing: the campaign map
local function drawAreas(p)
    for i, name in ipairs(ops.AREAS) do
        local x, y = AREA.x, AREA.y + (i - 1) * AREA.step
        local on, hot = lobby.area == i, ui.hovered(AREA.x, y, AREA.w, AREA.h)
        local open = false
        for k, s in ipairs(ops.SECTORS) do if s.area == i and ops.open(p, k) then open = true end end
        ui.panel(x, y, AREA.w, AREA.h, (on or hot) and ui.RAISED or nil)
        ui.color(on and ui.HOT or ui.LINE)
        love.graphics.rectangle("fill", x, y, on and 5 or 2, AREA.h)
        ui.line(name, x + 16, y + 12, AREA.w - 26, "left", { "mid", "small" }, open and ui.TEXT or ui.FAINT)
        local n, total = ops.securedCount(p, i)
        if open then
            ui.pips(x + 16, y + 46, n, total)
            ui.line(n == total and "secured" or (n .. " of " .. total), x + AREA.w - 90, y + 42, 78, "right", "small", n == total and ui.GOLD or ui.SOFT)
        else
            ui.line("locked", x + 16, y + 42, 100, "left", "small", ui.FAINT)
        end
    end
    ui.heading("START OVER", AREA.x, RESTART.y - 26, AREA.w)
    for i, r in ipairs(lobby.RESTARTS) do
        local armed = lobby.restartArmed(r.kind)
        ui.button(RESTART.x + ((i - 1) % 2) * RESTART.sx, RESTART.y + math.floor((i - 1) / 2) * RESTART.sy, RESTART.w, RESTART.h,
            armed and "Sure?" or r.label, { size = { "small", "tiny" }, on = armed, color = ui.SOFT })
    end
end

local function glideView()
    local to = map.VIEWS[lobby.area]
    local v = lobby.view
    if not v then
        lobby.view = { lon = to.lon, lat = to.lat, span = to.span }
        return lobby.view
    end
    local k = math.min(1, love.timer.getDelta() * 6)
    v.lon, v.lat = v.lon + (to.lon - v.lon) * k, v.lat + (to.lat - v.lat) * k
    v.span = v.span * (to.span / v.span) ^ k
    return v
end

local function drawMap(p)
    local x, y, w, h = MAP.x, MAP.y, MAP.w, MAP.h
    local view = glideView()
    map.draw(x, y, w, h, view, ui.font("tiny"))
    love.graphics.push("all")
    map.clip(x, y, w, h)
    -- the way through this area, up to where the war is
    love.graphics.setLineWidth(2)
    for i = 2, #ops.SECTORS do
        if ops.SECTORS[i].area == lobby.area and ops.SECTORS[i - 1].area == lobby.area then
            local x1, y1 = sectorAt(i - 1)
            local x2, y2 = sectorAt(i)
            ui.color(ops.open(p, i) and ui.HOT or ui.FAINT, ops.open(p, i) and 0.75 or 0.5)
            love.graphics.line(x1, y1, x2, y2)
        end
    end
    -- the front line (plans/front-line.md topic 6): across the way, just ahead of where the war is;
    -- encircled, a broken ring round it instead
    local cur = ops.current(p)
    if not ops.finished(p) and ops.SECTORS[cur].area == lobby.area then
        local cx, cy = sectorAt(cur)
        if ops.encircled(p) then
            ui.color(ui.HOT, 0.9)
            love.graphics.setLineWidth(3)
            for k = 0, 11 do
                local a = k * math.pi / 6 + love.timer.getTime() * 0.15
                love.graphics.arc("line", "open", cx, cy, 30, a, a + math.pi / 10)
            end
            local font = ui.font("small")
            local tw = font:getWidth("ENCIRCLED")
            love.graphics.setColor(0.04, 0.04, 0.04, 0.72)
            love.graphics.rectangle("fill", cx - tw / 2 - 4, cy + 36, tw + 8, 20)
            ui.line("ENCIRCLED", cx - tw / 2, cy + 37, tw + 4, "left", "small", ui.HOT)
        else
            local nx, ny
            local nxt, prev = ops.SECTORS[cur + 1], ops.SECTORS[cur - 1]
            if nxt and nxt.area == lobby.area then
                nx, ny = sectorAt(cur + 1)
            elseif prev and prev.area == lobby.area then
                local px, py = sectorAt(cur - 1)
                nx, ny = cx + (cx - px), cy + (cy - py)
            end
            local len = nx and math.sqrt((nx - cx) ^ 2 + (ny - cy) ^ 2) or 0
            if len > 1 then
                local dx, dy = (nx - cx) / len, (ny - cy) / len
                local mx, my, px, py = cx + dx * 34, cy + dy * 34, -dy, dx
                local pts = {}
                for k = -6, 6 do -- (a jagged line, the old maps' way of drawing a front)
                    local s = (k % 2 == 0) and 0 or 6
                    pts[#pts + 1] = mx + px * k * 7 + dx * s
                    pts[#pts + 1] = my + py * k * 7 + dy * s
                end
                ui.color(ui.HOT, 0.9)
                love.graphics.setLineWidth(3)
                love.graphics.line(pts)
            end
        end
    end
    local battle = lobby.battleUnderWay()
    local under = battle and battle.sector
    local pulse = 0.5 + 0.5 * math.sin(love.timer.getTime() * 3.5)
    for i, s in ipairs(ops.SECTORS) do
        local sx, sy = sectorAt(i)
        local open, secured, picked = ops.open(p, i), ops.secured(p, i), lobby.sector == i
        local mine = s.area == lobby.area
        local r = mine and 11 or 5
        ui.color(ui.BG)
        love.graphics.circle("fill", sx, sy, r + 3)
        ui.color(secured and ui.GOLD or open and ui.HOT or ui.LINE)
        love.graphics.circle("fill", sx, sy, r)
        if mine then
            if not open then -- a lock
                ui.color(ui.SOFT)
                love.graphics.rectangle("fill", sx - 4, sy - 1, 8, 6)
                love.graphics.setLineWidth(1.5)
                love.graphics.arc("line", "open", sx, sy - 1, 3, math.pi, 2 * math.pi)
            elseif secured then -- a tick
                ui.color(ui.BG)
                love.graphics.setLineWidth(2.5)
                love.graphics.line(sx - 5, sy, sx - 1.5, sy + 4, sx + 5, sy - 4)
            end
            if picked then
                love.graphics.setLineWidth(2)
                ui.color(ui.TEXT)
                love.graphics.circle("line", sx, sy, r + 5 + pulse * 2)
            elseif (under == i) or (not under and open and not secured) then
                love.graphics.setLineWidth(2)
                ui.color(ui.HOT, 0.25 + 0.6 * (1 - pulse))
                love.graphics.circle("line", sx, sy, r + 5 + pulse * 5)
            end
            local font = ui.font("mid")
            local tw = font:getWidth(s.name)
            local tx = (s.left or sx + 20 + tw > x + w - 6) and sx - 20 - tw or sx + 20
            love.graphics.setColor(0.04, 0.04, 0.04, 0.72)
            love.graphics.rectangle("fill", tx - 5, sy - 13, tw + 10, 26)
            ui.line(s.name, tx, sy - 11, tw + 4, "left", "mid", (picked or ui.hovered(sx - 16, sy - 16, 32, 32)) and ui.TEXT or open and ui.SOFT or ui.FAINT)
        end
    end
    love.graphics.pop()
    ui.color(ui.LINE)
    love.graphics.setLineWidth(1)
    love.graphics.rectangle("line", x + 0.5, y + 0.5, w - 1, h - 1)
    ui.line(ops.AREAS[lobby.area], x + 14, y + 10, 300, "left", { "big", "mid" }, ui.TEXT)
end

local function drawInfo(p)
    local x, y, w = INFO.x, INFO.y, INFO.w
    local i = lobby.sector
    local under, there = lobby.battleUnderWay()
    if under and ops.sector(under.sector) then i = under.sector end
    local s, f = ops.SECTORS[i], ops.progress(p)
    -- open: it can be picked (only the sector the war is at: forward only, 1.7.0)
    local open, secured = ops.playable(p, i), ops.secured(p, i)
    ui.panel(x, y, w, INFO.h)
    ui.picture(ops.picture(i), x + 16, y + 16, 112, 146, ui.HOT, ops.open(p, i) and 1 or 0.4, s.crop)
    ui.line(s.name, x + 142, y + 14, w - 156, "left", { "big", "mid", "small" })
    ui.line(s.when, x + 142, y + 46, w - 156, "left", "small", ui.SOFT)
    ui.pips(x + 142, y + 74, f.w[i], s.need)
    ui.line(secured and "secured" or (f.w[i] .. " of " .. s.need .. (s.need == 1 and " mission" or " missions")),
        x + 142 + s.need * 13 + 6, y + 70, 160, "left", "small", secured and ui.GOLD or ui.SOFT)
    if f.b[i] > 0 then ui.line("Best: " .. ops.diff(f.b[i]).name, x + 142, y + 94, w - 156, "left", "small", ui.GOLD) end
    if i == ops.current(p) and not ops.finished(p) then -- (where the war is: its days ahead, the pocket)
        local a = ops.ahead(p)
        ui.line(a .. (a == 1 and " day" or " days") .. " ahead", x + 142, y + 116, w - 156, "left", "small", a >= 4 and ui.GOLD or ui.SOFT)
        if ops.encircled(p) then ui.line("ENCIRCLED", x + 142, y + 136, w - 156, "left", "mid", ui.HOT) end
    end
    for k, e in ipairs(ops.intel(i)) do
        if campaign.warSide == "german" and e[1] == "Enemy" then e[2] = "U.S. infantry" end
        local yy = y + 168 + (k - 1) * 19
        ui.line(e[1], x + 16, yy, 100, "left", "small", ui.FAINT)
        ui.line(e[2], x + 112, yy, w - 128, "left", { "small", "tiny" }, ui.SOFT)
    end
    local note, closed
    if under then
        ui.heading("A BATTLE IS UNDER WAY", x + 16, y + 260, w - 32)
        local mineToHost = net.role == "client" and leading() and not there
        ui.para("It was saved " .. (there and "on " .. seatName(1) .. "'s PC " or "") .. "as it stood, with the soldiers who are in it" ..
            (under.diff and (", on " .. ops.diff(under.diff).name) or "") .. (mineToHost and ". It is on your own PC: host a lobby yourself to carry it on, or give it up."
            or ". Carry it on, or give it up to pick another mission."), x + 16, y + 290, w - 32, "left", "small")
        ui.button(DEPLOY.x, DEPLOY.y - 48, DEPLOY.w, 36, lobby.restartArmed("abandon") and "Sure? Click again" or "GIVE IT UP", { size = "small", on = lobby.restartArmed("abandon") })
    else
        ui.heading("DIFFICULTY", x + 16, y + 252, w - 32)
        for d, D in ipairs(ops.DIFFS) do
            ui.button(DIFF.x + (d - 1) * DIFF.step, DIFF.y, DIFF.w, DIFF.h, D.name, { on = lobby.diffPick == d, off = not open, size = { "small", "tiny" },
                color = campaign.closedFor(d) and ui.FAINT or nil })
        end
        closed = campaign.closedFor(lobby.diffPick)
        if closed then
            ui.para(closed, x + 16, y + 318, w - 32, "left", "small", ui.GOLD)
        else
            local D = ops.diff(lobby.diffPick)
            local h = ui.para(D.text, x + 16, y + 318, w - 32, "left", "small", open and ui.SOFT or ui.FAINT)
            ui.line(ops.xpText(lobby.diffPick), x + 16, y + 320 + h, w - 32, "left", "small", open and ui.GOLD or ui.FAINT)
        end
        ui.heading("CONDITIONS", x + 16, y + 380, w - 32)
        local skill, left, why = ops.rerollState(p, lobby.diffPick)
        if skill and open then
            ui.button(REROLL.x, REROLL.y, REROLL.w, REROLL.h, "REROLL" .. (why and "" or " (" .. left .. " left)"), { off = why ~= nil, size = { "small", "tiny" } })
        end
        for k, id in ipairs(ops.shown(ops.conditions(p, i, lobby.diffPick))) do
            local bx = x + 16 + (k - 1) * 50
            ui.color(ui.RAISED)
            love.graphics.rectangle("fill", bx, y + 404, 44, 44)
            ui.icon(rawget(_G, "cond" .. id), bx + 2, y + 406, 40, 40, ui.HOT, open and 1 or 0.4)
        end
        if not open then note = ops.whyNot(p, i) end
    end
    if note then ui.para(note, x + 172, y + 408, w - 188, "left", "small", ui.GOLD) end
    local label = not leading() and seatName(net.leader):upper() .. " PICKS THE MISSIONS" or under and "CARRY ON"
        or closed and "LOCKED" or not open and (secured and "SECURED" or ops.finished(p) and "WAR WON" or "LOCKED") or "DEPLOY"
    local off = not leading() or closed or not (open or under) or (under and not there and net.role == "client")
    if lobby.holdShown(p) then -- (encircled: HOLD breaks out, DEPLOY pushes on in the pocket)
        ui.button(HOLD.x, HOLD.y, HOLD.w, HOLD.h, "HOLD", { primary = true, off = off, size = { "big", "mid", "small" } })
        ui.button(HOLD.x + HOLD.w + 8, DEPLOY.y, DEPLOY.w - HOLD.w - 8, DEPLOY.h, "PUSH ON", { off = off, size = { "big", "mid", "small" } })
    else
        ui.button(DEPLOY.x, DEPLOY.y, DEPLOY.w, DEPLOY.h, label, { primary = true, off = off, size = { "big", "mid", "small" } })
    end
end

local function drawWar(p, war)
    local g, B = ops.germanWar(), WAR.box
    g.drawFront(p)
    local under = lobby.battleUnderWay()
    if under or war.over then
        ui.panel(B.x, B.y, B.w, B.h)
        ui.line(under and "A BATTLE IS UNDER WAY" or "THE WAR IS LOST", B.x, B.y + 26, B.w, "center", { "title", "big" })
        local b = under and under.war and g.brief(under.war, under.war.players)
        ui.line(b and b.name .. ", " .. b.place or under and "" or "The Americans are in Berlin. You held them for " .. (war.day - 1)
            .. (war.day == 2 and " day." or " days."), B.x + 20, B.y + 86, B.w - 40, "center", { "mid", "small" }, ui.SOFT)
        if under then
            local armed = lobby.restartArmed("abandon")
            ui.button(B.x + 40, B.y + 150, 250, 42, "CARRY ON", { primary = true, off = not leading(), size = { "big", "mid" } })
            ui.button(B.x + 310, B.y + 150, 250, 42, armed and "SURE?" or "GIVE IT UP", { on = armed, size = { "big", "mid" } })
        else
            local armed = lobby.restartArmed("war")
            ui.button(B.x + 175, B.y + 150, 250, 42, armed and "SURE?" or "START A NEW WAR", { primary = true, size = { "big", "mid" } })
        end
    else
        g.drawWar(p, { players = net.role == "offline" and 1 or net.playerCount(), xp = ops.xpShort,
            off = not leading() and seatName(net.leader):upper() .. " PICKS THE MISSIONS" or nil })
    end
    drawFooter("Back", 80)
    ui.button(WAR.over.x, WAR.y, WAR.over.w, WAR.h, "START OVER", { on = lobby.startOver, size = { "small", "tiny" }, color = ui.SOFT })
    if not under and not war.over then
        ui.line("CONDITIONS", WAR.bc.x - 116, WAR.y + 7, 110, "left", "small", ui.FAINT)
        for k, id in ipairs(ops.shown(war.bc)) do
            local x = WAR.bc.x + (k - 1) * WAR.bc.step
            ui.color(ui.RAISED)
            love.graphics.rectangle("fill", x, WAR.y - 1, 32, 32)
            ui.icon(rawget(_G, "cond" .. id), x + 1, WAR.y, 30, 30, ui.HOT)
        end
        local skill, left, why = ops.rerollState(p, lobby.diffPick)
        if skill then
            ui.button(WAR.reroll.x, WAR.y, WAR.reroll.w, WAR.h, "REROLL" .. (why and "" or " (" .. left .. " left)"), { off = why ~= nil, size = { "small", "tiny" } })
        end
        if leading() then
            ui.button(WAR.ask.x, WAR.y, WAR.ask.w, WAR.h, "ASK FOR OTHERS", { size = { "mid", "small" } })
        else
            ui.line("Your own war: its front moves with every mission you fight in", 700, WAR.y + 8, 540, "right", "small", ui.SOFT)
        end
    end
    if lobby.startOver then
        local M = WAR.menu
        ui.panel(M.x, M.y, M.w, M.h)
        ui.line("START OVER", M.x + 12, M.y + 10, M.w - 24, "left", "small", ui.FAINT)
        for i, r in ipairs(lobby.RESTARTS) do
            local x, y, w, h = restartAt(i)
            local armed = lobby.restartArmed(r.kind)
            ui.button(x, y, w, h, armed and "Sure?" or r.label, { size = { "small", "tiny" }, on = armed, color = ui.SOFT })
        end
    end
end

local function drawCampaign()
    local p = campaign.profile
    if type(p) ~= "table" then return end
    local war = ops.warOf(p)
    if war then return drawWar(p, war) end
    drawAreas(p)
    drawMap(p)
    drawInfo(p)
    local n, total = ops.securedCount(p)
    local war = ops.war(p) > 1 and ("War " .. ops.war(p) .. ": the Germans are " .. (ops.war(p) - 1) .. (ops.war(p) == 2 and " step" or " steps") .. " tougher   |   ") or ""
    local days = ops.encircled(p) and "   |   ENCIRCLED: a won Hold breaks out" or ("   |   " .. ops.ahead(p) .. " days ahead")
    drawFooter("Back", 80, war .. n .. " of " .. total .. " sectors secured" .. days .. (not leading() and "   |   your own map: a win in your sector, or ahead of it, counts on it" or ""))
end

-- ---------------------------------------------------------------- drawing: the ready room
local function drawSoldier(card, x, y, going, mine, picked)
    local w, h = SOLDIER.w, SOLDIER.h
    local hot = mine and ui.hovered(x, y, w, h)
    ui.color(going and ui.RAISED or ui.BG)
    love.graphics.rectangle("fill", x, y, w, h)
    local f = card.face
    love.graphics.setColor(1, 1, 1, going and 1 or 0.45)
    local g = card.unit and campaign.germans() -- (a German war: his unit's uniform)
    if not (g and g.drawFace(card, x + (w - 66) / 2, y + 18, 66)) then profile.drawFace({ eyes = f[1], nose = f[2], mouth = f[3], hair = f[4] }, x + (w - 66) / 2, y + 18, 66) end
    ui.icon(card.spec ~= "" and rawget(_G, "spec_" .. card.spec) or nil, x + w - 27, y + 4, 24, 24, nil, going and 1 or 0.45)
    ui.line("LVL " .. card.level, x + 6, y + 4, 60, "left", "tiny", going and (card.level >= 5 and ui.GOLD or ui.SOFT) or ui.FAINT)
    ui.line(card.name, x + 4, y + 80, w - 8, "center", { "small", "tiny" }, going and ui.TEXT or ui.FAINT)
    ui.line(mine and (going and "GOING" or "AT HOME") or card.gun, x + 4, y + h - 22, w - 8, "center", "tiny", mine and going and ui.GREEN or ui.FAINT)
    ui.color(picked and ui.GOLD or hot and ui.HOT or (mine and going) and ui.GREEN or ui.LINE)
    love.graphics.setLineWidth(picked and 2 or 1)
    love.graphics.rectangle("line", x + 0.5, y + 0.5, w - 1, h - 1)
    love.graphics.setLineWidth(1)
end

local function arrow(x, y, dir, hot)
    ui.color(hot and ui.TEXT or ui.SOFT)
    love.graphics.polygon("fill", x + 5 * dir, y, x - 4 * dir, y - 6, x - 4 * dir, y + 6)
end

local settingLit = 1 -- the one the mouse was on last: its line is explained below them
local function drawSettings()
    local rows, pick = lobby.classicSettings()
    local _, mine = settingsShown()
    if not rows then return end
    local mx = love.mouse.getPosition()
    for k, s in ipairs(rows) do
        local x, y, w, h = settingBox(k)
        local hot = ui.hovered(x, y, w, h)
        if hot then settingLit = k end
        local name, ty = s[pick[s.id]][1], y + (h - ui.font("mid"):getHeight()) / 2
        ui.line(s.name, BRIEF.x + 16, y + (h - ui.font("small"):getHeight()) / 2, SET.label - 6, "left", "small", ui.FAINT)
        if mine then
            ui.color(hot and ui.RAISED or ui.BG)
            love.graphics.rectangle("fill", x, y, w, h)
            ui.color(ui.LINE)
            love.graphics.setLineWidth(1)
            love.graphics.rectangle("line", x + 0.5, y + 0.5, w - 1, h - 1)
            arrow(x + 13, y + h / 2, -1, hot and mx < x + w / 2)
            arrow(x + w - 13, y + h / 2, 1, hot and mx >= x + w / 2)
            ui.line(name, x + 22, ty, w - 44, "center", { "mid", "small" }, ui.TEXT)
        else
            ui.line(name, x, ty, w, "left", { "mid", "small" }, ui.TEXT)
        end
    end
    local s = rows[settingLit]
    local _, below = settingBox(#rows + 1)
    ui.para(s[pick[s.id]][2], BRIEF.x + 16, below + 8, BRIEF.w - 32, "left", "small")
end

-- the card's conditions, under `th` px of words (a German mission's are longer: they go down for them)
local function drawConditions(op, th)
    local x, y, w = BRIEF.x, BRIEF.y, BRIEF.w
    local down = math.max(0, 230 + th + 8 - 292)
    lobby.briefDown = down
    if #op.bc > 0 then ui.heading("CONDITIONS", x + 16, y + 292 + down, w - 32) end
    for k, id in ipairs(op.bc) do
        local yy = y + 318 + down + (k - 1) * 44
        ui.color(ui.RAISED)
        love.graphics.rectangle("fill", x + 16, yy, 38, 38)
        ui.icon(rawget(_G, "cond" .. id), x + 18, yy + 2, 34, 34, ui.HOT)
        ui.line(tostring(rawget(_G, "conditionTitle_" .. id) or ""), x + 64, yy + 10, w - 80, "left", { "small", "tiny" }, ui.TEXT)
    end
end

local function drawBrief(op, title)
    local x, y, w = BRIEF.x, BRIEF.y, BRIEF.w
    ui.panel(x, y, w, BRIEF.h)
    if not op and title == "MAZOCORE" then
        ui.picture(modePhoto("mazocore"), x + 16, y + 16, w - 32, 240, ui.HOT, 1, 0.75)
        ui.line(title, x + 16, y + 270, w - 32, "left", { "big", "mid", "small" })
        ui.para("One squad on a 400-mile road from Normandy to Germany. Everybody commands four of its men.\n\nField commands you find are shared. "
            .. "Take Charge recruits an ally into an empty place of your own four.\n\nThe run is saved on the host's PC. If you leave, your men wait for you with the host.",
            x + 16, y + 306, w - 32, "left", "small")
        return
    end
    if not op then
        ui.picture(modePhoto("classic"), x + 16, y + 16, w - 32, 240, ui.HOT, 1, 0.75)
        ui.line(title, x + 16, y + 270, w - 32, "left", { "big", "mid", "small" })
        if lobby.side() then ui.line(lobby.side() == "german" and "As the Germans" or "As the U.S. Army", x + 16, y + 298, w - 32, "left", "mid", ui.SOFT) end
        if settingsShown() then return drawSettings() end
        ui.para("The soldiers a battle starts with are shared out between the players. Whoever you hire is yours.", x + 16, y + 336, w - 32, "left", "small")
        return
    end
    local s, D = ops.sector(op.sector), ops.diff(op.diff)
    ui.picture(ops.picture(op.sector), x + 16, y + 16, 96, 120, ui.HOT, 1, s.crop)
    local war = op.war and ops.germanWar() and ops.germanWar().brief(op.war, net.role == "offline" and 1 or net.playerCount())
    if war then
        ui.line(war.name, x + 124, y + 14, w - 136, "left", { "big", "mid", "small" })
        ui.line(war.place, x + 124, y + 46, w - 136, "left", { "small", "tiny" }, ui.SOFT)
        ui.line(war.date, x + 124, y + 64, w - 136, "left", { "small", "tiny" }, ui.SOFT)
        ui.line(war.rows[1][2], x + 124, y + 86, w - 136, "left", "big", op.diff >= 3 and ui.HOT or ui.GOLD)
        ui.line(ops.xpText(op.diff), x + 124, y + 116, w - 136, "left", { "small", "tiny" }, ui.SOFT)
        for k = 2, #war.rows do
            local yy = y + 148 + (k - 2) * 22
            ui.line(war.rows[k][1], x + 16, yy, 100, "left", "small", ui.FAINT)
            ui.line(war.rows[k][2], x + 110, yy, w - 126, "right", { "small", "tiny" }, ui.TEXT)
        end
        return drawConditions(op, ui.para(op.resume and "Carrying on the battle where it was left." or war.words, x + 16, y + 222, w - 32, "left", "small"))
    end
    ui.line(s.name, x + 124, y + 14, w - 136, "left", { "big", "mid", "small" })
    ui.line(s.when, x + 124, y + 46, w - 136, "left", "small", ui.SOFT)
    ui.line(D.name, x + 124, y + 78, w - 136, "left", "big", op.diff >= 3 and ui.HOT or ui.GOLD)
    ui.line(ops.xpText(op.diff), x + 124, y + 110, w - 136, "left", { "small", "tiny" }, ui.SOFT)
    for k, e in ipairs(ops.intel(op.sector)) do
        if campaign.warSide == "german" and e[1] == "Enemy" then e[2] = "U.S. infantry" end
        local yy = y + 148 + (k - 1) * 19
        ui.line(e[1], x + 16, yy, 90, "left", "small", ui.FAINT)
        ui.line(e[2], x + 104, yy, w - 118, "left", { "small", "tiny" }, ui.SOFT)
    end
    local th = ui.para(op.resume and "Carrying on the battle where it was left." or op.hold and
        "HOLD: dig in and beat three heavy waves. Everyone brings all six. A win breaks out of the pocket."
        or D.text, x + 16, y + 226, w - 32, "left", "small")
    if op.hold then
        ui.line("ENCIRCLED: the relief breaks through to you", x + 16, y + 230 + th, w - 32, "left", { "small", "tiny" }, ui.HOT)
    elseif op.encircled then
        ui.line("ENCIRCLED: Germans can come at the flanks", x + 16, y + 230 + th, w - 32, "left", { "small", "tiny" }, ui.HOT)
    elseif (op.ahead or 0) > 0 then
        ui.line(op.ahead .. (op.ahead == 1 and " day" or " days") .. " ahead of schedule", x + 16, y + 230 + th, w - 32, "left", { "small", "tiny" }, ui.GOLD)
    end
    drawConditions(op, th + ((op.hold or op.encircled or (op.ahead or 0) > 0) and 22 or 0))
    if canHardcore(op) or op.hardcore then
        ui.button(x + 16, y + 474, w - 32, 34, "HARDCORE D-DAY: " .. (op.hardcore and "ON" or "OFF"),
            { on = op.hardcore, off = not op.hardcore and not starting(), size = { "mid", "small" } })
    end
end

local function drawRow(i, s, y, op)
    local x = ROW.x
    ui.panel(x, y, ROW.w, ROW.h)
    ui.color(seatColor(i))
    love.graphics.rectangle("fill", x, y, 5, ROW.h)
    drawAvatar(s, x + 18, y + 14, 68)
    ui.line(s.name, x + 96, y + 14, 106, "left", { "mid", "small", "tiny" })
    local starter = net.starter()
    ui.line(i == starter and starter ~= 1 and "game host" or i == 1 and (starter ~= 1 and "server host" or "host") or isMe(i) and "you" or "teammate",
        x + 96, y + 38, 104, "left", "small", ui.FAINT)
    if i ~= 1 and s.ping and not isMe(i) then ui.line(math.floor(s.ping) .. " ms", x + 96, y + 58, 104, "left", "small", ui.FAINT) end
    local text, color = "STARTS IT", ui.SOFT
    if i ~= starter then text, color = s.ready and "READY" or "NOT READY", s.ready and ui.GREEN or ui.HOT end
    ui.line(text, x + 18, y + ROW.h - 38, 180, "left", { "big", "mid" }, color)
    if not op then return end

    local mine = isMe(i) and campaign.active and not op.resume
    if mine then
        local share = campaign.share()
        for k = 1, 6 do
            local c = campaign.card(campaign.cardSoldier(campaign.profile, campaign.PRIORITY[k]))
            if c then drawSoldier(c, x + SOLDIER.x + (k - 1) * SOLDIER.step, y + SOLDIER.y, k <= share, true, lobby.pick == k) end
        end
        ui.color(ui.SOFT)
        love.graphics.rectangle("fill", x + SOLDIER.x + share * SOLDIER.step - 4.5, y + 18, 2, ROW.h - 36)
    else
        local cards = (lobby.room and lobby.squads or net.squads or {})[i] or {}
        for k, c in ipairs(cards) do drawSoldier(c, x + SOLDIER.x + (k - 1) * SOLDIER.step, y + SOLDIER.y, true) end
        if #cards == 0 then ui.line(op.resume and "Nobody of theirs is left standing" or "Their soldiers are on the way...", x + SOLDIER.x, y + 60, 400, "left", "small", ui.FAINT) end
    end
end

local function drawRoom()
    local op = lobby.room and lobby.room.op or net.op
    local title = lobby.room and lobby.room.title or net.stage or "CO-OP"
    drawBrief(op, title)
    local row = 0
    for i = 1, net.MAX_SEATS do
        local s = seatCard(i)
        if s then
            drawRow(i, s, ROW.y + row * ROW.step, op)
            row = row + 1
        end
    end
    if op and not op.resume and row < 3 then
        ui.para("The soldiers left of the line go, the others stay home and get half the XP. Click two to swap them.\nWhoever falls is gone for good." ..
            (op.hold and "\nA Hold: all six of everyone's go." or row == 1 and "\nAlone, two grunts come along: plain riflemen, nobody's, who leave when a teammate comes in." or ""),
            ROW.x + 4, ROW.y + row * ROW.step + 4, ROW.w - 8, "left", "small", ui.FAINT)
    end
    if starting() then
        local missing = net.role ~= "offline" and net.notReady() or {}
        ui.button(BIG.x, BIG.y, BIG.w, BIG.h, #missing == 0 and "START" or ("WAITING FOR " .. table.concat(missing, ", "):upper()),
            { primary = true, off = #missing > 0, size = { "big", "mid" } })
    else
        ui.button(BIG.x, BIG.y, BIG.w, BIG.h, net.myReady() and "READY (click to take it back)" or "READY UP", { primary = not net.myReady(), size = { "big", "mid" },
            color = net.myReady() and ui.GREEN or nil })
    end
    if starting() or canStart() then drawFooter("Cancel", 90) else drawFooter("Leave lobby", 160) end
end

-- ---------------------------------------------------------------- drawing: all of it
local function drawUnit()
    local g, mine = campaign.germans(), campaign.unit()
    if g then g.draw(lobby.unitPick or mine or "wehr", mine, campaign.profile and campaign.profile.coopUnits) end
    drawFooter("Back", 80)
    local same = lobby.unitPick == nil or lobby.unitPick == mine
    ui.button(968, 668, 274, 46, same and "THIS IS YOUR UNIT" or "JOIN THIS UNIT", { primary = not same, off = same, size = { "mid", "small" } })
end

local function drawDoctrine()
    local g = doctrine()
    if g then g.drawDoctrine(campaign.commandProfile()) end
end

local SCREENS = { lobby = drawLobby, campaign = drawCampaign, room = drawRoom, command = drawCommand, unit = drawUnit, doctrine = drawDoctrine }

function lobby.draw()
    if menuPage == 1 and newMainMenu() then
        local t = MAIN_TILE
        local label = "MULTIPLAYER"
        if net.role ~= "offline" then label = "CO-OP " .. net.playerCount() .. "/" .. net.MAX_SEATS end
        local okUI, gameUI = pcall(require, "includes/trenchUI")
        if okUI and type(gameUI) == "table" and type(gameUI.button) == "function" then
            love.graphics.push("all")
            gameUI.button(t.x, t.y, t.w, t.h, label)
            love.graphics.pop()
        else
            ui.button(t.x, t.y, t.w, t.h, label)
        end
        return
    end
    if menuPage == 1 and lobby.bottomX then
        local label = "Multiplayer"
        if net.role ~= "offline" then label = label .. " (" .. net.playerCount() .. "/" .. net.MAX_SEATS .. ")" end
        ui.line(label, lobby.bottomX, 685, 300, "left", "big", ui.hovered(lobby.bottomX, 686, 150, 30) and ui.HOT or { 0.83, 0.83, 0.83 })
        return
    end
    local at = screen()
    if not at then return end
    love.graphics.push("all")
    local depth = love.graphics.getStackDepth()
    local ok, err = pcall(function()
        if at == "game" or at == "options" then
            drawBar(at == "options" and at or GAME_PAGES[menuPage], at == "game" and gameKit() and true)
            local tip = barTip()
            if tip then ui.tooltip(tip) mouseOverText = "" end
            return
        end
        ui.backdrop()
        drawHeader(at)
        -- (a German war: "the Germans" of our mission texts are Americans there)
        local op = at == "room" and (lobby.room and lobby.room.op or net.op)
        ui.words = campaign.warSide == "german" and (at == "campaign" or op) and ops.words or nil
        SCREENS[at]()
        if type(mouseOverText) == "string" and mouseOverText ~= "" then
            ui.tooltip(mouseOverText)
            mouseOverText = "" -- (the game would draw it again, over ours)
        end
    end)
    ui.words = nil
    while love.graphics.getStackDepth() > depth do love.graphics.pop() end -- (an error half way leaves some open)
    love.graphics.pop()
    if not ok then print("[mnb_coop] co-op screen: " .. tostring(err)) end
end

-- ---------------------------------------------------------------- the pre-join screen
-- (plans/front-line.md topic 11) A teammate who watches a campaign battle without soldiers in it
-- (he came in late, or the battle was under way) picks four of his six and DEPLOYs: the host
-- brings them in near the front (campaign.fillFreeSlots). LATER folds it into a small button.
local JOIN = { x = 290, y = 96, w = 700, h = 236 }
local JOIN_SMALL = { x = 540, y = 8, w = 200, h = 32 }
lobby.join = { chosen = { true, true, true, true }, hidden = false, sentAt = nil }

local function within(r, x, y) return x >= r.x and x <= r.x + r.w and y >= r.y and y <= r.y + r.h end

-- this player has soldiers of his own in the battle he watches (the mirror's squad tags, coop_squad.lua)
local function inTheFight()
    local troops = type(player) == "table" and player.deployedTroops
    for _, t in ipairs(type(troops) == "table" and troops or {}) do
        if type(t) == "table" and t.coopSquad == 1 and t.coopNpc ~= 1 and t.coopSeat == net.mySeat then return true end
    end
    return false
end

function lobby.joinShown()
    local battle = mnbCoop and mnbCoop.battle
    if net.role ~= "client" or not (battle and battle.viewing) or battle.menuOpen then return false end
    if not campaign.active or type(campaign.profile) ~= "table" then return false end
    if type(player) ~= "table" or player.gameState ~= 0 or player.gameType ~= 0 or player.mazocore then return false end
    if battle.inDebrief and battle.inDebrief() then return false end
    return not inTheFight()
end

-- every frame: what the screen remembers lasts one battle
function lobby.updateJoin()
    local battle = mnbCoop and mnbCoop.battle
    if battle and battle.viewing then
        if lobby.join.sentAt and (inTheFight() or love.timer.getTime() - lobby.join.sentAt > 20) then lobby.join.sentAt = nil end
        return
    end
    lobby.join.sentAt, lobby.join.hidden, campaign.joinNo = nil, false, nil
end

local function joinCards()
    local out = {}
    for k = 1, 6 do out[k] = campaign.card(campaign.cardSoldier(campaign.profile, campaign.PRIORITY[k])) end
    return out
end

local function chosenCount()
    local n = 0
    for k = 1, 6 do if lobby.join.chosen[k] then n = n + 1 end end
    return n
end

-- the battle watched is a Hold: all six come, no picking (plans/front-line.md topic 7)
local function holdWatched()
    if type(player) ~= "table" then return false end
    local m, op = player.coopMission, player.coopOp
    return (type(m) == "table" and m.hold == true) or (type(op) == "table" and op.hold == true)
end

local function joinRects()
    local J = JOIN
    return { x = J.x + J.w - 216, y = J.y + J.h - 50, w = 200, h = 36 }, { x = J.x + J.w - 344, y = J.y + J.h - 50, w = 120, h = 36 }
end

function lobby.drawJoin()
    if not lobby.joinShown() then return end
    love.graphics.push("all")
    love.graphics.origin()
    if lobby.join.hidden then
        local r = JOIN_SMALL
        ui.button(r.x, r.y, r.w, r.h, "JOIN THE FIGHT", { primary = not campaign.joinNo, size = { "small", "tiny" } })
        love.graphics.pop()
        return
    end
    local J = JOIN
    ui.panel(J.x, J.y, J.w, J.h)
    ui.line("JOIN THE FIGHT", J.x + 16, J.y + 10, 300, "left", "mid")
    local hold = holdWatched()
    local note = campaign.joinNo or (lobby.join.sentAt and "Your soldiers are on their way in..." )
        or (hold and "A Hold: your whole platoon comes, the relief.") or "Pick four, then deploy. They come in near the front."
    ui.line(note, J.x + 16, J.y + J.h - 42, J.w - 380, "left", { "small", "tiny" }, campaign.joinNo and ui.GOLD or ui.SOFT)
    for k, c in ipairs(joinCards()) do
        if c then drawSoldier(c, J.x + 16 + (k - 1) * SOLDIER.step, J.y + 44, hold or lobby.join.chosen[k] == true, true, false) end
    end
    local go, later = joinRects()
    local off = campaign.joinNo ~= nil or lobby.join.sentAt ~= nil or (not hold and chosenCount() == 0)
    ui.button(go.x, go.y, go.w, go.h, "DEPLOY", { primary = true, off = off })
    ui.button(later.x, later.y, later.w, later.h, "LATER")
    love.graphics.pop()
end

-- The chosen ones to the top of the roster (campaign.PRIORITY), then the roster and DEPLOY to the host.
local function deployJoin()
    local uids, hold = {}, holdWatched()
    for k = 1, 6 do
        local s = campaign.cardSoldier(campaign.profile, campaign.PRIORITY[k])
        if (hold or lobby.join.chosen[k]) and type(s) == "table" then uids[#uids + 1] = s.coopUid end
    end
    for t, uid in ipairs(uids) do
        for pos = 1, 6 do
            local s = campaign.cardSoldier(campaign.profile, pos)
            if type(s) == "table" and s.coopUid == uid and pos ~= campaign.PRIORITY[t] then campaign.swapCards(pos, campaign.PRIORITY[t]) break end
        end
    end
    lobby.join.chosen = {}
    for k = 1, #uids do lobby.join.chosen[k] = true end
    campaign.sendRoster()
    net.sendToHost({ t = "joinFight", n = #uids })
    lobby.join.sentAt = love.timer.getTime()
end
lobby._deployJoin = deployJoin -- (tests)

-- a press on the screen is its own (the battle under it doesn't get it)
function lobby.joinPress(x, y)
    if not lobby.joinShown() then return false end
    return within(lobby.join.hidden and JOIN_SMALL or JOIN, x, y)
end

-- a click on the screen, on release. True if it was the screen's.
function lobby.joinClick(x, y)
    if not lobby.joinShown() then return false end
    if lobby.join.hidden then
        if not within(JOIN_SMALL, x, y) then return false end
        click()
        lobby.join.hidden = false
        return true
    end
    if not within(JOIN, x, y) then return false end
    local go, later = joinRects()
    if within(go, x, y) then
        if campaign.joinNo == nil and lobby.join.sentAt == nil and (chosenCount() > 0 or holdWatched()) then
            click()
            deployJoin()
        end
        return true
    end
    if within(later, x, y) then
        click()
        lobby.join.hidden = true
        return true
    end
    for k = 1, 6 do
        local r = { x = JOIN.x + 16 + (k - 1) * SOLDIER.step, y = JOIN.y + 44, w = SOLDIER.w, h = SOLDIER.h }
        if within(r, x, y) and lobby.join.sentAt == nil and not holdWatched() then
            if lobby.join.chosen[k] then lobby.join.chosen[k] = nil
            elseif chosenCount() < campaign.SHARE then lobby.join.chosen[k] = true end
            click()
        end
    end
    return true
end

return lobby
