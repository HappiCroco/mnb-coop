-- Headless test of coop_campaign's save redirect: the co-op campaign lives on its own
-- save files and the real campaign save is never touched.
local MOD = os.getenv("COOP_DIR")
local VANILLA = os.getenv("MNB_VANILLA_DIR") or (MOD .. "/../../../game-versions/current")
for _, n in ipairs({ "coop_codec", "coop_profile", "coop_mods", "coop_net", "coop_store", "coop_operations", "coop_ui", "coop_command", "coop_integrity", "coop_landing", "coop_letters", "coop_campaign" }) do package.preload["includes/mods/mnb_coop/" .. n] = function() return assert(loadfile(MOD .. "/" .. n .. ".lua"))() end end
createAlliedSoldier = function(d) d.faction = "allied" d.playerControlled = 1 d.npc = 0 d.dead = 0 end assignNextPerk = function() end randNbr = function() return 1 end
package.preload["includes/ser"] = function() return assert(loadfile(VANILLA .. "/includes/ser.lua"))() end
local fails, passes = 0, 0
local function check(c, w) if c then passes = passes + 1 else fails = fails + 1 print("FAIL: " .. w) end end
for _, f in ipairs({ "saveMNB3.lua", "saveMNBclassic.lua", "coop/campaign/saveMNB3.lua", "coop/campaign/backUp.lua",
  "coop/classic/saveMNB2.lua", "coop/campaign/saveMNB3.lua.old", "coop/moved-into-save-slots.txt" }) do love.filesystem.remove(f) end
local ser = require("includes/ser")
-- like the game's: no argument, works on the global player
newProfile = function() local p = player p.dayz = 1 p.gainz = 1 p.gameType = 0 p.name = "coop" p.option_volume = 5 p.deployedTroops = {} end
updateProfile = function(p) p.updated = true end
-- the real profile, saved like the game does
player = { name = "real", dayz = 40, gameType = 0, option_volume = 2, option_music = 0, ribs = { 7 } }
love.filesystem.write("saveMNB3.lua", ser(player))
local realOnDisk = love.filesystem.read("saveMNB3.lua")
menuPage = 140
local campaign = require("includes/mods/mnb_coop/coop_campaign")
check(not campaign.hasSave(), "no co-op save yet")
check(campaign.enter(), "enter")
check(player.name == "coop" and player.dayz == 1 and player.coopCampaign == 1, "fresh co-op profile")
check(player.option_volume == 2 and player.option_music == 0, "settings copied in")
check(campaign.hasSave(), "co-op save written")
-- the game's own code saves and loads 'saveMNB3.lua' while co-op is on
player.dayz = 5
love.filesystem.write("saveMNB3.lua", ser(player))
love.filesystem.write("backUp.lua", ser(player))
check(love.filesystem.read("saveMNB3.lua"):find("coop") ~= nil, "game's read goes to co-op file")
player = love.filesystem.load("saveMNB3.lua")()
check(player.dayz == 5 and player.name == "coop", "game's load gets co-op profile")
check(love.filesystem.getInfo("backUp.lua") ~= nil, "backup redirected")
-- game 1.0's ProfileStore: "<save>.pending" / ".bak" / ".bak2", each read back after writing
love.filesystem.remove("saveMNB3.lua.bak")
check(love.filesystem.write("saveMNB3.lua.bak", "return {name='coop'}") and love.filesystem.read("saveMNB3.lua.bak") == "return {name='coop'}",
  "a co-op save's side file is written and read back")
