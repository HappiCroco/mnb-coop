-- Headless test of coop_battle.lua: host capture -> pack -> client apply, compared field by field.
local MOD = os.getenv("COOP_DIR")
local function pre(name, file)
  package.preload[name] = function() return assert(loadfile(MOD .. "/" .. file))() end
end
pre("includes/mods/mnb_coop/coop_codec", "coop_codec.lua")
pre("includes/mods/mnb_coop/coop_profile", "coop_profile.lua")
pre("includes/mods/mnb_coop/coop_mods", "coop_mods.lua")
pre("includes/mods/mnb_coop/coop_net", "coop_net.lua")
pre("includes/mods/mnb_coop/coop_motion", "coop_motion.lua")
pre("includes/mods/mnb_coop/coop_letters", "coop_letters.lua")
pre("includes/mods/mnb_coop/coop_battle", "coop_battle.lua")

local fails, passes = 0, 0
local function check(cond, what) if cond then passes = passes + 1 else fails = fails + 1 print("FAIL: " .. what) end end

currentVersion = "0.5.3b"
modLibrary = { option = function() return nil end, debugLog = function() end }
player = { rank = 1, ribs = {} }
-- the game's stepScale, short form (urb_engine.lua:17306): loud near the camera, silent far away
function stepScale(dude)
  local d = math.sqrt((dude.x - 640 - player.screenx) ^ 2 + (dude.y - 360 - player.screeny) ^ 2)
  return d < 700 and 1 or (d < 1500 and 0.05 or 0)
end

local codec = require("includes/mods/mnb_coop/coop_codec")
local net = require("includes/mods/mnb_coop/coop_net")
local battle = require("includes/mods/mnb_coop/coop_battle")
local T = battle._test

-- codec number text
check(codec.encode(123.45) == "n123.45;", "short float text: " .. codec.encode(123.45))
check(codec.decode(codec.encode(0.1 + 0.2)) == 0.1 + 0.2, "exact float roundtrip")
check(codec.decode(codec.encode(1/3)) == 1/3, "1/3 roundtrip")

-- ---- fake host battle
local function troop(id, x, y)
  return { id = id, x = x, y = y, rotation = 0.5, state = "idle", dead = 0, selected = true, health = 100,
           weapon = { tag = "m1", ammo = 8 }, perks = { 1, 2 }, timer = 0.123456 }
end
local hostP = {
  gameState = 0, screenx = 100, screeny = 0, masterScreenx = 100, masterScreeny = 0, option_volume = 7,
  dayz = 3, tp = 50, name = "Host", skill = { 1, 2, 3 }, career = { a = { b = 1 } },
  deployedTroops = { troop(11, 10, 10), troop(22, 20, 20), troop(33, 30, 30) },
  deployedVehicles = {}, deco = {}, particles = { { sprite = "smoke", x = 1, y = 2, alpha = 50 } },
  explosions = {}, delayedAction = { { action = "createExplosion" } }, rainParticles = { { x = 1 } },
}
for i = 1, 50 do hostP.deco[i] = { name = "blood" .. i, x = i, y = i * 2, size = 10, rotation = 0 } end

local clientReal = { gameState = 1, rank = 9, screenx = 5, option_volume = 3, myCampaign = { secret = true }, deployedTroops = { { id = 999 } } }

local IGNORE = { screenx = 1, screeny = 1, masterScreenx = 1, masterScreeny = 1, gameState = 1, delayedAction = 1,
  troopBin = 1, rainParticles = 1, fluffBalls = 1, clouds = 1, particles = 1, topParticles = 1, explosions = 1,
  textCue = 1, damageCue = 1, uiCue = 1, iconCue = 1, tipCue = 1, waterCircles = 1, mineCircles = 1 }

local function near(a, b)
  if type(a) == "number" and type(b) == "number" then return math.abs(a - b) <= 0.006 end
  return a == b
end
local function same(h, c, path, depth, top)
  if type(h) ~= "table" then
    if not near(h, c) then return false, path .. " host=" .. tostring(h) .. " client=" .. tostring(c) end
    return true
  end
  if type(c) ~= "table" then return false, path .. " missing table" end
  for k, v in pairs(h) do
    local skip = (top and (IGNORE[k] or (type(k) == "string" and k:sub(1, 7) == "option_"))) or (depth == 2 and k == "selected")
    if not skip then
      local ok, why = same(v, c[k], path .. "." .. tostring(k), depth + 1)
      if not ok then return false, why end
    end
  end
  for k in pairs(c) do
    local skip = (top and (IGNORE[k] or (type(k) == "string" and k:sub(1, 7) == "option_"))) or (depth == 2 and k == "selected")
    if not skip and h[k] == nil then return false, path .. "." .. tostring(k) .. " extra on client" end
  end
  return true
end

local function settle()
  -- let smoothing finish
  love.timer.sleep(0.3)
  battle.clientUpdate(0)
end

local st = T.newCaptureState()
local function send(msg)
  local data = T.pack(msg)
  local m = codec.decode(data, codec.HOST_LIMITS)
  player = clientReal
  if T.getClient() then player = battle._mirror end
  battle.onHostMessage(m)
  battle._mirror = player
  return #data
end
local function tick(what)
  player = hostP
  local msg = T.capture(st)
  msg.t = "snap"
  local n = send(msg)
  settle()
  local ok, why = same(hostP, battle._mirror, "player", 0, true)
  check(ok, what .. ": " .. tostring(why))
  return n
end

