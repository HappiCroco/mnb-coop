-- Own rosters: a whole co-op mission with three players, headless.
local MOD = os.getenv("COOP_DIR")
local VANILLA = os.getenv("MNB_VANILLA_DIR") or (MOD .. "/../../vanilla-src")
for _, n in ipairs({ "coop_codec", "coop_profile", "coop_mods", "coop_net", "coop_store", "coop_operations", "coop_campaign" }) do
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

-- ---- trio: two teammates sent their rosters (top 3, by position)
net.role, net.mySeat = "host", 1
net.seats = { { name = "Host", steamId = "111" }, { name = "Ann", steamId = "222" }, { name = "Bob", steamId = "333" } }
local function friendSoldier(name, uid, xp)
  return { name = name, coopUid = uid, xp = xp, health = 100, maxHealth = 100, dead = 0, faction = "axis", playerControlled = 0,
           weapon = { tag = "m1" }, perks = { 3 }, awards = {}, id = 1001, evil = function() end }
end
check(campaign.onClientMessage(2, { t = "roster", soldiers = {
  { pos = 1, soldier = friendSoldier("Ann1", "A1", 50) }, { pos = 3, soldier = friendSoldier("Ann3", "A3", 40) },
  { pos = 5, soldier = friendSoldier("Ann5", "A5", 30) } } }), "roster understood")
campaign.onClientMessage(3, { t = "roster", soldiers = {
  { pos = 3, soldier = friendSoldier("Bob3", "B3", 20) }, { pos = 1, soldier = friendSoldier("Bob1", "B1", 10) } } })

campaign.arrangeSquad()
local seatsOf = {}
for i = 1, 6 do seatsOf[i] = T()[i].coopSeat end
check(table.concat(seatsOf, ",") == "1,1,2,2,3,3", "trio: 2 each in seat order (" .. table.concat(seatsOf, ",") .. ")")
check(T()[1].coopUid == hostUid[1] and T()[2].coopUid == hostUid[3], "host brings roster cards 1 and 3 (top row)")
check(T()[3].name == "Ann1" and T()[4].name == "Ann3", "Ann brings her top two")
check(T()[5].name == "Bob1" and T()[6].name == "Bob3", "Bob's sorted by position: card 1 before card 3")
check(T()[3].faction == "allied" and T()[3].playerControlled == 1 and T()[3].evil == nil, "teammate soldiers sanitized")
check(T()[3].id ~= 1001 or T()[5].id ~= 1001, "duplicate ids re-rolled")
check(player.coopHome[2] and player.coopHome[4] and player.coopHome[5] and player.coopHome[6], "host's cards 2, 4, 5, 6 stay home")
campaign.retag()
check(T()[4].coopSeat == 2, "retag keeps seats during the mission")

-- ---- the battle: host soldiers +10 XP, Ann1 killed, Bob3 killed and replaced on the field
T()[1].xp = T()[1].xp + 10
T()[2].xp = T()[2].xp + 10
T()[3].health, T()[3].dead = 0, 1
T()[6] = {} createAlliedSoldier(T()[6]) -- the game's replacement, no coop tags
T()[7] = { faction = "axis", playerControlled = 0 } -- an enemy left in the list
campaign.retag()
check(T()[6].coopSeat == 3, "replacement in Bob's slot is Bob's")

