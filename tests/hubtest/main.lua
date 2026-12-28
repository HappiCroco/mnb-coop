-- Renders the co-op page and registers its buttons once, with stand-ins for the game's fonts and pictures.
local MOD = os.getenv("COOP_DIR")
local VANILLA = os.getenv("MNB_VANILLA_DIR") or (MOD .. "/../../../game-versions/current")
for _, n in ipairs({ "coop_codec", "coop_profile", "coop_mods", "coop_net", "coop_store", "coop_operations", "coop_map", "coop_ui", "coop_command", "coop_integrity", "coop_landing", "coop_letters", "coop_campaign", "coop_lobby" }) do
  package.preload["includes/mods/mnb_coop/" .. n] = function() return assert(loadfile(MOD .. "/" .. n .. ".lua"))() end
end
package.preload["includes/ser"] = function() return assert(loadfile(VANILLA .. "/includes/ser.lua"))() end
local fails, passes = 0, 0
local function check(c, w) if c then passes = passes + 1 else fails = fails + 1 print("FAIL: " .. w) end end
for _, f in ipairs({ "saveMNBclassic.lua", "coop/campaign/saveMNB3.lua" }) do love.filesystem.remove(f) end

randNbr = function(n) return love.math.random(1, n) end
local nid = 0
createAlliedSoldier = function(d) nid = nid + 1 d.id = nid d.name = "Pvt " .. nid d.faction = "allied" d.playerControlled = 1 d.npc = 0
  d.dead = 0 d.health = 100 d.xp = nid * 3 d.level = 1 d.eyes, d.nose, d.mouth, d.hair = 1, 1, 1, 1 end
assignNextPerk = function() end
newProfile = function() local p = player p.dayz = 4 p.deployedTroops = {} for i = 1, 6 do p.deployedTroops[i] = {} createAlliedSoldier(p.deployedTroops[i]) end end
updateProfile = function() end
currentVersion = "x"
player = { name = "real" }
local font = love.graphics.newFont(14)
bigFont, cardFont, nonoFont = font, font, font
local img = love.graphics.newImage(love.image.newImageData(8, 8))
profileIcon1, squadIcon1, campaingIcon1, classicIcon1, optionsIcon1, faceBase = img, img, img, img, img, img
for _, part in ipairs({ "eyes", "nose", "mouth", "hair" }) do _G["face_" .. part .. "1"] = img end
buttons = {}
Button = { new = function(x, y, w, h, label) return { X = x, Y = y, width = w, height = h, label = label } end }
local careerOpened = false
menu_careerButton = function() careerOpened = true menuPage = 2 end
menu_squadButton = function() menuPage = 3 end
menu_campaignButton = function() menuPage = 6 end

local campaign = require("includes/mods/mnb_coop/coop_campaign")
local lobby = require("includes/mods/mnb_coop/coop_lobby")
mnbCoop = { lobby = lobby, campaign = campaign }
menuPage = lobby.getPage()
coopCampaignButton()
check(campaign.active and menuPage == lobby.getHubPage(), "CAMPAIGN opens the map")
-- a screen must draw without an error: lobby.draw catches and prints them
local drawErr
local realPrint = print
print = function(...)
  local first = tostring((...))
  if first:find("[mnb_coop] co-op screen:", 1, true) then drawErr = first end
  realPrint(...)
end
local function draws()
  drawErr = nil
  mouseOverText = "a tooltip\nof two lines"
  lobby.draw()
  return drawErr == nil
end
-- what the screen offers now: label -> button
local function zones()
  buttons = {}
  lobby.registerButtons()
  local out = {}
  for _, b in ipairs(buttons) do out[b.label] = b end
  return out
end
-- every button must lead somewhere, and none may lie over another (the game clicks them all)
local function sound(what)
  zones()
  for i, b in ipairs(buttons) do
    check(type(_G[b.label .. "Button"]) == "function", what .. ": " .. b.label .. " does something")
    for k = i + 1, #buttons do
      local c = buttons[k]
      if b.X < c.X + c.width and c.X < b.X + b.width and b.Y < c.Y + c.height and c.Y < b.Y + b.height then
        check(false, what .. ": " .. b.label .. " lies over " .. c.label)
      end
    end
  end