-- full state
player = hostP
local full = T.fullMessage(st)
local before = {}
battle.beforeView = function(m) before[#before + 1] = { player = player, viewing = battle.viewing, m = m } end
local fullBytes = send(full)
check(battle.viewing, "client is watching after full state")
check(#before == 1 and before[1].player == clientReal and not before[1].viewing and type(before[1].m.s) == "table"
  and before[1].m.s.gameType == hostP.gameType, "before the first full state: the teammate's own player, saves not yet blocked, the battle's gameType at hand")
battle.beforeView = nil
local m = battle._mirror
check(m ~= clientReal and m.option_volume == 3 and m.screenx == 100, "mirror keeps client settings, starts at host camera")
check(m.myCampaign == nil and m.rank == nil, "client's own profile does not leak into the mirror")
check(#m.deployedTroops == 3 and m.deployedTroops[1].id == 11, "troops arrive")
check(m.deployedTroops[1].selected == nil, "selection not mirrored")
check(m.delayedAction == nil, "host-only lists not sent")
check(#m.particles == 1 and m.particles[1].sprite == "smoke", "effects in full state")
check(#m.rainParticles == 0, "local weather lists empty")
local ok, why = same(hostP, m, "player", 0, true)
check(ok, "full state equal: " .. tostring(why))
print("full state bytes: " .. fullBytes)

-- nothing changed -> tiny message
local idle = tick("idle tick")
check(idle < 60, "unchanged tick is tiny (" .. idle .. " bytes)")

-- movement + nested + timers
for _, t in ipairs(hostP.deployedTroops) do t.x = t.x + 3.14159 t.y = t.y - 1.5 t.timer = t.timer + 0.016 end
hostP.deployedTroops[2].weapon.ammo = 7
hostP.deployedTroops[3].weapon = { tag = "bar", ammo = 20 }
hostP.tp = 49.5
hostP.career.a.b = nil
hostP.career.a.c = "x"
local moveBytes = tick("move + nested")
print("move tick bytes: " .. moveBytes)

-- smoothing: right after a snap the client shows the old position, then catches up
player = hostP
hostP.deployedTroops[1].x = hostP.deployedTroops[1].x + 50
local msg = T.capture(st) msg.t = "snap"
send(msg)
local shownX = battle._mirror.deployedTroops[1].x
check(math.abs(shownX - (hostP.deployedTroops[1].x - 50)) < 0.01, "smoothing starts from the old position")
settle()
check(math.abs(battle._mirror.deployedTroops[1].x - hostP.deployedTroops[1].x) < 0.01, "smoothing reaches the new position")

-- a moving soldier whose next update changes something else (here his timer) keeps gliding:
-- he used to jump to the end of his move (jitter)
player = hostP
hostP.deployedTroops[1].x = hostP.deployedTroops[1].x + 60
msg = T.capture(st) msg.t = "snap"
send(msg)
local startX = battle._mirror.deployedTroops[1].x
player = hostP
hostP.deployedTroops[1].timer = (hostP.deployedTroops[1].timer or 0) + 1
msg = T.capture(st) msg.t = "snap"
send(msg)
local midX = battle._mirror.deployedTroops[1].x
check(math.abs(midX - startX) < 1 and math.abs(midX - hostP.deployedTroops[1].x) > 50,
  "another field changing doesn't make a moving soldier jump (" .. midX .. ")")
settle()
check(math.abs(battle._mirror.deployedTroops[1].x - hostP.deployedTroops[1].x) < 0.01, "and he still arrives")

-- remove a troop in the middle, add one
table.remove(hostP.deployedTroops, 2)
hostP.deployedTroops[#hostP.deployedTroops + 1] = troop(44, 40, 40)
tick("remove + add troop")
check(#battle._mirror.deployedTroops == 3 and battle._mirror.deployedTroops[3].id == 44, "troop order follows host")

-- deco trimmed from the front, then appended: must not resend everything
for _ = 1, 10 do table.remove(hostP.deco, 1) end
for i = 1, 5 do hostP.deco[#hostP.deco + 1] = { name = "crater" .. i, x = i, y = i, size = 10, rotation = 1 } end
local trimBytes = tick("deco trim + append")
check(trimBytes < 600, "deco trim sends only the change (" .. trimBytes .. " bytes)")

-- reorder (sort) -> full order
table.sort(hostP.deployedTroops, function(a, b) return a.id > b.id end)
tick("reordered troops")

-- whole list replaced, list removed, new list, generic table that becomes a list
hostP.deco = { { name = "new", x = 0, y = 0, size = 10, rotation = 0 } }
hostP.deployedVehicles = nil
hostP.planes = { { id = 5, x = 1, y = 1, rotationz = 0 } }
hostP.foo = { a = 1 }
tick("lists replaced/removed/added")
hostP.foo = { { k = 1 }, { k = 2 } }
tick("generic table became a list")
hostP.foo = { a = 2 }
tick("list became a generic table")
hostP.planes = {}
tick("list emptied")
check(type(battle._mirror.planes) == "table" and #battle._mirror.planes == 0, "empty list stays a table")

-- player replaced wholesale on the host (the game does this)
local copy = {}
for k, v in pairs(hostP) do copy[k] = v end
copy.deployedTroops = { troop(77, 1, 1) }
hostP = copy
tick("player replaced")

-- roofs: fading fields arrive with a new building, then each player keeps their own
hostP.buildings = { { name = "house", x = 50, y = 50, fading = 0, roofAlpha = 255, targetRoofAlpha = 255, hp = 10 } }
player = hostP
local rmsg = T.capture(st) rmsg.t = "snap"
send(rmsg)
local mb = battle._mirror.buildings[1]
check(mb and mb.roofAlpha == 255 and mb.fading == 0, "new building arrives with its roof fields")
mb.roofAlpha, mb.fading = 25, 3 -- the teammate hovers it
hostP.buildings[1].roofAlpha, hostP.buildings[1].fading, hostP.buildings[1].hp = 100, 2, 9 -- the host hovers too
player = hostP
rmsg = T.capture(st) rmsg.t = "snap"
send(rmsg)
check(mb.roofAlpha == 25 and mb.fading == 3 and mb.hp == 9, "teammate's roof stays his own, other fields still sync")

-- Wayfinder's path fields on a unit stay on the host
local wt = hostP.deployedTroops[1]
wt.pathQueue, wt._pfGoalX, wt._pfGoalY, wt._pfRecheckTimer = { { x = 5, y = 6 }, { x = 7, y = 8 } }, 9, 10, 1.3
wt.health = 77
player = hostP
rmsg = T.capture(st) rmsg.t = "snap"
send(rmsg)
local mt = battle._mirror.deployedTroops[1]
check(mt.health == 77 and mt.pathQueue == nil and mt._pfGoalX == nil and mt._pfRecheckTimer == nil,
  "Wayfinder's path fields not sent")
wt._pfRecheckTimer = 0.9
player = hostP
rmsg = T.capture(st) rmsg.t = "snap"
check(not (rmsg.l and rmsg.l.deployedTroops), "a ticking path timer alone sends nothing")
wt.pathQueue, wt._pfGoalX, wt._pfGoalY, wt._pfRecheckTimer = nil, nil, nil, nil

-- (1.4.2) automatic resync: the host's fingerprint in an update; a copy that misses it twice
-- in a row asks for the whole battle
do
  local fp = battle._fingerprint
  hostP.deployedTroops[#hostP.deployedTroops + 1] = troop(88, 60, 60)
  hostP.deployedTroops[#hostP.deployedTroops + 1] = troop(99, 70, 70)
  hostP.deployedTroops[2].health = 47.996 -- (sent rounded to 48: the fingerprint uses whole points of that)
  player = hostP
  rmsg = T.capture(st) rmsg.t = "snap"
  send(rmsg)
  check(fp(hostP) == fp(battle._mirror), "the copy's fingerprint is the host's")
  local asked = {}
  local realSend = net.sendToHost
  net.sendToHost = function(m) asked[#asked + 1] = m end
  local c = T.getClient()
  c.resync, c.resyncAskedAt, c.autoResyncAt, c.ckMisses = nil, nil, nil, 0
  local function snapWithCheck()
    player = hostP
    local m2 = T.capture(st) m2.t = "snap" m2.ck = fp(hostP)
    send(m2)
  end
  snapWithCheck() snapWithCheck()
  check(#asked == 0 and c.ckMisses == 0, "matching: nothing asked")
  -- the copy goes wrong: a soldier missing from it
  local mt2 = battle._mirror.deployedTroops
  local lost = table.remove(mt2, 2)
  snapWithCheck()
  check(#asked == 0 and c.ckMisses == 1, "one miss: not yet (" .. tostring(c.ckMisses) .. ")")
  snapWithCheck()
  check(#asked == 1 and asked[1].t == "resync" and c.resync ~= nil, "two misses in a row: it resyncs by itself")
  check(c.ckMisses == 0, "the count starts again")
  c.resync, c.resyncAskedAt = nil, nil
  snapWithCheck() snapWithCheck()
  check(#asked == 1, "not again within 30 s")
  c.autoResyncAt = nil
  net.option = net.option or function() return nil end
  local realIsOn = net.isOn
  net.isOn = function(id, def) if id == "autoResync" then return false end return realIsOn(id, def) end
  snapWithCheck() snapWithCheck()
  check(#asked == 1, "option off: it doesn't")
  net.isOn = realIsOn
  table.insert(mt2, 2, lost)
  c.resync, c.resyncAskedAt, c.autoResyncAt, c.ckMisses = nil, nil, nil, 0
  net.sendToHost = realSend
  hostP.deployedTroops[3], hostP.deployedTroops[2] = nil, nil
  player = hostP
  rmsg = T.capture(st) rmsg.t = "snap"
  send(rmsg)
  check(fp(hostP) == fp(battle._mirror), "back as it was")
end

-- spawn effects
player = battle._mirror
local before = #battle._mirror.particles
T.applySnap({ sp = { particles = { { sprite = "flash", x = 5, y = 5 } }, explosions = { { tag = "fragExplosion", x = 1, y = 1, currentFrame = 1 } } } })
check(#battle._mirror.particles == before + 1 and #battle._mirror.explosions == 1, "spawned effects appended")

-- client particle mover: looks only, never the game's particleUpdate
local gameUpdateRan = false
function particleUpdate() gameUpdateRan = true end
local m = battle._mirror
m.particles = {
  { typez = "muzzleFlash", sprite = "muzzleFlash1", x = 100, y = 100, lifeSpan = 0.05, velocity = 0, drag = 0, alpha = 100, fade = 0, expand = 0, shrink = 0, spin = 0, drift = 0, rotationz = 0, innerRotation = 0, scale = 1 },
  { typez = "tracer", sprite = "tracer", x = 0, y = 0, lifeSpan = 1, velocity = 600, drag = 0, alpha = 255, fade = 0, expand = 0, shrink = 0, spin = 0, drift = 0, rotationz = math.pi / 2, innerRotation = 0, scale = 1 },
  { typez = "smoke", sprite = "smoke1", x = 0, y = 0, lifeSpan = 5, velocity = 10, drag = 1, alpha = 100, fade = 1, expand = 1, shrink = 0, spin = 0.1, drift = 0, rotationz = 0, innerRotation = 0, scale = 1 },
  { sprite = "broken" }, -- junk is dropped, not an error
}
m.waterCircles = { { x = 1, y = 1, timer = 299 } }
battle.clientUpdate(0.016)
check(not gameUpdateRan, "the game's particleUpdate never runs on a client")
check(#m.particles == 3, "junk particle dropped (" .. #m.particles .. ")")
check(math.abs(m.particles[2].x - (-600 * 0.016)) < 0.01 or math.abs(m.particles[2].x - 600 * 0.016) < 0.01, "tracer flies along its angle: x=" .. m.particles[2].x)
check(m.particles[3].alpha < 100 and m.particles[3].scale > 1 and m.particles[3].innerRotation > 0, "smoke fades, grows and spins")
battle.clientUpdate(0.05)
check(m.particles[1].typez ~= "muzzleFlash", "muzzle flash gone after its 0.05 s")
check(#m.waterCircles == 0, "water ripple finished")
for _ = 1, 100 do battle.clientUpdate(0.016) end
check(#m.particles == 1 and m.particles[1].typez == "smoke", "tracer gone after its lifetime, smoke still there")

-- gore and trail drops are made on each machine (owner, 2026-12-19: a gib made the teammate's game crawl)
do
  local function fakeAdd(p, kind, x, y, r)
    p.typez, p.sprite, p.x, p.y, p.rotationz, p.innerRotation = kind, kind, x, y, r, r
    p.lifeSpan, p.alpha, p.fade, p.expand, p.shrink, p.spin, p.drift, p.scale, p.trail = 20, 255, 0, 0, 0, 0, 0, 1, ""
    if kind:sub(1, 4) == "gib_" then p.velocity, p.drag, p.trail = 200 + love.math.random(1, 100), 3, "bloodDrip"
    elseif kind == "fragGrenade" then p.velocity, p.drag, p.trail, p.targetx, p.targety = 300, 0, "smokeDrip", x + 500, y
    else p.velocity, p.drag = 0, 0.1 end
  end
  local realAdd = rawget(_G, "addParticle")
  addParticle = battle.wrapAddParticle(fakeAdd)
  -- host: a gib, its drops, a grenade
  player = hostP
  local h = { pend = {}, seeds = {} }
  T.setHost(h)
  battle.hostActive = true
  hostP.particles, hostP.topParticles = {}, {}
  -- made before the game's particle update ran this frame: it moved since, so it goes whole
  local early = {} addParticle(early, "spark1", 50, 50, 0) hostP.particles[#hostP.particles + 1] = early
  local countedUpdate = battle.wrapParticleUpdate(function() end)
  countedUpdate(0.016)
  for i = 1, 20 do local p = {} addParticle(p, "gib_gib", 500, 600, i / 10) hostP.particles[#hostP.particles + 1] = p end
  for _ = 1, 300 do local p = {} addParticle(p, "bloodDrip", 501, 601, 0) hostP.particles[#hostP.particles + 1] = p end
  local g = {} addParticle(g, "fragGrenade", 100, 100, 0) hostP.particles[#hostP.particles + 1] = g
  -- an explosion's smoke: the game gives it its own size and look right after making it (urb_engine.lua:11754)
  local sm = {} addParticle(sm, "smoke2", 700, 300, 1) hostP.topParticles[#hostP.topParticles + 1] = sm
  sm.scale, sm.alpha, sm.expand = 7, 75, 1.1
  T.scanSpawns()
  battle.hostActive = false
  T.setHost(nil)
  local whole = h.pend.particles or {}
  check(#whole == 2 and whole[1].typez == "spark1" and whole[2].typez == "fragGrenade" and whole[2].trail == "smokeDrip",
    "only the grenade (with its trail) and the spark already moved go whole (" .. #whole .. ")")
  local s = h.seeds.particles or {}
  check(#s == 20 and s[1][1] == "gib_gib" and s[1][2] == 500 and s[1][3] == 600 and s[1][5] == nil, "20 gore seeds, nothing changed on them (" .. #s .. ")")
  local ts = h.seeds.topParticles or {}
  check(#ts == 1 and ts[1][1] == "smoke2" and ts[1][5] and ts[1][5].scale == 7 and ts[1][5].alpha == 75 and ts[1][5].expand == 1.1
    and ts[1][5].x == nil, "the smoke's seed carries what the game changed on it, nothing else")
  local data = T.pack({ t = "snap", sp = h.pend, ps = h.seeds })
  print("gib update bytes: " .. #data)
  check(#data < 1200, "a gib with 300 drops fits in a small update (" .. #data .. " bytes)")
  do -- (for comparison: the same, sent whole as before, drops with the game's fields)
    player = hostP
    local h2 = { pend = {}, seeds = {} }
    T.setHost(h2)
    for i = 1, 20 do local p = {} fakeAdd(p, "gib_gib", 500, 600, i / 10) hostP.particles[#hostP.particles + 1] = p end
    for _ = 1, 300 do
      local p = {} fakeAdd(p, "bloodDrip", 501 + love.math.random(1, 6), 601 + love.math.random(1, 6), love.math.random())
      p.sprite, p.xoffset, p.yoffset, p.faction, p.nextFrame = "bloodDrip" .. love.math.random(1, 3), 5, 5, 0, ""
      p.lifeSpan, p.alpha, p.fade, p.drift = 15, 150, love.math.random(1, 10) / 5, -4
      hostP.particles[#hostP.particles + 1] = p
    end
    T.scanSpawns()
    T.setHost(nil)
    print("the same gib sent whole, as before: " .. #T.pack({ t = "snap", sp = h2.pend }) .. " bytes")
  end
  -- teammate: throws its own parts, drops its own blood
  player = battle._mirror
  m = battle._mirror
  m.particles = {}
  local got = codec.decode(data, codec.HOST_LIMITS)
  if got.t == "z" then got = codec.decode(battle.unpackZ(got.z), codec.HOST_LIMITS) end
  T.applySnap(got)
  local parts = 0
  for _, p in ipairs(m.particles) do if p.typez == "gib_gib" then parts = parts + 1 end end
  check(parts == 20 and #m.particles == 22, "20 parts thrown here, the grenade and the spark as sent (" .. #m.particles .. ")")
  check(m.particles[3].velocity >= 201, "each part flies by its own throw")
  local tsm = m.topParticles and m.topParticles[#m.topParticles]
  check(tsm and tsm.typez == "smoke2" and tsm.scale == 7 and tsm.alpha == 75 and tsm.x == 700, "the smoke made here, with the host's changes on it")
  m.topParticles = {}
  for _ = 1, 60 do battle.clientUpdate(0.016) end
  local drops, smoke = 0, 0
  for _, p in ipairs(m.particles) do
    if p.typez == "bloodDrip" then drops = drops + 1 elseif p.typez == "smokeDrip" then smoke = smoke + 1 end
  end
  check(drops > 50, "the flying parts drop blood here (" .. drops .. ")")
  check(smoke > 3, "the grenade trails smoke here (" .. smoke .. ")")
  T.applySnap({ ps = { particles = { { "fragGrenade", 1, 1, 0 }, { "gib_eye", "x", 1, 0 }, { "bloodDrip", 1, 1, 0 }, "junk", 5 } } })
  check(#m.particles == drops + smoke + 22, "seeds of what must match, of trail drops, or not numbers, are ignored")
  -- a round that lands as loot goes when it stops: the host's ground list shows it
  m.particles = { { typez = "liveRoundLarge3", x = 0, y = 0, lifeSpan = 200, velocity = 1, drag = 2, replaceable = 1, rotationz = 0 } }
  battle.clientUpdate(0.016)
  check(#m.particles == 0, "a landed round is gone from the particles (it lies on the ground as loot)")
  addParticle = realAdd
  m.particles = {}
end

-- saves blocked while watching
love.filesystem.setIdentity("coopbattletest")
love.filesystem.createDirectory("coop")
local wrote = love.filesystem.write("saveMNB3.lua", "mirror!")
check(wrote == true and love.filesystem.getInfo("saveMNB3.lua") == nil, "save write blocked while watching")
check(love.filesystem.write("coop/ok.txt", "x") and love.filesystem.getInfo("coop/ok.txt") ~= nil, "coop/ writes still allowed")
love.filesystem.remove("coop/ok.txt")

-- image globals: the host's background reaches the client by file name
love.image.newImageData(4, 4):encode("png", "testbg.png")
local hostBg = love.graphics.newImage("testbg.png")
bg = hostBg
player = hostP
send(T.fullMessage(T.newCaptureState()))
check(type(bg) == "userdata" and bg ~= hostBg and bg:getWidth() == 4, "client loaded the host's background from its file")
-- draw errors on the client are kept, not thrown
battle.noteDrawError("includes/drawFiles.lua:56: bad argument #1 to 'draw'\nstack")
check(T.getClient().drawError == "includes/drawFiles.lua:56: bad argument #1 to 'draw'", "draw error noted")
battle.noteDrawError(nil)
check(T.getClient().drawError == nil, "draw error cleared when a frame draws")
-- the D-Day boat ride: sea colour, and the host's start choices hidden from the teammate
local mp = battle._mirror
player = mp
local saved = { mp.gainz, mp.landed, mp.beachFade, mp.gameState }
mp.gainz, mp.landed, mp.beachFade, mp.gameState = 1, 0, -3, 0
local restore = battle.beforeDraw()
local r, g, b = love.graphics.getBackgroundColor()
check(math.abs(r - 28 / 255) < 0.01 and math.abs(b - 49 / 255) < 0.01, "teammate's sea is the host's water colour, not black")
check(mp.beachFade == -2 and T.getClient().hostChoosing == "difficulty", "difficulty buttons hidden; the host is choosing")
restore()
check(mp.beachFade == -3, "the mirrored step is put back after drawing")
mp.beachFade = -9
check(battle.beforeDraw() == nil and T.getClient().hostChoosing == nil, "other intro steps draw as they are")
-- a teammate's boat catching up glides between the host's updates; a jump is taken at once
do
  local savedPl, delta = mp.placeables, love.timer.getDelta
  love.timer.getDelta = function() return 1 / 60 end
  local boat = { name = "lvcpSprite", x = 100, y = 185, coopBoat = 1 }
  mp.placeables = { boat }
  battle.beforeDraw()
  boat.x = 160 -- (the host's next update)
  battle.beforeDraw()
  check(boat.x > 100 and boat.x < 160, "a boat catching up glides toward where the host put it (" .. boat.x .. ")")
  for _ = 1, 60 do battle.beforeDraw() end
  check(math.abs(boat.x - 160) < 1, "and gets there")
  boat.x = 683
  battle.beforeDraw()
  check(boat.x == 683, "a jump (its ramp down on the beach) is taken at once")
  mp.placeables, love.timer.getDelta = savedPl, delta
end
mp.landed = 1
battle.beforeDraw()
r = love.graphics.getBackgroundColor()
check(r == 0, "landed: background black again")
mp.gainz, mp.landed, mp.beachFade, mp.gameState = saved[1], saved[2], saved[3], saved[4]

-- the host pauses (Esc): teammates get a PAUSED banner; their own game isn't paused
player = hostP
pause = 1
local pmsg = T.capture(st)
pmsg.t, pmsg.view = "snap", T.viewState()
pause = 0 -- the teammate's own pause, before the update arrives
send(pmsg)
check(T.getClient().hostPaused == true and pause == 0, "host paused: the teammate's window shows it, their own game keeps running")
player = hostP
local umsg = T.capture(st)
umsg.t, umsg.view = "snap", T.viewState()
send(umsg)
check(T.getClient().hostPaused == false, "host resumed: the banner goes")

-- playout buffer: the host sends every 1/30 s; they arrive in clumps; the teammate plays them
-- back on the host's schedule, a short moment behind, one by one
do
  local realTime = love.timer.getTime
  local tt = 5000
  love.timer.getTime = function() return tt end
  local c = T.getClient()
  c.queue, c.offset, c.spread, c.sendGap, c.lastHt = {}, nil, nil, nil, nil
  c.pclock, c.lastPlayed, c.playedAt, c.behind = nil, nil, nil, nil
  c.minA, c.minB, c.winAt = nil, nil, nil
  local hostClock = 100
  local function snapAt(ht, x)
    player = hostP
    hostP.deployedTroops[1].x = x
    local m = T.capture(st)
    m.t, m.ht = "snap", ht
    send(m)
  end
  -- warm up: steady updates teach the buffer the trip time and the send interval
  for i = 1, 30 do
    tt = tt + 1 / 30
    snapAt(hostClock + i / 30, 200 + i)
    battle.playSnaps()
  end
  local played = battle._mirror.deployedTroops[1].x
  -- now four updates sent 1/30 s apart arrive together, 0.1 s late
  local base = hostClock + 31 / 30
  tt = tt + 0.1 + 1 / 30
  for i = 0, 3 do snapAt(base + i / 30, 300 + i * 10) end
  check(#c.queue >= 4, "a clump waits in the buffer (" .. #c.queue .. " waiting)")
  local seen = {}
  for _ = 1, 30 do
    tt = tt + 1 / 60
    battle.playSnaps()
    seen[#seen + 1] = #c.queue
  end
  local steps, prev = 0, seen[1]
  for i = 2, #seen do if seen[i] < prev then steps = steps + 1 end prev = seen[i] end
  check(steps >= 3 and #c.queue == 0, "they come out one by one on the host's schedule, not all at once (" .. steps .. " steps)")
  check(c.playDelay >= 0.04 and c.playDelay <= 0.35, "the delay stays small (" .. string.format("%.0f ms", c.playDelay * 1000) .. ")")
  check(c.interval > 0.02 and c.interval < 0.06, "each one is smoothed over the send interval (" .. string.format("%.3f", c.interval) .. " s)")
  -- a lost packet on a real line: nothing for 0.4 s, then everything held back comes at once
  -- ("popcorning"). It's played through faster, never in one hop.
  local h0 = base + 4 / 30
  for i = 1, 30 do -- steady again
    tt = tt + 1 / 30
    snapAt(h0 + i / 30, 400 + i)
    battle.playSnaps()
  end
  local h1 = h0 + 30 / 30
  local K = tt - h1 -- the trip: the host's clock is tt - K
  for _ = 1, 24 do tt = tt + 1 / 60 battle.playSnaps() end -- the stall
  check(#c.queue == 0, "during the stall the screen waits on the last update")
  for i = 1, 12 do snapAt(h1 + i / 30, 500 + i * 5) end
  local most, frames = 0, 0
  while #c.queue > 0 and frames < 200 do
    local before = #c.queue
    tt = tt + 1 / 60
    battle.playSnaps()
    most = math.max(most, before - #c.queue)
    frames = frames + 1
  end
  check(most <= 2, "the held-back updates play one or two a frame, not all at once (" .. most .. ")")
  check(frames > 8 and frames < 60, "and catch up within a second (" .. frames .. " frames)")
  -- (the host went on meanwhile; the trip is now longer than at the start: within a few
  -- seconds the buffer follows it, smoothing again instead of playing each one as it comes)
  for i = 1, 300 do tt = tt + 1 / 30 snapAt(tt - K, 600 + i) battle.playSnaps() end
  check(math.abs(c.offset - K) < 0.01, "the trip it expects follows the longer route (" .. string.format("%.0f ms off", (c.offset - K) * 1000) .. ")")
  check(#c.queue >= 1, "updates wait in the buffer again, to be smoothed")
  check((c.behind or 0) < 0.05, "caught up: back on the normal delay (" .. string.format("%.0f ms", (c.behind or 0) * 1000) .. ")")
  -- the banner options draw without errors
  for _, mode in ipairs({ 1, 2, 3 }) do
    local saved = net.option
    net.option = function(id, d) if id == "watchBanner" then return mode end return d end
    tt = tt + 10
    local okd, errd = pcall(battle.drawOverlay)
    check(okd, "banner mode " .. mode .. " draws: " .. tostring(errd))
    net.option = saved
  end
  love.timer.getTime = realTime
end

-- mission-end page: the host's page and its animation timers, nothing else
player = hostP
hostP.gameState = 1
menuPage = 4
box3Timer, uiFade, tempMVPName = 2.5, 255, "Pvt. Test"
hostOnlySecret = 42
local dmsg = T.fullMessage(T.newCaptureState())
check(dmsg.g and dmsg.g.box3Timer == 2.5 and dmsg.g.hostOnlySecret == nil, "host sends the debrief timers only")
dmsg.g.love = 5 -- a forged name must be refused by the client
menuPage = 0
box3Timer = 0
send(dmsg)
check(menuPage == 4 and battle._mirror.gameState == 1 and battle.inDebrief(), "teammate shows the host's mission-end page")
check(box3Timer == 2.5 and tempMVPName == "Pvt. Test", "debrief timers arrive")
check(type(love) == "table", "a forged global name is refused")
hostP.gameState = 0

-- the host leaves the report first: the teammate keeps theirs open until their own Back
send({ t = "bend" })
check(battle.viewing and battle.inDebrief() and menuPage == 4 and box3Timer == 2.5 and T.getClient().hostLeft == true,
    "host left the report: the teammate's copy stays open as it was")

-- the teammate's Esc menu
battle.keypressed("escape")
check(battle.menuOpen, "Esc opens the teammate's menu")
check(battle.menuClick(1, 1) and battle.menuOpen and battle.viewing, "a click beside the buttons keeps it open")
local okm, errm = pcall(battle.drawOverlay)
check(okm, "the menu draws: " .. tostring(errm))
local sw, sh = love.graphics.getWidth(), love.graphics.getHeight()
local firstY = (sh - (4 * 44 + 3 * 10)) / 2 + 20 -- (four rows since 1.3.2: Resync with the host)
check(battle.menuClick(sw / 2, firstY + 5) and not battle.menuOpen and battle.viewing, "Back to the battle closes it, still watching")
battle.keypressed("f10")
battle.keypressed("escape")
check(not battle.menuOpen, "F10 opens it too, Esc closes it")
-- QuarterMaster 2.x hands Esc on as "space" (the game's pause): Space works the same (1.3.4)
battle.keypressed("space")
check(battle.menuOpen, "Space (what QuarterMaster makes of Esc) opens it")
battle.keypressed("space")
check(not battle.menuOpen, "and closes it")

-- the teammate leaves the report on their own (Back), before the host does
battle.leaveReport()
check(not battle.viewing and player == clientReal, "teammate left the mission report: back in their own game, no waiting")
send({ t = "snap", players = {} }) -- the host still on its report: ignored
check(not battle.viewing, "the host's report updates don't pull them back")
-- end of battle restores the real player (here: already done; must stay harmless)
send({ t = "bend" })
check(box3Timer == 0, "teammate's own timer global restored after leaving")
check(bg == hostBg, "client's own background global restored")
love.filesystem.remove("testbg.png")
check(not battle.viewing and player == clientReal and player.gameState == 1, "real player restored after bend")
check(clientReal.myCampaign.secret == true and clientReal.deployedTroops[1].id == 999, "real player untouched")
check(love.filesystem.write("plain.txt", "x") and love.filesystem.getInfo("plain.txt") ~= nil, "writes allowed again")
love.filesystem.remove("plain.txt")

-- sounds: host names clones by their global and records them
check(battle.soundHooked, "Source methods hooked")
local okSd, sd = pcall(love.sound.newSoundData, 64)
if okSd then
  testBeep = love.audio.newSource(sd, "static")
  testLoop = love.audio.newSource(sd, "static")
  T.scanSourceNames()
  local Hs = { snd = {}, pend = {} }
  T.setHost(Hs)
  local c = testBeep:clone() c:setVolume(0.5) c:play()
  local l = testLoop:clone() l:setLooping(true) l:play() l:stop()
  T.setHost(nil)
  check(#Hs.snd == 3 and Hs.snd[1].n == "testBeep" and Hs.snd[1].v == 0.5, "sound recorded by global name")
  check(Hs.snd[2].n == "testLoop" and Hs.snd[2].i and Hs.snd[3].s == Hs.snd[2].i, "loop start/stop recorded")
  check(Hs.snd[1].k == nil, "a sound with a plain volume has no place")
  -- sound distance: a footstep near the host's camera, far from the teammate's
  local savedP = player
  player = { screenx = 0, screeny = 0 }
  Hs = { snd = {}, pend = {} }
  T.setHost(Hs)
  local s = testBeep:clone() s:setVolume(stepScale({ x = 700, y = 400 }) / 2.3) s:play()
  -- far from the host: silent there, but placed (the usual factor is assumed)
  local f = testBeep:clone() f:setVolume(stepScale({ x = 9000, y = 400 }) / 2.3) f:play()
  T.setHost(nil)
  local e = Hs.snd[1]
  check(e.k == "s" and e.x == 700 and e.y == 400 and math.abs(e.f - 1 / 2.3) < 0.01, "footstep placed with its factor")
  check(Hs.snd[2].k == "s" and Hs.snd[2].v == 0, "far footstep placed even though the host hears nothing")
  player = { screenx = 8000, screeny = 0 } -- the teammate's camera is far right
  check(battle.placedVolume(e) < 0.01, "the teammate hears the host's footstep faintly or not at all")
  local v2 = battle.placedVolume(Hs.snd[2])
  check(v2 and math.abs(v2 - 1 / 2.3) < 0.01, "the teammate hears his own side's footstep at full loudness")
  player = savedP
  -- another mod's own sound (mnbCoopExtensions.sourceNames), even when that mod put it into a
  -- game global (German Side's recorded line in rally1): its own name, the clone's too
  local made = love.audio.newSource(sd, "static")
  local savedRally = rawget(_G, "rally1")
  rally1, gsVoice_rally_1 = made, made
  mnbCoopExtensions = { sourceNames = setmetatable({ [made] = "gsVoice_rally_1" }, { __mode = "k" }) }
  T.scanSourceNames()
  Hs = { snd = {}, pend = {} }
  T.setHost(Hs)
  made:clone():play()
  rally1:clone():play()
  T.setHost(nil)
  check(Hs.snd[1] and Hs.snd[1].n == "gsVoice_rally_1" and Hs.snd[2] and Hs.snd[2].n == "gsVoice_rally_1",
    "a mod's own sound goes out under the name it gave it, not the game global it sits in")
  rally1, gsVoice_rally_1, mnbCoopExtensions = savedRally, nil, nil
else
  print("no audio in this LOVE build, sound test skipped")
end

-- the automatic rate: a teammate falling behind brings the host's updates down, and back up once current
do
  local savedSeats, savedOption = net.seats, net.option
  net.option = function(id, d) if id == "syncRate" then return 30 end return d end
  net.seats = { { name = "Host" }, { name = "Ann", ping = 100 } }
  local now = 1000
  local h = { seq = 10, sentAt = {}, lag = {} }
  h.sentAt[5] = { n = 5, t = now - 1.2 } -- update 5 left 1.2 s ago
  T.setHost(h)
  local realTime = love.timer.getTime
  love.timer.getTime = function() return now end
  check(battle.onClientMessage(2, { t = "lag", n = 5 }) and math.abs(h.lag[2].v - 1.1) < 0.01, "Ann is 1.1 s behind (ping taken off)")
  check(battle.onClientMessage(2, { t = "lag", n = 99 }) and h.lag[2].v < 1.2, "a report of an update not sent yet is ignored")
  check(not battle.onClientMessage(2, { t = "other" }), "other messages aren't the battle's")
  -- a teammate's resync: the whole battle after the next update, at most one every 5 s
  local clockBefore = now
  h.joiners = {}
  check(battle.onClientMessage(2, { t = "resync" }) and h.joiners[2] == true, "Ann's resync: she gets the full state after the next update")
  -- (1.3.4) the battle holds for her: the host's simulation waits, everyone is told who for
  check(battle.resyncHolding() == "Ann", "the battle holds while Ann resyncs")
  check(T.viewState().rs == "Ann", "teammates are told who the battle waits for")
  local ran = false
  local realRun = T.getRunTime0()
  T.setRunTime0(function() ran = true end)
  runTime0(0.016)
  check(not ran, "the battle itself doesn't run meanwhile")
  check(battle.onClientMessage(2, { t = "resynced" }) and battle.resyncHolding() == nil, "her window has it: the battle carries on")
  runTime0(0.016)
  check(ran, "and runs again")
  h.joiners = {}
  now = now + 2
  battle.onClientMessage(2, { t = "resync" })
  check(h.joiners[2] == nil and battle.resyncHolding() == nil, "a repeat within 3 s is ignored (no new hold either)")
  now = now + 2.6
  battle.onClientMessage(2, { t = "resync" })
  check(h.joiners[2] == true and battle.resyncHolding() == "Ann",
    "her next ask, 5 s later on her clock but 4.6 s by the host's (a quicker trip), is answered (1.4.2)")
  battle.onClientMessage(2, { t = "resynced" })
  h.joiners = {}
  now = now + 1.4
  now = now + 9
  check(battle.resyncHolding() == nil, "never held longer than 8 s, whatever her connection")
  now = now + 6
  battle.onClientMessage(2, { t = "resync" })
  net.seats[2] = nil
  check(battle.resyncHolding() == nil, "nor for a teammate who left")
  net.seats[2] = { name = "Ann", ping = 100 }
  T.setRunTime0(realRun)
  h.joiners, h.resyncAt, h.hold, now = nil, nil, nil, clockBefore -- (the rate checks below run on this clock)
  T.updateRate(now)
  check(battle.currentRate() == 20, "behind: 30 -> 20 updates per second")
  T.updateRate(now + 1)
  check(battle.currentRate() == 20, "one step at a time (2 s apart)")
  T.updateRate(now + 2.1)
  check(battle.currentRate() == 10, "still behind: 20 -> 10")
  T.updateRate(now + 4.2)
  check(battle.currentRate() == 10, "never below 10")
  h.lag[2] = { v = 0.05, at = now + 5 }
  T.updateRate(now + 5)
  T.updateRate(now + 7.5)
  check(battle.currentRate() == 10, "caught up: waits a while before climbing")
  h.lag[2].at = now + 15.1
  T.updateRate(now + 15.1)
  check(battle.currentRate() == 20, "current for 10 s: 10 -> 20")
  h.lag[2].at = now + 25.2
  T.updateRate(now + 25.2)
  h.lag[2].at = now + 35.3
  T.updateRate(now + 35.3)
  check(battle.currentRate() == 30, "back to the chosen 30, and no higher")
  net.option = function(id, d) if id == "syncRate" then return 30 end if id == "autoRate" then return false end return d end
  h.rate = 10
  check(battle.currentRate() == 30, "automatic rate off: always the chosen rate")
  love.timer.getTime = realTime
  T.setHost(nil)
  net.seats, net.option = savedSeats, savedOption
end

-- a vehicle's engine loop on a teammate's screen: as loud as it is from their own camera,
-- every frame (not at full volume wherever it is)
do
  local savedC = T.getClient()
  local c = {}
  T.setClient(c)
  local savedScale, savedVeh = rawget(_G, "gunScale"), player.deployedVehicles
  gunScale = function(d) return math.max(0, 1 - math.abs((d.x or 0) - 640) / 2000) end
  local vol = {}
  local function src() return { setVolume = function(s, v) vol[s] = v end } end
  local idle, track, other = src(), src(), src()
  player.deployedVehicles = { { id = 4415569038, tag = "halfTrack", x = 5000, y = 300 } }
  c.inst = { [1] = idle, [2] = track, [3] = other }
  c.instName = { [idle] = "opelIdle4415569038", [track] = "hvyTankIdle24415569038", [other] = "rainLoop" }
  battle._updateLoopVolumes()
  check(vol[idle] == 0 and vol[track] == 0, "an engine far from my camera is silent")
  check(vol[other] == nil, "a loop that isn't a vehicle's is left alone")
  player.deployedVehicles[1].x = 700
  battle._updateLoopVolumes()
  check(vol[idle] > 0.9, "and loud once it's near (" .. tostring(vol[idle]) .. ")")
  gunScale, player.deployedVehicles = savedScale, savedVeh
  T.setClient(savedC)
end

-- a thrown grenade on a teammate's screen lands on its spot and rolls off it, never flies on
-- past it
do
  -- thrown to the right, with the game's slightly-off start angle (throwFrag: atan2 + 1.5)
  local g = { typez = "fragGrenade", x = 100, y = 300, targetx = 400, targety = 300, velocity = 300, drag = 0,
    rotationz = math.atan2(0, -300) + 1.5, lob = 300, bounce = 0, walled = 0, scale = 1, expand = 0, shrink = 0,
    lifeSpan = 10, spin = 0, fade = 0, drift = 0 }
  local list = { g }
  local far = 0
  for _ = 1, 120 do
    T.moveParticles(list, 1 / 60)
    if g.bounce == 0 then far = math.max(far, g.x) end
  end
  check(g.bounce == 1, "the grenade reached its spot and bounced")
  check(far <= 410, "it never went past the spot before landing (" .. far .. ")")
  check(math.abs(g.x - 400) <= 160 and math.abs(g.y - 300) <= 160, "and rolled only a little way from it")
  local rg = { typez = "rifleGrenade", x = 0, y = 0, targetx = 0, targety = 300, velocity = 400, drag = 0, rotationz = 0,
    lob = 300, bounce = 0, walled = 0, scale = 1, expand = 0, shrink = 0, lifeSpan = 10, spin = 0, fade = 0, drift = 0 }
  local rgl = { rg }
  T.moveParticles(rgl, 1 / 60)
  check(rg.y > 0 and math.abs(rg.x) < 1, "a rifle grenade turns toward its spot")
  for _ = 1, 120 do T.moveParticles(rgl, 1 / 60) end
  check(#rgl == 0, "and is gone when it lands (it goes off there), it doesn't roll on")
  local molly = { typez = "fragGrenade", sprite = "loot_molotov", x = 0, y = 0, targetx = 5, targety = 0, velocity = 300,
    drag = 0, rotationz = 0, lob = 5, bounce = 0, walled = 0, scale = 1, expand = 0, shrink = 0, lifeSpan = 10, spin = 0, fade = 0, drift = 0 }
  local ml = { molly }
  T.moveParticles(ml, 1 / 60)
  check(#ml == 0, "a molotov bursts where it lands")
end

-- weather on a teammate's screen: made and moved on their own camera (sync audit 2026-11-13)
do
  local saved = player
  player = { screenx = 1000, screeny = 0, option_maxParticles = 1, bcModRain = 1, fluff = 1, bcModDarkClouds = 1,
    rainParticles = {}, fluffBalls = {}, clouds = {} }
  battle._weatherUpdate(1 / 60)
  check(#player.rainParticles == 60 and #player.fluffBalls == 20 and #player.clouds == 20, "rain, fluff and clouds appear")
  local cx = player.clouds[1].x
  for _ = 1, 60 do battle._weatherUpdate(1 / 60) end
  check(player.clouds[1].x < cx or player.clouds[1].x > 2000, "and the clouds drift")
  player = saved
end

-- flashes and banners kept in the game's globals reach teammates (sync audit 2026-11-13)
do
  lightningFlash, ambientLight, ambientLightFlash, majorTimer, majorEvent = 0, 0, 0, 0, nil
  battle._applyFx({ lf = 200, af = 60, mt = 355, me = "Operation Test" })
  check(lightningFlash == 200 and ambientLight == 100, "lightning flashes on a teammate's screen too")
  check(ambientLightFlash == 60, "and gunfire lights the night sky")
  check(majorTimer == 355 and majorEvent == "Operation Test", "the critical engagement banner shows")
  battle._applyFx({ mt = 0 })
  check(majorTimer == 0, "and goes when the host's does")
end

-- the teammate's "Resync with the host" (1.3.2): asks once per 5 s; the whole battle that comes
-- back rebuilds the copy, drops what was waiting, and keeps this window's own camera
do
  local sent = {}
  local realSend, savedC, savedP, savedViewing = net.sendToHost, T.getClient(), player, battle.viewing
  net.sendToHost = function(m) sent[#sent + 1] = m end
  T.setClient({ real = { screenx = 0, screeny = 0 }, inst = {}, savedGlobals = {}, queue = { { ht = 1, msg = {} } } })
  player = { gameState = 0, screenx = 777, screeny = 55, masterScreenx = 777, masterScreeny = 55 }
  check(battle.requestResync() and sent[1] and sent[1].t == "resync", "the teammate asks the host for the whole battle")
  check(not battle.requestResync() and #sent == 1, "not twice within 5 s")
  T.startView({ t = "bfull", cam = { 4000, 0 } })
  local c = T.getClient()
  check(player.screenx == 777 and player.screeny == 55 and player.masterScreenx == 777, "the full state keeps the teammate's camera")
  check(c.resync == nil and #c.queue == 0 and battle.viewing, "the updates that were waiting are dropped, still watching")
  check(sent[#sent].t == "resynced", "and the host is told, so its battle carries on (1.3.4)")
  T.startView({ t = "bfull", cam = { 4000, 0 } })
  check(player.screenx == 4000, "a new battle's full state (not asked for) brings the host's camera, as before")
  -- (1.4.2) an ask the host never answers: the banner goes after RESYNC_WAIT, Resync works again
  local realTime = love.timer.getTime
  local t = realTime() + 100
  love.timer.getTime = function() return t end
  c = T.getClient()
  c.queue, c.interp, c.resyncAskedAt = {}, {}, nil
  check(battle.requestResync() and c.resync ~= nil, "asked again")
  t = t + battle.RESYNC_WAIT - 1
  battle.clientUpdate(0)
  check(c.resync ~= nil, "still waiting for it a while")
  t = t + 2
  battle.clientUpdate(0)
  check(c.resync == nil, "no answer: the Resyncing banner goes")
  check(battle.requestResync(), "and Resync can be asked again")
  love.timer.getTime = realTime
  net.sendToHost, player, battle.viewing = realSend, savedP, savedViewing
  T.setClient(savedC)
end

-- ---- each teammate's own update (1.18): what is far from their screen waits, merged, and nothing is lost
do
  local function both(target, a, b) T.applyDelta(target, a) T.applyDelta(target, b) return target end
  local a, b = { w = T.DEL, hp = 3, n = { x = 1 } }, { w = { ammo = 5 }, n = { y = 2 } }
  local x = both({ w = { ammo = 1, old = 1 }, n = {} }, a, b)
  local y = { w = { ammo = 1, old = 1 }, n = {} }
  T.applyDelta(y, codec.decode(codec.encode(T.mergeDelta(T.mergeDelta({}, a), b))))
  check(x.w.ammo == 5 and x.w.old == nil and y.w.ammo == 5 and y.w.old == nil and y.n.x == 1 and y.n.y == 2 and y.hp == 3,
    "two changes merged into one do what the two did, a table gone and back too")

  local saved = { net.seats, net.sendRawTo, net.sendLooseTo, player, T.getClient(), rawget(_G, "addParticle"), love.timer.getTime }
  local now = 5000
  love.timer.getTime = function() return now end
  local host = { gameState = 0, screenx = 0, screeny = 0, particles = {}, topParticles = {}, explosions = {}, deco = {},
    deployedVehicles = {}, deployedTroops = { troop(1, 300, 300), troop(2, 9000, 300), troop(3, 9100, 300) } }
  local thrown = {}
  addParticle = function(p, kind, px, py, r) p.typez, p.x, p.y, p.rotationz, p.lifeSpan = kind, px, py, r, 200 thrown[#thrown + 1] = kind .. "@" .. px end
  net.seats = { { name = "Host" }, { name = "Ann" } }
  local out
  net.sendRawTo = function(_, data) out = data end
  local st = T.newCaptureState()
  player = host
  local h = { seq = 1, st = st, joiners = {}, lag = {}, snd = {}, pend = {} }
  st.packets = true
  T.setHost(h)
  local real = { gameState = 1, screenx = 0 }
  T.setClient(nil)
  local first = codec.decode(T.pack(T.fullMessage(st), 6), codec.HOST_LIMITS)
  player = real
  battle.onHostMessage(first)
  local mirror = player
  -- one update to Ann: what she then has of soldier i
  local function step(ps, snd)
    now, h.seq = now + 0.03, h.seq + 1
    player = host
    local msg = T.capture(st)
    msg.t, msg.n, msg.ht, msg.ps, msg.snd = "snap", h.seq, now, ps, snd
    T.setHost(h)
    T.sendUpdates(msg)
    T.setHost(nil)
    local m = codec.decode(out, codec.HOST_LIMITS)
    if m.t == "z" then m = codec.decode(battle.unpackZ(m.z), codec.HOST_LIMITS) end
    player = mirror
    T.applySnap(m)
    T.setHost(h)
    return m
  end
  step()
  T.setHost(h)
  battle.noteView(2, { 0, 0, 1280, 720 })
  host.deployedTroops[1].health, host.deployedTroops[2].health, host.deployedTroops[2].weapon.ammo = 50, 60, 3
  step()
  local men = mirror.deployedTroops
  check(men[1].health == 50 and men[2].health == 100, "a man near her screen changes at once, one far away waits")
  host.deployedTroops[2].health, host.deployedTroops[3].dead = 40, 1
  step()
  host.deployedTroops[4] = troop(4, 9200, 300)
  local blood = { { "blood", 320, 300, 1 }, { "blood", 9000, 300, 1 }, { "blood", 9000, 300, 2, { scale = 3 } }, { "spark", 9000, 300, 2 } }
  for i = 1, 3 do T.seedLife[blood[i]] = 200 end -- (the spark is over in no time)
  local e = step({ particles = blood },
    { { n = "testStep", v = 1, p = 1, k = "s", x = 9000, y = 300, f = 0.5 }, { n = "testLoop", v = 1, p = 1, i = 7, l = 1 } })
  check(#mirror.deployedTroops == 4 and mirror.deployedTroops[4].id == 4, "somebody new is there at once, however far")
  check(e.pb and #thrown == 1 and thrown[1] == "blood@320", "a look near her screen comes, one far away waits (" .. table.concat(thrown, " ") .. ")")
  check(e.sb == nil and e.snd and #e.snd == 1 and e.snd[1].i == 7, "a sound out of earshot isn't sent, a loop always")
  now = now + 1
  local c = step()
  check(c.ck ~= nil and c.ck == battle._fingerprint(mirror) and mirror.deployedTroops[2].health == 40 and mirror.deployedTroops[2].weapon.ammo == 3
    and mirror.deployedTroops[3].dead == 1, "once a second all that waited comes, and the copy's fingerprint is the host's")
  host.deployedTroops[2].health = 30
  step()
  check(mirror.deployedTroops[2].health == 40, "and waits again")
  T.setHost(h)
  battle.noteView(2, { 8700, 0, 1280, 720 })
  local seen = step()
  check(mirror.deployedTroops[2].health == 30, "at once when her camera goes there")
  check(#thrown == 3 and thrown[2] == "blood@9000" and seen.pb and seen.ps, "with the blood that waited there")
  T.setHost(nil)
  T.setClient(saved[5])
  net.seats, net.sendRawTo, net.sendLooseTo, player, addParticle, love.timer.getTime = saved[1], saved[2], saved[3], saved[4], saved[6], saved[7]
end

-- ---- another mod's fields (1.18): what only the host reads isn't sent, what may be late waits for its turn
do
  local savedP = player
  mnbCoopExtensions = { sync = {
    { battle = { theirMod = { plans = "host", score = "slow" } }, units = { theirMod = { path = "host" }, theirNote = "slow" } },
    { units = { theirMod = { mood = "slow" } } } } }
  local man = troop(1, 10, 10)
  man.theirMod, man.theirNote = { path = { 1, 2, 3 }, mood = 1, armour = 4 }, "a"
  player = { gameState = 0, deployedTroops = { man }, theirMod = { plans = { { x = 1 } }, score = 5, side = "a" } }
  local st = T.newCaptureState()
  st.tick = 0
  local first = T.capture(st)
  local _, he = next(first.l.deployedTroops.e)
  check(first.s.theirMod.plans == nil and first.s.theirMod.score == 5 and first.s.theirMod.side == "a" and he.theirMod.path == nil
    and he.theirMod.mood == 1 and he.theirMod.armour == 4 and he.theirNote == "a", "a mod's own fields: the host's are left out, the rest goes")
  local t = player.theirMod
  t.plans, t.score, t.side, man.theirMod.path, man.theirMod.mood, man.theirNote = {}, 6, "b", {}, 2, "b"
  local now, later, laterMan = T.capture(st), nil, nil
  check(now.s.theirMod.side == "b" and now.s.theirMod.score == nil and not (now.l and now.l.deployedTroops), "the slow ones wait")
  for _ = 1, 200 do
    local m = T.capture(st)
    if m.s and m.s.theirMod then later = m.s.theirMod end
    if m.l and m.l.deployedTroops then _, laterMan = next(m.l.deployedTroops.e) end
  end
  check(later and later.score == 6 and later.plans == nil and laterMan and laterMan.theirNote == "b" and laterMan.theirMod.mood == 2
    and laterMan.theirMod.path == nil, "and come in their turn")
  mnbCoopExtensions = { sync = { { units = { theirRope = { ["#"] = { to = "host" } } }, lists = { theirMarks = { left = "slow" } } } } }
  man.theirRope = { { to = 5, on = 1 } }
  local mark = { x = 1, y = 2, left = 30 }
  player = { gameState = 0, deployedTroops = { man }, theirMarks = { mark } }
  st = T.newCaptureState()
  st.tick = 0
  local all, waits = T.capture(st), 0
  local _, him = next(all.l.deployedTroops.e)
  local _, it = next(all.l.theirMarks.e)
  for _ = 1, 400 do
    mark.left = mark.left - 0.05
    local m = T.capture(st)
    if not (m.l and m.l.theirMarks) then waits = waits + 1 end
  end
  check(him.theirRope[1].on == 1 and him.theirRope[1].to == nil and it.left == 30 and waits > 380 and waits < 400,
    "a rule for every number, and one for another list")
  -- a shot drawn by QuarterMaster notes whose it is; the stars over a dazed man turn on their own
  man.star1, man.confused = 1, 2
  player = { gameState = 0, deployedTroops = { man }, qmTopParticles = { { x = 1, y = 2, round = { speed = 5, qmBy = man } } } }
  st = T.newCaptureState()
  st.tick = 0
  all = T.capture(st)
  _, him = next(all.l.deployedTroops.e)
  _, it = next(all.l.qmTopParticles.e)
  man.star1 = 2
  local turned = T.capture(st)
  check(it.round.speed == 5 and it.round.qmBy == nil and him.star1 == 1 and not (turned.l and turned.l.deployedTroops),
    "no soldier inside a shot, and a dazed man's stars go once")
  -- seconds that run by themselves, and a number that has to change by much
  local realTime, now = love.timer.getTime, 500
  love.timer.getTime = function() return now end
  mnbCoopExtensions = { sync = { { units = { act = { t = "down", age = "up", at = 10, z = 4 } } } } }
  man = troop(2, 10, 10)
  man.act = { t = 3, age = 0, at = 100, z = 0 }
  player = { gameState = 0, deployedTroops = { man } }
  st = T.newCaptureState()
  st.tick = 0
  local _, shown = next(T.capture(st).l.deployedTroops.e)
  local mate, sends, worst = { act = shown.act }, 0, 0
  local view = {}
  local function go(rate)
    now = now + 1 / 30
    man.act.t, man.act.age, man.act.at = math.max(0, man.act.t - rate / 30), man.act.age + rate / 30, man.act.at + 0.5
    local m, host = T.capture(st), player
    player = { deployedTroops = { mate } }
    T.runCounts(view, 1 / 30)
    player = host
    if m.l and m.l.deployedTroops then
      local _, d = next(m.l.deployedTroops.e)
      if d.act then sends = sends + 1 T.applyDelta(mate.act, d.act) end
    end
    worst = math.max(worst, math.abs(mate.act.t - man.act.t), math.abs(mate.act.age - man.act.age), math.abs(mate.act.at - man.act.at) / 50)
  end
  for _ = 1, 60 do go(1) end
  local running = sends
  for _ = 1, 60 do go(0) end
  check(running <= 4 and sends > running and worst < 0.21, "seconds are counted by the teammate, and put right when the host's stand still"
    .. (" (%d, %d, %.2f)"):format(running, sends, worst))
  love.timer.getTime = realTime
  mnbCoopExtensions, player = nil, savedP
end

-- ---- a mod's own sounds (1.18): the host sends the name and the place, the teammate's window makes the sound
do
  local savedP, savedScale, got = player, stepScale, nil
  player = { gameState = 0, deployedTroops = {}, deployedVehicles = {} }
  mnbCoopExtensions = { cues = { ["their-mod"] = function(name, volume, pitch, spot) got = { name, volume, pitch, spot } end } }
  local h = { snd = {}, pend = {} }
  T.setHost(h)
  battle.cue("their-mod", "boom", { x = 100, y = 50 }, 0.5, 1.5)
  battle.cue("their-mod", "alarm", nil, 0.7)
  battle.unheard = true
  testBeep = testBeep or love.audio.newSource(love.sound.newSoundData(16))
  testBeep:play()
  battle.unheard = false
  T.setHost(nil)
  check(#h.snd == 2 and h.snd[1].x == 100 and h.snd[1].f == 0.5 and h.snd[2].k == nil, "a mod's sound goes once, by its name")
  T.setClient({ inst = {} })
  stepScale = function(at) return at.x == 100 and 0.8 or 0 end
  T.playSounds({ h.snd[1] })
  check(got and got[1] == "boom" and math.abs(got[2] - 0.4) < 0.01 and got[3] == 1.5 and got[4].y == 50, "and is as loud as it is from there")
  T.playSounds({ h.snd[2] })
  check(got[1] == "alarm" and got[2] == 0.7 and got[4] == nil, "one without a place as it was")
  T.setClient(nil)
  mnbCoopExtensions, player, stepScale = nil, savedP, savedScale
end

-- ---- places by prediction (1.18): a man who walks straight on is named once a second, and still shown right
do
  local motion, realTime = battle.motion, love.timer.getTime
  local savedP = player
  local now = 7000
  love.timer.getTime = function() return now end
  local walker, still = { x = 100, y = 200, rotation = 1 }, { x = 500, y = 500, rotation = 0 }
  local keys = { [walker] = 1, [still] = 2 }
  local host, mate = { deployedTroops = { walker, still } }, { deployedTroops = {} }
  local shown = { { x = 100, y = 200, rotation = 1 }, { x = 500, y = 500, rotation = 0 } }
  motion.clientReset()
  motion.hostStart()
  local named, worst, empty, was = 0, 0, 0, {}
  for i = 1, 300 do
    now = now + 1 / 30
    local vx, vy = 40, 0
    if i > 150 then vx, vy = 0, 40 end -- (round the corner)
    if i > 250 then vx, vy = 0, 0 end  -- (and stands)
    walker.x, walker.y = walker.x + vx / 30, walker.y + vy / 30
    was[i] = { now, walker.x, walker.y }
    motion.look(host, keys, now, 30)
    local out = motion.packetsFor(2, nil)
    for _, d in ipairs(out) do
      named = named + #d / 12
      if d == "" then empty = empty + 1 end
      player = mate
      motion.onPacket({ ht = now, d = d })
    end
    player = mate
    motion.update(1 / 30, function(key) return shown[key] end)
    local t = motion._test.client().clock
    if t and i > 30 then
      for k = i, 2, -1 do
        if was[k - 1][1] <= t then
          local a, b = was[k - 1], was[k]
          local f = (t - a[1]) / (b[1] - a[1])
          worst = math.max(worst, math.abs(a[2] + (b[2] - a[2]) * f - shown[1].x) + math.abs(a[3] + (b[3] - a[3]) * f - shown[1].y))
          break
        end
      end
    end
  end
  check(named < 45 and empty > 10, "ten seconds of a walk are a few dozen entries, not 300 (" .. named .. ", and " .. empty .. " signs of life)")
  check(worst < 3, "and he is never shown 3 px off where the host has him (" .. ("%.2f"):format(worst) .. ")")
  -- far from her screen: rarely; at once when he comes near
  local function entries(near)
    now = now + 1 / 30
    walker.x = walker.x + 40 / 30
    motion.look(host, keys, now, 30)
    local n = 0
    for _, d in ipairs(motion.packetsFor(3, near)) do n = n + #d / 12 end
    return n
  end
  local away, far = { [1] = false, [2] = false }, 0
  for _ = 1, 60 do far = far + entries(away) end
  check(far == 2, "both men far away: each once in two seconds (" .. far .. ")")
  check(entries({ [1] = true, [2] = false }) == 1, "one comes near: named at once")
  motion.hostStop()
  motion.clientReset()
  player, love.timer.getTime = savedP, realTime
end

-- ---- packed battle messages: honest ones come back whole, a "zip bomb" is refused (2026-12-21)
do
  local text = {}
  for k = 1, 14000 do text[k] = ("soldier %d at %d,%d "):format(k, k * 7 % 1280, k * 13 % 720) end
  local raw = table.concat(text)
  local pieces = {}
  for i = 1, #raw, battle.Z_PIECE do pieces[#pieces + 1] = love.data.compress("string", "zlib", raw:sub(i, i + battle.Z_PIECE - 1), 3) end
  check(#raw > battle.Z_PIECE * 3 and battle.unpackZ(pieces) == raw, "an honest packed message comes back whole (" .. #pieces .. " pieces)")
  local bomb = love.data.compress("string", "zlib", string.rep("\0", 8 * 1024 * 1024), 9)
  check(#bomb < 20000 and battle.unpackZ({ bomb }) == nil, "a piece that unpacks past a piece's 64 KB is refused (" .. #bomb .. " bytes would be 8 MB)")
  check(battle.unpackZ({ string.rep("x", battle.Z_PIECE + 2000) }) == nil, "a piece bigger than an honest one can be is refused unopened")
  local many = {}
  for k = 1, battle.Z_TOTAL_MAX / battle.Z_PIECE + 1 do many[k] = pieces[1] end
  check(battle.unpackZ(many) == nil and battle.unpackZ("old style") == nil and battle.unpackZ({}) == nil, "too many pieces, or not pieces at all: refused")
end

print(("%d passed, %d failed"):format(passes, fails))
love.event.quit(fails == 0 and 0 or 1)
