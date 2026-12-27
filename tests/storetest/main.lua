-- Headless test of coop_store.lua: the co-op career in the one file QuarterMaster keeps per save
-- slot. QuarterMaster's own save guard (its real Lua, when the clone is here) sits in front, and
-- slots are switched the way its launcher does it: the listed files copied out and in.
local MOD = os.getenv("COOP_DIR")
local VANILLA = os.getenv("MNB_VANILLA_DIR") or (MOD .. "/../../../game-versions/current")
local GUARD = MOD .. "/../../external/QuarterMaster/crates/qm-core/src/patch/save_guard.lua"
local fails, passes = 0, 0
local function check(c, w) if c then passes = passes + 1 else fails = fails + 1 print("FAIL: " .. w) end end
local fs = love.filesystem
local ser = assert(loadfile(VANILLA .. "/includes/ser.lua"))()

-- the launcher's list (profiles.rs SAVE_FILES)
local SAVE_FILES = { "saveMNB3.lua", "saveMNB2.lua", "saveMNBclassic.lua", "backUp.lua", "saveMNB3.lua.prev",
  "saveMNB2.lua.prev", "saveMNBclassic.lua.prev", "mod_settings.lua", "saveModSettings.lua", "save_meta.json" }
local rawRead, rawWrite, rawInfo, rawRemove = fs.read, fs.write, fs.getInfo, fs.remove
for _, f in ipairs(SAVE_FILES) do rawRemove(f) end
for _, f in ipairs({ "saveMNBclassic.lua.damaged", "coop/campaign/saveMNB3.lua", "coop/campaign/backUp.lua", "coop/classic/saveMNB2.lua",
  "coop/moved-into-save-slots.txt", "coop/own-campaign.lua", "coop/own-classic.lua", "coop/campaign/saveMNB3.lua.war1" }) do rawRemove(f) end
local function takeSlot() local s = {} for _, f in ipairs(SAVE_FILES) do s[f] = rawInfo(f) and rawRead(f) or nil end return s end
local store
local function startGame() return assert(loadfile(MOD .. "/coop_store.lua"))() end
-- (QuarterMaster switches and restores only while the game is closed: the next start reads it)
local function putSlot(s)
  for _, f in ipairs(SAVE_FILES) do if s[f] then rawWrite(f, s[f]) else rawRemove(f) end end
  store = startGame()
end

local f = io.open(GUARD, "rb")
if f then
  local src = f:read("*a")
  f:close()
  assert(loadstring(src, "@save_guard.lua"))()
  check(QM and QM.saveGuard, "QuarterMaster's save guard is in front")
else
  print("(no QuarterMaster clone: without its save guard)")
end

-- 1.4's saves, in the folder every slot shared
fs.createDirectory("coop/campaign")
fs.createDirectory("coop/classic")
rawWrite("coop/campaign/saveMNB3.lua", ser({ name = "old campaign", dayz = 12 }))
rawWrite("coop/classic/saveMNB2.lua", ser({ name = "old classic", maxWave = 17, gsSide = "german", gsOther = { maxWave = 141 } }))
store = startGame()
check(store.has("campaign") and store.table("campaign").dayz == 12, "1.4's campaign moves into the slot")
check(store.table("classic").maxWave == 17 and store.table("classic").gsOther.maxWave == 141, "its Classic save too, both careers")
check(not store.has("backup") and store.get("backup") == nil, "what wasn't there isn't")
check(rawInfo("coop/campaign/saveMNB3.lua") and rawInfo("coop/moved-into-save-slots.txt"), "the old files stay as a copy, marked")
check(rawInfo("saveMNBclassic.lua") ~= nil, "in the file QuarterMaster keeps per slot")

-- another slot: its own co-op career, and the old one doesn't come in again
local slotA = takeSlot()
putSlot({})
check(not store.has("campaign") and not store.has("classic"), "an empty slot starts with no co-op career")
check(store.set("campaign", ser({ name = "B", dayz = 3 })), "and gets its own")
local slotB = takeSlot()
putSlot(slotA)
check(store.table("campaign").name == "old campaign" and store.table("classic").maxWave == 17, "back in the first slot: its career")
putSlot(slotB)
check(store.table("campaign").name == "B" and not store.has("classic"), "and the second: its own")

