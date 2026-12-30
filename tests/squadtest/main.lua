-- Own rosters: a whole co-op mission with three players, headless.
local MOD = os.getenv("COOP_DIR")
local VANILLA = os.getenv("MNB_VANILLA_DIR") or (MOD .. "/../../../game-versions/current")
for _, n in ipairs({ "coop_codec", "coop_profile", "coop_mods", "coop_net", "coop_store", "coop_operations", "coop_ribbons", "coop_ui", "coop_command", "coop_integrity", "coop_landing", "coop_letters", "coop_campaign" }) do
  package.preload["includes/mods/mnb_coop/" .. n] = function() return assert(loadfile(MOD .. "/" .. n .. ".lua"))() end
end
package.preload["includes/ser"] = function() return assert(loadfile(VANILLA .. "/includes/ser.lua"))() end
local fails, passes = 0, 0
local function check(c, w) if c then passes = passes + 1 else fails = fails + 1 print("FAIL: " .. w) end end
for _, f in ipairs({ "saveMNBclassic.lua", "coop/campaign/saveMNB3.lua", "coop/classic/saveMNB2.lua" }) do love.filesystem.remove(f) end
for _, f in ipairs(love.filesystem.getDirectoryItems("coop/campaign")) do love.filesystem.remove("coop/campaign/" .. f) end

local nextId = 0
randNbr = function(n) return love.math.random(1, n) end
createAlliedSoldier = function(d)
  nextId = nextId + 1
  d.id = 1000 + nextId d.name = "Pvt" .. nextId d.faction = "allied" d.tag = "allied" d.playerControlled = 1 d.npc = 0
  d.dead = 0 d.health = 100 d.maxHealth = 100 d.xp = 0 d.weapon = {} d.perks = {} d.awards = {}
end
assignNextPerk = function() end
giveXp = function(s, n) s.xp = (s.xp or 0) + n end
newProfile = function()
  local p = player
  p.dayz, p.gainz, p.landed, p.gameType, p.diff, p.name = 1, 1, 0, 0, 0, "coop"
  p.deployedTroops = {}
  for i = 1, 6 do p.deployedTroops[i] = {} createAlliedSoldier(p.deployedTroops[i]) end
end
updateProfile = function() end
currentVersion = "x"
player = { name = "real", gameType = 0, bloop = 0 }
menuPage = 6
local campaign = require("includes/mods/mnb_coop/coop_campaign")
local net = require("includes/mods/mnb_coop/coop_net")
local function T() return player.deployedTroops end

