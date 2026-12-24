-- Headless test of coop_settings.lua: a teammate plays the host's battle with the host's mod
-- settings, and their own are never lost, not even by a crash. With QuarterMaster's real menu code
-- (menu_runtime.lua from its clone), which keeps and saves the settings.
local MOD = os.getenv("COOP_DIR")
local VANILLA = os.getenv("MNB_VANILLA_DIR") or (MOD .. "/../../../game-versions/current")
local MENU = MOD .. "/../../external/QuarterMaster/crates/qm-core/src/patch/menu_runtime.lua"
for _, n in ipairs({ "coop_codec", "coop_profile", "coop_mods", "coop_net", "coop_settings" }) do
  package.preload["includes/mods/mnb_coop/" .. n] = function() return assert(loadfile(MOD .. "/" .. n .. ".lua"))() end
end
package.preload["includes/ser"] = function() return assert(loadfile(VANILLA .. "/includes/ser.lua"))() end
local fails, passes = 0, 0
local function check(c, w) if c then passes = passes + 1 else fails = fails + 1 print("FAIL: " .. w) end end
local f = io.open(MENU, "rb")
if not f then
  print("no QuarterMaster clone: skipped\n1 passed, 0 failed")
  love.event.quit(0)
  return
end
local menuSrc = f:read("*a")
f:close()
local fs = love.filesystem
fs.remove("saveModSettings.lua")

local setCalls = 0
local DEFS = {
  squad_tactics = { "Squad Tactics", {
    { id = "squad_limit", label = "Squad Size Limit", type = "cycle", default = 6, options = { 6, 8, 12, "OFF" }, labels = { "6", "8", "12", "OFF" } },
    { id = "smart_move", label = "Smart Squad Move", type = "checkbox", default = true, set = function() setCalls = setCalls + 1 end },
    { id = "only_here", label = "Only here", type = "checkbox", default = false } } },
  happiTweaks = { "Happi Tweaks", {
    { id = "randomGear", label = "Weapon chests", type = "checkbox", default = false },
    { id = "squadEye", label = "Squad-size eye", type = "checkbox", default = false },
    { id = "debug", label = "Debug log", type = "checkbox", default = false } } },
  looks = { "Looks", { { id = "shiny", label = "Shiny", type = "checkbox", default = false } } },
  half = { "Half", { { id = "rule", label = "Rule", type = "checkbox", default = false },
    { id = "view", label = "View", type = "checkbox", default = false } } },
  mnb_coop = { "Co-op", { { id = "port", label = "Port", type = "cycle", default = 1, options = { 1, 2 } } } },
}
local function startGame() -- the game starts: QuarterMaster reads the saved settings and the mods register
  QM, modSettings, player = nil, nil, nil
  assert(loadstring(menuSrc, "@menu_runtime.lua"))()
  QM.Menu.loadSavedSettings()
  for id, d in pairs(DEFS) do for _, def in ipairs(d[2]) do QM.Menu.registerOption(id, d[1], def) end end
end
local function opt(modId, id)
  for _, o in ipairs(QM.Menu.optionsByMod[modId].options) do if o.id == id then return o end end
end
local function choose(modId, id, v) QM.Menu.setOptionValue(modId, opt(modId, id), v) end

startGame()
-- this player's own choices
choose("squad_tactics", "squad_limit", 12)
choose("happiTweaks", "squadEye", true)
local ownDisk = fs.read("saveModSettings.lua")