end
local labels = zones()
check(labels.coopTab_career and labels.coopTab_squad and labels.coopDeploy and labels.coopHubBack and labels.coopDiff4 and labels.coopSector1
  and labels.coopRestart_war, "map buttons: tabs, sectors, difficulties, deploy, restarts")
check(not labels.coopSector7 and labels.coopArea2, "only the area that shows has its sectors on the map")
check(draws(), "the map draws")
check(mouseOverText == "", "our screens draw their own tooltip")
sound("map")
coopTab_careerButton()
check(careerOpened and menuPage == 2, "the Career tab opens the game's career screen")
check(zones().coopTab_campaign and draws(), "with our header and tabs on it")
check(mouseOverText ~= "", "(the game's screen keeps the game's tooltip)")
coopTab_squadButton()
check(menuPage == 3, "from there straight to Squad")
menuPage = 1 -- the game's Back goes to the main menu
campaign.update()
check(menuPage == lobby.getHubPage(), "back from a co-op screen lands on the map, not the main menu")
-- picking a mission
coopArea3Button()
check(lobby.area == 3 and lobby.sector == 9, "another area: its first sector")
coopDeployButton()
check(lobby.room == nil and menuPage == lobby.getHubPage(), "a locked sector can't be deployed to")
coopArea1Button()
coopDiff3Button()
coopDeployButton()
check(menuPage == lobby.getRoomPage() and lobby.room.op.sector == 1 and lobby.room.op.diff == 3, "deploy: the ready room, playing alone too")
lobby.updateRoom()
check(zones().coopSoldier6 and zones().coopRoomStart and draws(), "who goes is picked there")
sound("ready room")
local order = {}
for i = 1, 6 do order[i] = campaign.cardSoldier(campaign.profile, campaign.PRIORITY[i]).name end
local playersNow = campaign.playersNow
campaign.playersNow = function() return 2 end -- (four go, however many play)
local function nowOrder()
  local out = {}
  for i = 1, 6 do out[i] = campaign.cardSoldier(campaign.profile, campaign.PRIORITY[i]).name end
  return out
end
coopSoldier5Button()
check(nowOrder()[4] == order[5] and nowOrder()[5] == order[4], "one who stays home, clicked: he takes the last one's place")
coopSoldier1Button()
coopSoldier6Button()
check(nowOrder()[1] == order[6] and nowOrder()[6] == order[1] and lobby.pick == nil, "one who goes, then one at home: they trade places")
coopSoldier1Button()
coopSoldier1Button()
check(lobby.pick == nil and nowOrder()[1] == order[6], "the same one twice: never mind")
coopRoomCancelButton()
check(menuPage == lobby.getHubPage() and lobby.room == nil, "Cancel: back on the map")
coopHubBackButton()
check(menuPage == lobby.getPage() and campaign.active, "Back goes to the Multiplayer screen, co-op still open")
coopBackButton()
check(menuPage == 1 and not campaign.active, "Back from Multiplayer leaves co-op for the main menu")