-- backup and restore
putSlot(slotA)
local backup = takeSlot()
store.set("campaign", ser({ name = "old campaign", dayz = 20 }))
check(store.table("campaign").dayz == 20, "played on")
putSlot(backup)
check(store.table("campaign").dayz == 12, "a restored backup brings the co-op career back too")

-- text comes back byte for byte, big and binary
local big = {}
for i = 1, 4000 do big[i] = "soldier \"" .. i .. "\" \n\r\0\200 ]]" .. (i * 7919 % 1013) end
big = table.concat(big)
store.set("backup", big)
check(store.get("backup") == big, "any text comes back as it was")
local again = startGame()
check(again.get("backup") == big and again.table("campaign").dayz == 12, "from the disk too")
print(string.format("(%d KB of save text in a %d KB file)", (#big + #store.get("campaign") + #store.get("classic")) / 1024,
  rawInfo("saveMNBclassic.lua").size / 1024))
store.set("backup", nil)
check(not store.has("backup") and store.has("campaign"), "one part removed, the others stay")

-- a write that went wrong: the copy of the one before is used, and the broken file is kept
if QM and QM.saveGuard then
  store.set("campaign", ser({ name = "old campaign", dayz = 30 }))
  store.set("campaign", ser({ name = "old campaign", dayz = 31 }))
  rawWrite("saveMNBclassic.lua", ("\0"):rep(64))
  check(store.table("campaign").dayz == 30, "a damaged file: QuarterMaster's copy of the one before")
  check(rawInfo("saveMNBclassic.lua.damaged") ~= nil, "the damaged one is kept aside")
  store.set("campaign", ser({ name = "old campaign", dayz = 32 }))
  check(store.table("campaign").dayz == 32 and store.table("classic").maxWave == 17, "and it goes on from there")
  rawRemove("saveMNBclassic.lua")
  check(store.table("campaign") ~= nil or store.get("campaign") == nil, "a missing file doesn't break it")
end

-- another copy of the game on this PC writes the same file
putSlot(slotA)
check(store.table("classic").maxWave == 17, "(first slot again)")
again.set("classic", ser({ maxWave = 40 }))
check(store.table("classic").maxWave == 40, "what the other copy wrote is seen")
store.set("campaign", ser({ dayz = 13 }))
check(again.table("classic").maxWave == 40 and again.table("campaign").dayz == 13, "and not written over")

-- a later version of the game uses that name itself: its file is never touched
local theirs = ser({ name = "the game's own", rank = 3 })
putSlot({ ["saveMNBclassic.lua"] = theirs })
check(not store.has("campaign"), "a file that isn't ours is not read as ours")
store.set("campaign", ser({ name = "elsewhere" }))
check(rawRead("saveMNBclassic.lua") == theirs and store.table("campaign").name == "elsewhere", "nor written over: the co-op saves go to coop/")

-- a battle saved by the game: its particles come without their commonest values, which the
-- co-op's own reader puts back (a player's crash, 2026-12-26: "field 'spin' (a nil value)")
local Particles = assert(loadfile(VANILLA .. "/includes/particlePersistence.lua"))()
package.loaded["includes/particlePersistence"] = Particles
putSlot(slotA)
local battle = { particles = { { typez = "shell", spin = 0, drift = 0, wallImmune = -2, trail = "", innerRotation = 218 } },
  topParticles = {} }
store.set("campaign", ser((Particles.snapshot(battle))))
local back = store.table("campaign")
check(back.particles[1].spin == 0 and back.particles[1].drift == 0 and back.particles[1].wallImmune == -2,
  "a saved particle has its spin again")
check(back.particleSaveCodec == nil, "and the save's packing is gone")
-- one that already lost them (read unpacked before this, then saved again)
store.set("campaign", ser({ particles = { { typez = "shell", innerRotation = 218 }, { typez = "cannonCasing" } } }))
back = store.table("campaign")
check(back.particles[1].spin == 0 and back.particles[1].wallImmune == 0, "a damaged save's particle is mended")
check(back.particles[2].spin == nil, "a cannon's casing is left alone")

-- the copies a restart keeps
putSlot(slotA)
check(store.keepCopy("campaign", ".war1") and rawRead("coop/campaign/saveMNB3.lua.war1") == store.get("campaign"), "a plain copy before a restart")
check(not store.keepCopy("backup", ".war1"), "nothing to copy")

print(("%d passed, %d failed"):format(passes, fails))
love.event.quit(fails == 0 and 0 or 1)