local net = require("includes/mods/mnb_coop/coop_net")
local modcheck = require("includes/mods/mnb_coop/coop_mods")
-- mod.json: "looks" is each player's own, "half" keeps one setting to the player
modcheck.modsDir = function() return "Mods" end
modcheck._setLister(function() return { "looks", "half", "squad_tactics" } end)
modcheck._setReader(function(path)
  if path:find("looks") then return '{ "id": "looks", "coop": "any" }' end
  if path:find("half") then return '{ "id": "half", "coopOwn": ["view"] }' end
  return '{ "id": "squad_tactics" }'
end)
local sync = require("includes/mods/mnb_coop/coop_settings")
local notices, viewing = {}, false
mnbCoop = { notice = function(t) notices[#notices + 1] = t end, battle = {}, settings = sync }
net.role, net.mySeat = "client", 2

-- the host's settings arrive in the lobby: nothing changes yet, the differences can be read
sync.onHostMessage({ t = "settings", mods = {
  squad_tactics = { squad_limit = 6, smart_move = 0, unknown = 5 },
  happiTweaks = { randomGear = 1, squadEye = 0, debug = 1 },
  looks = { shiny = true }, half = { rule = true, view = true }, not_installed = { x = 1 }, mnb_coop = { port = 2 } } })
local S = QM.settings
check(S.squad_tactics.squad_limit == 12 and not sync.active(), "in the lobby: still this player's own")
local lines = table.concat(sync.lines(10), "\n")
check(lines:find("Squad Tactics: Squad Size Limit 6 %(yours 12%)") and lines:find("Weapon chests on %(yours off%)")
  and not lines:find("eye") and not lines:find("Shiny") and not lines:find("View") and not lines:find("Debug"),
  "the card lists what differs, not the personal ones:\n" .. lines)

-- the battle opens (on a mirror `player`)
local realPlayer = { option_squadLimit = 12 }
player = {}
QM.syncToPlayer(player)
local sets = setCalls
mnbCoop.battle.viewing = true
sync.battleStarts()
check(S.squad_tactics.squad_limit == 6 and S.squad_tactics.smart_move == false and S.happiTweaks.randomGear == true and S.half.rule == true,
  "in the battle: the host's settings (a checkbox in this machine's own form)")
check(S.happiTweaks.squadEye == true and S.looks.shiny == false and S.half.view == false and S.mnb_coop.port == 1 and S.happiTweaks.debug == false,
  "personal ones stay this player's")
check(modSettings.squad_limit == 6 and player.option_squadLimit == 6 and player.option_squadEye == 1, "under QuarterMaster's other names too")
check(setCalls == sets, "no mod's set function runs")
check(#notices == 1 and notices[1]:find("4 differ"), "the player is told: " .. tostring(notices[1]))
check(S.squad_tactics.unknown == nil and S.not_installed == nil, "unknown options and mods are ignored")

-- the disk never has the host's values: even a save made right now writes the player's own
check(fs.read("saveModSettings.lua") == ownDisk, "nothing was saved")
QM.Menu.saveCurrentSettings()
local onDisk = loadstring(fs.read("saveModSettings.lua"))()
check(onDisk.squad_tactics.squad_limit == 12 and onDisk.squad_tactics.smart_move == true and onDisk.happiTweaks.randomGear == false,
  "a save in the middle of the battle writes this player's own")

-- the host changes one, and a resync opens the view again
sync.onHostMessage({ t = "settings", mods = { squad_tactics = { squad_limit = 8 }, happiTweaks = { randomGear = true } } })
check(S.squad_tactics.squad_limit == 8 and S.squad_tactics.smart_move == true and player.option_smartMove == 1, "a change by the host counts at once")
sync.battleStarts()
check(S.squad_tactics.squad_limit == 8 and #notices == 1, "a resync doesn't take the host's for this player's own, nor say it twice")

-- the battle closes
player = realPlayer
mnbCoop.battle.viewing = false
sync.restore()
check(S.squad_tactics.squad_limit == 12 and S.squad_tactics.smart_move == true and S.happiTweaks.randomGear == false and S.half.rule == false
  and modSettings.squad_limit == 12 and not sync.active(), "after it: this player's own again")
check(realPlayer.option_squadLimit == 12, "the real profile wasn't touched")
sync.restore()
check(S.squad_tactics.squad_limit == 12, "twice is harmless")

-- a crash in the battle: the next start has this player's own
player = {}
sync.battleStarts()
check(S.squad_tactics.squad_limit == 8, "(in a battle again)")
startGame() -- no restore ran
check(QM.settings.squad_tactics.squad_limit == 12 and QM.settings.happiTweaks.randomGear == false and QM.settings.happiTweaks.squadEye == true,
  "the game crashed in the battle: the next start has this player's own settings")
S = QM.settings
sync.reset()

-- a choice this player makes during the battle (a mod's own key) stays theirs
player = {}
sync.onHostMessage({ t = "settings", mods = { squad_tactics = { squad_limit = 6 } } })
sync.battleStarts()
choose("squad_tactics", "squad_limit", 8)
sync.restore()
check(S.squad_tactics.squad_limit == 8, "a setting changed in the battle keeps the new choice")

-- values the mod here doesn't know, or junk
sync.onHostMessage({ t = "settings", mods = { squad_tactics = { squad_limit = 7, smart_move = "evil", only_here = 5 }, happiTweaks = "x", [3] = {} } })
sync.battleStarts()
check(not sync.active() and S.squad_tactics.squad_limit == 8 and S.squad_tactics.smart_move == true, "values the option doesn't have are refused")
sync.onHostMessage({ t = "settings", mods = 5 })
sync.onHostMessage({ t = "settings", mods = { squad_tactics = { squad_limit = {} } } })
check(not sync.active(), "junk is ignored")

-- turned off
local realOn = net.isOn
net.isOn = function(id, d) if id == "hostSettings" then return false end return realOn(id, d) end
sync.onHostMessage({ t = "settings", mods = { squad_tactics = { squad_limit = 6 } } })
sync.battleStarts()
check(S.squad_tactics.squad_limit == 8 and not sync.active(), "option off: this player's own in the battle too")
net.isOn = realOn
sync.reset()

-- the host's side: each new teammate, then only changes
net.role, net.mySeat = "host", 1
local clock, sent = 100, {}
love.timer = love.timer or {}
love.timer.getTime = function() return clock end
net.sendTo = function(seat, msg) sent[#sent + 1] = { seat = seat, msg = msg } end
local function tick() clock = clock + 2 sync.hostUpdate() end
net.seats = { { name = "Host" } }
tick()
check(#sent == 0, "alone: nothing to send")
net.seats[2] = { name = "Ann" }
tick()
local mods = sent[1] and sent[1].msg.mods
check(#sent == 1 and sent[1].seat == 2 and mods.squad_tactics.squad_limit == 8 and mods.happiTweaks.randomGear == false, "a teammate joins: the host's settings")
check(mods.mnb_coop == nil and mods.looks == nil and mods.happiTweaks.squadEye == nil and mods.half.view == nil, "without the personal ones")
local codec = require("includes/mods/mnb_coop/coop_codec")
check(codec.decode(codec.encode(sent[1].msg)).mods.squad_tactics.squad_limit == 8, "fits the wire")
tick()
check(#sent == 1, "nothing changed: not sent again")
choose("squad_tactics", "squad_limit", 12)
tick()
check(#sent == 2 and sent[2].msg.mods.squad_tactics.squad_limit == 12, "a change is sent")
net.seats[3] = { name = "Bob" }
tick()
check(#sent == 3 and sent[3].seat == 3, "only the newcomer gets them")
sync.forgetSeat(2)
tick()
check(#sent == 4 and sent[4].seat == 2, "a seat taken again gets them again")

-- no QuarterMaster menu: nothing happens, nothing breaks
QM = nil
check(next(sync.mine()) == nil and #sync.differences() == 0 and sync.apply() == 0, "without QuarterMaster's menu: nothing")
fs.remove("saveModSettings.lua")
print(("%d passed, %d failed"):format(passes, fails))
love.event.quit(fails == 0 and 0 or 1)
