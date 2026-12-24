-- Players can't hurt each other's soldiers (coop_guard.lua), on the real game code, headless: a
-- co-op campaign battle with a pretend teammate (Ann), then blasts set off by hand next to the
-- host's soldiers and hers. Moderation's chat commands are checked here too (coop_comms.lua).
local MOD = os.getenv("COOP_DIR")
local VANILLA = os.getenv("MNB_VANILLA_DIR") or (MOD .. "/../../../game-versions/current")
local HEADLESS = os.getenv("MNB_HEADLESS") or (MOD .. "/../../workspace/mnb-tools/tools/vcBot/headless.lua")
local say = print
local fails, passes = 0, 0
local function check(c, w) if c then passes = passes + 1 else fails = fails + 1 say("FAIL: " .. w) end end
local function finish()
    say(("%d passed, %d failed"):format(passes, fails))
    os.exit(fails == 0 and 0 or 1)
end

local chunk = loadfile(HEADLESS)
if not chunk then
    say("guardtest skipped: no " .. HEADLESS)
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
love.math.setRandomSeed(7)
assert(loadstring(H.readFile(VANILLA .. "/main.lua"), "@main.lua"))()
for k, v in pairs(_G) do
    if type(k) == "string" and k:match("^steam") and type(v) == "function" then _G[k] = function() end end
end
local M = require("includes/mods/mnb_coop/mnb_coop_main")
local net, campaign, lobby, guard, squad, comms = M.net, M.campaign, M.lobby, M.guard, M.squad, M.comms
M.steam.init = function() end
love.load()
local function frames(n) for _ = 1, n do love.update(1 / 60) end end
frames(20)

-- a co-op campaign battle: the host's soldiers and Ann's
for _, get in ipairs({ "getPage", "getHubPage", "getRoomPage" }) do lobby[get]() end
net.role, net.mySeat = "host", 1
net.seats = { { name = "Host", steamId = "111" }, { name = "Ann", steamId = "222" } }
net.update = function() end
local notes = {}
net.sendTo = function(seat, msg) if msg.t == "note" then notes[#notes + 1] = { seat = seat, text = msg.text } end end
net.broadcastRaw, net.broadcastLoose, net.sendRawTo = function() end, function() end, function() end
menuPage = lobby.getPage()
coopCampaignButton()
local soldiers = {}
for k = 1, 4 do
    local s = {}
    createAlliedSoldier(s)
    s.perks, s.coopUid = { 3 }, "ann" .. k
    soldiers[k] = { pos = campaign.PRIORITY[k], soldier = s }
end
campaign.onClientMessage(2, { t = "roster", soldiers = soldiers })
lobby.sector, lobby.diffPick = 1, 2
coopDeployButton()
net.seats[2].ready = true
coopRoomStartButton()
check(player.gameState == 0, "the battle starts")

local mine, hers, hers2
for _, t in ipairs(player.deployedTroops) do
    local o = squad.ownerOf(t)
    if o == 1 and not mine then mine = t end
    if o == 2 then if not hers then hers = t elseif not hers2 then hers2 = t end end
end
check(mine and hers and hers2, "a soldier of the host's and two of Ann's")
if not (mine and hers and hers2) then return finish() end

-- a blast right on a soldier, in the open: he dies unless it is spared
local function standing(t, x, y)
    t.x, t.y, t.health, t.maxHealth, t.dead, t.pinned, t.onFire, t.state = x, y, 100, 100, 0, 0, 0, "idle"
end
local function blastOn(t, by, tag)
    createExplosion(tag or "faustExplosion", t.x, t.y, by)
    return t.dead ~= 0 or t.health < 100
end
local german = { faction = "axis", id = -77, x = 0, y = 0, health = 50 }

standing(mine, 1500, 300) standing(hers, 3000, 300)
check(not blastOn(mine, hers), "Ann's rocket doesn't hurt the host's soldier")
check((guard.blocked[2] or 0) >= 1, "and is counted against her")
standing(mine, 1500, 300) standing(hers, 3000, 300) standing(hers2, 4500, 300)
check(blastOn(hers2, hers), "her own rocket still hurts her other man, as in the game")
standing(hers, 3000, 300)
check(not blastOn(hers, mine), "the host's rocket doesn't hurt hers either")
standing(mine, 1500, 300)
check(blastOn(mine, german), "a German blast hurts everyone")
standing(mine, 1500, 300)
check(not guard._within("allied", blastOn, mine, nil, "artyExplosion"), "an allied support strike spares the players' soldiers")
-- the real calls only queue their blasts: they go off later, from the game's own queue
local function queued(call)
    player.delayedAction = {}
    standing(mine, 1500, 300)
    call()
    local n = 0
    for _ = 1, 400 do
        for _, a in ipairs(player.delayedAction) do
            if a.action == "createExplosion" or a.action == "coopAlliedBlast" then
                n, a.arg2, a.arg3 = n + 1, 1500, 300 -- (right on him)
            end
        end
        delayUpdate(0.1)
    end
    return n > 0, mine.dead ~= 0 or mine.health < 100
end
local went, hurt = queued(function() alliedArtyFire(1500, 300, 1) end)
check(went and not hurt, "allied artillery, called and landed, spares him")
went, hurt = queued(function() hvyMortarIncoming(1500, 300) end)
check(went and not hurt, "heavy mortars too")
went, hurt = queued(function() p47Strafing(1500, 300, 1) end)
check(went and not hurt, "and a P-47's strafing")
went, hurt = queued(function() germanArtyIncoming(1500, 300, 1) end)
check(went and hurt, "German artillery still hurts him")
went, hurt = queued(function()
    howitzerArtyIncoming(1500, 300, 0, { tag = "germHowitzer", faction = "axis", id = -5, penetration = 0, health = 100 }, 0)
end)
check(went and hurt, "a German howitzer, through the same call as ours, too")
went, hurt = queued(function()
    howitzerArtyIncoming(1500, 300, 0, { tag = "howitzer", faction = "allied", id = -6, penetration = 0, health = 100 }, 0)
end)
check(went and not hurt, "our own howitzer doesn't")
player.delayedAction = {}
standing(mine, 1500, 300)
local plain = net.isOn
net.isOn = function(id, default) if id == "protectTeammates" then return false end return plain(id, default) end
check(blastOn(mine, hers), "with the option off: friendly fire as in the game")
net.isOn = plain
standing(mine, 1500, 300)
local seats = net.seats
net.seats = { seats[1] }
check(blastOn(mine, hers), "alone (no teammate connected): the game's own rules")
net.seats = seats

-- moderation in the chat: /mute from the host, /kick refused to a non-moderator
comms.command(1, "/mute ann")
check(net.seats[2].muted == true, "the host's /mute ann mutes her")
comms.command(1, "/unmute 2")
check(not net.seats[2].muted, "/unmute by seat number")
local kicked
net.kick = function(seat) kicked = seat end
comms.command(2, "/kick host")
check(kicked == nil and notes[#notes] and notes[#notes].seat == 2 and notes[#notes].text:find("Not done") ~= nil,
    "Ann, not a moderator, can't /kick: she is told so")
net.setModerator(2, true)
net.seats[3] = { name = "Troll", steamId = "333" }
comms.command(2, "/kick troll")
check(kicked == 3, "a moderator's /kick removes the player")
check(not comms.command(2, "hello everyone"), "plain chat isn't a command")

finish()
