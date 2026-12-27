-- The REAL game as QuarterMaster patches it, in a real window, clicked through like a player does,
-- with a picture of every screen. What the headless tests can't see: a page nothing draws, a click
-- that also lands on the screen it opened, a mod menu QuarterMaster no longer fits in.
--
-- It needs a stage folder outside the repos (<workspace>/bin/test-stage/coop-screens): links to the
-- folders of game-versions/current (fonts, includes, sprites, ...) and a main.lua and conf.lua that dofile the
-- ones here. The patched game files are the ones QuarterMaster dumped at its last launch of a profile
-- (QM_DUMP), or build.py's for any set of mods (after changing a qm.toml, say); the mods' own Lua is
-- read from the repos (MODS, folder names looked for in GitHub/published, then GitHub/workspace;
-- the first one's globals are checked).
--
--   COOP_DIR="$(pwd -W)" lovec "<workspace>/bin/test-stage/coop-screens"
-- Pictures: %APPDATA%/LOVE/mnbCoopScreens/shots. STEPS=menu,options,... runs only those.
-- Two games connected on this PC: start it twice, ROLE=host and ROLE=join, with PART=classic or
-- campaign (pictures in mnbCoopScreenshostclassic, mnbCoopScreensjoinclassic, ...).
local MOD = os.getenv("COOP_DIR") or "D:/URB Game Systems/Mud and Blood/GitHub/published/mnb-coop"
local GITHUB = MOD .. "/../.."
local DUMP = os.getenv("QM_DUMP") or "D:/Games/QuarterMaster/qm-data/workspace/profiles/mnb_co-op_pack/Mods/qm/dump"
local say = print
local fails, passes = 0, 0
local function check(c, w)
    if c then passes = passes + 1 else fails = fails + 1 say("FAIL: " .. w) end
    return c
end

local function readFile(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local text = f:read("*a")
    f:close()
    return text
end

-- ---------------------------------------------------------------- the patched game
local STUB = setmetatable({}, { __call = function(s) return s end })
getmetatable(STUB).__index = function() return STUB end
package.preload["luasteam"] = function() return STUB end
local function modDir(name)
    for _, group in ipairs({ "published", "workspace" }) do
        local dir = GITHUB .. "/" .. group .. "/" .. name
        if readFile(dir .. "/qm.toml") then return dir end
    end
    error("MODS: no mod '" .. name .. "' (no qm.toml in " .. GITHUB .. "/published or /workspace)")
end
local MODS = {}
for name in (os.getenv("MODS") or "mnb-coop,happi-fixes,nono-lens"):gmatch("[^,]+") do
    MODS[#MODS + 1] = name == "mnb-coop" and MOD or modDir(name)
end
for _, m in ipairs(MODS) do
    for _, at in ipairs({ { "/qm.toml", "/" }, { "/qm/msEngine.toml", "/qm/" } }) do
        local toml = readFile(m .. at[1]) or ""
        for block in (toml:gsub("\r", "") .. "\n[["):gmatch("%[patches%.module%](.-)\n%[%[") do
            local source, name = block:match('source = "([^"]+)"'), block:match('name = "([^"]+)"')
            if source and name then
                package.preload[name] = function() return assert(loadfile(m .. at[2] .. source))(name) end
            end
        end
    end
end
table.insert(package.loaders, 2, function(name)
    local file = name:gsub("%.", "/")
    local text = readFile(DUMP .. "/" .. file .. ".lua")
    if text then return assert(loadstring(text, "@" .. file .. ".lua")) end
end)

if os.getenv("BEFORE_FILE") then dofile(os.getenv("BEFORE_FILE")) end -- (something that must be there before the game loads)
love.audio.setVolume(0)
local setVolume = love.audio.setVolume
love.audio.setVolume = function() setVolume(0) end
if not os.getenv("SHOW") then love.window.setPosition(-3000, 100) end -- (out of the owner's way)
local setMode = love.window.setMode
love.window.setMode = function(w, h, f, ...)
    local r = setMode(w, h, f, ...)
    if not os.getenv("SHOW") then love.window.setPosition(-3000, 100) end
    return r
end

-- the mouse is ours
local mx, my, down = 640, 360, false
love.mouse.getPosition = function() return mx, my end
love.mouse.getX = function() return mx end
love.mouse.getY = function() return my end
love.mouse.isDown = function(b) return down and b == 1 end
love.window.hasFocus = function() return true end
love.window.hasMouseFocus = function() return true end

-- what the game and the mods print, kept to look for caught errors
local log = {}
print = function(...)
    local t = {}
    for i = 1, select("#", ...) do t[i] = tostring((select(i, ...))) end
    log[#log + 1] = table.concat(t, "\t")
    if os.getenv("VERBOSE") then say(log[#log]) end
end

-- a fresh player every run (this test's own save folder: conf.lua)
assert(love.filesystem.getIdentity():match("^mnbCoopScreens"))
for _, f in ipairs(love.filesystem.getDirectoryItems("")) do
    if f:match("^saveM") or f == "backUp.lua" then love.filesystem.remove(f) end
end

local text = assert(readFile(DUMP .. "/main.lua"), "no QuarterMaster dump at " .. DUMP)
assert(loadstring(text, "@main.lua"))()
local M = package.loaded["includes/mods/mnb_coop/mnb_coop_main"]
local lobby, campaign
if type(M) == "table" then -- (MODS without the co-op: only STEPS_FILE's steps make sense)
    M.steam.init = function() end
    package.loaded["includes/mods/mnb_coop/coop_window"].update = function() end -- (two games: full size, both out of the way)
    lobby, campaign = M.lobby, M.campaign
end

-- ---------------------------------------------------------------- the player
local wait = coroutine.yield
local function frames(n) for _ = 1, n or 1 do wait() end end
local function seconds(s)
    local t = love.timer.getTime()
    while love.timer.getTime() - t < s do wait() end
end
local function rested() seconds(0.6) end -- between two clicks of a player who isn't double clicking

local shots = 0
love.filesystem.createDirectory("shots")
local function shot(name)
    frames(2)
    shots = shots + 1
    local file = ("shots/%02d-%s.png"):format(shots, name)
    local bright, done = 0, false
    love.graphics.captureScreenshot(function(img)
        local png = img:encode("png", file)
        if os.getenv("SHOTS_TO") then -- a second copy, named by the screen (tools/menuPreview is git-ignored)
            local f = io.open(os.getenv("SHOTS_TO") .. "/" .. name .. ".png", "wb")
            if f then f:write(png:getString()) f:close() end
        end
        -- how much of the page is painted: distinct colours over a grid, header and footer left out
        local seen = {}
        local k = img:getWidth() / 1280 -- (coop_window.lua makes the windows of two games on one PC smaller)
        for y = 180, 660, 8 do
            for x = 40, 1240, 8 do
                local r, g, b = img:getPixel(math.floor(x * k), math.floor(y * k))
                local k = math.floor(r * 15) * 256 + math.floor(g * 15) * 16 + math.floor(b * 15)
                if not seen[k] then seen[k] = true bright = bright + 1 end
            end
        end
        done = true
    end)
    while not done do wait() end
    say(("  %-34s page %s, %d buttons, %d colours"):format(file, tostring(menuPage), #buttons, bright))
    return bright
end

local function move(x, y) mx, my = x, y frames(2) end
local function press() down = true love.mousepressed(mx, my, 1, false, 1) wait() end
local function release() down = false love.mousereleased(mx, my, 1, false, 1) end
local function click(x, y)
    move(x, y)
    press()
    release()
    frames(3)
end
local function find(label)
    for _, b in ipairs(buttons) do if b.label == label then return b end end
end
local function clickOn(label)
    local b = find(label)
    if not check(b ~= nil, "a button " .. label .. " on page " .. tostring(menuPage)) then return false end
    click(b.X + b.width / 2, b.Y + b.height / 2)
    return true
end
local function logged(pattern, from)
    for i = from or 1, #log do if log[i]:match(pattern) then return log[i] end end
end

local function toLobby()
    if player.gameState == 0 then
        pause = 0
        pause_optionButton()
        frames(5)
    end
    campaign.classic.exit()
    if campaign.active then campaign.exit() end
    menuPage = 1
    rested()
    clickOn("coopOpen")
    rested()
    check(menuPage == lobby.getPage(), "MULTIPLAYER opens the lobby")
end

-- ---------------------------------------------------------------- what is clicked
local STEPS = {}
local ORDER = { "gate", "menu", "options", "classic", "carryon", "reset", "campaign", "career", "squad", "tabs", "listing", "keybinds", "globals" }
local ROLE = os.getenv("ROLE")

-- the start screen: asked at every start until the answer is remembered
function STEPS.gate()
    local gate, profile = M.gate, M.profile
    local function start() -- the game just started: the main menu comes up
        gate.asked = false
        menuPage = 1
        frames(3)
        rested()
    end
    profile.settings.startWith = ""
    profile.saveSettings()
    start()
    check(menuPage == gate.page, "the game starts with the choice")
    shot("start-screen")
    local b = find("coopGateMulti")
    move(b.X + b.width / 2, b.Y + b.height / 2)
    shot("start-screen-multiplayer")
    clickOn("coopGateSingle")
    check(menuPage == 1, "SINGLE PLAYER: the main menu")
    frames(30)
    check(menuPage == 1, "and it is not asked twice")
    start()
    check(menuPage == gate.page, "not remembered: the next start asks again")
    clickOn("coopGateTick")
    rested()
    clickOn("coopGateSingle")
    start()
    check(menuPage == 1, "remembered: the next start goes straight to the main menu")
    clickOn("coopOpen")
    rested()
    clickOn("coopBack")
    check(menuPage == gate.page and gate.remember, "Back from the Multiplayer lobby shows the choice, ticked")
    shot("start-screen-remembered")
    rested()
    clickOn("coopGateMulti")
    check(menuPage == lobby.getPage(), "MULTIPLAYER: the lobby")
    start()
    check(menuPage == lobby.getPage(), "remembered: the next start goes straight to the lobby")
    clickOn("coopBack")
    rested()
    clickOn("coopGateTick")
    start()
    check(menuPage == gate.page and not gate.remember, "the tick taken off: asked again")
    -- the same answer in the game's Options
    clickOn("coopGateSingle")
    rested()
    shot("start-main-menu")
    clickOn("menu_options")
    rested()
    shot("start-screen-option")
    clickOn("coopGateOption")
    check(profile.settings.startWith == "single", "Options: AT START goes to single player")
    rested()
    clickOn("coopGateOption")
    check(profile.settings.startWith == "multi" and menuPage == 8, "then to multiplayer")
    shot("start-screen-option-multiplayer")
    start()
    check(menuPage == lobby.getPage(), "and the next start opens the lobby")
    menuPage = 8
    rested()
    clickOn("coopGateOption")
    check(profile.settings.startWith == "", "and back to asking")
    start()
    -- a teammate accepts a Steam invite while the choice shows (steam and the connection stood in for)
    local steam, net = M.steam, M.net
    local was, joined = { steam.ok, steam.update, net.join, steam.updateGames }, nil
    steam.ok, net.join, steam.updateGames = true, function(a) joined = a end, function() end
    steam.update = function(_, _, take) if not joined then take("steam:1#AB") end end
    frames(2)
    steam.ok, steam.update, net.join, steam.updateGames = unpack(was, 1, 4)
    check(joined == "steam:1#AB" and menuPage == lobby.getPage(), "a Steam invite goes straight to its lobby")
    start()
    clickOn("coopGateSingle")
    rested()
end

function STEPS.menu()
    menuPage = 1
    frames(30)
    shot("main-menu")
    clickOn("menu_modOptions")
    check(menuPage == QM.Menu.PAGE_MOD_OPTIONS, "MOD SETTINGS on the main menu opens them")
    rested()
    clickOn("qm_opt_back")
    check(menuPage == 1, "and Back returns to the main menu")
    toLobby()
    shot("lobby")
end

-- Every global the mod reads must still exist in the game: a picture or font 1.0 dropped is nil and
-- shows as an empty box. Read from the compiled code; `rawget(_G, ...)` ones are the mod's own doubt.
local OPTIONAL = { GMenu = true, QM = true, germanSide = true, happiFixes = true, nonoLens = true }
function STEPS.globals()
    local jutil = require("jit.util")
    local bit = require("bit")
    local op = bit.band(jutil.funcbc(loadstring("return someGlobal"), 1), 0xff)
    local missing = {}
    local function scan(f, file)
        local info = jutil.funcinfo(f)
        for pc = 1, info.bytecodes - 1 do
            local ins = jutil.funcbc(f, pc)
            if ins and bit.band(ins, 0xff) == op then
                local name = jutil.funck(f, -bit.rshift(ins, 16) - 1)
                if type(name) == "string" and rawget(_G, name) == nil and not OPTIONAL[name] then
                    missing[name] = missing[name] or (file .. ":" .. tostring(jutil.funcinfo(f, pc).currentline))
                end
            end
        end
        for i = 1, info.gcconsts or 0 do
            local k = jutil.funck(f, -i)
            if type(k) == "proto" then scan(k, file) end
        end
    end
    for f in io.popen('dir /b "' .. MODS[1]:gsub("/", "\\") .. '\\*.lua"'):lines() do
        if f ~= "config.lua" then scan(assert(loadfile(MODS[1] .. "/" .. f)), f) end
    end
    local list = {}
    for name, at in pairs(missing) do list[#list + 1] = name .. " (" .. at .. ")" end
    table.sort(list)
    say("  globals the mod reads that are nil now:")
    for _, l in ipairs(list) do say("    " .. l) end
end

function STEPS.options()
    toLobby()
    clickOn("coopTab_options")
    check(menuPage == QM.Menu.PAGE_MOD_OPTIONS, "OPTIONS opens the mod options")
    move(640, 670)
    check(shot("options") > 25, "the options page is drawn, not blank")
    clickOn("qm_opt_back")
    check(menuPage == lobby.getPage(), "Back returns to the lobby")
end

-- a double click on the tab: the second one must not start a battle on the page it opened
function STEPS.classic()
    for _, label in ipairs({ "coopTab_classic", "coopClassic" }) do
        toLobby()
        local b = find(label)
        if not check(b ~= nil, "the lobby has " .. label) then return end
        move(b.X + b.width / 2, b.Y + b.height / 2)
        press() release()
        press() release()
        frames(1)
        press() release()
        frames(4)
        check(player.gameState ~= 0 and menuPage == 13, label .. ": a double click stops at the mode select")
        move(640, 660)
        shot("classic-" .. label)
    end
end

function STEPS.carryon()
    toLobby()
    clickOn("coopTab_classic")
    rested()
    clickOn("mnb2SubDeploy1")
    rested()
    check(menuPage == lobby.getRoomPage() and find("coopSetNext1"), "a mode opens the ready room, with its settings, alone too")
    clickOn("coopRoomStart")
    frames(60)
    check(player.gameState == 0, "and START its battle")
    shot("classic-battle")
    love.keypressed("space", "space", false)
    frames(5)
    shot("pause")
    clickOn("pause_option")
    rested()
    check(menuPage == lobby.getPage() and not campaign.classic.active, "SAVE & RETURN goes back to the lobby")
    for _, label in ipairs({ "coopTab_classic", "coopClassic" }) do
        clickOn(label)
        rested()
        check(player.gameState ~= 0 and lobby.ask, label .. " asks before it carries a battle on")
        shot("classic-under-way")
        clickOn("coopAskCancel")
        check(not lobby.ask and find("coopTab_classic"), "Back closes the question")
        rested()
    end
    clickOn("coopClassic")
    rested()
    clickOn("coopAskCarryOn")
    rested()
    check(player.gameState == 0 and player.gameType == 1, "CARRY ON carries it on")
    toLobby()
    rested()
    clickOn("coopClassic")
    rested()
    clickOn("coopAskNew")
    rested()
    check(lobby.ask and lobby.ask.sure, "NEW BATTLE asks once more")
    clickOn("coopAskNew")
    rested()
    check(player.gameState ~= 0 and menuPage == 13, "NEW BATTLE opens the mode select")
    shot("new-battle")
    clickOn("coopTab_lobby")
    rested()
    check(menuPage == lobby.getPage(), "Back from the mode select returns to the lobby")
end

-- RESET CO-OP DATA: a career to lose, the box, one click asks, the second one does it
function STEPS.reset()
    toLobby()
    campaign.enter()
    player.mnb2Rank, player.maxWave, player.mnb2Experience = 9, 77, 5000
    player.ribs = { 9, 61, 62, 106 }
    campaign.exit()
    rested()
    shot("lobby-with-reset")
    clickOn("coopWipeOpen")
    rested()
    check(lobby.wipe and find("coopWipe_classic") and not find("coopHost"), "the box is open and covers the lobby's buttons")
    shot("reset-box")
    clickOn("coopWipe_classic")
    frames(3)
    check(campaign.wipeInfo().classic, "one click resets nothing")
    shot("reset-sure")
    clickOn("coopWipe_classic")
    rested()
    check(not campaign.wipeInfo().classic and campaign.wipeInfo().campaign, "the second one the Classic career, and only that")
    shot("reset-done")
    clickOn("coopWipeBack")
    rested()
    check(not lobby.wipe and find("coopHost"), "BACK closes it")
end

function STEPS.campaign()
    toLobby()
    clickOn("coopTab_campaign")
    check(campaign.active and menuPage == lobby.getHubPage(), "CAMPAIGN opens the map")
    shot("map")
end

function STEPS.career()
    toLobby()
    clickOn("coopTab_career")
    shot("career")
    rested()
    check(not find("menu_back"), "no way back to the main menu under the tabs")
    clickOn("coopTab_lobby")
    check(menuPage == lobby.getPage(), "the LOBBY tab returns to the lobby")
end

-- the tabs: from every screen straight to every other, the right profile loaded each time
function STEPS.tabs()
    toLobby()
    local real = player
    local pages = { lobby = lobby.getPage(), campaign = lobby.getHubPage(), classic = 13, squad = 3, career = 2,
        options = QM.Menu.PAGE_MOD_OPTIONS }
    local names = { "lobby", "campaign", "classic", "squad", "career", "options" }
    for _, from in ipairs(names) do
        for _, to in ipairs(names) do
            if from ~= to then
                if menuPage ~= pages[from] then clickOn("coopTab_" .. from) rested() end
                clickOn("coopTab_" .. to)
                local right = menuPage == pages[to] and find("coopTab_" .. from) ~= nil
                if to == "campaign" or to == "squad" or to == "career" then right = right and campaign.active and not campaign.classic.active end
                if to == "classic" then right = right and campaign.classic.active and not campaign.active end
                check(right, from .. " > " .. to)
                rested()
            end
        end
    end
    -- from tab to tab as fast as a hand goes: every click counts
    for round = 1, 3 do
        for _, name in ipairs(names) do
            clickOn("coopTab_" .. name)
            check(menuPage == pages[name], "quickly to " .. name .. " (round " .. round .. ")")
            seconds(0.1)
        end
    end
    rested()
    for _, name in ipairs(names) do
        if menuPage ~= pages[name] then clickOn("coopTab_" .. name) rested() end
        move(640, 690)
        shot("tab-" .. name)
    end
    clickOn("coopTab_lobby")
    rested()
    clickOn("coopBack")
    check(player == real and not campaign.active and not campaign.classic.active, "Back from the lobby: your own save again")
end

function STEPS.squad()
    toLobby()
    clickOn("coopTab_squad")
    shot("squad")
    rested()
    -- Enter saves a new name, also while hosting (it opened the chat)
    check(M.net.hostGame(47997, false), "hosting")
    local s = player.deployedTroops[soldierHighLight]
    clickOn("squadRename")
    love.textinput("X")
    love.keypressed("return", "return", false)
    frames(2)
    check(s.name:sub(-1) == "X" and changeName == 0 and not M.comms.wantsKeyboard(), "Enter saves the soldier's new name")
    love.keypressed("return", "return", false)
    check(M.comms.wantsKeyboard(), "and opens the chat otherwise")
    love.keypressed("escape", "escape", false)
    -- a name half typed, and off to another tab
    clickOn("squadRename")
    love.textinput("Y")
    clickOn("coopTab_career")
    check(menuPage == 2 and changeName == 0 and s.name:sub(-1) == "X", "a tab while a name is typed: the name stays as it was")
    M.net.leave()
    rested()
    clickOn("coopTab_lobby")
    check(menuPage == lobby.getPage(), "the LOBBY tab returns to the lobby")
end

-- hosting through Steam (its address stood in for): OPEN, LOCKED, HIDDEN
function STEPS.listing()
    toLobby()
    local net = M.net
    check(net.hostGame(47996, true), "hosting")
    local address, wasOk = net.steamAddress, M.steam.ok
    net.steamAddress = function() return "steam:76561198000000001" end
    frames(3)
    local function saved()
        local t = love.filesystem.load("saveModSettings.lua")
        t = t and t()
        return t and t.mnb_coop and t.mnb_coop.listLobby
    end
    local code = net.joinCode
    for _, m in ipairs({ { 2, "locked", "1", "" }, { 0, "hidden" }, { 1, "open", "0", code } }) do
        rested()
        clickOn("coopListing" .. m[1])
        local card = lobby.listCard()
        check(m[3] and card and card.locked == m[3] and card.code == m[4] or not m[3] and card == nil, m[2] .. ": what the list says")
        check(saved() == m[1], "and it is kept for the next lobby")
        move(1000, 700)
        shot("lobby-" .. m[2])
    end
    net.joinCode = nil -- (join codes off in the options)
    rested()
    clickOn("coopListing2")
    check(net.joinCode and lobby.listCard().locked == "1", "LOCKED without a join code makes one")
    rested()
    clickOn("coopListing1")
    net.steamAddress, M.steam.ok = address, wasOk
    frames(3)
    check(not find("coopListing1"), "hosting without Steam: no list to be on")
    net.leave()
end

function STEPS.keybinds()
    menuPage = QM.Input.PAGE_CONTROLS
    move(640, 670)
    check(shot("keybinds") > 25, "the keybinds page is drawn, not blank")
    menuPage = 1
end

-- ---------------------------------------------------------------- two games, connected
local net, battle = M and M.net, M and M.battle
local PART = os.getenv("PART") or "classic" -- classic or campaign: two pairs can run side by side
local PORT = PART == "classic" and 47999 or 47998
local function untilTrue(what, seconds, f)
    local t = love.timer.getTime()
    while not f() do
        if love.timer.getTime() - t > seconds then return check(false, "waited " .. seconds .. " s for " .. what) end
        wait()
    end
    return check(true, what)
end

local TOGETHER = {}
function TOGETHER.host()
    toLobby()
    check(net.hostGame(PORT, false), "hosting")
    untilTrue("the teammate joins", 60, function() return net.playerCount() == 2 end)
    seconds(1)
    shot("lobby")
    for _, mode in ipairs({ PART }) do
        say(mode)
        clickOn("coopTab_" .. mode)
        rested()
        if mode == "classic" then clickOn("mnb2SubDeploy1") else clickOn("coopDeploy") end
        rested()
        check(lobby.room ~= nil, "the ready room opens")
        shot("room-" .. mode)
        untilTrue("the teammate's READY", 20, function() return net.readyToStart() end)
        clickOn("coopRoomStart")
        untilTrue("the battle starts", 15, function() return player.gameState == 0 end)
        seconds(8)
        shot("battle-" .. mode)
        if mode == "classic" then
            -- a big gun throws its case out (cannonCasings.lua): the teammate sees it fly and land
            local x, y = player.screenx + 500, 300
            require("includes/cannonCasings").updateGun({ tag = "pak40", casingTimer = 0, reloadTimer = 0, rotation = 0, x = x, y = y }, 1)
            seconds(4)
        end
        if mode == "campaign" then
            -- (the game doesn't pause before the boats land)
            local asked = false
            untilTrue("Troops ready?, without the two questions before it", 60, function()
                asked = asked or player.beachFade == -3 or player.beachFade == -5
                return find("diffSelect6") ~= nil
            end)
            check(not asked and player.learning == 0 and player.shuffleMaps == 0, "war, and the maps in order")
            clickOn("diffSelect6")
            for _, t in ipairs(player.deployedTroops) do -- (to the ramp, each in his boat)
                if t.coopSquad == 1 and t.coopSeat then t.x = (t.coopBoat and M.landing.boatOn(1) or { x = 640 }).x + 220 end
            end
            untilTrue("the run in", 20, function() return player.bgx < 900 end)
            shot("boats")
            untilTrue("the boats land", 40, function() return player.landed == 1 end)
            seconds(2)
            shot("beach")
        end
        love.keypressed("space", "space", false)
        frames(5)
        shot("pause-" .. mode)
        clickOn("pause_option")
        rested()
        check(player.gameState ~= 0 and menuPage == lobby.getPage(), "SAVE & RETURN takes the host to the lobby")
        check(net.role == "host" and net.playerCount() == 2, "with the teammate still in it")
        shot("after-" .. mode)
        if mode == "campaign" then
            clickOn("coopTab_squad")
            rested()
            shot("squad-1")
            clickOn("coopSquadPage")
            check(campaign.page == 2, "SOLDIERS 7-n turns the Squad screen's page")
            shot("squad-2")
            rested()
            clickOn("coopTab_lobby")
        end
        seconds(3)
        if player.gameState == 0 then return end
    end
    if PART == "campaign" then
        net.leave()
        seconds(1)
        return
    end
    say("the Classic battle carried on, and lost")
    clickOn("coopTab_classic")
    rested()
    clickOn("coopAskCarryOn")
    rested()
    check(lobby.room ~= nil, "carrying on goes through the ready room")
    untilTrue("the teammate's READY", 20, function() return net.readyToStart() end)
    clickOn("coopRoomStart")
    untilTrue("the battle goes on", 15, function() return player.gameState == 0 end)
    seconds(6)
    player.mnb2Miss = 10
    untilTrue("the report", 30, function() return player.gameState ~= 0 end)
    seconds(3)
    shot("report")
    clickOn("menu_back")
    seconds(2)
    check(menuPage == lobby.getPage(), "Back from the report goes to the lobby")
    shot("after-report")
    clickOn("coopTab_classic")
    rested()
    check(not lobby.ask and menuPage == 13, "nothing to carry on any more: the mode select")
    net.leave()
    seconds(1)
end

function TOGETHER.join()
    toLobby()
    seconds(3)
    net.join("127.0.0.1:" .. PORT)
    untilTrue("in the lobby", 60, function() return net.role == "client" end)
    seconds(1)
    shot("lobby")
    local n, watching, since = 0, false, 0
    local second, smooth, case = nil, false, nil
    local ride = { n = 0, slid = 0 }
    while net.role == "client" do
        if battle.viewing and not watching then
            watching, since, n = true, love.timer.getTime(), n + 1
            seconds(5)
            if battle.viewing then
                shot("battle" .. n)
                love.keypressed("escape", "escape", false)
                frames(5)
                check(battle.menuOpen, "Esc opens the teammate's menu")
                shot("menu" .. n)
                love.keypressed("escape", "escape", false)
            end
        elseif battle.viewing and n == 2 and battle.inDebrief() and not TOGETHER.report then
            TOGETHER.report = true
            seconds(2)
            shot("report")
        elseif watching and not battle.viewing then
            watching = false
            seconds(1)
            check(menuPage == lobby.getPage(), "the host left the battle: back in the lobby")
            shot("back" .. n)
        elseif find("coopRoomReady") and not net.myReady() then
            shot("room")
            clickOn("coopRoomReady")
            rested()
        else
            if battle.viewing and type(player.particles) == "table" then
                -- Omaha: my men ride in my boat, and don't slide about in it as it sails
                local boat = player.landed == 0 and M.landing.boatOn(1)
                if boat and player.bgx < 850 then -- (the host's test has put them at the ramp by then)
                    for _, t in ipairs(player.deployedTroops) do
                        if t.coopBoat == boat.coopBoat then
                            local r = ride[t]
                            if not r then r = { x = t.x - boat.x, y = t.y - boat.y } ride[t] = r ride.n = ride.n + 1 end
                            local off = math.abs(t.x - boat.x - r.x) + math.abs(t.y - boat.y - r.y)
                            ride.slid = math.max(ride.slid, off)
                        end
                    end
                    if not ride.shot and player.bgx < 700 then ride.shot = true shot("boats") end
                    if ride.shot and not ride.shell and player.bgx < 240 then ride.shell = true shot("shell") end
                end
                if player.missionTime == second and gameClock > 0.2 and gameClock < 0.8 then smooth = true end
                second = player.missionTime
                for _, p in ipairs(player.topParticles or {}) do
                    if p.typez == "cannonCasing" then
                        case = case or { x = p.x, y = p.y, high = 0 }
                        case.high = math.max(case.high, p.height)
                    end
                end
                for _, p in ipairs(player.particles) do
                    if p.typez == "cannonCasing" and case then case.far = math.abs(p.x - case.x) + math.abs(p.y - case.y) end
                end
            end
            wait()
        end
    end
    check(smooth, "the clock between two seconds runs here too (the Omaha approach)")
    if PART == "campaign" then check(ride.shell and ride.n >= 4 and ride.slid < 8, ("my men stay put in my boat (slid %.1f px, %d men)"):format(ride.slid, ride.n)) end
    if PART == "campaign" then return check(n == 1, "watched the battle (" .. n .. ")") end
    check(case and case.high > 17 and (case.far or 0) > 20, "a big gun's case flies up, away, and comes to rest")
    check(n == 2 and TOGETHER.report, "watched both battles and the report (" .. n .. ")")
end

-- another mod's own steps: STEPS_FILE returns a function(T), and names them in STEPS
if os.getenv("STEPS_FILE") then
    ORDER = {}
    assert(loadfile(os.getenv("STEPS_FILE")))()({ STEPS = STEPS, ORDER = ORDER, check = check, frames = frames, seconds = seconds,
        rested = rested, shot = shot, move = move, press = press, release = release, click = click, clickOn = clickOn, find = find, untilTrue = untilTrue, toLobby = toLobby, coop = M,
        log = log, say = say })
end

-- ---------------------------------------------------------------- running it
local run = coroutine.create(function()
    frames(20)
    for _ = 1, 600 do -- the intro, if it plays
        if player and player.gameState ~= 0 and menuPage == 1 then break end
        menuPage = 1
        wait()
    end
    local only = os.getenv("STEPS")
    if ROLE then TOGETHER[ROLE]() end
    for _, name in ipairs(ORDER) do
        if not ROLE and not only or only and ("," .. only .. ","):find("," .. name .. ",", 1, true) then
            say(name)
            rested()
            STEPS[name]()
        end
    end
    for _, l in ipairs(log) do
        if l:match("%.lua:%d+:") then check(false, "caught error: " .. l) end
    end
    say(("%d passed, %d failed. Pictures: %s/shots"):format(passes, fails, love.filesystem.getSaveDirectory()))
    os.exit(fails == 0 and 0 or 1)
end)

local update = love.update
function love.update(...)
    update(1 / 60)
    local ok, err = coroutine.resume(run)
    if not ok then error(debug.traceback(run, err), 0) end
end