-- Career and Squad straight from the lobby: the same tabs as everywhere
menuPage = lobby.getPage()
local at = zones()
check(at.coopTab_career and at.coopTab_squad and at.coopHost and at.coopJoin and at.coopCampaign and at.coopClassic, "lobby: the tabs, host, join and the two modes")
check(draws(), "lobby draws")
sound("lobby")
-- OPEN GAMES: Steam's list lies over seats 2 and 3 while not in a lobby
do
  local netH = require("includes/mods/mnb_coop/coop_net")
  local realSteam, realJoin, joined = lobby.steam, netH.join, nil
  netH.join = function(a) joined = a return false end
  lobby.steam = { ok = true, lobbies = true, looking = false, gamesAt = 1, findGames = function() return true end, games = {
    { host = "76561198000000002", name = "Open", v = netH.VERSION, n = 1, max = 3, where = "campaign", code = "ABCDE", same = true, ping = 80 },
    { host = "76561198000000003", name = "Locked", v = netH.VERSION, n = 2, max = 3, where = "battle", locked = true, same = true, ping = 250 },
    { host = "76561198000000004", name = "Full", v = netH.VERSION, n = 3, max = 3, where = "lobby", full = true, same = true },
    { host = "76561198000000005", name = "Old", v = "0.0.1", n = 1, max = 3, where = "lobby", same = false } } }
  at = zones()
  check(at.coopGame1 and at.coopGame4 and not at.coopGame5 and at.coopGamesRefresh and at.coopSeat1 and not at.coopSeat2,
    "open games: a row each and REFRESH, no empty seats under them")
  check(draws(), "open games draw")
  sound("lobby with open games")
  coopGame1Button()
  check(joined == "steam:76561198000000002#ABCDE", "an open game is joined through Steam, with its code")
  joined = nil
  coopGame2Button()
  check(joined == nil and lobby.address == "steam:76561198000000003#" and lobby.fieldFocus, "a locked one asks for the code")
  lobby.fieldFocus = false
  coopGame3Button()
  coopGame4Button()
  check(joined == nil, "full ones and other versions aren't joined")
  lobby.steam.games = {}
  check(draws(), "an empty list draws")
  lobby.steam = nil
  check(draws() and not zones().coopGamesRefresh, "without Steam it draws, with no REFRESH")
  -- hosting: what our Steam lobby carries
  local realRole, realAddr, realCode = netH.role, netH.steamAddress, netH.joinCode
  netH.role, netH.steamAddress, netH.joinCode = "host", function() return "steam:76561198000000001" end, "QWERT"
  local card = lobby.listCard()
  check(card and card.host == "76561198000000001" and card.code == "QWERT" and card.locked == "0" and card.v == netH.VERSION
    and card.max == tostring(netH.MAX_SEATS), "hosting through Steam: listed, open to anyone (the code is on the card)")
  netH.steamAddress = function() return nil end
  check(lobby.listCard() == nil, "not hosting through Steam: not listed")
  netH.role, netH.steamAddress, netH.joinCode = realRole, realAddr, realCode
  check(lobby.listCard() == nil, "not hosting: not listed")
  netH.join, lobby.steam, lobby.address = realJoin, realSteam, nil
end
careerOpened = false
coopCareerButton()
check(careerOpened and campaign.active and menuPage == 2, "lobby Career opens the co-op career")
menuPage = 1
campaign.update()
check(menuPage == lobby.getPage(), "back from a Career opened in the lobby lands on the lobby")
coopSquadButton()
check(menuPage == 3, "lobby Squad opens the squad screen")
coopBackButton()
check(menuPage == 1 and not campaign.active, "Back from the lobby still leaves co-op")