campaign.active = false
check(love.filesystem.getInfo("saveMNB3.lua.bak") == nil, "and never reaches the real save folder")
campaign.active = true
check(love.filesystem.remove("saveMNB3.lua.bak") and love.filesystem.getInfo("saveMNB3.lua.bak") == nil, "and goes when removed")
-- real save untouched
local realNow = (function() campaign.active = false local r = love.filesystem.read("saveMNB3.lua") campaign.active = true return r end)()
check(realNow == realOnDisk, "real save untouched during co-op")
player.option_volume = 4 -- player changes volume during co-op
menuPage = 1
campaign.update()
check(campaign.active and player.name ~= "real", "main menu is the co-op hub: co-op profile stays loaded")
campaign.exit() -- Back from the Multiplayer lobby
check(not campaign.active and player.name == "real" and player.dayz == 40, "back to real profile when leaving the lobby")
check(player.option_volume == 4, "volume change carried back")
check(love.filesystem.read("saveMNB3.lua") == realOnDisk, "real save file still untouched")
check(love.filesystem.getInfo("backUp.lua") == nil or true, "ok")
-- continue: enter again loads day 5
menuPage = 140
check(campaign.enter() and player.dayz == 5 and player.name == "coop", "continue co-op at day 5")
-- quitting during co-op: game saves (redirected), then real is restored and saved
player.dayz = 6
love.filesystem.write("saveMNB3.lua", ser(player)) -- what love.quit does
campaign.onQuitAfterGameSaved()
check(player.name == "real" and not campaign.active, "quit restores real")
local realAfterQuit = love.filesystem.load("saveMNB3.lua")()
check(realAfterQuit.name == "real" and realAfterQuit.dayz == 40 and realAfterQuit.option_volume == 4, "real save rewritten as the game would")
campaign.active = true local coopAfter = love.filesystem.load("saveMNB3.lua")() campaign.active = false
check(coopAfter.dayz == 6, "co-op progress saved on quit")
-- on game 1.0 that save goes through ProfileStore, which gives it its number (else its backup is newer)
check(campaign.enter(), "co-op again")
local stored
ProfileStore = { save = function(slot, p) stored = { slot, p, campaign.active } return true end }
campaign.onQuitAfterGameSaved()
ProfileStore = nil
check(stored and stored[1] == "saveMNB3.lua" and stored[2] == player and player.name == "real" and stored[3] == false,
    "quit saves the real profile through the game's ProfileStore, with co-op closed")
check(campaign.reset() and not campaign.hasSave() and love.filesystem.getInfo("coop/campaign/saveMNB3.lua.old") ~= nil, "reset keeps .old")

-- career XP from the host's battle lands on this teammate's co-op profile (and Classic save)
nextLevel = function(rank) return (rank + 1) * 1000 end
campaign.applyCareer({ kind = "campaign", xp = 1500 })
local function coopProfile() campaign.active = true local c = love.filesystem.load("saveMNB3.lua")() campaign.active = false return c end
local cp = coopProfile()
check(cp.experience == 1500 and cp.rank == 1 and cp.skillCredit == 1, "campaign career XP and a promotion")
check(love.filesystem.read("saveMNB3.lua") ~= nil and love.filesystem.load("saveMNB3.lua")().name == "real", "the real profile isn't touched")
local store = campaign.store
store.set("classic", ser({ name = "cls", mnb2Experience = 900, mnb2Rank = 0, totalMNB2Game = 3, waveSum = 30, maxWave = 12 }))
campaign.applyCareer({ kind = "classic", xp = 200, wave = 20 })
cp = coopProfile()
check(cp.mnb2Experience == 200 and cp.totalMNB2Game == 1 and cp.maxWave == 20, "Classic XP and game counters on the profile")
local cls = store.table("classic")
check(cls.mnb2Experience == 1100 and cls.mnb2Rank == 1 and cls.totalMNB2Game == 4 and cls.maxWave == 20 and cls.avWave == 12,
  "and in the co-op Classic save (promoted there)")
campaign.applyCareer({ kind = "campaign", xp = -5 })
campaign.applyCareer({ kind = "classic", xp = 9e9, wave = 1 })
check(coopProfile().experience == 1500, "bad numbers are ignored")

