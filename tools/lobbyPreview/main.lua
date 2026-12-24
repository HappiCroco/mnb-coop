-- The co-op screens drawn with the game's own fonts and pictures, to look at them without the
-- game:  lovec tools/lobbyPreview
-- Writes one png per screen here (lobby_*, front_*, room_*, header_*). COOP_ZONES=1 outlines
-- every button's hit zone.
-- Needs <workspace>/game-versions/current and, for the side switch, ../german-side.
local HERE = love.filesystem.getSource():gsub("[/\\]+$", "")
local MOD = HERE .. "/../.."
local VANILLA = os.getenv("MNB_VANILLA_DIR") or (MOD .. "/../../../game-versions/current")

local function data(path)
    local f = assert(io.open(VANILLA .. "/" .. path, "rb"), path)
    local bytes = f:read("*a")
    f:close()
    return love.filesystem.newFileData(bytes, path:match("[^/]+$"))
end
local function image(path) return love.graphics.newImage(data(path)) end

local mouse = { -10, -10 }
love.mouse.getPosition = function() return mouse[1], mouse[2] end

local SPECS = { "medic", "gunner", "rifle", "", "sniper", "scout" }
local GUNS = { "m1", "bar", "tommy", "m1", "springfield", "m1" }
local NAMES = { "H. Marks", "Q. Kriebel", "Y. Cusumano", "V. Mitchell", "J. Koscelnak", "P. Saladuchin" }
local LEVELS = { 8, 5, 3, 2, 6, 1 }