-- ---- settle: host roster back in order, home soldiers +5 (half of 10), results to teammates
local sent = {}
net.sendTo = function(seat, msg) sent[seat] = msg end
local homeXpBefore = player.coopHome[4].xp
campaign.settleMission()
check(T()[1].coopUid == hostUid[1] and T()[3].coopUid == hostUid[3] and T()[2].coopUid == hostUid[2], "host roster back in its order")
check(T()[1].xp == 10 and T()[4].xp == homeXpBefore + 5, "fielded +10, home +5 (half the average)")
check(T()[1].coopSeat == nil and player.coopMission == nil, "battle tags and mission cleared")
check(T()[7] and T()[7].faction == "axis", "non-squad entries kept after the roster")
check(sent[2] and #sent[2].soldiers == 2 and sent[3] and #sent[3].soldiers == 2, "results sent to Ann and Bob")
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
campaign.arrangeSquad()
player.gameState = 0
T()[5].y, T()[6].y = 100, 600
local bob5 = T()[5]
net.seats[3] = nil
campaign.onSeatLeft(3)
check(T()[5].coopLeaving == 1 and T()[5].coopNpc == 1, "Bob's soldiers pull out")
campaign.updateLeavers()
check(T()[5].targety < 0 and T()[6].targety > 720, "each heads for the nearest edge (top / bottom)")
campaign.retag()
check(T()[5].coopSeat == 3 and T()[5].coopSquad == nil, "retag leaves the leavers alone")
T()[5].y = -100 -- walked off the top
campaign.updateLeavers()
check(T()[5].coopGone == 1 and T()[5].x == -9999 and T()[5].playerControlled == 0, "off the map: taken off")
check(T()[6].coopLeaving == 1, "the other is still walking")
-- Cid joins during the mission and sends his roster: in from the left as reinforcements
net.seats[3] = { name = "Cid", steamId = "444" }
campaign.onClientMessage(3, { t = "roster", soldiers = {
  { pos = 1, soldier = friendSoldier("Cid1", "C1", 5) }, { pos = 3, soldier = friendSoldier("Cid3", "C3", 5) } } })
check(T()[5].name == "Cid1" and T()[5].x == 50 and T()[5].coopSeat == 3, "Cid's first soldier takes the free slot, from the left edge")
check(T()[6].coopLeaving == 1, "the slot of a soldier still walking out isn't taken yet")
check(T()[#T()] == bob5, "the parked leaver moved out of the squad slots")
T()[6].y = 900
campaign.updateLeavers()
check(T()[6].name == "Cid3" and T()[6].coopSeat == 3, "once Bob's second is off the map, Cid's second comes in")
sent = {}
player.gameState = 1
campaign.settleMission()
check(sent[3] and #sent[3].soldiers == 2 and sent[3].soldiers[1].soldier.coopUid == "C1", "Cid gets his soldiers' results")
local leftovers = 0
for _, t in ipairs(T()) do if t.coopNpc == 1 then leftovers = leftovers + 1 end end
check(leftovers == 0, "Bob's soldiers are gone after the mission")
check(#T() >= 6 and T()[1].coopUid == hostUid[1], "host roster fine after a leaver")

-- ---- Squad screen: right-drag card 1 onto card 4 swaps them
menuPage = 3
local u1, u4 = T()[1].coopUid, T()[4].coopUid
check(campaign.squadPress(60, 200, 2), "press on card 1")
check(campaign.squadRelease(290, 450, 2), "drop on card 4")
check(T()[1].coopUid == u4 and T()[4].coopUid == u1, "cards 1 and 4 swapped")
check(campaign.isGoing(1, 2) and campaign.isGoing(3, 2) and campaign.isGoing(5, 2) and not campaign.isGoing(2, 2), "duo: top row goes")
check(campaign.isGoing(1, 3) and campaign.isGoing(3, 3) and not campaign.isGoing(5, 3), "trio: first two of the top row go")

-- ---- who goes, picked in the ready room: two cards trade places
check(campaign.swapCards(1, 2) and T()[2].coopUid == u4 and campaign.swapCards(1, 2), "two cards trade places")

-- ---- level cap by difficulty
local ops = require("includes/mods/mnb_coop/coop_operations")
floatyText = function() end
local wrapped = campaign.wrapGiveXp(function(s, n) s.xp = (s.xp or 0) + n end)
player.gameType, player.gameState = 0, 0
local s = T()[1]
player.coopOp = { sector = 1, diff = 1 }
player.coopMission, s.xp = { cap = ops.diff(1).cap }, 5
wrapped(s, 50)
check(s.xp > 19 and s.xp < 20, "EASY: stops just under level 3 (" .. s.xp .. ")")
wrapped(s, 10)
check(s.xp < 20 and s.coopCapNoted == 1, "at the cap nothing more, the soldier is told once")
s.xp = 60
wrapped(s, 10)
check(s.xp == 60, "a veteran above it earns nothing and loses nothing")
player.coopMission, s.xp = { cap = ops.diff(2).cap }, 0
wrapped(s, 100)
check(s.xp > 49 and s.xp < 50, "NORMAL: stops under level 6")
player.coopMission, s.xp = { cap = ops.diff(4).cap }, 0
wrapped(s, 100)
check(s.xp == 100, "BRUTAL: no cap")
player.coopMission, player.coopOp = nil, nil
player.gameType, s.xp = 1, 0
wrapped(s, 50)
check(s.xp == 50, "Classic is not capped")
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
  f = field(2)
  shoot(f.vet)
  check(got(f, "vet") == 0 and got(f, "new") == 1, "a veteran over the cap earns nothing, Ann's men still do")
  f.new2.xp = 19.99
  shoot(f.vet)
  check(f.new2.xp == 19.99, "the cap holds for assists")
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
check(#toHost >= 1 and toHost[#toHost].t == "roster" and #toHost[#toHost].soldiers == 3, "updated top 3 sent to the host")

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
campaign.onFallen({ t = "kia", uid = r0[1].coopUid, soldier = body, day = 108 })
local r1, c1 = look()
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
-- a win with the host counts here
campaign.onFront({ sector = 10, diff = 3 })
check(ops.progress(player).w[10] == 1 and ops.progress(player).b[10] == 3 and ops.open(player, 10) and not ops.open(player, 9),
  "carried to Aachen: that win is on their own map, the sectors before it still closed")
campaign.onFront({ sector = 99 })
check(#campaign.unfinished() == 1 and campaign.closedFor(5) and not campaign.closedFor(4), "MASTER is closed, BRUTAL isn't")
toHost = {}
campaign.sendRoster()
check(toHost[1].finished == false, "the host hears the map isn't secured")
for i, sec in ipairs(ops.SECTORS) do for _ = 1, sec.need do ops.record(player, i, 1) end end
campaign.sendRoster()
check(toHost[2].finished == true and not campaign.closedFor(5), "all 18 secured: the host hears it, MASTER is open here")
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
