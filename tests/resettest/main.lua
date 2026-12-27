-- Starting the co-op career over, on the REAL game code (a player, 2026-12-26: "the classic career always shows i have
-- ribbons unlocked and deleting all save data ... still doesnt let me start a new game"): what was reset has to stay
-- reset, through Classic, back to the menus, in the same session and in the next. The game's ProfileStore keeps two
-- backups of every save and loads whichever has the highest number, so a reset that leaves one is undone.
-- Needs ../../workspace/mnb-tools/tools/vcBot/headless.lua; without that folder the test says so and passes.
local MOD = os.getenv("COOP_DIR")
local VANILLA = os.getenv("MNB_VANILLA_DIR") or (MOD .. "/../../../game-versions/current")
local HEADLESS = MOD .. "/../../workspace/mnb-tools/tools/vcBot/headless.lua"
local say = print
local fails, passes = 0, 0
local function check(c, w) if c then passes = passes + 1 else fails = fails + 1 say("FAIL: " .. w) end end
local function finish()
    say(("%d passed, %d failed"):format(passes, fails))
    os.exit(fails == 0 and 0 or 1)
end

local chunk = loadfile(HEADLESS)
if not chunk then
    say("resettest skipped: no " .. HEADLESS)
    return finish()
end
local H = chunk()
H.VANILLA, H.MOD = VANILLA, "none"
H.install()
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
-- GERMAN=1: with German Side too (next to this repo): two wars and two Classic careers in one save
local GERMAN = os.getenv("GERMAN") and MOD .. "/../german-side/"
if GERMAN and not io.open(GERMAN .. "script_coopWar.lua", "rb") then
    say("resettest skipped: no German Side")
    return finish()
end
if GERMAN then
    for name in H.readFile(GERMAN .. "qm.toml"):gmatch('require%("includes/mods/germanSide/(%w+)"%)') do
        assert(loadfile(GERMAN .. "script_" .. name .. ".lua"), "script_" .. name)()
    end
    germanSide.makeGunPictures = function() return true end
end
local M = require("includes/mods/mnb_coop/mnb_coop_main")
local campaign, lobby, store = M.campaign, M.lobby, M.campaign.store
local classic = campaign.classic
M.steam.init = function() end
love.load()
local quiet = print
print = function(...) if os.getenv("VERBOSE") then return quiet(...) end end
local function frames(n) for _ = 1, n do love.update(1 / 60) end end
frames(20)

-- ---------------------------------------------------------------- the ways through the menus
local CLASSIC_RIBS = { 9, 61, 62, 106 } -- (isMNB2Rib, urb_engine.lua:8885)
local function classicRibs(p)
    local n = 0
    for _, r in ipairs(type(p) == "table" and p.ribs or {}) do if isMNB2Rib(r) then n = n + 1 end end
    return n
end
local function openClassic() -- the lobby's CLASSIC, up to the mode select (coop_lobby.lua openClassic)
    if campaign.active then campaign.exit() end
    check(classic.enter(), "co-op Classic opens")
    menu_classicButton()
    check(menuPage == 13 and player.gameType == 1, "the mode select")
end
local function backToLobby() -- the game's Back there: it loads the campaign profile
    menu_backButton()
    campaign.update() -- (the menu's button pass)
    check(not classic.active and menuPage == lobby.getPage(), "back in the lobby")
end
local function openCampaign()
    menuPage = lobby.getPage()
    check(campaign.enter(), "the co-op campaign opens")
end
local function career(p) return ("rank %s, best wave %s, %d classic ribbons"):format(tostring(p.mnb2Rank), tostring(p.maxWave), classicRibs(p)) end

-- a Classic career: rank 12, wave 77, four ribbons; a few games' worth of saves, so both backups hold it
local function earn()
    openClassic()
    for _, r in ipairs(CLASSIC_RIBS) do player.ribs[#player.ribs + 1] = r end
    player.mnb2Rank, player.maxWave, player.mnb2Experience = 12, 77, 99999
    for _ = 1, 3 do check(ProfileStore.save("saveMNB2.lua", player), "the game saves Classic") end
    -- what the end of a Classic game does to the campaign profile (postMNB2Mission)
    storeRibs()
    player = ProfileStore.load("saveMNB3.lua")
    saveRibs()
    player.mnb2Rank, player.maxWave, player.mnb2Experience = 12, 77, 99999
    for _ = 1, 3 do check(ProfileStore.save("saveMNB3.lua", player), "the game saves the campaign") end
    player.gameType, menuPage = 0, 1
    campaign.update()
    check(not classic.active, "Classic closed")
    openCampaign()
    check(player.mnb2Rank == 12 and classicRibs(player) == 4, "earned: " .. career(player))
end
-- the career as every screen shows it, twice through Classic
local function blankEverywhere(what)
    check((player.mnb2Rank or 0) <= 1 and (player.maxWave or 0) == 0 and classicRibs(player) == 0, what .. ", at once: " .. career(player))
    for round = 1, 2 do
        openClassic()
        check((player.mnb2Rank or 0) <= 1 and (player.maxWave or 0) == 0 and classicRibs(player) == 0, what .. ", in Classic, round " .. round .. ": " .. career(player))
        backToLobby()
        openCampaign()
        check((player.mnb2Rank or 0) <= 1 and (player.maxWave or 0) == 0 and classicRibs(player) == 0, what .. ", on the career page, round " .. round .. ": " .. career(player))
    end
end

-- the player's own saves, with a career in them: none of it may move, in either direction
lobby.getPage() lobby.getHubPage()
player.ribs = { 63, 64 }
player.mnb2Rank, player.maxWave = 3, 21
check(ProfileStore.save("saveMNB3.lua", player), "the player's own save")
local own = {}
for name, text in pairs(H.saves) do if name:match("^saveMNB[23]") or name:match("^backUp") then own[name] = text end end
local mine = player

for _, kind in ipairs({ "career", "fresh" }) do
    earn()
    check(campaign.restart(kind), "restart: " .. kind)
    blankEverywhere("after START OVER, " .. kind)
end

-- ---------------------------------------------------------------- RESET CO-OP DATA
local function war() -- something of the campaign's to lose, or to keep
    player.rank, player.experience = 6, 4321
    player.deployedTroops[1].name = "Keeper"
    campaign.save()
end
local function hasWar(p) return p.rank == 6 and p.deployedTroops[1].name == "Keeper" end

earn() war()
H.saves["saveMNBclassic.lua.prev"] = H.saves["saveMNBclassic.lua"]
local info = campaign.wipeInfo()
check(info.classic and info.classic:find("best wave 77, 4 ribbons", 1, true), "what there is to lose: " .. tostring(info.classic))
check(info.campaign and info.campaign:find("sectors", 1, true), "and of the campaign: " .. tostring(info.campaign))
check(campaign.wipe("classic") and campaign.active, "reset Classic, with the campaign open")
check(hasWar(player), "the campaign is still there: rank " .. tostring(player.rank) .. ", " .. tostring(player.deployedTroops[1].name))
check(not store.has("classic") and H.saves["saveMNBclassic.lua.prev"] == nil or not H.saves["saveMNBclassic.lua.prev"], "its save is gone, and QuarterMaster's copy")
blankEverywhere("after resetting Classic")
check(hasWar(player), "the campaign is still there after Classic was played again")

earn() war()
check(campaign.wipe("campaign"), "reset the campaign")
check(not hasWar(player) and (player.rank or 0) <= 1 and player.deployedTroops[1].name ~= "Keeper", "a new war with new men")
for round = 1, 2 do
    check(player.mnb2Rank == 12 and player.maxWave == 77 and classicRibs(player) == 4, "the Classic career stays, round " .. round .. ": " .. career(player))
    openClassic()
    check(player.mnb2Rank == 12 and classicRibs(player) == 4, "in Classic too: " .. career(player))
    backToLobby()
    openCampaign()
    check(not hasWar(player), "and the old war doesn't come back")
end

-- from the lobby, with nothing open, through its buttons: two clicks each
war()
campaign.exit()
menuPage = lobby.getPage()
coopWipeOpenButton()
check(lobby.wipe and lobby.wipeHas("classic") and lobby.wipeHas("campaign") and lobby.wipeHas("all"), "the box shows what there is")
coopWipe_allButton()
check(store.has("classic") and store.has("campaign"), "one click resets nothing")
coopWipe_allButton()
check(not store.has("classic") and not store.has("campaign") and not store.has("german"), "the second one everything")
check(lobby.wipe and not lobby.wipeHas("all"), "and the box says so")
coopWipeBackButton()
check(not lobby.wipe and not campaign.active, "Back closes it")
openCampaign()
check(not hasWar(player), "a new war")
blankEverywhere("after resetting everything")

-- a new session: the game's backups were only in memory
earn() war()
campaign.exit()
check(campaign.wipe("all"), "reset everything again")
for key in pairs(campaign._sideFiles) do campaign._sideFiles[key] = nil end
openCampaign()
blankEverywhere("in the next session")

-- ---------------------------------------------------------------- with German Side: both wars, both careers
if GERMAN then
    local function side(name)
        if campaign.active then campaign.exit() end
        menuPage = lobby.getPage()
        campaign.chooseSide(name)
        openCampaign()
        check(campaign.warSide == name and (player.gsCampaign == "german") == (name == "german"), "the war as the " .. name)
    end
    local function both() -- something to lose on each side
        side("us") earn() war()
        side("german")
        earn()
        player.gsWar.day, player.deployedTroops[1].name = 9, "Hans"
        campaign.save()
    end
    both()
    local info2 = campaign.wipeInfo()
    check(info2.campaign:find("Americans: ", 1, true) and info2.campaign:find("Germans: day 9", 1, true), "both wars are named: " .. tostring(info2.campaign))
    check(campaign.wipe("classic"), "reset Classic")
    blankEverywhere("the German career")
    check(player.gsWar.day == 9 and player.deployedTroops[1].name == "Hans", "the German war stays")
    side("us")
    blankEverywhere("the American career")
    check(hasWar(player), "the American war stays")

    both()
    check(campaign.wipe("campaign"), "reset both wars")
    check(player.gsCampaign == "german" and player.gsWar.day == 1 and player.deployedTroops[1].name ~= "Hans", "a new German war, day " .. tostring(player.gsWar.day))
    check(player.mnb2Rank == 12 and classicRibs(player) == 4, "the German Classic career stays: " .. career(player))
    side("us")
    check(not hasWar(player), "a new American one")
    check(player.mnb2Rank == 12 and classicRibs(player) == 4, "the American Classic career stays: " .. career(player))

    both()
    check(campaign.wipe("all"), "reset everything")
    check(player.gsWar.day == 1, "the German war is new")
    blankEverywhere("everything, German")
    side("us")
    check(not hasWar(player), "the American war is new")
    blankEverywhere("everything, American")
end

-- not in a battle
player.gameState = 0
local ok, why = campaign.wipe("all")
check(ok == false and why, "not in the middle of a battle: " .. tostring(why))
player.gameState = 1

-- ---------------------------------------------------------------- your own career and co-op's
-- (the game's list of the last Classic's ribbons goes to the next campaign it loads: pause, Options)
campaign.exit()
check(player == mine and player.mnb2Rank == 3 and classicRibs(player) == 2, "your own career is back: " .. career(player))
tempRibs = { 63, 64 } -- as after a Classic game of your own
openCampaign()
saveRibs()
check(classicRibs(player) == 0, "your own Classic ribbons don't go to the co-op career")
tempRibs = { 9 } -- as after a co-op one
campaign.exit()
saveRibs()
check(classicRibs(player) == 2, "nor the co-op's to yours: " .. classicRibs(player))
for name, text in pairs(own) do
    if GERMAN and name == "saveMNB3.lua" then -- (the lobby's side switch turns your own page too, and saves it)
        local p = assert(loadstring(H.saves[name]))()
        check(p.mnb2Rank == 3 and p.maxWave == 21 and classicRibs(p) == 2, "your own career is still in it: " .. career(p))
    else check(H.saves[name] == text, "your own " .. name .. " was never touched") end
end

finish()