function love.load()
    love.filesystem.remove("saveMNBclassic.lua")
    for _, n in ipairs({ "coop_codec", "coop_profile", "coop_mods", "coop_net", "coop_store", "coop_operations", "coop_map", "coop_ui", "coop_command", "coop_integrity", "coop_landing", "coop_campaign", "coop_lobby" }) do
        package.preload["includes/mods/mnb_coop/" .. n] = function() return assert(loadfile(MOD .. "/" .. n .. ".lua"))() end
    end
    package.preload["includes/ser"] = function() return assert(loadfile(VANILLA .. "/includes/ser.lua"))() end
    -- game 1.0: its menus' kit gives the co-op screens its look (coop_ui.lua), over its map
    local function exists(p)
        local f = io.open(VANILLA .. "/" .. p, "rb")
        if f then f:close() end
        return f ~= nil
    end
    if exists("includes/trenchUI.lua") then
        package.preload["includes/trenchUI"] = function() return assert(loadfile(VANILLA .. "/includes/trenchUI.lua"))() end
        local newImage = love.graphics.newImage
        love.graphics.newImage = function(p, ...)
            if type(p) == "string" and exists(p) then return newImage(data(p), ...) end
            return newImage(p, ...)
        end
    end
    for name, size in pairs({ daFont = 12, nonoFont = 15, cardFont = 18, bigFont = 25, biggerFont = 35 }) do
        _G[name] = love.graphics.newFont(data("fonts/impact.ttf"), size)
    end
    for _, n in ipairs({ "squadIcon1", "profileIcon1", "campaingIcon1", "classicIcon1", "optionsIcon1" }) do _G[n] = image("ui/" .. n .. ".png") end
    -- the command tree's icons (coop_command.lua)
    for name, file in pairs({ heroism = "heroism", supplyIcon = "supplyIcon", rangerTraining = "rangerTraining", sargeIcon = "sargeIcon",
        radioProceeduresIcon = "radioProceedures", holdFast = "holdFast", offensivePostureIcon = "offensivePostureIcon",
        defensivePostureIcon = "defensivePostureIcon", sitRepIcon = "sitRepIcon", fiftyIcon = "fifty", radarIcon = "radarIcon",
        barricadeIcon = "barricadeIcon" }) do _G[name] = image("ui/" .. file .. ".png") end
    for z = 1, 19 do if z ~= 17 then _G["briefing_" .. z] = image("ui/briefing_" .. z .. ".png") end end
    briefing_17 = briefing_16 -- (game 1.0's Heart of Germany shows München-Gladbach's picture, main.lua:422)
    for z = 1, 74 do _G["cond" .. z] = image("ui/cond" .. z .. ".png") end
    for _, s in ipairs({ "medic", "gunner", "rifle", "", "sniper", "scout" }) do _G["spec_" .. s] = image("sprites/spec_" .. s .. ".png") end
    for _, s in ipairs(GUNS) do _G["side_" .. s] = true end
    faceBase = image("sprites/faceBase.png")
    for _, part in ipairs({ "eyes", "nose", "mouth", "hair" }) do
        for n = 1, 10 do _G["face_" .. part .. n] = image("sprites/face_" .. part .. n .. ".png") end
    end
    titlePic = image("ui/title.png")
    -- the game's texts (names of battle conditions, intel)
    local f = assert(io.open(VANILLA .. "/includes/localisation.lua", "rb"))
    local text = f:read("*a")
    f:close()
    for line in text:gmatch("[^\r\n]+") do
        if line:match("^ui_brief_") or line:match("^condition") then
            local chunk = loadstring(line)
            if chunk then pcall(chunk) end
        end
    end
    randNbr = function(n) return love.math.random(1, n) end
    rankTell = function() return "Captain" end
    mnb2RankTell = function() return "Colonel" end
    isMNB2Rib = function() return false end
    menu_classicButton, op_resetClassicButton = function() end, function() end
    menu_careerButton, menu_squadButton = function() menuPage = 2 end, function() menuPage = 3 end
    menu_goButton = function() end
    local k = 0
    createAlliedSoldier = function(d)
        k = k % 6 + 1
        d.faction, d.playerControlled, d.npc, d.dead, d.health = "allied", 1, 0, 0, 100
        d.name, d.level, d.spec, d.weapon, d.xp = NAMES[k], LEVELS[k], SPECS[k], { tag = GUNS[k] }, LEVELS[k] * 10
        d.eyes, d.nose, d.mouth, d.hair = k, k + 1, k + 2, 10 - k
    end
    assignNextPerk = function() end
    newProfile = function()
        local p = player
        p.gainz, p.dayz, p.gameType, p.deployedTroops, p.ribs = 1, 1, 0, {}, {}
        p.bc = { { id = 4 }, { id = 31 }, { id = 26 } }
        for i = 1, 6 do p.deployedTroops[i] = {} createAlliedSoldier(p.deployedTroops[i]) end
    end
    updateProfile = function() end
    Button = { new = function(x, y, w, h, label, _, _, tip) return { X = x, Y = y, width = w, height = h, label = label, mouseOverText = tip or "" } end }
    player = { gameType = 0, gameState = 1, gsWantSide = "german", ribs = {}, eyes = 3, nose = 2, mouth = 5, hair = 4, rank = 6 }
    uiFade = 255
    assert(loadfile(MOD .. "/../german-side/script_side.lua"))()
    germanSide.menuSide = "german"

    local net = require("includes/mods/mnb_coop/coop_net")
    local lobby = require("includes/mods/mnb_coop/coop_lobby")
    local campaign = require("includes/mods/mnb_coop/coop_campaign")
    local ops = require("includes/mods/mnb_coop/coop_operations")
    mnbCoop = { lobby = lobby, campaign = campaign }
    lobby.steam = { ok = true }
    for _, get in ipairs({ "getPage", "getHubPage", "getRoomPage" }) do lobby[get]() end

    local function shot(name, under)
        local canvas = love.graphics.newCanvas(1280, 720)
        love.graphics.setCanvas({ canvas, stencil = true })
        love.graphics.clear(0, 0, 0)
        -- what the game draws on every menu page (drawFiles.lua:2555)
        love.graphics.setColor(1, 1, 1, 1)
        love.graphics.draw(titlePic, 500, 10)
        love.graphics.setColor(love.math.colorFromBytes(101, 24, 24))
        love.graphics.line(25, 160, 1255, 160)
        love.graphics.line(25, 675, 1255, 675)
        if under then under() end
        buttons, mouseOverText = {}, ""
        lobby.registerButtons()
        for _, b in ipairs(buttons) do
            if mouse[1] > b.X and mouse[1] < b.X + b.width and mouse[2] > b.Y and mouse[2] < b.Y + b.height then
                mouseOverText = b.mouseOverText
                break
            end
        end
        lobby.draw()
        if os.getenv("COOP_ZONES") then
            love.graphics.setColor(0, 1, 1, 0.5)
            for _, b in ipairs(buttons) do love.graphics.rectangle("line", b.X, b.Y, b.width, b.height) end
        end
        love.graphics.setCanvas()
        local out = assert(io.open(HERE .. "/" .. name .. ".png", "wb"))
        out:write(canvas:newImageData():encode("png"):getString())
        out:close()
        print("wrote " .. name .. ".png")
    end
    local show = { kind = "campaign", n = 6 }
    playerRank6 = image("ui/command_6.png")
    local function party(n)
        local s = { { name = "HappiCroco", where = "lobby", show = show, face = { eyes = 3, nose = 2, mouth = 5, hair = 4 } },
            { name = "Ann with a long name", where = "campaign", ready = true, ping = 48, show = show, face = { eyes = 1, nose = 4, mouth = 2, hair = 7 } },
            { name = "Bob", where = "lobby", ping = 151, show = show, face = { eyes = 8, nose = 3, mouth = 1, hair = 2 } } }
        for i = n + 1, 3 do s[i] = nil end
        return s
    end

    -- the lobby: alone, hosting, as a teammate
    menuPage = lobby.getPage()
    shot("lobby_offline")
    -- OPEN GAMES with a few lobbies on Steam (the mouse on the first)
    lobby.steam = { ok = true, lobbies = true, gamesAt = 1, games = {
        { host = "1", name = "Kowalski", v = net.VERSION, n = 1, max = 3, where = "campaign", same = true, ping = 74 },
        { host = "2", name = "Sgt. Rock", v = net.VERSION, n = 2, max = 3, where = "battle", same = true, ping = 163 },
        { host = "3", name = "Ann with a long name", v = net.VERSION, n = 1, max = 3, where = "lobby", locked = true, same = true, ping = 240 },
        { host = "4", name = "Bob", v = net.VERSION, n = 3, max = 3, where = "classic", full = true, same = true, ping = 58 },
        { host = "5", name = "Old Timer", v = "1.6.0", n = 1, max = 3, where = "lobby", same = false } } }
    local m1, m2 = mouse[1], mouse[2]
    mouse[1], mouse[2] = 420, 246
    shot("lobby_open_games")
    lobby.steam.games = {}
    shot("lobby_open_games_empty")
    mouse[1], mouse[2] = m1, m2
    lobby.steam = { ok = true }
    net.seats = party(2)
    net.role, net.mySeat, net.status, net.joinCode = "host", 1, "Hosting through Steam and on UDP port 47913", "AB12C"
    shot("lobby_host")
    -- moderation (1.9.0): Ann a moderator, the third player muted, the host's menu open on him
    net.seats = party(3)
    net.seats[2].mod, net.seats[3].muted = true, true
    lobby.cardMenu = 3
    shot("lobby_moderation")
    lobby.cardMenu = nil
    net.seats[2].mod, net.seats[3].muted = nil, nil
    net.seats = party(3)
    net.role, net.mySeat, net.side, net.joinCode, net.status = "client", 2, "us", nil, "Connected"
    shot("lobby_teammate")
    -- Ann is the game host: the server host's lobby, hers
    net.leader = 2
    shot("lobby_gamehost")
    net.role, net.mySeat, net.joinCode, net.status = "host", 1, "AB12C", "Hosting through Steam and on UDP port 47913"
    shot("lobby_serverhost")
    net.leader = 1

    -- the map: a new war, one half way, a battle under way
    net.role, net.mySeat, net.status, net.joinCode = "host", 1, "Hosting", "AB12C"
    net.seats = party(2)
    coopCampaignButton()
    shot("front_new")
    local p = campaign.profile
    p.skill = { { id = 10, rarity = 3, use = 1, timer = 0 } }
    for i = 1, 9 do for _ = 1, 3 do ops.record(p, i, i % 4 + 1) end end
    ops.record(p, 10, 2)
    coopCampaignButton()
    lobby.diffPick = 3
    shot("front_westwall")
    lobby.diffPick = 5
    shot("front_master")
    lobby.diffPick = 3
    for _, v in ipairs({ { 1, 3 }, { 2, 8 }, { 4, 13 }, { 5, 17 } }) do
        lobby.area, lobby.sector, lobby.view = v[1], v[2], nil
        if v[1] == 1 then mouse = { 1010, 440 } end
        shot("front_area" .. v[1])
        mouse = { -10, -10 }
    end

    -- the front line and the pocket (1.7.0): 5 days ahead, then encircled with HOLD
    lobby.area, lobby.sector, lobby.view = ops.sector(ops.current(p)).area, ops.current(p), nil
    p.coopAhead = 5
    shot("front_line")
    p.coopAhead, p.coopEncircled = 8, 1
    lobby.view = nil
    shot("front_encircled")
    p.coopAhead, p.coopEncircled = nil, nil

    -- the ready room: the host, a teammate, all three
    campaign.friendRosters[2] = { steamId = nil, soldiers = {} }
    for i = 1, 4 do campaign.friendRosters[2].soldiers[i] = { pos = campaign.PRIORITY[i], soldier = campaign.copyData(p.deployedTroops[7 - i], 0) } end
    lobby.openRoom(10, 3)
    net.seats[2].ready = true
    lobby.updateRoom()
    lobby.pick = 2
    shot("room_host")
    lobby.pick = nil
    net.seats = party(3)
    campaign.friendRosters[3] = campaign.friendRosters[2]
    lobby.squadsAt = nil
    lobby.updateRoom()
    net.seats[3].ready = false
    shot("room_three")
    net.op, net.squads = lobby.room.op, lobby.squads
    lobby.room = nil
    net.role, net.mySeat, net.stage = "client", 2, "CAMPAIGN"
    shot("room_teammate")
    net.leader = 2
    shot("room_gamehost")
    net.leader, net.role, net.mySeat, net.op = 1, "host", 1, nil
    lobby.room = { title = "CO-OP CLASSIC" }
    shot("room_classic")
    lobby.room = nil

    -- a battle under way
    p.coopMission, p.ui_gameStarted, p.coopOp = { seats = {}, share = 3 }, 1, { sector = 10, diff = 3 }
    menuPage = lobby.getHubPage()
    coopCampaignButton()
    shot("front_underway")
    p.coopMission, p.ui_gameStarted = nil, 0

    -- the command tree (1.9.0): a new career with its first points (the mouse on Extra Grunt), a
    -- build half way (the mouse on Hardened Grunts, a row not open yet), a build at the cap of 18
    -- (the mouse on Combat Medics), RESPEC asked once
    lobby.getCommandPage()
    coopCommandButton()
    p.coopCommand = { earned = 3, bank = 31, ranks = {} }
    mouse = { 200, 300 }
    shot("command_new")
    p.coopCommand = { earned = 9, bank = 12, ranks = { grunt = 2, picked = 1, hospital = 1, marks = 2 } }
    mouse = { 200, 490 }
    shot("command_build")
    p.coopCommand = { earned = 25, bank = 44, ranks = { grunt = 2, picked = 3, hardened = 1, oldHands = 1,
        marks = 3, reflex = 2, eyes = 1, hitters = 1, radio = 2, steady = 2 } }
    mouse = { 1000, 490 }
    shot("command_full")
    mouse = { 1140, 175 }
    coopCmdRespecButton()
    shot("command_respec")
    campaign.command.respecArmed = nil
    mouse = { -10, -10 }

    -- our header over one of the game's screens
    coopSquadButton()
    shot("header_squad", function()
        love.graphics.setColor(1, 1, 1, 0.47)
        for c = 0, 2 do for r = 0, 1 do love.graphics.rectangle("fill", 50 + c * 225, 185 + r * 245, 200, 220) end end
    end)

    -- the pre-join screen: a teammate watching a battle with none of his soldiers in it
    local own = campaign.profile
    local function battleShot(name)
        local canvas = love.graphics.newCanvas(1280, 720)
        love.graphics.setCanvas({ canvas, stencil = true })
        love.graphics.clear(0.33, 0.36, 0.24) -- (a field, standing in for the battle)
        lobby.drawJoin()
        love.graphics.setCanvas()
        local out = assert(io.open(HERE .. "/" .. name .. ".png", "wb"))
        out:write(canvas:newImageData():encode("png"):getString())
        out:close()
        print("wrote " .. name .. ".png")
    end
    net.role, net.mySeat, net.seats = "client", 2, party(2)
    mnbCoop.battle = { viewing = true, inDebrief = function() return false end }
    player = { gameState = 0, gameType = 0, deployedTroops = {} }
    campaign.profile = own
    lobby.join.chosen = { true, nil, true, true, nil, true }
    mouse = { 400, 200 }
    battleShot("join_pick")
    campaign.joinNo = "Your war starts on Omaha Beach: you watch this one"
    mouse = { -10, -10 }
    battleShot("join_refused")
    campaign.joinNo = nil
    lobby.join.hidden = true
    battleShot("join_later")
    love.event.quit()
end