-- the ready room (READY is asked once the host picks a mode)
local net = require("includes/mods/mnb_coop/coop_net")
net.role, net.mySeat = "host", 1
net.seats = { { name = "Host" }, { name = "Bob", ready = false } }
menuPage = 77 -- the host's mode select
local started = 0
local function start() started = started + 1 end
check(not lobby.gate("CO-OP CLASSIC", start) and menuPage == lobby.getRoomPage() and net.stage == "CO-OP CLASSIC", "a teammate not ready: the ready room opens")
at = zones()
check(at.coopRoomStart and at.coopRoomCancel and not at.coopRoomReady, "host: START and Cancel")
check(draws(), "ready room draws (host)")
coopRoomStartButton()
check(started == 0 and menuPage == lobby.getRoomPage(), "START waits for Bob")
net.seats[2].ready = true
coopRoomStartButton()
check(started == 1 and menuPage == 77 and net.stage == nil and lobby.room == nil, "everyone ready: START replays the start from the page it came from")
check(lobby.gate("CO-OP CLASSIC", start), "everyone ready already: no ready room")
-- 1.13.0: a new Classic battle's settings are picked there, so it opens anyway
do
    local at, stepped = nil, nil
    local savedD = mnbCoop.defense
    local pick = { type = 1, map = 2, diff = 3 }
    local two = function(name) return { id = name, name = name:upper(), { "One", "The first." }, { "Two", "The second." }, { "Three", "The third." } } end
    mnbCoop.defense = { SETTINGS = { two("type"), two("map"), two("diff") }, pick = function() return pick end,
        step = function(k, by) stepped = k .. ":" .. by end }
    check(not lobby.gate("CO-OP CLASSIC", start, "pick") and menuPage == lobby.getRoomPage(), "with settings: the ready room, everyone ready or not")
    at = zones()
    check(at.coopSetBack1 and at.coopSetNext3 and draws(), "the host's arrows")
    lobby.updateRoom()
    check(net.classic and net.classic.map == 2 and net.classic.room == true, "the teammates are told")
    coopSetNext2Button()
    check(stepped == "2:1" and net.seats[2].ready == false, "a change asks for READY again")
    net.seats[2].ready = true
    local was = started
    local again = function() if lobby.gate("CO-OP CLASSIC", nil, "pick") then started = started + 1 end end
    lobby.room.start = again
    coopRoomStartButton()
    check(started == was + 1 and lobby.room == nil and not lobby.passing, "START goes through the gate, once")
    started = was
    net.seats[2].ready = false
    check(not lobby.gate("CO-OP CLASSIC", start, { type = 2, map = 1, diff = 1 }), "one carried on")
    at = zones()
    local _, shown = lobby.classicSettings()
    check(not at.coopSetNext1 and shown.type == 2 and draws(), "shows its own settings, not to be changed")
    coopRoomCancelButton()
    -- alone
    net.role = "offline"
    menuPage = 77
    check(not lobby.gate("CO-OP CLASSIC", start, "pick") and menuPage == lobby.getRoomPage(), "alone: the ready room too")
    lobby.updateRoom()
    check(lobby.room and zones().coopSetNext1 and draws(), "and it stays open")
    coopRoomStartButton()
    check(started == was + 1 and menuPage == 77, "START")
    started = was
    -- a teammate's window
    net.role, net.mySeat, net.stage, net.classic = "client", 2, "CO-OP CLASSIC", { type = 2, map = 1, diff = 3, room = true }
    menuPage = lobby.getPage()
    lobby.updateRoom()
    at = zones()
    check(at.coopRoomReady and not at.coopSetNext1 and draws(), "a teammate sees them and can't change them")
    net.role, net.mySeat, net.stage, net.classic = "host", 1, nil, nil
    mnbCoop.defense = savedD
    menuPage = 77
