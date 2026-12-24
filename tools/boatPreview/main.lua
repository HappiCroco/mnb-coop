-- The D-Day boats (coop_campaign.lua "the D-Day boats") drawn by the real game: the unpacked game
-- (game-versions/current) and this mod run as in tests/gametest, but with real pictures, and the
-- battle's frames are saved here as png:  lovec tools/boatPreview
-- Needs <workspace>/game-versions/current (with its sprites) and ../../workspace/mnb-tools/tools/vcBot/headless.lua.
local HERE = love.filesystem.getSource():gsub("\\", "/"):gsub("/+$", "")
local MOD = HERE .. "/../.."
local VANILLA = os.getenv("MNB_VANILLA_DIR") or (MOD .. "/../../../game-versions/current")
local H = assert(loadfile(MOD .. "/../../workspace/mnb-tools/tools/vcBot/headless.lua"))()
H.VANILLA, H.MOD = VANILLA, "none"

-- the headless game, but with the real graphics: pictures and fonts read from the game's files
local realGraphics, realImage = love.graphics, love.image
H.install()
love.graphics, love.image = realGraphics, realImage
local function fileData(path)
    for _, root in ipairs({ VANILLA, MOD }) do
        local f = io.open(root .. "/" .. path, "rb")
        if f then
            local bytes = f:read("*a")
            f:close()
            return love.filesystem.newFileData(bytes, path:match("[^/]+$"))
        end
    end
end
local rImage, rFont, rData = love.graphics.newImage, love.graphics.newFont, love.image.newImageData
local blank
love.graphics.newImage = function(src, ...)
    if type(src) ~= "string" then return rImage(src, ...) end
    local fd = fileData(src)
    if fd then return rImage(fd, ...) end
    blank = blank or rImage(rData(1, 1))
    return blank
end
love.graphics.newFont = function(src, ...)
    if type(src) == "string" then
        local fd = fileData(src)
        if fd then return rFont(fd, ...) end
        return rFont(...)
    end
    return rFont(src, ...)
end
love.graphics.setNewFont = function(...)
    local f = love.graphics.newFont(...)
    love.graphics.setFont(f)
    return f
end
love.image.newImageData = function(src, ...)
    if type(src) == "string" then return rData(assert(fileData(src), src), ...) end
    return rData(src, ...)
end
local rShader = love.graphics.newShader
love.graphics.newShader = function(a, b)
    local function code(s)
        if type(s) == "string" and s:find("%.glsl$") then return assert(fileData(s), s):getString() end
        return s
    end
    return rShader(code(a), code(b))
end
love.graphics.newVideo = function() return H.STUB end
love.filesystem.read = function(name) return H.saves[name] end
love.filesystem.append = function(name, data) H.saves[name] = (H.saves[name] or "") .. data return true end

for f in io.popen('dir /b "' .. MOD:gsub("/", "\\") .. '\\*.lua"'):lines() do
    local name = f:match("^(.+)%.lua$")
    if name and name ~= "config" then
        package.preload["includes/mods/mnb_coop/" .. name] = function() return assert(loadfile(MOD .. "/" .. f))() end
    end
end
love.math.setRandomSeed(tonumber(os.getenv("SEED")) or 7)
assert(loadstring(H.readFile(VANILLA .. "/main.lua"), "@main.lua"))()
for k, v in pairs(_G) do
    if type(k) == "string" and k:match("^steam") and type(v) == "function" then _G[k] = function() end end
end
local M = require("includes/mods/mnb_coop/mnb_coop_main")
local net, campaign, lobby, ops = M.net, M.campaign, M.lobby, M.ops
M.steam.init = function() end
love.load()

-- the battle's clock is the wall clock: here it runs a 60th of a second a frame
local clock, ahead = love.timer.getTime, 0
love.timer.getTime = function() return clock() + ahead end
love.timer.getDelta = function() return 1 / 60 end
local function frames(n) for _ = 1, n do ahead = ahead + 1 / 60 love.update(1 / 60) end end
frames(20)

local function shot(name)
    local canvas = love.graphics.newCanvas(1280, 720)
    love.graphics.setCanvas({ canvas, stencil = true })
    love.graphics.clear(love.graphics.getBackgroundColor())
    love.graphics.origin()
    local ok, err = pcall(love.draw)
    love.graphics.origin()
    love.graphics.setCanvas()
    if not ok then io.write("draw error in " .. name .. ": " .. tostring(err) .. "\n") end
    local out = assert(io.open(HERE .. "/" .. name .. ".png", "wb"))
    out:write(canvas:newImageData():encode("png"):getString())
    out:close()
    io.write("wrote " .. name .. ".png\n")
    if os.getenv("DEBUG") then
        for _, e in ipairs(player.explosions or {}) do io.write(("  explosion %s %d,%d\n"):format(tostring(e.tag), e.x or -1, e.y or -1)) end
    end
end