-- ---- the host opens its co-op save: a roster of 6 with stable ids
check(campaign.enter(), "enter")
check(#T() == 6 and T()[1].coopUid and T()[6].coopUid, "roster of 6, each with a coopUid")
local hostUid = {}
for i = 1, 6 do hostUid[i] = T()[i].coopUid end

-- ---- trio (1.7.0: four each): two teammates sent their rosters (their top four, by position)
net.role, net.mySeat = "host", 1
net.seats = { { name = "Host", steamId = "111" }, { name = "Ann", steamId = "222" }, { name = "Bob", steamId = "333" } }
local function friendSoldier(name, uid, xp)
  return { name = name, coopUid = uid, xp = xp, health = 100, maxHealth = 100, dead = 0, faction = "axis", playerControlled = 0,
           weapon = { tag = "m1" }, perks = { 3 }, awards = {}, id = 1001, evil = function() end }
end
local function annRoster()
  return { t = "roster", soldiers = {
    { pos = 1, soldier = friendSoldier("Ann1", "A1", 50) }, { pos = 3, soldier = friendSoldier("Ann3", "A3", 40) },
    { pos = 5, soldier = friendSoldier("Ann5", "A5", 30) }, { pos = 2, soldier = friendSoldier("Ann2", "A2", 20) } } }
end
check(campaign.onClientMessage(2, annRoster()), "roster understood")
local function bobRoster()
  return { t = "roster", soldiers = {
    { pos = 3, soldier = friendSoldier("Bob3", "B3", 20) }, { pos = 1, soldier = friendSoldier("Bob1", "B1", 10) } } }
end
campaign.onClientMessage(3, bobRoster())
-- ---- fair play (coop_integrity.lua): an edited save is marked on its card, or sent away
check(net.seats[2].flags == nil and net.seats[3].flags == nil, "honest rosters: no marks")
do
  local edited = bobRoster()
  edited.soldiers[1].soldier.xp, edited.soldiers[1].soldier.level = 20, 11
  edited.ribs = { 207 }
  campaign.onClientMessage(3, edited)
  local f = net.seats[3].flags
  check(f and #f == 2 and f[1]:find("Bob3: level 11") and f[2]:find("Iron Line without"), "an edited save: marked, with why (" .. table.concat(f or {}, "; ") .. ")")
  check(campaign.friendRosters[3] and campaign.friendRosters[3].soldiers[1].soldier.level == 11, "only marked: his soldiers still come (refuseEdited is off)")
  local isOn, kick, kicked = net.isOn, net.kick, nil
  net.isOn = function(id, d) if id == "refuseEdited" then return true end return isOn(id, d) end
  net.kick = function(seat, why) kicked = { seat, why } end
  campaign.friendRosters[3] = nil
  check(campaign.onClientMessage(3, edited) and kicked and kicked[1] == 3 and kicked[2]:find("edited") and campaign.friendRosters[3] == nil,
    "with refuseEdited on: sent away, and his roster isn't taken (" .. tostring(kicked and kicked[2]) .. ")")
  net.isOn, net.kick = isOn, kick
  campaign.onClientMessage(3, bobRoster())
  check(net.seats[3].flags == nil and campaign.friendRosters[3], "his honest save again: the mark goes")
  -- a soldier this host saw die, back alive
  campaign.integrity.sawFall(player, "333", "B1", "Bob1")
  campaign.onClientMessage(3, bobRoster())
  f = net.seats[3].flags
  check(f and #f == 1 and f[1]:find("Bob1 died"), "a soldier seen die, back alive: marked (" .. table.concat(f or {}, "; ") .. ")")
  player.coopSeenFallen = nil
  campaign.onClientMessage(3, bobRoster())
end

campaign.arrangeSquad()
local seatsOf = {}
for i = 1, 12 do seatsOf[i] = T()[i].coopSeat end
check(table.concat(seatsOf, ",") == "1,1,1,1,2,2,2,2,3,3,3,3" and player.coopSquadTarget == 12, "trio: four each in seat order, 12 in all (" .. table.concat(seatsOf, ",") .. ")")
check(T()[1].coopUid == hostUid[1] and T()[2].coopUid == hostUid[3] and T()[3].coopUid == hostUid[5] and T()[4].coopUid == hostUid[2],
  "host brings roster cards 1, 3, 5 (the top row), then 2")
check(T()[5].name == "Ann1" and T()[6].name == "Ann3" and T()[7].name == "Ann5" and T()[8].name == "Ann2", "Ann brings her top four")
check(T()[9].name == "Bob1" and T()[10].name == "Bob3" and T()[11].coopNew == 1 and T()[12].coopNew == 1,
  "Bob's sorted by position: card 1 before card 3; recruits make up his four")
check(T()[5].faction == "allied" and T()[5].playerControlled == 1 and T()[5].evil == nil, "teammate soldiers sanitized")
check(T()[5].id ~= 1001 or T()[9].id ~= 1001, "duplicate ids re-rolled")
check(player.coopHome[4] and player.coopHome[6] and not player.coopHome[2], "host's cards 4 and 6 stay home")
do
  local grunts = 0
  for _, t in ipairs(T()) do if t.coopGrunt == 1 then grunts = grunts + 1 end end
  check(grunts == 0 and player.coopMission.menFor == 3, "no grunts with teammates; the Germans are sized for three")
end
campaign.retag()
check(T()[6].coopSeat == 2, "retag keeps seats during the mission")

-- ---- faces swapped in the face bar (2026-12-20: the two who swapped were told as fallen):
-- each slot's records go with their soldier, and nobody is told anything
do
  local told = {}
  local was = net.sendTo
  net.sendTo = function(seat, msg) told[#told + 1] = msg end
  T()[5], T()[6] = T()[6], T()[5] -- Ann's 1 and 3 (coop_squad runSwap)
  T()[1], T()[2] = T()[2], T()[1] -- the host's own (the game's drag)
  campaign.watchCasualties()
  check(#told == 0 and next(player.coopMission.fallen) == nil, "a swap kills nobody (" .. #told .. " told)")
  check(player.coopSlotUids[5] == "A3" and player.coopSlotUids[6] == "A1" and player.coopSlotPos[5] == 3 and player.coopSlotPos[6] == 1
    and player.coopSlotFirst[6] == "A1" and player.coopSlotSeats[5] == 2, "Ann's slot records went with her soldiers")
  check(player.coopSlotUids[1] == hostUid[3] and player.coopSlotPos[1] == 3 and player.coopSlotPos[2] == 1, "and the host's")
  T()[5], T()[6] = T()[6], T()[5]
  T()[1], T()[2] = T()[2], T()[1]
  T()[3].health, T()[3].dead = 0, 1 -- swapped back while one of the host's falls
  campaign.watchCasualties()
  check(#told == 0 and player.coopSlotUids[5] == "A1" and player.coopSlotPos[1] == 1, "swapped back: the records back too")
  check(player.coopMission.fallen[hostUid[5]] == true and not player.coopMission.fallen.A1, "the one who fell is the only one fallen")
  T()[3].health, T()[3].dead = 100, 0
  player.coopMission.fallen = {}
  net.sendTo = was
end

-- ---- the battle: host soldiers +10 XP, Ann1 killed, Bob3 killed and replaced on the field
for i = 1, 4 do T()[i].xp = T()[i].xp + 10 end
T()[5].health, T()[5].dead = 0, 1
T()[10] = {} createAlliedSoldier(T()[10]) -- the game's replacement, no coop tags
T()[13] = { faction = "axis", playerControlled = 0 } -- an enemy left in the list
campaign.retag()
check(T()[10].coopSeat == 3, "replacement in Bob's slot is Bob's")

-- ---- settle: host roster back in order, home soldiers +5 (half of 10), results to teammates
local sent = {}
net.sendTo = function(seat, msg) sent[seat] = msg end
local homeXpBefore = player.coopHome[4].xp
campaign.settleMission()
check(T()[1].coopUid == hostUid[1] and T()[3].coopUid == hostUid[3] and T()[2].coopUid == hostUid[2], "host roster back in its order")
check(T()[1].xp == 10 and T()[4].xp == homeXpBefore + 5, "fielded +10, home +5 (half the average)")
check(T()[1].coopSeat == nil and player.coopMission == nil, "battle tags and mission cleared")
check(T()[7] and T()[7].faction == "axis", "non-squad entries kept after the roster")
check(sent[2] and #sent[2].soldiers == 4 and sent[3] and #sent[3].soldiers == 4, "results sent to Ann and Bob")
local annDead
for _, e in ipairs(sent[2].soldiers) do if e.soldier.coopUid == "A1" then annDead = e end end
check(annDead and annDead.pos == 1 and annDead.soldier.dead == 1, "Ann's card 1 comes back killed")
local bobNew
for _, e in ipairs(sent[3].soldiers) do if e.pos == 3 then bobNew = e end end
check(bobNew and type(bobNew.soldier.coopUid) == "string" and bobNew.soldier.coopUid ~= "B3" and bobNew.first == "B3",
  "Bob's card 3 comes back as the replacement, a soldier of his own, for the one who fell")
check(sent[2].soldiers[1].soldier.coopSeat == nil, "no battle tags in what is sent")
do -- our copy of their rosters: nobody who fell would go out again
  local ann = {}
  for _, e in ipairs(campaign.friendRosters[2].soldiers) do ann[e.soldier.coopUid] = true end
  check(not ann.A1 and ann.A3, "Ann's dead soldier is off the host's copy of her roster")
end
campaign.settleMission()
check(#T() == 7, "settling twice changes nothing")

-- ---- a player leaves mid-mission: their soldiers walk off the map; a newcomer comes in
local spawned = {}
spawnAxisTroops = function(x, y, spec)
  spawned[#spawned + 1] = { x = x, y = y }
  T()[#T() + 1] = { faction = "axis", tag = "axis", npc = 1, playerControlled = 0, health = 100, dead = 0, x = x, y = y }
end
local seen = {} -- Germans who have somebody in sight
enemyDetected = function(t) return seen[t] and 1 or 0 end
campaign.arrangeSquad()
player.gameState, player.landed = 0, 1
for i = 1, 12 do T()[i].x = 1000 end -- (out in the field: not back past the start line)
-- ten Germans on the field: two of them in a fight
local germans = {}
for k = 1, 10 do
  germans[k] = { faction = "axis", tag = "axis", npc = 1, playerControlled = 0, health = 100, dead = 0, x = 2000 + k * 100, y = k % 2 == 0 and 100 or 600 }
  T()[#T() + 1] = germans[k]
end
seen[germans[10]], seen[germans[9]] = true, true
check(campaign.menShare(player) == 8, "a player's share of Germans: a quarter of the field's 30 (rounded)")
T()[9].y, T()[10].y = 100, 600
local bob9 = T()[9]
net.seats[3] = nil
campaign.onSeatLeft(3)
check(T()[9].coopLeaving == 1 and T()[9].coopNpc == 1, "Bob's soldiers pull out")
campaign.updateLeavers()
check(T()[9].targety < 0 and T()[10].targety > 720, "each heads for the nearest edge (top / bottom)")
do
  local chasing, fighting = 0, false
  for _, g in ipairs(germans) do if g.coopChase then chasing = chasing + 1 end end
  fighting = germans[10].coopChase or germans[9].coopChase
  check(player.coopMission.menFor == 2 and chasing == 8 and not fighting, "his share of the Germans leaves with him: eight not in a fight")
  campaign.updateLeavers()
  check(germans[8].targety == -200 and germans[7].targety == 920 and germans[8].retreating >= 2, "off the nearest edge")
  germans[8].y = -100
  germans[7].health, germans[7].dead = 0, 1
  campaign.updateLeavers()
  local stillThere, body = false, false
  for _, t in ipairs(T()) do stillThere = stillThere or t == germans[8] body = body or t == germans[7] end
  check(not stillThere and body and not germans[7].coopChase, "off the map: gone (one shot on the way stays where he fell)")
end
campaign.retag()
check(T()[9].coopSeat == 3 and T()[9].coopSquad == nil, "retag leaves the leavers alone")
T()[9].y = -100 -- walked off the top
campaign.updateLeavers()
check(T()[9].coopGone == 1 and T()[9].x == -9999 and T()[9].playerControlled == 0, "off the map: taken off")
check(T()[10].coopLeaving == 1, "the others are still walking")
-- Cid joins during the mission: his roster alone brings nobody; DEPLOY on the pre-join screen does
-- (not on Omaha Beach: there he would come by boat, tried in gametest)
player.gainz = 3
net.seats[3] = { name = "Cid", steamId = "444" }
campaign.onClientMessage(3, { t = "roster", soldiers = {
  { pos = 1, soldier = friendSoldier("Cid1", "C1", 5) }, { pos = 3, soldier = friendSoldier("Cid3", "C3", 5) } } })
check(T()[9] == bob9, "his roster alone brings nobody in")
check(campaign.onClientMessage(3, { t = "joinFight", n = 4 }), "DEPLOY understood")
check(T()[9] == bob9 and campaign.friendRosters[3].deploy, "no room for his two yet (one slot free, the squad full): he waits")
for i = 10, 12 do T()[i].y = 900 end
spawned = {}
campaign.updateLeavers()
check(T()[9].name == "Cid1" and T()[10].name == "Cid3" and T()[9].coopSeat == 3 and T()[10].coopPos == 3, "once Bob's are off the map, Cid's two come in")
check((T()[9].y == -40 or T()[9].y == 760) and T()[9].targety > 0 and T()[9].targety < 720 and T()[9].x >= 360,
  "near the front, from the top or the bottom edge")
do
  local parked = false
  for i = 13, #T() do parked = parked or T()[i] == bob9 end
  check(parked, "the parked leaver moved out of the squad slots")
end
check(#spawned == 8 and player.coopMission.menFor == 3, "eight more Germans come in with him, ahead of the front")
sent = {}
player.gameState = 1
campaign.settleMission()
check(sent[3] and #sent[3].soldiers == 2 and sent[3].soldiers[1].soldier.coopUid == "C1", "Cid gets his soldiers' results")
local leftovers = 0
for _, t in ipairs(T()) do if t.coopNpc == 1 then leftovers = leftovers + 1 end end
check(leftovers == 0, "Bob's soldiers are gone after the mission")
check(#T() >= 6 and T()[1].coopUid == hostUid[1], "host roster fine after a leaver")

-- ---- the host looks at SOLDIERS 7-12 on the mission report while a teammate's roster comes in (a player's report,
-- 2026-12-30: the host's four came home as copies of two of each teammate's)
for _, leaveOn in ipairs({ 2, 1 }) do
  local page = "settled from page " .. leaveOn
  net.seats[3] = { name = "Bob", steamId = "333" }
  campaign.onClientMessage(2, annRoster())
  campaign.onClientMessage(3, bobRoster())
  local before = {}
  for i = 1, 6 do before[i] = T()[i].coopUid end
  campaign.arrangeSquad()
  campaign.sendResults()
  campaign.setPage(2)
  check(T()[1].name == "Ann5" and T()[7].coopUid == before[1], page .. ": the second page shows slots 7 to 12 first")
  campaign.onClientMessage(2, annRoster()) -- (she left the report and changed something)
  check(player.coopSlotSeats[1] == 2 and player.coopSlotSeats[7] == 1 and player.coopSlotUids[7] == before[1] and player.coopSlotFirst[7] == before[1],
    page .. ": every slot's records are still its soldier's")
  campaign.setPage(leaveOn)
  campaign.settleMission()
  campaign.setPage(1)
  local after = {}
  for i = 1, 6 do after[i] = T()[i].coopUid end
  check(table.concat(after, " ") == table.concat(before, " "), page .. ": the host's own six come home (" .. table.concat(after, " ") .. ")")
end
do -- a save that has such copies already: they get ids of their own, the player's own men keep theirs
  local profile = require("includes/mods/mnb_coop/coop_profile")
  local was, p = profile.steamId, { deployedTroops = {} }
  profile.steamId = function() return "111" end
  local uids = { "222:1767000000:5", "111:1767000000:6", "333:1767000000:7", "111:1767000000:8", "local:1767000000:9", "A1" }
  for i = 1, 6 do p.deployedTroops[i] = {} createAlliedSoldier(p.deployedTroops[i]) p.deployedTroops[i].coopUid = uids[i] end
  campaign.normalize(p)
  local t = p.deployedTroops
  check(t[1].coopUid:sub(1, 4) == "111:" and t[3].coopUid:sub(1, 4) == "111:", "copies of teammates' men get their own ids")
  check(t[2].coopUid == uids[2] and t[4].coopUid == uids[4] and t[5].coopUid == uids[5] and t[6].coopUid == uids[6], "everyone else keeps his")
  profile.steamId = was
end

-- ---- alone: four and two grunts; a teammate comes in, the grunts pull out; alone again, they come back
do
  local all = {}
  net.sendTo = function(seat, msg) all[#all + 1] = { seat = seat, msg = msg } sent[seat] = msg end
  net.seats = { { name = "Host", steamId = "111" } }
  campaign.friendRosters[2], campaign.friendRosters[3] = nil, nil
  campaign.arrangeSquad()
  player.gameState, player.landed = 0, 1
  check(player.coopSquadTarget == 6 and T()[5].coopGrunt == 1 and T()[6].coopGrunt == 1 and T()[5].coopPos == nil and T()[5].coopSeat == 1,
    "alone: four of the roster and two grunts")
  check(T()[5].health == 100 and #T()[5].perks == 0 and T()[5].maxSave == 0, "a grunt: 100 health, no perks, no veterancy saves")
  -- (this test's soldiers are made without a skill: give the four one and make a grunt for them)
  for k = 1, 4 do T()[k].skill = 20 + k * 10 T()[k].xp = 60 T()[k].level = 7 end
  local made = campaign._gruntLike({ xp = 0, level = 1, skill = 20 }, { T()[1], T()[2], T()[3], T()[4] })
  check(made.skill == 45 and made.xp == 0 and made.level == 1,
    ("a grunt aims as well as the squad's middle man (skill %s, wanted 45) and levels up from 0 (xp %s)"):format(tostring(made.skill), tostring(made.xp)))
  local g = campaign._gruntLike({ xp = 0, level = 1, skill = 20 }, { { skill = 30 }, { skill = 60 }, { skill = 35 }, { skill = 99, coopGrunt = 1 } })
  check(g.skill == 35, "the median: 30, 35, 60 gives 35; another grunt doesn't count")
  g = campaign._gruntLike({ xp = 0, level = 1, skill = 20 }, { { skill = 30 }, { skill = 40 }, { skill = 31 }, { skill = 50 } })
  check(g.skill == 36, "an even count: the two middle ones' average (35.5 rounds to 36)")
  g = campaign._gruntLike({ xp = 0, level = 1, skill = 20 }, {})
  check(g.xp == 0 and g.level == 1 and g.skill == 20, "nobody to match: the grunt as the game made him")
  check(player.coopHome[4] and player.coopHome[6] and player.coopMission.menFor == 1, "cards 4 and 6 at home; the Germans sized for one")
  player.cimetery = {}
  T()[5].health, T()[5].dead = 0, 1
  player.cimetery[1] = T()[5] -- (the game buries him)
  campaign.watchCasualties()
  check(#player.cimetery == 0, "a fallen grunt is off the memorial")
  net.seats[2] = { name = "Ann", steamId = "222" }
  campaign.onClientMessage(2, annRoster())
  spawned = {}
  campaign.onClientMessage(2, { t = "joinFight", n = 3 })
  check(player.coopSquadTarget == 9 and T()[7].coopSeat == 2 and T()[9].coopSeat == 2 and T()[9].name == "Ann5",
    "Ann comes in with the three she picked: the squad grows to 9")
  campaign.updateLeavers()
  check(T()[6].coopLeaving == 1 and T()[5].coopLeaving == nil, "the grunt still standing pulls out")
  check(player.coopMission.menFor == 2 and #spawned == 8, "eight more Germans for her")
  T()[6].y = 900
  campaign.updateLeavers()
  net.seats[2] = nil
  campaign.onSeatLeft(2)
  campaign.updateLeavers()
  local back = {}
  for i = 1, player.coopSquadTarget do if T()[i].coopGrunt == 1 and T()[i].coopNpc ~= 1 and T()[i].health > 0 then back[#back + 1] = T()[i] end end
  check(#back == 2 and back[1].x >= 360 and (back[1].y == -40 or back[1].y == 760) and back[1].coopSeat == 1,
    "alone again: two grunts come back near the front, from the top or the bottom edge")
  check(player.coopMission.menFor == 1, "and her Germans leave with her")
  -- ---- settled: the grunts are gone, nobody's
  all = {}
  player.gameState = 1
  campaign.settleMission()
  local grunts = 0
  for _, t in ipairs(T()) do if t.coopGrunt == 1 then grunts = grunts + 1 end end
  check(grunts == 0 and T()[5].coopUid == hostUid[5] and T()[6].coopUid == hostUid[6], "after the mission: no grunts, the roster as it was")

  -- ---- the command tree (coop_command.lua): the host's own, alone, then a teammate's
  do
    local seats, wasOn = net.seats, campaign.command.ENABLED
    campaign.command.ENABLED = true -- (switched off in the release for now; its rules are still tested)
    net.seats = { { name = "Host", steamId = "111" } }
    for i = 1, 6 do T()[i].skill = 30 + i * 5 end -- (cards 1, 3, 5, 2 go: 35, 45, 55, 40)
    player.coopCommand = { earned = 20, ranks = { grunt = 2, picked = 3, hardened = 2, oldHands = 1, hospital = 2 } }
    campaign.arrangeSquad()
    player.gameState = 0
    local g = {}
    for i = 1, player.coopSquadTarget do if T()[i].coopGrunt == 1 then g[#g + 1] = T()[i] end end
    check(#g == 4 and player.coopSquadTarget == 8, "Extra Grunt 2: alone, four grunts (" .. #g .. ")")
    check(g[1].skill == 43 + 12 and g[4].skill == 55, "Picked Men 3: the middle man's 43, +12 (" .. tostring(g[1].skill) .. ")")
    check(g[1].save == 2 and g[1].maxSave == 2, "Hardened Grunts 2: two veterancy saves each")
    campaign.commandStart()
    check(T()[1].save == 1 and T()[4].save == 1 and g[1].save == 2, "Old Hands: one more veterancy save for his soldiers, not for grunts")
    campaign.tallyEarned(T()[1], 70)
    campaign.tallyEarned(g[1], 300) -- (nobody's)
    T()[2].health = 40
    local hurt = T()[2].coopUid
    player.gameState = 1
    campaign.settleMission()
    local c = player.coopCommand
    check(c.earned == 21 and math.abs(c.bank - 20) < 1e-6, ("70 XP earned: one point, 20 in the bank (%s, %s)"):format(tostring(c.earned), tostring(c.bank)))
    local healed
    for pos = 1, 6 do local s = campaign.cardSoldier(player, pos) if s.coopUid == hurt then healed = s.health end end
    check(healed == 90, "Field Hospital 2: the wounded man came home and healed 50 (" .. tostring(healed) .. ")")

    -- a teammate's tree comes with his roster and works on his soldiers; his points go with his results
    net.seats = { { name = "Host", steamId = "111" }, { name = "Ann", steamId = "222" } }
    local r = annRoster()
    r.command = { radio = 2, steady = 9, bogus = 1, medics = 1, vests = 1 }
    r.cmdEarned = 4
    campaign.onClientMessage(2, r)
    check(next(campaign.friendRosters[2].command) == nil, "a tree spending more points than he says he earned: none at all")
    r.cmdEarned = 9
    campaign.onClientMessage(2, r)
    local fr = campaign.friendRosters[2].command
    check(fr.radio == 2 and fr.steady == 2 and fr.medics == 1 and fr.bogus == nil and fr.vests == nil,
        "his tree, cleaned (Flak Vests needs 6 above it: he has 5)")
    player.coopCommand = nil
    campaign.arrangeSquad()
    player.gameState = 0
    campaign.commandStart()
    local ann, mine
    for i = 1, player.coopSquadTarget do
      if T()[i].coopSeat == 2 and not ann then ann = T()[i] elseif T()[i].coopSeat == 1 and not mine then mine = T()[i] end
    end
    local function ourBuff(t) for _, b in ipairs(type(t.buff) == "table" and t.buff or {}) do if b.coopCommand then return b end end end
    check(ourBuff(ann) and ourBuff(ann).pinResist == 20 and not ourBuff(mine), "Steady Nerves on his soldiers, nothing on mine")
    campaign.tallyEarned(ann, 70)
    all = {}
    player.gameState = 1
    campaign.sendResults()
    local res
    for _, s in ipairs(all) do if s.msg.t == "results" then res = s.msg end end
    check(res and res.earned == 70, "his results carry the XP his soldiers earned (" .. tostring(res and res.earned) .. ")")
    local stripped = true
    for _, e in ipairs(res and res.soldiers or {}) do if ourBuff(e.soldier) or e.soldier.coopRadio then stripped = false end end
    check(stripped, "and his soldiers go home without the tree's buff")
    campaign.settleMission()
    net.seats = seats
    net.seats[2] = nil
    campaign.command.ENABLED = wasOn
  end

  -- ---- a player pulls back alone: home with what he earned, no day lost, and he watches the rest
  local clock, at = love.timer.getTime, 1000
  love.timer.getTime = function() return at end
  net.seats[2] = { name = "Ann", steamId = "222" }
  campaign.onClientMessage(2, annRoster())
  campaign.arrangeSquad()
  player.gameState = 0
  check(player.coopSquadTarget == 8, "a duo: eight")
  for i = 1, 8 do T()[i].x = 1000 end
  campaign.updateFight()
  for i = 5, 8 do T()[i].x = 200 end
  T()[5].xp = 77
  campaign.updateFight()
  at = 1000.5
  campaign.updateFight()
  check(T()[5].coopLeaving == nil, "not after half a second")
  at = 1001.5
  all = {}
  campaign.updateFight()
  check(T()[5].coopLeaving == 1 and T()[5].coopExitX == -200 and T()[8].coopNpc == 1, "after a second behind the start line: her soldiers leave by the left edge")
  local res, back2
  for _, s in ipairs(all) do if s.msg.t == "results" then res = s.msg elseif s.msg.t == "pulledBack" then back2 = true end end
  check(res and #res.soldiers == 4 and res.soldiers[1].soldier.xp == 77 and back2, "she gets her soldiers' results at once")
  check(player.coopMission.retreated["222"] and player.coopMission.menFor == 1, "her Germans go with her")
  do
    local g = 0
    for i = 1, player.coopSquadTarget do if T()[i].coopGrunt == 1 and T()[i].coopNpc ~= 1 and T()[i].coopSeat == 1 then g = g + 1 end end
    check(g == 2, "the host, left alone in a battle that started with two, gets his two grunts")
  end
  all = {}
  campaign.onClientMessage(2, { t = "joinFight", n = 4 })
  check(all[1] and all[1].msg.t == "joinNo" and all[1].msg.why:find("pulled back"), "she can't come back into this battle")
  -- everyone back: the game's own retreat, not ours
  campaign.settleMission()
  campaign.onClientMessage(2, annRoster())
  campaign.arrangeSquad()
  player.gameState = 0
  for i = 1, 8 do T()[i].x = 1000 end
  campaign.updateFight()
  for i = 1, 8 do T()[i].x = 200 end
  at = 1003
  campaign.updateFight()
  at = 1005
  campaign.updateFight()
  check(T()[1].coopLeaving == nil and T()[5].coopLeaving == nil, "everyone back together: nobody pulls back alone")
  -- the host alone: his four come home from the battle with what they earned
  for i = 5, 8 do T()[i].x = 1000 end
  T()[1].xp = 55
  local uid1 = T()[1].coopUid
  at = 1006
  campaign.updateFight()
  at = 1008
  campaign.updateFight()
  check(T()[1].coopLeaving == 1 and player.coopMission.backHome and player.coopMission.backHome[1], "the host pulls back alone")
  player.gameState = 1
  campaign.settleMission()
  check(T()[1].coopUid == uid1 and T()[1].xp == 55 and T()[1].coopNpc == nil, "his soldier is home with his XP")
  love.timer.getTime = clock
  net.seats = { { name = "Host", steamId = "111" }, { name = "Ann", steamId = "222" }, { name = "Bob", steamId = "333" } }
end

-- ---- Squad screen: right-drag card 1 onto card 4 swaps them
menuPage = 3
local u1, u4 = T()[1].coopUid, T()[4].coopUid
check(campaign.squadPress(60, 200, 2), "press on card 1")
check(campaign.squadRelease(290, 450, 2), "drop on card 4")
check(T()[1].coopUid == u4 and T()[4].coopUid == u1, "cards 1 and 4 swapped")
check(campaign.isGoing(1) and campaign.isGoing(3) and campaign.isGoing(5) and campaign.isGoing(2) and not campaign.isGoing(4)
  and not campaign.isGoing(6), "four go, whoever plays: the top row and card 2")

-- ---- who goes, picked in the ready room: two cards trade places
check(campaign.swapCards(1, 2) and T()[2].coopUid == u4 and campaign.swapCards(1, 2), "two cards trade places")

-- ---- what a battle pays (1.7.0): by difficulty, and by where it is against the soldier's own war; no caps
local ops = require("includes/mods/mnb_coop/coop_operations")
floatyText = function() end
local wrapped = campaign.wrapGiveXp(function(s, n) s.xp = (s.xp or 0) + n end)
player.gameType, player.gameState = 0, 0
local s = T()[1]
local function rate(diff, sector, xp)
  player.coopOp, player.coopMission, s.xp = { sector = sector or 1, diff = diff }, {}, 0
  wrapped(s, xp or 100)
  return s.xp
end
check(rate(1) == 50 and rate(2) == 100 and rate(3) == 150 and rate(4) == 200 and rate(5) == 200,
  "EASY x0.5, NORMAL x1, HARD x1.5, BRUTAL and MASTER x2")
player.coopOp, player.coopMission, s.xp = { sector = 1, diff = 2 }, {}, 200
wrapped(s, 10)
check(s.xp == 210, "no level cap: a level 11 veteran still earns")
do
  local realCoop = mnbCoop
  mnbCoop = { squad = { ownerOf = function() return 2 end } }
  campaign.friendRosters[2] = { at = 1 } -- Ann's own war is on Omaha (Normandy)
  check(rate(2, 10) == 150, "two areas ahead of her own war (the West Wall): +50%")
  check(rate(4, 10) == 300, "and on BRUTAL: x3")
  campaign.friendRosters[2] = { at = 10 } -- her war at Aachen, the battle back in Normandy
  check(rate(2, 3) == 75, "behind her own war: -25%")
  campaign.friendRosters[2] = { at = 3 }
  check(rate(2, 4) == 100, "the same area: no change")
  campaign.friendRosters[2], mnbCoop = nil, realCoop
end
player.coopOp, player.coopMission, s.xp = { sector = 1, diff = 1 }, {}, 0
campaign.plainXp = true
wrapped(s, 10)
campaign.plainXp = false
check(s.xp == 10, "XP not earned in the battle (the home soldiers' half) is paid as it is")
player.coopMission, player.coopOp = nil, nil
player.gameType, s.xp = 1, 0
wrapped(s, 50)
check(s.xp == 50, "Classic is untouched")
player.gameType, player.gameState = 0, 1

-- ---- assist XP: a hit gives the other players' soldiers nearby a tenth of its worth
do
  local realGive, realCoop, realTroops, realRole, realSeats = giveXp, mnbCoop, player.deployedTroops, net.role, net.seats
  mnbCoop = { squad = { ownerOf = function(t) return t.seat end } }
  giveXp = wrapped
  net.role, net.seats = "host", { { name = "Host" }, { name = "Ann" } }
  local function man(seat, level, x, over)
    local t = { seat = seat, level = level, xp = (level - 1) * 10, x = x, y = 0, health = 100, dead = 0, faction = "allied", playerControlled = 1 }
    for k, v in pairs(over or {}) do t[k] = v end
    return t
  end
  local start
  local function field(cap)
    local f = { vet = man(1, 5, 0), vet2 = man(1, 1, 10), new = man(2, 1, 100), new2 = man(2, 2, 1900), far = man(2, 1, 2100),
                down = man(2, 1, 50, { health = 5 }), npc = man(nil, 1, 60) }
    player.deployedTroops = { f.vet, f.vet2, f.new, f.new2, f.far, f.down, f.npc }
    player.coopMission, player.gameState = { cap = cap }, 0
    start = {}
    for k, t in pairs(f) do start[k] = t.xp end
    return f
  end
  local function got(f, k) return math.floor((f[k].xp - start[k]) * 1000 + 0.5) / 1000 end
  -- a hit of 100 damage, as the game works it out: damage/10/level
  local shoot = campaign.wrapHit(function(t) giveXp(t, 100 / 10 / t.level) return "done" end)
  local f = field(11)
  check(shoot(f.vet) == "done" and got(f, "vet") == 2, "the shooter keeps all of his")
  check(got(f, "new") == 1 and got(f, "new2") == 0.5, "Ann's men get a tenth, by their own level")
  check(got(f, "far") == 0 and got(f, "down") == 0 and got(f, "npc") == 0 and got(f, "vet2") == 0, "not the far, the downed, the allies, or his own squad")
  f = field(11)
  player.coopOp = { sector = 1, diff = 1 } -- EASY
  shoot(f.vet)
  check(got(f, "vet") == 1 and got(f, "new") == 0.5, "on EASY both the hit and the assist pay half")
  player.coopOp = nil
  f = field(11)
  shoot(f.new)
  check(got(f, "vet") == 0.2 and got(f, "new") == 10 and got(f, "new2") == 0, "it works both ways")
  f = field(11)
  giveXp(f.vet, 3)
  check(got(f, "new") == 0, "other XP (no hit) isn't shared")
  local star = campaign.wrapGroupXp(function() for _, t in ipairs(player.deployedTroops) do giveXp(t, 1) end end)
  campaign.wrapHit(function() star() end)(f.vet)
  check(got(f, "new") == 1 and got(f, "vet") == 4, "nor is group XP, which everybody has already")
  local ok = pcall(campaign.wrapHit(function() error("x") end), f.vet)
  giveXp(f.vet, 1)
  check(not ok and got(f, "new") == 1, "an error in a hit leaves nothing behind")
  net.seats = { { name = "Host" } }
  f = field(11)
  shoot(f.vet)
  check(got(f, "new") == 0, "alone: the game's rule")
  giveXp, mnbCoop, player.deployedTroops, net.role, net.seats = realGive, realCoop, realTroops, realRole, realSeats
  player.coopMission, player.gameState = nil, 1
end

-- ---- D-Day: veterans keep their perks and rifle, rookies get the game's
local vet, rookie = T()[1], T()[2]
vet.xp, vet.perks, vet.weapon = 30, { 5, 7 }, { tag = "bar" }
rookie.xp, rookie.perks = 0, { 1 }
local kept = campaign.stashVeterans()
vet.perks, vet.weapon, rookie.perks = { 9 }, { tag = "m1" }, { 3 } -- what preGameAdmin does on D-Day
campaign.restoreVeterans(kept)
check(vet.perks[1] == 5 and vet.perks[2] == 7 and vet.weapon.tag == "bar", "veteran keeps perks and weapon")
check(rookie.perks[1] == 3, "rookie gets the D-Day perk")

-- ---- an edited save can't bring a god soldier
local god = campaign.sanitize({ xp = 99999, level = 40, skill = 999, health = 5000, maxHealth = 9000, promo = 50 })
check(god.xp == 10000 and god.level == 11 and god.skill == 150 and god.maxHealth == 400 and god.health == 400 and god.promo == 11,
  "impossible values clamped")
-- crafted names the game would look up as sprites/texts: replaced by safe ones
spec_medic, spec_, allied_idle, face_eyes2, perk_1, perk_2, award5 = {}, {}, {}, {}, {}, {}, {}
local savedWC = weaponCreator
weaponCreator = function(w, tag)
  w.tag = (tag == "m1" or tag == "tommy") and tag or "k98"
  w.damage, w.maxAmmo = 40, 8
end
local bad = campaign.sanitize({ spec = "medic", state = "nope", eyes = 2, nose = 99, perks = { 1, 2, 999, "x" },
  awards = { { name = "Star", icon = 5, called = 0 }, { name = "Bad", icon = 4000 } },
  weapon = { tag = "tommy", damage = 99999, ammo = 500 }, name = ("N"):rep(500), stress = 1 / 0 })
check(bad.spec == "medic" and bad.state == "idle" and bad.eyes == 2 and bad.nose == 1, "spec/state/face: known ones kept, others reset")
check(#bad.perks == 2 and #bad.awards == 1 and bad.awards[1].icon == 5, "only perks and awards the game has pictures for")
check(bad.weapon.tag == "tommy" and bad.weapon.damage == 40 and bad.weapon.ammo == 8, "weapon rebuilt from its tag (no crafted damage)")
check(#bad.name == 40 and bad.stress == 0, "long names cut, infinite numbers zeroed")
check(campaign.sanitize({ spec = "hacker" }).spec == "", "an unknown spec becomes none")
weaponCreator = savedWC
spec_medic, spec_, allied_idle, face_eyes2, perk_1, perk_2, award5 = nil, nil, nil, nil, nil, nil, nil

-- ---- mission start: a teammate's soldier far from the host's (an old position, or the
-- game's x 12650 for one with none) is put beside the host's soldiers
do
  local saveSeats = player.coopSlotSeats
  player.coopSlotSeats = { 1, 2, 1, 2, 1, 1 }
  for i = 1, 6 do T()[i].x, T()[i].y = 150 + i * 10, 400 end
  T()[2].x = 12650
  T()[4].x = nil
  local nearX = T()[6].x
  campaign.placeExtras(false)
  check(math.abs(T()[2].x - 187) <= 41 and math.abs(T()[4].x - 187) <= 41 and T()[6].x == nearX,
    "a teammate's soldier on the far right (or with no position) starts beside the host's; the rest stay")
  player.coopSlotSeats = saveSeats
end

-- ---- New war: day 1 again, the six soldiers and the career come along
player.dayz, player.gainz = 30, 25
player.rank, player.experience, player.skill, player.ribs, player.mnb2Rank = 5, 9000, { { id = 7 } }, { 3, 4 }, 2
local uids = {}
for i = 1, 6 do uids[i] = T()[i].coopUid end
local xpBefore = T()[3].xp
check(campaign.newWar(), "new war")
check(player.gainz == 1 and player.dayz == 1 and player.gameState == 1, "back at day 1")
check(player.rank == 5 and player.experience == 9000 and player.skill[1].id == 7 and #player.ribs == 2 and player.mnb2Rank == 2,
  "the career stays: rank, XP, abilities, ribbons, Classic rank")
check(T()[1].coopUid == uids[1] and T()[6].coopUid == uids[6] and T()[3].xp == xpBefore, "the six soldiers came along with their XP")
local backup = false
for _, f in ipairs(love.filesystem.getDirectoryItems("coop/campaign")) do if f:match("%.war%d+$") then backup = true end end
check(backup, "the old war kept as a backup")
-- a save left in the middle of a mission: New war closes the mission (soldiers home) and goes ahead
player.coopMission = { gainz = 1, seats = { true } }
player.coopSquadTarget = 6
player.coopSlotSeats, player.coopSlotPos = { 1, 1, 1, 1, 1, 1 }, { 1, 2, 3, 4, 5, 6 }
local uid1 = T()[1].coopUid
player.dayz, player.gainz = 9, 7
check(campaign.newWar(), "new war from a save with a mission under way")
check(player.coopMission == nil and player.gainz == 1 and T()[1].coopUid == uid1, "mission closed, day 1, soldiers kept")
-- German Side: the career not showing, and which one shows, come along in a new war...
player.gsWantSide, player.gsMirror = "german", { maxWave = 50, ribs = { 67 } }
check(campaign.newWar() and player.gsWantSide == "german" and player.gsMirror and player.gsMirror.maxWave == 50,
  "new war: both of German Side's careers stay")
-- new career: rank and ribbons start over, the war and the soldiers stay
player.dayz, player.gainz = 12, 9
check(campaign.restart("career"), "new career")
check(player.dayz == 12 and player.gainz == 9 and T()[1].coopUid == uid1, "new career: the war and soldiers stay")
check((player.rank or 0) == 0 and (player.experience or 0) == 0 and #(player.ribs or {}) == 0 and (player.mnb2Rank or 0) == 0,
  "new career: rank, XP, ribbons, Classic rank start over")
check(player.gsMirror == nil and player.gsWantSide == nil, "new career: on both of German Side's sides") -- (...and go in a new career)
-- new squad: six rookies, the war and the career stay
player.rank = 4
check(campaign.restart("squad"), "new squad")
local anyOld = false
for i = 1, 6 do if T()[i] and T()[i].coopUid == uids[i] then anyOld = true end end
check(not anyOld and #T() >= 6 and player.dayz == 12 and player.rank == 4, "new squad: new soldiers, war and career stay")
-- fresh start: day 1 with new rookies
check(campaign.newWar(true), "fresh start")
local sameAny = false
for i = 1, 6 do if T()[i] and T()[i].coopUid ~= nil and T()[i].coopUid == uids[i] then sameAny = true end end
check(player.gainz == 1 and #T() >= 6 and not sameAny, "fresh start: day 1, six new soldiers")
campaign.exit()

-- ---- the teammate's side: results land in their own co-op save
net.role, net.mySeat = "client", 2
local toHost = {}
net.sendToHost = function(msg) toHost[#toHost + 1] = msg end
local before
campaign.withProfile(function(p) before = campaign.copyData(p.deployedTroops, 0) end)
local res = { t = "results", day = 9, soldiers = {
  { pos = 1, soldier = (function() local s = campaign.copyData(before[1], 0) s.xp = s.xp + 8 return s end)() },
  { pos = 3, soldier = (function() local s = campaign.copyData(before[3], 0) s.dead, s.health = 1, 0 return s end)() },
} }
mnbCoop = { battle = { viewing = true } }
local mirror = player
campaign.applyResults(res) -- also while the report is still open
check(player == mirror, "results don't touch the battle on screen")
mnbCoop.battle.viewing = false
local after, cim
campaign.withProfile(function(p) after = campaign.copyData(p.deployedTroops, 0) cim = #(p.cimetery or {}) end)
check(after[1].coopUid == before[1].coopUid and after[1].xp == before[1].xp + 8, "card 1 came back with +8 XP")
check(after[3].coopUid ~= before[3].coopUid and after[3].xp == 0, "card 3 fell: a recruit takes the place")
check(cim >= 1, "the fallen soldier is on the memorial")
check(after[2].xp == before[2].xp + 4 and after[6].xp == before[6].xp + 4, "home soldiers +4 (half of 8)")
check(#toHost >= 1 and toHost[#toHost].t == "roster" and #toHost[#toHost].soldiers == 6, "the updated roster sent to the host, all six in order")

-- ---- a soldier dies in the battle: gone at once, whatever happens to the battle after it
local function look()
  local t, c
  campaign.withProfile(function(p) t, c = campaign.copyData(p.deployedTroops, 0), campaign.copyData(p.cimetery, 0) end)
  return t, c
end
local r0, c0 = look()
local body = campaign.copyData(r0[1], 0)
body.dead, body.health, body.dateOfDeath, body.locationOfDeath = 1, -4, 108, "Aachen"
toHost = {}
local letter = "Dear Doe family,\n\n" .. ("He was a good man. "):rep(40)
campaign.onFallen({ t = "kia", uid = r0[1].coopUid, soldier = body, day = 108, letter = { home = letter, service = "3 patrols" } })
local r1, c1 = look()
check(c1[#c1].letterHome == letter and c1[#c1].letterService == "3 patrols", "his letter home is on his cross, whole")
campaign.onHostMessage({ t = "letters", list = { { uid = r0[1].coopUid, home = letter .. "\n\nThe end." } } })
c1 = select(2, look())
check(c1[#c1].letterHome == letter .. "\n\nThe end.", "and the finished one, when the mission is over")
check(r1[1].coopUid ~= r0[1].coopUid and campaign.isAlive(r1[1]), "kia: a recruit takes his card")
check(#c1 == #c0 + 1 and c1[#c1].locationOfDeath == "Aachen" and c1[#c1].dateOfDeath == 108, "he is on the memorial with the place and day")
check(#toHost == 1, "and the host gets the new roster")
campaign.onFallen({ t = "kia", uid = r0[1].coopUid, soldier = body, day = 108 })
local r2, c2 = look()
check(r2[1].coopUid == r1[1].coopUid and #c2 == #c1, "told twice: nothing more happens")
-- the mission ends: the game had sent a replacement in for him
local function gameSoldier(uid, xp)
  local d = {}
  createAlliedSoldier(d)
  d.coopUid, d.xp = uid, xp
  return d
end
local third = campaign.copyData(r0[3], 0)
third.xp = third.xp + 4
campaign.applyResults({ t = "results", day = 109, cap = 8, soldiers = {
  { pos = 1, first = r0[1].coopUid, soldier = gameSoldier("new1", 7) }, { pos = 3, first = r0[3].coopUid, soldier = third },
  { pos = 5, first = "someoneElses", soldier = gameSoldier("new2", 9) } } })
local r3, c3 = look()
check(r3[1].coopUid == "new1" and r3[1].xp == 7, "the replacement gets the fallen soldier's card, not the recruit's help")
check(r3[3].coopUid == r0[3].coopUid and r3[3].xp == r0[3].xp + 4, "the other came back with his XP")
check(r3[5].coopUid == r0[5].coopUid and #c3 == #c2, "a soldier who was never on this roster changes nothing")
-- the host fielded an older roster (a New squad since): nobody comes back, nobody is buried
campaign.withProfile(function(p)
  for i = 1, 6 do p.deployedTroops[i] = gameSoldier("fresh" .. i, 0) end
end)
campaign.applyResults({ t = "results", day = 109, soldiers = {
  { pos = 1, first = "new1", soldier = gameSoldier("new1", 12) },
  { pos = 3, first = r0[3].coopUid, soldier = (function() local d = gameSoldier(r0[3].coopUid, 0) d.dead, d.health = 1, -3 return d end)() } } })
local r4, c4 = look()
local fresh = true
for i = 1, 6 do fresh = fresh and r4[i].coopUid == "fresh" .. i end
check(fresh and #c4 == #c3, "results for an older roster: the new squad stays as it is")
-- any change of the roster reaches the host by itself
player = { name = "real", gameType = 0, bloop = 0 }
check(campaign.enter(), "the teammate opens the co-op save")
campaign.watchRoster()
toHost = {}
local clock = love.timer.getTime
local ahead = 0
love.timer.getTime = function() return clock() + ahead end
ahead = 2
campaign.watchRoster()
check(#toHost == 0, "nothing changed: nothing sent")
player.deployedTroops[1].name = "Renamed"
ahead = 4
campaign.watchRoster()
check(#toHost == 1 and toHost[1].soldiers[1].soldier.name == "Renamed", "a new name: the host gets it")
check(campaign.restart("squad"), "new squad")
ahead = 6
campaign.watchRoster()
check(#toHost == 2 and toHost[2].soldiers[1].soldier.coopUid == player.deployedTroops[1].coopUid, "a new squad: the host gets that one too")
love.timer.getTime = clock
-- a win with the host, as it counts on this player's own map (1.7.0: forward only)
campaign.onFront({ sector = 10, diff = 3 })
check(ops.progress(player).w[10] == 0 and ops.progress(player).w[1] == 0 and not ops.landed(player),
  "not landed on Omaha yet: a win in Aachen counts for nothing")
campaign.onFront({ sector = 1, diff = 2 })
check(ops.secured(player, 1) and ops.landed(player) and player.coopOriginalsDue == 1, "Omaha won: landed")
campaign.awardOriginals(player)
local ogs = 0
for pos = 1, 6 do
  for _, a in ipairs(campaign.cardSoldier(player, pos).awards or {}) do if a.name == "Original Six" then ogs = ogs + 1 end end
end
check(ogs == 6 and player.coopOriginalsDue == nil, "the Original Six award for all six on the roster")
campaign.onFront({ sector = 10, diff = 3 })
check(ops.progress(player).w[2] == 1 and ops.progress(player).w[10] == 0 and ops.current(player) == 3,
  "a win in a teammate's Aachen, ahead of this war: one win in his own sector (Aure), no skipping")
campaign.onFront({ sector = 2, diff = 3 })
check(ops.progress(player).w[3] == 0, "a win behind his war counts for nothing")
campaign.onFront({ sector = 3, diff = 4 })
check(ops.progress(player).w[3] == 1 and ops.progress(player).b[3] == 4, "a win in his own sector counts")
-- the co-op campaign's ribbons (1.7.0, topic 8), on the teammate's own save
do
  local R = require("includes/mods/mnb_coop/coop_ribbons")
  local pts = tonumber(player.coopStats and player.coopStats.diffPoints) or 0
  check(pts == 3 + 2 + 3 + 3 + 4, "every mission won counts its difficulty's points, wherever it was (" .. pts .. ")")
  local w3 = ops.progress(player).w[3]
  campaign.onFront({ sector = 3, diff = 3, won = true, kind = "hold" })
  check(R.hasOn(player, 209) and ops.progress(player).w[3] == w3, "a teammate's Hold won: the Relief Column, and no win on his map")
  campaign.onFront({ sector = 3, diff = 3, won = true, kind = "hold", own = true })
  player.coopStats.diffPoints = 33
  campaign.onFront({ sector = 7, diff = 1, won = false })
  check(not R.hasOn(player, 204), "a loss: no points")
  local a0 = ops.ahead(player)
  player.coopAhead = 9
  campaign.onFront({ sector = 3, diff = 1, won = true, kind = "first" })
  check(R.hasOn(player, 204) and not R.hasOn(player, 205), "34 points: Front Line Service, the first tier")
  check(ops.ahead(player) == 10 and R.hasOn(player, 210), "10 days ahead: Ten Days Ahead")
  check(math.abs(R.xpBonus(player.ribs) - 0.05) < 1e-9, "its +5% XP")
  player.coopStats.diffPoints = 140
  R.missionWon(player, 1)
  check(R.hasOn(player, 205) and R.hasOn(player, 206) and R.hasOn(player, 207) and math.abs(R.xpBonus(player.ribs) - 0.20) < 1e-9,
    "every tier reached at once; the best tier's XP and Ten Days Ahead's on top: +20%")
  toHost = {}
  campaign.sendRoster()
  check(#toHost[1].ribs >= 6, "the roster carries his co-op ribbons to the host (their bonuses)")
  player.coopAhead = a0
  -- (tidy up for what follows: this war's sector 3 has the extra win now)
  ops.progress(player).w[3] = w3 + 1
end
check(ops.playable(player, 3) and not ops.playable(player, 2) and not ops.playable(player, 4), "only the sector the war is at can be picked")
campaign.onFront({ sector = 99 })
check(#campaign.unfinished() == 1 and campaign.closedFor(5) and not campaign.closedFor(4), "MASTER is closed, BRUTAL isn't")
toHost = {}
campaign.sendRoster()
check(toHost[1].finished == false and toHost[1].landed == true and toHost[1].at == 3, "the host hears: war not won, landed, at the Hedgerows")
for i, sec in ipairs(ops.SECTORS) do for _ = 1, sec.need do ops.record(player, i, 1) end end
campaign.sendRoster()
check(toHost[2].finished == true and not campaign.closedFor(5), "all 18 secured: the host hears it, MASTER is open here")
check(not ops.playable(player, 18) and ops.whyNot(player, 18):find("war is won"), "the war won: nothing to pick until a new war")
check(campaign.restart("war") and ops.war(player) == 2 and ops.landed(player) and ops.wonWar(player) and ops.current(player) == 1,
  "a new war after the war won: War 2, still landed, MASTER still open")
check(ops.toughness(player, 2) == 1 and ops.toughness(player, 5) == 4, "new game plus: NORMAL a step tougher, MASTER at the game's top")
check(campaign.restart("war") and ops.war(player) == 2, "starting over half way: still War 2")
campaign.exit()

-- ---- a memorial from before 1.6 has stones without a place, which stopped the game on mouse-over
do
  local p = { cimetery = { { name = "Old" }, { name = "Fine", dateOfDeath = 3, locationOfDeath = "Vire" } } }
  campaign.mendMemorial(p)
  check(p.cimetery[1].locationOfDeath == "the front" and p.cimetery[1].dateOfDeath == 1 and p.cimetery[2].locationOfDeath == "Vire", "old headstones mended")
end

-- ---- battle conditions: each difficulty has its own three, kept until a win on it
do
  local p = { gainz = 1, skill = { { id = 10, rarity = 2, use = 0, timer = 0 } } }
  local function set(d) return table.concat(ops.conditions(p, 2, d), ",") end
  local first = { set(1), set(2), set(3), set(4) }
  local differ = true
  for a = 1, 4 do for b = a + 1, 4 do differ = differ and first[a] ~= first[b] end end
  check(differ and set(3) == first[3], "four different sets, the same when looked at again")
  p.coopBc[1] = { 1, 10, 5 }
  check(table.concat(ops.conditions(p, 1, 1), ",") == "22,10,5" and set(1) == "1,10,5", "no Violence of Action on the beach, the set itself stays")
  p.coopBc[4] = { 31, 62, 55 }
  check(#ops.shown(ops.conditions(p, 2, 4)) == 1 and ops.brief(p, 2, 4).bc[1] == 62, "No Brief hides the other two")
  p.coopBc[2] = { 5, 5, 99 }
  check(set(2) ~= "5,5,99", "a broken set is rolled again")
  local easy, normal = set(1), set(2)
  check(ops.reroll(p, 2) and set(2) ~= normal and set(1) == easy and p.skill[1].use == 1, "the ability rerolls only the one picked")
  p.coopOp, p.ui_mapReset = { sector = 2, diff = 2, field = 1 }, 0
  check(not ops.reroll(p, 2) and ops.reroll(p, 3), "not after a lost battle under them; another difficulty is fine")
  check(p.skill[1].timer == 1800 and not ops.reroll(p, 1), "its uses gone: it has to recover")
  p.skill = {}
  check(ops.rerollState(p, 1) == nil and not ops.reroll(p, 1), "nothing without the ability")
end

-- ---- days ahead and the pocket (1.7.0, plans/front-line.md topics 5-7)
do
  local p = { gainz = 1 }
  ops.addResult(p, "first") ops.addResult(p, "first") ops.addResult(p, "retry")
  check(ops.ahead(p) == 2, "a first-try win +1, a win after a retry 0")
  ops.addResult(p, "lost")
  check(ops.ahead(p) == 1, "a loss -1")
  ops.addResult(p, "lost") ops.addResult(p, "lost")
  check(ops.ahead(p) == 0, "never below 0")
  local closed
  for _ = 1, 8 do closed = ops.addResult(p, "first") end
  check(ops.ahead(p) == 8 and ops.encircled(p) and closed, "8 days ahead: encircled, the moment it closes is told")
  for _ = 1, 5 do ops.addResult(p, "first") end
  check(ops.ahead(p) == 10, "at most 10")
  ops.addResult(p, "lost") ops.addResult(p, "lost") ops.addResult(p, "lost")
  check(ops.encircled(p) and ops.ahead(p) == 7, "below 8 again: still encircled (its own state)")
  ops.breakOut(p)
  check(not ops.encircled(p) and ops.ahead(p) == 7 and p.coopGrace == 5, "a Hold won: out, the days kept, 5 first-try wins of grace")
  for _ = 1, 4 do ops.addResult(p, "first") end
  check(not ops.encircled(p) and ops.ahead(p) == 10, "it can't close again before the fifth")
  check(ops.addResult(p, "first") and ops.encircled(p), "the fifth closes it again")
  check(math.abs(ops.flankChance(8) - 1 / 3) < 0.01 and math.abs(ops.flankChance(10) - 0.5) < 0.01, "flank attacks: 1 in 3 at 8 days, half at 10")
  -- encircled: no condition that brings friendlies overland
  local q = { gainz = 30, coopEncircled = 1, coopBc = { { 7, 2, 3 }, { 15, 32, 4 }, { 5, 6, 60 }, { 68, 9, 11 }, { 12, 13, 14 } } }
  local bad = false
  for d = 1, 5 do for _, id in ipairs(ops.conditions(q, 5, d)) do if ops.OVERLAND[id] then bad = true end end end
  check(not bad and table.concat(q.coopBc[5], ",") == "12,13,14", "encircled: Stray Cat, Replacements & co. rolled again; the others kept")
  -- the game's days: gainz - dayz is the count, for its sector ribbons
  local r = { gainz = 1, coopFront = ops.cleanProgress({ w = { 1, 1, 1 } }), coopAhead = 6 }
  player = r
  ops.prepare(r, 4, 2)
  check(r.gainz - r.dayz == 6 and r.coopOp.retry == nil, "a mission: the war's days ahead between gainz and dayz")
  r.ui_mapReset = 0
  ops.prepare(r, 4, 2)
  check(r.coopOp.retry, "the same field again: a retry")
  local sector, _, kind = ops.finish(r, true)
  check(sector == 4 and kind == "retry" and ops.ahead(r) == 6, "won after a retry: no day")
  r.coopEncircled = 1
  ops.prepare(r, 4, 2, true)
  check(r.coopOp.hold and r.gainz == ops.SECTORS[4].from, "a Hold: on the sector's first day (no sector ribbon from it)")
  local w0 = ops.progress(r).w[4]
  local _, _, hk = ops.finish(r, true)
  check(hk == "hold" and not ops.encircled(r) and ops.progress(r).w[4] == w0 and ops.ahead(r) == 6, "a Hold won: out of the pocket, the map and days as they were")
  check(ops.brief(r, 4, 2, nil, true).hold and ops.cleanBrief(ops.brief(r, 4, 2, nil, true)).hold, "the ready room hears it is a Hold")
  -- Hardcore D-Day: the landing's only, off unless asked for
  local h = { gainz = 1 }
  player = h
  ops.prepare(h, 1, 2, nil, nil, true)
  check(h.hardcoreDDay == 1 and h.coopOp.hardcore == true and h.gainz == 1, "a hardcore landing")
  h.ui_mapReset = 0
  local again = ops.brief(h, 1, 2)
  check(again.hardcore and ops.cleanBrief(again).hardcore, "lost and tried again: still hardcore, teammates told")
  check(ops.prepare(h, 1, 2, nil, nil, again.hardcore) == "again" and h.hardcoreDDay == 1, "the same field")
  check(ops.prepare(h, 1, 2) == "new" and h.hardcoreDDay == 0 and not ops.brief(h, 1, 2).hardcore, "turned off: a new landing, not hardcore")
  ops.prepare(h, 1, 2, nil, nil, true)
  ops.prepare(h, 4, 2, nil, nil, true)
  check(h.hardcoreDDay == 0 and not h.coopOp.hardcore and not ops.brief(h, 4, 2).hardcore, "no other sector can be")
  check(not ops.cleanBrief({ sector = 4, diff = 2, hardcore = true }).hardcore, "nor said to be")
end

-- ---- progress of an older save: the sectors its war had passed are secured
do
  local p = { gainz = 110 }
  check(ops.secured(p, 9) and not ops.secured(p, 10) and ops.open(p, 10) and not ops.open(p, 11) and ops.current(p) == 10, "a war at Aachen opens at Aachen")
  check(ops.missionDay(p, 10) == 108, "the sector's first day")
  ops.record(p, 10, 2) ops.record(p, 10, 4)
  check(ops.missionDay(p, 10) == 136 and ops.record(p, 10, 1) and ops.progress(p).b[10] == 4, "the last one is the sector's last day, then it's secured")
  check(ops.cleanBrief({ sector = 99, diff = 1 }) == nil and ops.cleanBrief({ sector = 3, diff = 9 }) == nil and ops.cleanBrief("x") == nil, "a made-up mission from the network is refused")
end

print(("%d passed, %d failed"):format(passes, fails))
love.event.quit(fails == 0 and 0 or 1)