end
net.seats[2].ready = false
lobby.gate("CO-OP CAMPAIGN", start)
coopRoomCancelButton()
check(started == 1 and menuPage == 77 and net.stage == nil, "Cancel goes back without starting")
-- a teammate follows the host's stage
net.role, net.mySeat = "client", 2
net.stage = "CO-OP CLASSIC"
menuPage = lobby.getPage()
lobby.updateRoom()
check(menuPage == lobby.getRoomPage(), "a teammate is pulled into the ready room")
at = zones()
check(at.coopRoomReady and not at.coopRoomStart, "teammate: READY, no START")
check(draws(), "ready room draws (teammate)")
net.stage = nil
lobby.updateRoom()
check(menuPage == lobby.getPage(), "the room closes: the teammate is back in the lobby")
-- a campaign mission: the teammate's own soldiers are there to pick from
check(not campaign.active, "(their co-op save isn't open)")
local toHost = {}
net.sendToHost = function(msg) toHost[#toHost + 1] = msg end
net.stage, net.op = "CAMPAIGN", { sector = 4, diff = 2, bc = {} }
net.squads = { { campaign.cleanCard({ name = "Pvt X", level = 4, spec = "nope", face = { 99 } }) } }
lobby.updateRoom()
at = zones()
check(menuPage == lobby.getRoomPage() and campaign.active and at.coopSoldier6, "pulled in: the co-op save opens, six cards")
check(draws(), "the mission's ready room draws (teammate)")
toHost = {}
local home = campaign.cardSoldier(campaign.profile, 4).coopUid
coopSoldier5Button() -- (PRIORITY[5] = card 4, at home: he takes card 2's place, the fourth going)
check(#toHost == 1 and toHost[1].t == "roster" and #toHost[1].soldiers == 6 and toHost[1].soldiers[4].soldier.coopUid == home, "a swap reaches the host at once")
menuPage = lobby.getPage()
net.role, net.mySeat = "host", 1
campaign.playersNow = playersNow
check(lobby.openRoom(1, 1) and net.op.sector == 1 and not net.seats[2].ready, "host: the mission goes out with the stage, the READYs start over")
menuPage = 1
lobby.updateRoom()
check(net.stage == nil and net.op == nil, "leaving the room closes it for everyone")

-- the game host: a teammate whose campaign is played, on the server host's machine
menuPage = lobby.getPage()
at = zones()
check(at.coopLead2 and not at.coopLead1, "host: a teammate can be made the game host")
sound("lobby with the game host strip")
coopLead2Button()
at = zones()
check(net.leader == 2 and at.coopLead1 and not at.coopLead2 and draws(), "Bob is; one click takes it back")
toHost = {}
net.role, net.mySeat, net.seats[1].ready = "client", 2, false
menuPage = lobby.getPage()
check(draws(), "Bob's lobby draws")
coopCampaignButton()
check(draws(), "Bob's map draws")
coopArea1Button()
coopDeployButton()
check(toHost[#toHost].t == "deploy" and toHost[#toHost].sector == lobby.sector and toHost[#toHost].sheet.front and toHost[#toHost - 1].t == "roster",
  "his DEPLOY asks the server host, with his campaign's sheet and his soldiers")
net.resume = { sector = 4, diff = 3, resume = true, bc = {} }
at = zones()
check(at.coopAbandon and not at.coopDiff1 and draws(), "a battle of his kept over there: carry on or give up")
sound("map with a battle kept on the server")
coopAbandonButton()
coopAbandonButton()
check(toHost[#toHost].t == "abandon", "given up over there")
net.resume = nil
net.stage, net.op, net.squads = "CAMPAIGN", { sector = 4, diff = 2, bc = {} }, {}
lobby.updateRoom()
at = zones()
check(menuPage == lobby.getRoomPage() and at.coopRoomStart and at.coopRoomCancel and not at.coopRoomReady and draws(), "the ready room: START is his")
local asked = #toHost
coopRoomStartButton()
check(#toHost == asked, "once the server host is ready")
net.seats[1].ready = true
coopRoomStartButton()
check(toHost[#toHost].t == "start", "then it goes")
coopRoomCancelButton()
check(toHost[#toHost].t == "cancel", "or he cancels")
net.stage, net.op = nil, nil
lobby.updateRoom()
check(menuPage == lobby.getHubPage(), "and is back on his map")
net.role, net.mySeat, net.stage, net.op = "host", 1, "CAMPAIGN", { sector = 4, diff = 2, bc = {} }
lobby.room = { title = "CAMPAIGN", back = lobby.getPage(), op = net.op, leader = 2, start = function() end }
menuPage = lobby.getRoomPage()
at = zones()
check(at.coopRoomReady and at.coopRoomCancel and not at.coopRoomStart and draws(), "the server host: READY, and Cancel")
sound("ready room of another game host")
check(lobby.onClientMessage(2, { t = "cancel" }) and not lobby.room and menuPage == lobby.getPage(), "his Cancel closes it here")
check(lobby.onClientMessage(3, { t = "deploy" }) and not lobby.room and not lobby.onClientMessage(2, { t = "nonsense" }), "nobody else's counts")
net.leader = 1
menuPage = lobby.getPage()
coopBackButton()
net.role, net.mySeat, net.seats = "offline", nil, {}

-- the side switch (German Side): only with that mod; the pick reaches your own profile (the main
-- menu's switch), the co-op's, and the teammates
local function lobbyButtons()
  menuPage, buttons, at = lobby.getPage(), {}, {}
  lobby.registerButtons()
  for _, b in ipairs(buttons) do at[b.label] = b end
  return at
end
check(lobbyButtons().coopSide_us == nil, "no German Side: no switch")
isMNB2Rib = function(r) return r > 60 and r < 88 end
menu_classicButton, op_resetClassicButton = function() end, function() end
assert(loadfile(MOD .. "/../german-side/script_side.lua"))()
player = { name = "real", gameType = 0, gameState = 1, maxWave = 288, mnb2Rank = 6, ribs = { 1, 67 } }
germanSide.menuSide = "us"
check(lobbyButtons().coopSide_us and at.coopSide_german and lobby.side() == "us", "German Side: the switch, on the main menu's pick")
check(at.coopClassic.Y + at.coopClassic.height <= at.coopSide_us.Y and at.coopCampaign.Y + at.coopCampaign.height <= at.coopSide_us.Y,
  "under the two tiles, with a zone of its own")
sound("lobby with the switch")
check(draws(), "the switch draws")
coopSide_germanButton()
check(lobby.side() == "german" and germanSide.menuSide == "german" and player.gsWantSide == "german" and player.maxWave == 0
  and player.gsMirror.maxWave == 288 and mnb3Tomnb2_maxWave == 0, "German: your own profile follows, the US numbers kept aside")
check(love.filesystem.load("saveMNB3.lua")().gsWantSide == "german", "saved at once")
coopSide_germanButton()
check(player.gsWantSide == "german" and player.gsMirror.maxWave == 288, "the picked side again: nothing happens")
do -- hosting, and a teammate hasn't got German Side: the switch stays where it is
  local n = lobby.netForTests or package.loaded["includes/mods/mnb_coop/coop_net"]
  local role, seats, mods, version, say = n.role, n.seats, n.sideMods, n.sideMod, n.onSystem
  local said = {}
  coopSide_usButton()
  n.role, n.seats, n.sideMods, n.sideMod = "host", { { name = "Me" }, { name = "Ann" } }, {}, function() return "0.29.0" end
  n.onSystem = function(text) said[#said + 1] = text end
  check(tostring(lobby.sideBlock()):find("Ann doesn't have the German Side mod", 1, true), "named: " .. tostring(lobby.sideBlock()))
  check(lobbyButtons().coopSide_german.mouseOverText == nil or at.coopSide_german.mouseOverText:find("Ann", 1, true), "and in the tooltip")
  coopSide_germanButton()
  check(lobby.side() == "us" and #said == 1 and said[1]:find("Ann", 1, true), "a click changes nothing and says why: " .. tostring(said[1]))
  germanSide.menuSide = "german" -- (picked on the main menu)
  pcall(lobby.updateRoom)
  check(lobby.side() == "us" and n.side == "us", "nor does the main menu's switch: back to the Americans")
  n.sideMods[2] = "0.28.1"
  check(lobby.sideBlock():find("Ann has German Side 0.28.1, you have 0.29.0", 1, true), "another version: " .. lobby.sideBlock())
  n.sideMods[2] = "0.29.0"
  coopSide_germanButton()
  check(not lobby.sideBlock() and lobby.side() == "german", "with the same version for everyone: the Germans")
  n.role, n.seats, n.sideMods, n.sideMod, n.onSystem, n.side = role, seats, mods, version, say, nil
end
-- with the co-op profile open (Career from the lobby): it shows that side, and switches with it
local mine = player
coopCareerButton()
check(campaign.active and player ~= mine and player.gsWantSide == "german", "Career shows the picked side's co-op career")
player.maxWave = 17
lobbyButtons()
coopSide_usButton()
check(player.gsWantSide == "us" and player.gsMirror.maxWave == 17 and mine.gsWantSide == "us" and mine.maxWave == 288
  and mnb3Tomnb2_maxWave == 288, "back to the US: both profiles, each with its own numbers")
coopBackButton()
check(player == mine and love.filesystem.load("saveMNB3.lua")().maxWave == 288, "and your own save is right")
-- a teammate sees the host's side and can't change it
net.role, net.mySeat, net.side = "client", 2, "german"
check(lobby.side() == "german" and lobbyButtons().coopSide_us, "teammate: the host's side")
coopSide_usButton()
check(lobby.side() == "german" and player.gsWantSide == "us", "not theirs to change")
check(draws(), "teammate's page draws")
net.side = nil
check(lobbyButtons().coopSide_us == nil, "a host without German Side: no switch")
net.role, net.mySeat = "offline", nil
love.filesystem.remove("saveMNB3.lua")
print(("%d passed, %d failed"):format(passes, fails))
love.event.quit(fails == 0 and 0 or 1)