-- ---------------------------------------------------------------- a host, Ann, and Bob later
for _, get in ipairs({ "getPage", "getHubPage", "getRoomPage" }) do lobby[get]() end
net.role, net.mySeat = "host", 1
net.seats = { { name = "Host", steamId = "111" }, { name = "Ann", steamId = "222" } }
net.sendTo = function() end
menuPage = lobby.getPage()
coopCampaignButton()

local function roster(seat, tag, n)
    local list = {}
    for k = 1, n do
        local s = {}
        createAlliedSoldier(s)
        s.perks, s.coopUid, s.name = { 3 }, tag .. k, tag .. " " .. k
        list[k] = { pos = campaign.PRIORITY[k], soldier = s }
    end
    campaign.onClientMessage(seat, { t = "roster", soldiers = list })
end

local function startOmaha()
    local f = ops.progress(player)
    for k in ipairs(ops.SECTORS) do f.w[k] = 0 end
    player.coopOp = nil
    menuPage = lobby.getHubPage()
    lobby.sector, lobby.diffPick = 1, 2
    coopDeployButton()
    coopRoomStartButton()
    if player.gameState ~= 0 then
        for s = 2, 3 do if net.seats[s] then net.seats[s].ready = true end end
        coopRoomStartButton()
    end
    assert(player.gameState == 0 and player.landed == 0, "the Omaha battle didn't start")
end

roster(2, "Ann", 4)
startOmaha()
frames(60 * 14) -- (the game's intro fades in from black)
shot("boats_intro")
player.beachFade = -10
if os.getenv("TWO") then -- only Ann and the host: the upper escort is the game's, and the shell gets it
    bgSlide()
    for _, at in ipairs({ 700, 400, 262, 200, 60 }) do
        while player.bgx > at do frames(1) end
        shot("two_" .. at)
    end
    while player.landed ~= 1 do frames(10) end
    frames(45)
    shot("two_landed")
    return love.event.quit()
end
-- Bob joins on the way in
net.seats[3] = { name = "Bob", steamId = "333" }
roster(3, "Bob", 4)
campaign.onClientMessage(3, { t = "joinFight", n = 4 })
frames(80)
shot("boats_catching_up")
frames(400)
shot("boats_three")
bgSlide()
for k = 1, 3 do
    frames(60 * 4)
    shot("boats_beaching" .. k)
end
for _ = 1, 60 do
    frames(30)
    if player.landed == 1 then break end
end
frames(45)
shot("boats_landed")

-- ---------------------------------------------------------------- pings, callouts, the wheel, chat (coop_comms.lua)
local comms = M.comms
comms.onClientMessage(2, { t = "comm", k = "ping", x = 1130, y = 230 })
comms.onClientMessage(3, { t = "comm", k = "ping", x = 1180, y = 610, d = true })
comms.onClientMessage(2, { t = "comm", k = "call", w = 1, i = 4, x = 1050, y = 420 })
comms.onClientMessage(3, { t = "comm", k = "call", w = 2, i = 8, x = 760, y = 560 })
comms.onClientMessage(2, { t = "comm", k = "ping", x = 4200, y = 300 })
comms.onClientMessage(2, { t = "comm", k = "chat", text = "tank on the right, careful" })
comms.onClientMessage(3, { t = "comm", k = "call", w = 3, i = 2, x = 0, y = 0 })
comms.onClientMessage(3, { t = "comm", k = "call", w = 2, i = 8, x = 760, y = 560 })
frames(20)
shot("comms_pings")
H.mouse.x, H.mouse.y = 560, 380
comms.keypressed("z")
H.mouse.x, H.mouse.y = 560 + 62, 380 + 62
shot("comms_wheel")
comms.keyreleased("z")
comms.keypressed("return")
for c in ("on it, moving up"):gmatch(".") do comms.textinput(c) end
frames(2)
shot("comms_chat")
comms.keypressed("escape")

-- ---------------------------------------------------------------- alone; Ann joins just before the landing
for i = 1, tonumber(player.coopSquadTarget) or 6 do
    local t = player.deployedTroops[i]
    if t.health > 10 and t.coopNpc ~= 1 then t.x, t.targetx = player.endLine + 150, player.endLine + 150 end
end
frames(150)
menu_backButton()
mnbCoop.registerMenuButtons()
net.seats[2], net.seats[3], campaign.friendRosters[2], campaign.friendRosters[3] = nil, nil, nil, nil
startOmaha()
frames(60 * 6)
player.beachFade = -10
bgSlide()
frames(60 * 15)
net.seats[2] = { name = "Ann", steamId = "222" }
roster(2, "Ann", 4)
campaign.onClientMessage(2, { t = "joinFight", n = 4 })
for _ = 1, 60 do
    frames(10)
    if player.landed == 1 then break end
end
frames(60)
shot("boats_late")
frames(240)
shot("boats_late_ashore")
love.event.quit()