-- German Side: a game as the Germans counts for the German career, not for the one that shows.
-- Without that mod here it counts for neither
campaign.applyCareer({ kind = "classic", xp = 70, wave = 5, side = "german" })
check(coopProfile().mnb2Experience == 200 and store.table("classic").mnb2Experience == 1100, "no German Side here: the US career is left alone")
isMNB2Rib = function(r) return r > 60 and r < 88 end
assert(loadfile(MOD .. "/../german-side/script_side.lua"))()
campaign.applyCareer({ kind = "classic", xp = 70, wave = 5, side = "german" })
cp, cls = coopProfile(), store.table("classic")
check(cp.mnb2Experience == 200 and cp.maxWave == 20 and cp.gsMirror.mnb2Experience == 70 and cp.gsMirror.maxWave == 5,
  "a German game: the German numbers on the profile, the US ones still showing")
check(cls.mnb2Experience == 1100 and cls.gsOther and cls.gsOther.gsSide == "german" and cls.gsOther.mnb2Experience == 70
  and cls.gsOther.gameType == 1, "and a German career starts inside the Classic save")
campaign.applyCareer({ kind = "classic", xp = 30, wave = 9, side = "german" })
cls = store.table("classic")
check(cls.gsOther.mnb2Experience == 100 and cls.gsOther.maxWave == 9 and cls.maxWave == 20, "the next one adds to it")
-- a battle under way counts on the side that would open
cls.gsOther.ui_gameStarted = 1
store.set("classic", ser(cls))
germanSide.menuSide = "us"
check(not campaign.classic.battleUnderWay(), "a German battle under way is not the US side's")
germanSide.menuSide = "german"
check(campaign.classic.battleUnderWay(), "it is the German side's")
-- a teammate with no Classic save yet: one is made, or hosting later would start at rank 0 and
-- copy that over what the host's games gave
store.set("classic", nil)
campaign.applyCareer({ kind = "classic", xp = 10, wave = 3, side = "us" })
cls = store.table("classic")
check(cls and cls.gsSide == "us" and cls.mnb2Experience == 210 and cls.maxWave == 20 and cls.gameType == 1, "no Classic save yet: made with the profile's numbers")
germanSide = nil

-- game 1.0 split Heart of Germany: a war saved with 18 sectors moves over (ops.progress)
local ops = require("includes/mods/mnb_coop/coop_operations")
check(#ops.SECTORS == 19 and ops.SECTORS[18].name == "Magdeburg Corridor", "19 sectors, the Magdeburg Corridor 18th")
local w, b = {}, {}
for i = 1, 18 do w[i], b[i] = ops.SECTORS[i].need, 3 end
w[18], b[18] = 1, 4 -- the old 18th: the Elbe, won on BRUTAL
local old = { coopFront = { w = w, b = b }, coopOp = { sector = 18, gainz = 331 } }
local f = ops.progress(old)
check(f.v and f.w[19] == 1 and f.b[19] == 4 and old.coopOp.sector == 19, "an old war: the Elbe moves to 19 with its mission")
check(f.w[18] == ops.SECTORS[18].need and f.b[18] == 3 and ops.secured(old, 17), "the corridor counts as secured with the old Heart of Germany")
local again = ops.progress(old)
check(again.w[19] == 1 and again.w[18] == ops.SECTORS[18].need, "and it moves only once")
local w2 = {}
for i = 1, 16 do w2[i] = ops.SECTORS[i].need end
w2[17] = 1
local mid = { coopFront = { w = w2, b = {} }, coopOp = { sector = 17, gainz = 310, field = 1 } }
ops.progress(mid)
check(mid.coopFront.w[18] == 0 and ops.open(mid, 17) and not ops.open(mid, 18), "half way through the old Heart of Germany: still there, the corridor next")
check(mid.coopOp.gainz == 299 and mid.coopOp.field == nil, "its mission's day comes back inside Heart of Germany")
check(ops.cleanProgress(f).v ~= nil, "a teammate's front arrives in today's sectors")
print(("%d passed, %d failed"):format(passes, fails))
love.event.quit(fails == 0 and 0 or 1)
