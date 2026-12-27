# Mud and Blood Co-op: design (2026-11-10)

Rewrite of the old sketch (file IPC + Python helper, never worked). Based on a read of `game-versions/current/`.
Game code facts are cited as `file:line` so they can be re-checked after game updates.

## What the game allows (findings)
- **No lockstep.** The game never seeds its RNG (`randNbr` = `love.math.random`, urb_engine.lua:78; ~8,100 call sites, also
  called from draw code), and many timers count frames, not time. Two machines cannot simulate the same battle.
  → **Host-authoritative:** only the host runs the battle. Clients are a live *view* of it plus a remote control.
- **Networking:** LÖVE ships `enet` and LuaSocket (checked with lovec: both load). No Python helper, no extra files.
  The game's `luasteam.dll` is a cut-down build: `getSteamID`, `getFriendPersonaName`, `setRichPresence`, overlay, stats.
  **No** Steam lobbies, invites, avatars or Steam networking → players connect by IP. Host reachability, in order:
  UPnP port mapping from HOST (pure Lua: SSDP + SOAP over LuaSocket; send SSDP on the LAN interface, VPN adapters such as
  Radmin 26.x / Tailscale 100.x otherwise swallow it; delete the mapping on stop) → playit.gg tunnel (free, carries UDP)
  → LAN / VPN. UPnP is useless behind carrier-grade or double NAT (a router with a private WAN address), and there playit.gg
  is the real path. Keep the transport swappable in case the
  game's dev ever ships a full Steam networking build (Steam relays would remove all of this).
- Squads: campaign caps the squad at 6 (`squadSize() < 6`, urb_engine.lua:4391). Co-op campaign plan: 3 soldiers per
  player (duo = vanilla 6, trio 9, four 12) with enemy waves scaled up to match; harder, not easier.
  "6" is not one rule but several spots that all assume one player; co-op must scale each to `3 * players`:
  - campaign: dead squad members are only replaced while `squadSize() < 6` (urb_engine.lua:4391);
  - campaign debrief: "full squad" doubles squad XP at `squadSize() >= 6` (39202), full-honour check (39359),
    `bcModTeamCap = 6` (bcChecks.lua:240, checked at urb_engine.lua:39322); 5+ alive gives a Steam stat (39215, blocked by QM);
  - classic: above 6 (`squadSizer()`, counts vehicle crews too) the game randomly calls `sizeControl()` (urb_engine.lua:6022,
    mnb2.lua:5438): artillery, WP, airbursts and strafes that grow with squad size. Already toggleable via
    modifiedFunctions' `disableSizeControl`; co-op raises the threshold instead of removing it.
- **One `player` table holds everything** (troops of both factions in `player.deployedTroops`, vehicles, map, TP, camera).
  It is sometimes replaced wholesale (urb_engine.lua:1554, 45029; mnb2.lua:1143): never cache `player`, read the global.
- **Entities have random `id`s** (`randNbr(9999999999)`, ai.lua:2609) and indexes shift on `table.remove`; sync by `id`.
- **No projectile table.** Shots resolve instantly; what you see is particles (`player.particles/topParticles`),
  explosions (`player.explosions`, advanced and removed *in draw*, drawFiles.lua:919), deco (blood, corpses, craters).
- **Sounds** are fired inline from sim code (~1,300 `:play()` sites, none in battle draw). Clients need sound events.
- **Input** is mostly two-step: a button sets global `mousePrompt = N`, the next mouse release resolves it
  (main.lua:4435 onward). Move orders are inline in `love.mousereleased` (~main.lua:6671) and apply to every troop with
  `selected == true`. Buttons hit-test with `love.mouse.getPosition()` and call `_G[label.."Button"]()` with no args
  (urb_engine.lua:124-190). There is one `mousePrompt`, one selection, one TP pool.

## Architecture
```
 HOST (real game)                         CLIENT (view + remote control)
 runTime0 simulates  ──snapshots 20 Hz──▶ mirror `player` tables, interpolated
 hooks record events ──events (reliable)─▶ explosions, cues, deco, sounds replayed
 executes orders     ◀──orders (reliable)── local selection + clicks turned into orders
```
- enet channels: 0 reliable (lobby, map, events, orders), 1 unsequenced (snapshots).
- Wire format: our own small encoder for numbers/strings/flat tables. **Never `load()` network data** (the old sketch did:
  that is remote code execution). Big payloads (map) go through `love.data.compress("string", "zlib", ...)`.
- Version handshake: mod version + game build; mismatch is refused with a message.
- **Host guard (our free firewall, v0.3.0):** join code (5 chars, rides in the copied address as `addr:port#CODE`,
  GMenu option `joinCode`, NEW CODE re-rolls it); 5 s to send a valid hello or the connection is dropped;
  per-connection limits of 60 msgs/s and 400 KB/s (flooders are cut off); packets over 200 KB and junk earn strikes,
  5 strikes = dropped; host can remove a player (two clicks on their card) and they can't rejoin that lobby; 16 enet
  slots so strangers being turned away never block the 4 real seats. Behind playit every connection comes from the
  local playit agent, so IP bans are useless there; the join code is the real gate. The guard only makes junk cheap
  to ignore: the packets still reach the PC, only playit's paid firewall (or switching the tunnel off) stops that.

## Structure: a co-op layer with its own chapter (2026-11-11)
- CO-OP tile on the main menu → lobby (party of up to 4 cards) → the host picks a **mode card**. Each mode is an adapter
  over an existing mode plus co-op overrides that are active only while co-op runs:
  - **Co-op Classic**: the vanilla Classic battle with the 3-per-player scaling. No persistent squad. Ships first.
  - **Co-op Campaign**: its own chapter with its **own save** (`saveCOOP*.lua`), own XP/rank track and its own thumbnail.
    Uses campaign logic, but never touches the single-player campaign or its soldiers. Each player keeps their own
    3-man co-op roster on their own PC and brings it to whoever hosts; KIA is permanent in that roster, as in vanilla.
    Campaign progress (day/sector) belongs to the host's co-op save.
  - Later: the upcoming Christmas-patch mode, as one more card.
- Co-op overrides replace single-player assumptions only when co-op is on: squad caps, reinforcements, debrief XP,
  size control (see Squads above).
- **Save safety (hard rule):** a client's `player` table is replaced by the host's mirror during co-op, and the game
  writes saves from many places (love.quit, debriefs, menus). Clients must stash their real `player` on joining, block
  every vanilla save write while co-op is active, and restore it on leaving. Never let a mirror reach `saveMNB2/3.lua`.
- Menu space: the main menu has no free column (Career/Squad stacked at x=50, Campaign 275, Classic 500, Options 725,
  Community 950). Plan: stack Options as a half-height tile and give CO-OP its own full column with a thumbnail
  (150x360 like `campaingIcon1`; a placeholder until one is drawn).

## Online play: playit.gg (for hosts behind CGNAT)
- Only the host installs playit (normal install, Program Files, not in the mod folder). One-time: log in from the browser
  prompt to claim the agent, then create one **UDP** tunnel to the co-op port on localhost. Teammates type the playit
  address (`name.playit.gg:port`) into JOIN; the lobby has a field where the host pastes it to show/copy it.
- Not needed for LAN tests, only when testing with a teammate outside the house.
- (v0.9.4) First real test over playit (2026-11-11): the teammate got "Connected" (the welcome arrived) but sat at 0/3
  players forever, so no lobby update ever arrived. Likely cause: enet sends anything over its 1400-byte MTU as fragments;
  on a tunnel/PPPoE/VPN route those big datagrams can be dropped, so the first big message (the host's avatar, right
  after the welcome) never completes and, channel 0 being reliable and ordered, blocks everything behind it. Fix: no
  packet on the wire is over `net.CHUNK` (1000) bytes; bigger messages go as "\0<total>:<piece>", "\0<piece>"...
  and are reassembled before decoding (coop_net.lua `put` / `reassemble`). The guard counts pieces as bytes and the
  message once when whole (a 60 KB avatar is 60 pieces; the old per-message limit was 60/s).

## Lobby (main menu)
- Patches add a **CO-OP** tile to the main menu (`buttonUpdateMenu` menuPage 1 block, urb_engine.lua:8127; drawn in the
  `menuPage == 0 or 1` block of drawFiles.lua ~2564). The click goes to `menu_coopButton()` → our lobby page
  (`GMenu.allocatePage("mnb_coop", "lobby", draw, registerButtons)` when GMenu is installed, else our own page number).
  Lobby buttons use the game's own `Button.new`, so they look and click like vanilla.
- **Four player cards.** Empty = dashed slot "OPEN". Taken = the player's card:
  - **Picture:** the Steam avatar from the Steam client's own cache, `<Steam>/config/avatarcache/<steamid64>.png`
    (Steam root = three folders up from the game folder, `D:/Games/Steam` here; verified the file exists). Each player
    reads *their own* and sends the PNG (~a few KB) once. Fallback: the player's in-game face (faceBase + their
    eyes/nose/mouth/hair, already loaded by the game).
  - **Name:** Steam persona name (`Steam.friends.getFriendPersonaName(Steam.user.getSteamID())`), else profile name.
  - **Showcase (player's choice, GMenu option):** campaign rank insignia (`playerRank1..13`), classic rank
    (`command_1..13`), or a ribbon (`rib1..111`, name/desc in `ribName_N`/`ribDesc_N`). All are game sprites everyone
    already has, so only numbers are sent.
  - Ready tick, ping, seat colour (seat colour also tints that player's selection rings in battle).
- Host: HOST button (port shown, plus LAN IP), picks the mode, START when everyone is ready. Join: IP field (last one
  remembered), JOIN. Leave/Kick.

(Where the co-op saves are: every `coop/campaign/...` and `coop/classic/...` path below is from before 1.5.0. They are
now in one file per QuarterMaster save slot: "Saves in QuarterMaster's slots".)

## Co-op campaign: what 9-12 soldiers need (audit 2026-11-11)
Built so far (v0.3.x): `coop_campaign.lua` runs the game's campaign on its own profile by redirecting the save file
names (`saveMNB3.lua`, `backUp.lua`, `saveMNB2.lua`) into `coop/campaign/` while active; leaves on main menu or quit.
The squad is slots 1..6 of `player.deployedTroops` (created first by `newProfile`, urb_engine.lua:4955, never removed;
NPCs, enemies and crews are appended after). Nothing crashes with squad soldiers at 7..12, but they are silently
second-class unless these are patched (~16-20 sites, mostly urb_engine.lua):
- P1, needed: newProfile squad loop (4955); preGameAdmin placement/perks/weapons for 1..6 (40220-40290); dead-member
  replacement scans `for i=1,6` (bcChecks.lua 1352 bcReplacement, 1384 ribReplacement, 1421 alarmReplacement;
  urb_engine 251 skill, 4391 `squadSize() < 6`); squad/roster/awards menus hard-code 6 cards (drawFiles 3008-3160,
  3296-3560; urb_engine 8199-8301 menuPage 3/4/5); existing co-op saves need a top-up to 3 per player.
- P2, balance: `>= 6` full-squad bonuses (39202, 39215, 39322, 39359), size control (6022), voice lines (6342-6348),
  soldierHit `6 - squadSize()` damage scale (21959), makeBrandies (bcChecks 1108).
- P3, polish: battle face bar spacing (drawFiles 1227, getIconCoord 14975), icon drag-swap (main.lua 6911).
- Fine already: skills/perks/specs, XP (giveXp, groupXp), number-key groups, rings and bars (all loop the whole list).
Built 2026-11-11 (v0.4.0): arrangeSquad/retag/placeExtras/page switch in coop_campaign.lua + qm.toml patches
for the P1 replacement scans and all P2 thresholds via `coopSquadMax()`. P3 (face bar spacing, drag-swap) not done.
Menu idea (built): keep the vanilla 6-card squad screens and add a "page" switch that swaps soldiers 1-6 with 7-12 in the
list while in menus (all vanilla menu code reads slots 1..6), swapped back before a mission starts.

## Own rosters (2026-11-11; built in v0.6.0, headless test 36 checks, not yet tried in-game)
Code: coop_campaign.lua (normalize, arrangeSquad, settleMission at BACK from the mission-end page, onSeatLeft,
sendRoster on welcome/sort/results, applyPendingResults once back from the battle view, Squad-screen right-drag).
`campaign.track()` follows `player` because the game reloads it from the save (pause Options, urb_engine.lua:45029).
Replaces "every teammate's soldiers live in the host's save" (that made replacements and changing players janky).
- **Every player has their own co-op save** on their own PC (`coop/campaign/saveMNB3.lua`, the co-op profile). Its
  squad slots 1..6 ARE that player's roster. The CO-OP CAMPAIGN tile opens the game's main menu on it for anyone
  (Career, Squad...); only the host (or offline) can start a mission, and missions use the host's day/sector.
- **Sorting** on the co-op Squad screen (the game has none). The top slots are the soldiers you bring: four since 1.7.0
  (before: a share of the 6, solo 6, duo 3, trio 2). The rest stay home.
- **Mission start:** clients send their top soldiers to the host (kept up to date: on join, after sorting, after
  results). Each roster soldier carries a stable `coopUid` so results find their way back.
- **Mission end:** the host sends each player their soldiers back (results: XP, ranks, awards, wounds; KIA removed;
  a soldier the game put in that player's slot as a replacement joins their roster). **Soldiers at home get half the
  average XP the fielded ones gained.** The host does the same for its own roster.
- **A player leaves mid-mission** (changed the same day): their soldiers pull out with them, walking to
  the nearest edge (top or bottom); off the map, or after 30 s, they are taken off (parked at -9999, removed at the
  settle). Nothing counts for that player. **A player who joins mid-mission** picks his four on the pre-join screen
  and they come in near the front (1.7.0; see "Squad size, grunts, joining and leaving a battle" below).
  Slots belong to a PERSON (Steam id, else name), not a seat number, since a newcomer reuses the leaver's seat.
  A slot's records (seat, card, owner, uid) follow their soldier by `coopUid` when faces are swapped in the face bar
  (`campaign.followSwaps`, every battle frame before the casualty watch). Until 1.7.1 they stayed by index, and the
  two who swapped were told to their player as fallen (2026-12-20).
- **New player** (no co-op save yet): their own game makes fresh rookies (a new co-op profile).

## Decided: XP day cap and New war (2026-11-11; BUILT the same day, roster test 58 checks, not tried in-game)
Code: coop_campaign.lua (levelCap/CAPS, wrapGiveXp installed in mnb_coop_main, mission day in coopMission.gainz
and in the results, stashVeterans/restoreVeterans around preGameAdmin on D-Day, newWar, sanitize clamps) and
coop_lobby.lua (cap line on the co-op page, "New war" with a confirm click). Found while building: D-Day gives slots
1..6 new perks and an M1 (urb_engine.lua:40220-40283), which would strip veterans joining a D-Day; soldiers with XP
now keep their own.
Players bring experienced soldiers into other people's games and losing them hurts (the "extraction game" feel,
also told to URB). The aim is no XP farming: nobody grinds easy days to level 11 before really playing.
- **Soldiers persist** across wars and across teammates' games. That is the point of the roster.
- **XP stays on the field** (promotions mid-battle are kept), with a **day cap**: day 1 (D-Day) soldiers can't pass
  level 2, day 2 level 4, day 3 onward no cap (11). Day 1's cap alone kills farming; day 2 is extra. From day 3 the
  game's own XP per hit already shrinks with level: damage/10/level (urb_engine.lua:17482 close combat, 21980 fire).
- **Home soldiers** keep half the fielded average XP, capped the same way: gains still need soldiers at risk.
- **A new teammate hosts their own day 1** and veterans join them (no reset needed; veterans just earn nothing there).
- **New war** (co-op page, confirm click): day, sector, career and ribbons start over; the six soldiers stay with
  their levels; the old save is kept as a backup file. Safe because the new war starts under the day 1 cap again.
- Details to confirm when building: "day" = missions won (`player.gainz`, which also picks the map), not calendar
  days; the host clamps impossible values from teammates (xp > 100, level > 11); the co-op page shows the current
  cap and a "capped" floaty text appears in battle. Open: should the higher difficulty or the Germans' combat skill
  (6 + 1/2 per sector ahead of the calendar + 15 at the higher difficulty, ai.lua:2746-2753) raise the cap?
- Build: one wrapper on giveXp (level L is reached at 10*(L-1) XP, so a cap of L keeps xp below 10*L).
- Dropped: operations-style prestige resets, a 2-mission XP lock (a host can always delete the save, so a
  restart-only rule is dodged), tracking the highest day reached.

## Idea: co-op operations mode (2026-11-11; not designed yet, after v0.6 is tested)
Raids instead of the calendar (reference: Mass Effect multiplayer): an operations board with missions to
pick, each a place + difficulty + conditions; harder ones unlock with roster XP or cleared operations; no day order;
soldiers keep XP, KIA stays permanent; mixed-level squads stay the players' choice (shared risk). Levers the game
already has: the map comes from `player.gainz` (sector/setting ranges, e.g. preGameAdmin's bg choice by gainz),
difficulty `player.diff`, battle conditions (bcMod*, setNewBc) that also change rewards. postMissionAdmin advances
gainz/dayz, so an operation would set them before Go and put them back after. Would be a second mode card in the lobby.

## Battle sync (host → clients)
**Built 2026-11-11 (v0.5.0, `coop_battle.lua`, watching only; headless test 42 checks, not yet tried in-game).**
What was built differs from the plan below in one way: no hand-kept field list. The whole `player` is mirrored generically:
- Plain fields and nested tables are diffed against what was last sent (floats rounded to 0.01). Lists of tables are
  diffed per element, keyed by the element's table identity on the host, so a list that shifts (deco trimmed from the
  front, urb_engine.lua:6171; a dead troop removed) sends `rm`/`add` keys, not everything. A reorder sends the key order.
- Never sent: camera, `option_*` settings, weather lists (rain/fluff/clouds stay empty on clients), `delayedAction`,
  `troopBin`, troops' `selected`. Effect lists (particles, topParticles, explosions, text/damage/ui/icon/tip cues,
  water/mine circles) send new entries once, flat (scalars only; an explosion's `dad` is the whole shooter).
- One message per tick (20/s, option `syncRate` 10), reliable on channel 1, zlib when over 400 bytes. Full state on
  battle start and for mid-battle joiners (sent right after a tick so the shared baseline matches).
- Client: the game's update is replaced while watching. It smooths x/y/`*rotation` of troops, vehicles, neutrals and
  planes over the measured snap interval, runs the cue updates, buildingsUpdate, updateLight and screenControl
  (own camera). particleUpdate/topParticleUpdate are NOT run on clients: they also land grenades, drop paratroopers
  and hurt troops (particlesSystem.lua:6514, 1). A first try ran them in a setfenv sandbox with gameplay functions
  stubbed; a stub returning nil made the game's code error every frame and froze every flash and tracer
  (2026-11-11). Now clients move effects with our own looks-only mover (lifetime, drift, spin, drag, fade,
  grow/shrink, flight along rotationz); what an effect does on landing arrives from the host as its own event.
  planeUpdate/delayUpdate are never run on clients either. Lesson: never run game code half-disabled on a client.
- Sounds: `play`/`stop`/`clone` wrapped on the Source methods. The host names Sources by their global (clones inherit),
  loops get an instance id so `stop` reaches clients. Clients hear only the host's sounds.
- Each player's own view (2026-11-11, from in-game tests): roof fading (`fading/roofAlpha/targetRoofAlpha` sent once
  per building, then local), F9/Tab/F3/F4/R, and a client copy of the game's mouse-over pass in its order: tip
  bubbles, soldier card (`mouseOverId`), face names, minimap tooltip + click (camera), vehicle card (`mouseOverId2`),
  roofs, loot tooltips. Not yet: skill/perk tooltips and buttons (need the HUD buttons; with skills), pause overlay.
  Never run buttonEngine on a client: its top spawns gameplay (boat explosion, air support, urb_engine.lua:44363-44372).
- Mission-end pages (4, 5, 10, 14, 15) stay synced after the battle with `view {gs, page}` and the page's animation
  globals (box1..9Timer, play*once, uiFade/dateFade/bgFade/tipText, temp*, mnb2Wave*; clients accept only those
  name patterns). Teammates can't click there: BACK can reset progress or make a new profile (urb_engine.lua:1536-1630).
  Page 4 has 6 hard-coded soldier slots (drawFiles.lua:3441-3574) with the four grades below (3575-3674): the
  4x3 mode needs that page redrawn (grades moved right to make room for 12).
- Client input in battle is blocked except these, own-soldier orders, Esc twice (leave) and Ctrl+F8. All file writes outside `coop/` are dropped
  while watching; the real `player` comes back on bend, disconnect, leave or quit (before the game's quit-save).
- **Battle start:** host sends mode/subgame and the static map once (bgPatch, forest, rocks, deco, buildings, road,
  groundType, placeables, lootables, mineField, trench, endLine). Clients install it into their `player` and enter
  `gameState = 0` with the simulation switched off (`runTime0` skipped; their own camera/scroll still runs).
- **Snapshots (20 Hz):** troops, vehicles, neutrals: only the fields draw code reads (x, y, rotation, state, tag,
  weapon.tag, faction, health, dead, flags packed in a bitmask, gear counters). Client interpolates between the last two.
  Dead troops are sent once.
- **Events (hooks on the host):** `createExplosion`, `floatyText`/`anounceStuff`/`damageCueText` (cues), deco appends
  (blood, corpses, craters), `addParticle` for the visible kinds (muzzle flashes, tracers), planes, and **sounds** via one
  wrapper on the LÖVE Source metatable `play` (reverse map Source → global name built at load), so no 1,300 patches.
- HUD on clients: TP, wave, squad faces from the snapshot.
- D-Day boat ride (campaign day 1, `gainz == 1 and landed == 0`): the sea is the window's background colour, which
  the host's game sets (urb_engine.lua:40176) and a teammate's never did; `battle.beforeDraw` sets it from the mirror
  each frame. The start choices (beachFade -3/-5/-7, diffSelect1..6) are the host's: the teammate's frame draws the
  empty step before it plus "Host is choosing the ...". The two-copies canvas clears to the background colour too.
- **A boat for each player** (1.8.0, the owner's ask: "each boat was for 1 player... if a player joins in the middle, the
  boat is catching up"; coop_campaign.lua "the D-Day boats"; gametest). The host's men ride the game's boat (row 1, y 360);
  each teammate's squad gets a boat of its own above (185) or below (535): a placeable `lvcpSprite` with `coopBoat` = its
  id, metal underfoot and the game's sea (`water`, which slows a man) cut away under it. State in `coopMission.boats`
  ({id, row, dock, x, state}) and on the men (`coopBoat`, `coopBoatSpot`), so a saved battle carries on.
  - At the start (`boardAtStart`, from placeExtras): each player's men to the game's six places (and three between) of
    his own boat.
  - **Joining on the way in** (Omaha joins no longer wait for the landing): the boat sails up from x -300 (420 px/s,
    slowing to 90 near the end, about 4 s), the men riding it where they stand (pinned every frame, orders wait). Then
    it keeps station at x 640 (`ride`), and the ramp drops with the game's at the landing.
  - **Too late for that** (it hasn't caught up when the game lands), **or after the landing while the front is still on
    the sand** (`campaign.BOAT_UNTIL` 2600: the bunkers are at 3000): the boat sails on to the beach and opens there,
    with the game's slam and splash. Past the sand a joiner comes in from the edge as anywhere else.
  - Rows 2-3 first; then the emptiest boat not yet ashore; then a boat docked behind a beached one (x 110); none: from
    the edge.
  - Orders: the game's order code knows only its own boat (main.lua:6678 area check, 6733-6746 clamp), so a teammate's
    click in his boat is replayed as if in the game's and his men's targets shifted back (`campaign.boatShift`, runMove).
  - The grunts stay aboard while the boats come in and pull out (or come back) once ashore; still in the game's boat,
    they walk back to its stern and are taken off there (`coopExitBoat`), not off an edge through the sea.
  - Germans a joiner brings before the landing come in behind the bunkers (x 3000+). `watchRetreats` skips men in a
    boat (a boat from behind starts left of the start line).
  - A player who leaves or crashes before the ramp drops (owner, 2026-12-21: his men vanished and the empty boat landed
    on its own): a boat whose riders are all leaving backs out with them at catch-up speed, as the real landing craft
    backed off the beach (`campaign.boatsLeave`, state "leave"); his men are taken off once past the left edge, the
    boat and its deck at x -300. Leavers in a boat others still ride are taken off at once. Boat ids never repeat
    (`coopMission.lastBoat`). Coming back is a plain join: a new boat from behind. Holding a dropped player's men for
    him to take back was offered and turned down: he leaves as normal and rejoins.
  - A teammate who joins straight into a battle (after a crash, a Steam join) had no JOIN THE FIGHT: it needs his
    co-op save open, which only the co-op screens did. `battle.beforeView` (mnb_coop_main) opens it before the first
    full state is shown, while his own `player` is still in place and saves still go through.
  - `lovec tools/boatPreview` plays it on the real game code with real pictures and saves the frames as png.
  - Teammate's window: a sailing boat is a placeable, which isn't smoothed between snapshots like soldiers:
    `glideBoats` (battle.beforeDraw) eases its x toward the host's last value; a jump over 300 px is taken at once.

## Control (clients → host)
**Rules (2026-11-11), built in v0.5.0 (`coop_squad.lua`, headless test 25 checks):** up to **3 players**; in the campaign
four soldiers each since 1.7.0 (alone: four and two grunts), before that the vanilla 6 shared out. Soldiers belong to players:
- Number keys 1..n select *your* soldiers in face-bar order (the game picks by `shortcut`, which buttonEngine rewrites
  every frame from face order, urb_engine.lua:44396-44424; our buttonEngine wrapper renumbers yours 1..n, others 0).
  7 and box/click selection can't keep someone else's soldier selected on the host.
- Player colour: ring under each squad soldier (qm.toml patch before the white selection ring, drawFiles.lua:261)
  and a frame on each face in the face bar.
- Face drag (right mouse, swap at main.lua:6908-6912) only between two faces of your own group.
- A soldier whose player isn't connected counts as the host's.
- Teammates: select on the mirror (selection is never synced), click ground → `move {ids, x, y}` in world coords.
  The host validates ownership and **replays the click through the game's own love.mousereleased** with only those
  soldiers selected, `buttons` holding only the found loot and crate buttons, prompts off and `love.mouse` reporting
  the teammate's point, then restores its own selection and globals. No copy of the game's move rules. So a click on
  loot or a crate picks it up the game's way (lootClick/lootCratez/gunCratez/supplyCratez/cargoCratez).
- Promotions: each player picks for their own soldiers. Teammate clicks own face → the game's panel opens on their
  mirror (specID/specDisplay/skillDisplay, like iconClick); a choice sends `promo {id, label}`; the host checks ownership
  and the panel's own conditions and runs specClick / perkSelect… Button with specID set, keeping its own panel.
  The host's iconClick does nothing for a teammate's soldier.
- (v0.7.0) Skills: teammate's own face → abilityDisplay panel → `skill {id, n}` → host runs skillClick with specID set.
  Right click → `move {b=2}` replayed as the game's right-button release (items, howitzer/M20).
  Anything that arms `mousePrompt` for a teammate (aimed skills, medic bag, toolbox, intel) is kept per seat on the host
  (`seatPrompt`), never left in the globals; the teammate gets `prompt {p, who}` (their mirror draws the aiming cursor)
  and their next left click fires it through the replay. Backspace → `cancel`.
- (v0.9.5) Prompts aimed at a soldier (Gear menu guns 44-59/76/99/106, first aid, medic bag...) fire in the game's
  troopClick, from its `troop_<id>` buttons. The replay now adds those buttons (25 px, every standing allied soldier,
  as urb_engine.lua:44413) when a prompt is armed. Gear buttons arm the prompt with no mousePrompter, so a seat
  prompt with `who == 0` is kept as is (before, `armedPrompt` threw it away at once: teammates could buy soldiers but
  not guns). Map tips (`tipCuez<n>` buttons) are harvested on the teammate's window as `tipCuez`.
- (v0.9.6) Tips are a spawned list (each window has its own copies), so a teammate's tip click is HUD_LOCAL: their
  window runs tipCuezButton on its own copies (0.9.5 sent it to the host, which faded the host's tip only). The
  hover text comes from clientHover's tip step; the tip's HUD entry no longer swallows it.
- (v0.9.7) Mission report hover on teammates' windows: the game's menu pass (buttonUpdateMenu) never runs there, so
  `squad.reportHoverText` rebuilds page 4/5's hover areas in the game's order (Back, then per slot 1..6 the name and
  the new awards, urb_engine.lua:8235-8303) and clientHover runs in the debrief too.
- (v0.9.7) Teammates leave the mission report when they like, without waiting for the host: Back on the report (32,686 60x30) → `battle.leaveReport` → stopView, back to the lobby, still in
  the session. The host's later report snaps are ignored (no view); its next battle's `bfull` brings them in again;
  their results arrive when the host leaves its report and are applied at once (not watching).
- (v0.9.7) QuarterMaster 1.8 (2026-11-12) has its own input layer (`QM.Input.handle*` in love.keypressed/keyreleased/
  mousepressed/mousereleased) and installs it twice: on module load and from a patch in main.lua, each time keeping
  love.* as its `orig*` unless love.* is already its handler. Our plain love.* swap in between made QM → ours → QM …
  (a teammate's game: stack overflow at main.lua:3492 'origMousePressed' on the first click). `coop_qminput.wrap`: if
  QM's handler is in love.*, ours goes into `QM.Input.orig*` (behind it) and love.* stays QM's; otherwise a plain
  wrap (QM 1.4). Test: tests/qmtest.
- (v0.9.8) GMenu is retired (Gamiseus/MnB-Mods 4edc767, 2026-11-09): QM 1.8 has the menu built in (`QM.Menu`, same
  allocatePage / PAGE_MOD_OPTIONS 86 / modList / activeModIndex) and still reads config.lua as text (plain tables
  only). The chosen value is `QM.settings.mnb_coop[id]` (saveModSettings.lua). net.option and modLibrary.option read
  it first, then GMenu.savedSettings, then the default; the lobby's pages and Options button use QM.Menu, else
  GMenu. mod.json no longer suggests gmenu.
- (v0.9.8) Defense balance (special waves are very strong): Jägers (mnb2CreateJagers, spawned behind the
  front = west of the radar) were not wrapped and got twinned onto both sides; now a one-side special. Several specials
  rolled in one wave share one side (`waveSpecialSide`), the next wave's go to the other.
- (v0.9.8) German vehicles from both sides: a wave's vehicles
  take turns, a special wave's go to its side (`sortVehicles`); a left one is mirrored around our soldiers (x → lo+hi−x,
  angles a → 2π−a, off-map spawns at ≥ −300 since vehicleCleanup drops x < −500). Firing is angle-only
  (coneOfVision/turretConeOfVision), drawing follows rotation, so only driving and targets needed work:
  three qm.toml regexes in vehicleUpdate (5 "targetx > x and axis" backing tests → `coopVehicleBacks`, 4 backing moves
  → `coopVehicleBackSign`, the backing facing → `coopVehicleBackRot`); `wrapVehicleAI` around tankAI, truckAI, benzAI,
  pumaAI, bikeAI, sdkfz2AI, horseCartAI, pak36AI, stationaryAI gives each side its own German front (a right vehicle
  used to aim at the west-most German anywhere, i.e. the left side's) and mirrors a left vehicle's new target;
  far-right retreats (≥ 11000, set outside the AIs too) become x −700. Kept right: Goliaths (tankAI blows them up
  "behind our lines" by x), Wespe/Nebel/howitzer, side-rolling carts. Tests: defensetest.
- (v0.9.8) READY is enforced: the host's starts (menu_goButton, menu_classicButton, a fresh preMNB2Admin, the Classic
  tile) wait for every teammate (`net.readyToStart`, pop-up names who), and a started battle resets everyone. A teammate's
  click shows at once (`pendingReady`) until the host's lobby agrees. Host pause rides in `view.pz`: teammates see a
  PAUSED banner. Each card shows where that player is (`net.WHERE`: lobby, campaign, classic, battle, report, menu;
  `lobby.updatePresence` sends it on change and every 4 s). Teammates' CO-OP CLASSIC tile is drawn closed.
- (v0.9.8) Mod check (coop_mods.lua: which mod is missing on which side, and how serious): each machine
  lists `<game>/Mods` (LuaJIT ffi FindFirstFileA, no console window; mod.json id/name/version/"coop", code = qm.toml
  has patches or a top-level .lua; skips qm, mnb_coop, `_`/`.` folders, `"enabled": false`, folders without
  mod.json/qm.toml; at most 64). Sent in hello / welcome, cleaned on receipt. Severity: pictures-only or teammate-only
  code or `"coop": "host"|"any"` → FINE; unmarked code only on the host or code version differs → CHECK; a `"both"`
  mod missing or in another version → SERIOUS. Pop-up at join when CHECK or worse, "!" on the card, the list in the
  card's tooltip (host: each teammate; teammate: the host's card). README explains it for players. Test: modtest.
- (v0.9.9) Co-op Classic rules (12-soldier size control, double TP) apply to every co-op defense battle, solo too
  (`coopClassicRules`: defense.on, or Classic with teammates); they were teammate-only. Wave doubling stays teammate-only.
- (v0.9.9) Falling back in the defense goes to the radar: alliedRetreat
  (x − 100..600) is wrapped and the panic run (ai.lua:5723, x − 1280) patched to call `defense.panicked`; both pick a
  spot ~75 px from the radar on the soldier's own side. Tactical withdrawals still leave.
- (v0.9.10) Each side faces the game's full normal wave, solo too (if the original spawns 4, co-op has 8,
  4 on each side): every German of a normal wave is twinned to the left (no more solo split), its vehicles too
  (`twinVehicles`: a deep copy with a new id, sent left; Goliaths/artillery/carts stay single on the right), and a
  normal paradrop lands on both fronts. Special waves stay whole on one side. Per side this is the original Classic:
  6 of the 12 soldiers and half of the doubled TP against one full wave.
- (v0.9.10) What scales with the squad: wave sizes and special-wave sizes don't (wave number only; specials are fixed,
  meant to overwhelm). Size control was scaled (12/24); crowd control after wave 100 (mnb2.lua:639, (realSquadSizer −
  12)% → spawnCombinedForce) now uses coopSizeLimit × 2 (24 in co-op Classic), and its Combined Force is wrapped
  like a special wave (whole, one side, not twinned).
- (2026-12-16, owner: "bigger waves in co-op") Normal waves grow with the players in the battle: each player past the
  first adds `defense.WAVE_PER_PLAYER` (0.5) of the wave's men (2 players 1.5×, 3 players 2×), on top of the defense's
  twinning (`defense.growWave`, called from wrapWave in the defense and in an ordinary Classic battle with teammates).
  Extra men are copies of the men the game made (specialists too), placed next to them; infantry only, no extra
  vehicles; special waves (and the Combined Force) are never grown (in an ordinary battle wrapSpecial marks their men
  `coopSpecial`). The fraction is carried wave to wave (`defense.waveCarry`), so the count is exact, not rolled.
  Solo defense: unchanged. Test: defensetest.
- (v0.9.11) Co-op Classic has its own Classic profile (it must never touch the real rank, ribbons or counters
  like totalMNB2Game). `campaign.classic` (coop_campaign.lua) uses the campaign's file redirect with `coop/classic/`:
  `saveMNB2.lua` (menu_classicButton, urb_engine.lua:39939), and also `saveMNB3.lua` and `backUp.lua`, because leaving
  Classic loads the campaign save and copies the Classic stats into it (postMNB2Mission, mnb2.lua:1142-1192) and
  Back on the mode select loads it too; a stand-in campaign profile lives in `coop/classic/saveMNB3.lua` so the real
  one is never read. `enter()` (CO-OP CLASSIC tile) puts the stand-in in `player` (fresh by the game's newProfile on
  the first game, settings copied in) and the game's own button then creates/loads the Classic profile; `exit()`
  saves what is loaded and puts the real `player` back (settings carried back, `mnb3Tomnb2_maxWave` restored: the
  game hands it to the next Classic profile). It runs when the menus come back to the lobby page or the main menu
  (every menu frame), on Back from the lobby, when the co-op campaign opens, and on quit. Never active together
  with the campaign. Not covered: Steam stats/achievements the Classic code sends (steam_classicWaves, ...). Test: classictest.
  ONE CO-OP CAREER (2026-11-12): the stand-in is gone. While co-op Classic is open only `saveMNB2.lua` goes to
  `coop/classic/`; `saveMNB3.lua` and `backUp.lua` go to `coop/campaign/`, so the profile the game copies the Classic
  rank and ribbons into is the co-op campaign profile (`enter()` loads it with `campaign.loadProfile`), as the real game
  does with the real one. `mnb3Tomnb2_maxWave` is set to that profile's maxWave. An old `coop/classic/saveMNB3.lua`
  from before is simply no longer read.
- (v0.9.11) Lobby layout: CAREER and SQUAD sit in column 1 of the lobby too, the same tiles in the
  same place as on the co-op page and the game's main menu; they open the co-op profile (`campaign.enter`) and the
  game's own screen, and its Back returns to the page they came from (`lobby.returnPage` / `lobby.backPage()`, used by
  campaign.update). HOST A LOBBY / JOIN / CANCEL / CLOSE LOBBY / LEAVE LOBBY are links in the connection tile (five
  slots). No READY on the lobby any more: see the ready room. Test: hubtest.
- (v0.9.11) READY ROOM: READY is asked when the host chooses the game mode, with everyone on the same screen;
  teammates click READY, then the host clicks START. `lobby.gate(title, retry)` replaces the old
  `readyToStart` gates in menu_goButton and preMNB2Admin (now every call, a carried-on Classic battle too); picking a
  Classic mode (menu_classicButton, the CO-OP CLASSIC tile) is free. If a teammate isn't ready, the host goes to the room
  page with the start saved as a closure, and `net.stage` (the title) rides on the lobby broadcast; `lobby.updateRoom`
  (every frame) pulls teammates who aren't watching a battle into the room and back to the lobby when the stage goes.
  START (all ready) goes back to the page the start came from and replays it; Cancel goes back and resets READY.
  Known: the para button spends its credit before preMNB2Admin, so cancelling the room after it costs that credit.
  Tests: cooptest (stage sync), hubtest (gate, start, cancel, a teammate pulled in and out).
- (v1.1) Kept mission report (teammates keep their own open): a "bend" that arrives while a
  teammate is on the mission-end page no longer stops the view; `C.hostLeft` freezes it as it stands (banner says the
  host has left) until their own Back (`leaveReport`). A new battle's "bfull" replaces it as before.
- (v1.1) AUTOMATIC RATE (option `autoRate`, on): teammates send `{t="lag", n=<last applied update>}` every 0.25 s
  (battle.clientUpdate); the host keeps each update's send time (`H.sentAt`, 512) and takes
  backlog = now - sentAt[n] - ping, smoothed per seat (`H.lag`). `updateRate` (every host frame): worst backlog
  > 0.5 s steps down 60/45/30/20/10 (2 s apart); < 0.15 s for 10 s steps up one, never above the chosen `syncRate`.
  One shared stream, so it follows the slowest teammate. Ctrl+F8 shows the rate and who is furthest behind. The
  catch-up PAUSE (wait for a teammate > 2 s behind) is not built. Test: battletest.
- (v1.1.2) Leaving a battle: the host's pause menu gets a fifth entry, BACK TO LOBBY (y 660 under the game's four,
  registered after buttonEngine, drawn after the game's draw; only with teammates in the battle). It runs the game's
  own pause_optionButton (saves the battle to carry on later) and lands on the lobby page; Options itself stays closed
  with teammates. A teammate's Esc (or F10) opens our menu over the battle: back / leave the battle (stay in the
  lobby) / leave the session (it replaced "Esc twice").
- (v1.2.0) STEAM: joining and the connection over Steam, with nothing needed from URB and no playit.gg tunnel. The game's steam_api64.dll is a recent SDK (Friends v017, Apps v008, User v021, NetworkingMessages v002,
  NetworkingUtils v004; SteamAPI_RegisterCallback exported); `coop_steam.lua` calls its flat C API through LuaJIT FFI.
  No game file is changed; the game's luasteam (apps/friends/user/userStats/utils/UGC/input/extra only) is untouched.
  * Join Game / invites: rich presence "connect" = "+mnb_coop steam:<host id>#CODE" while hosting with a free seat;
    INVITE (STEAM) opens ActivateGameOverlayInviteDialogConnectString. A join arrives on the command line (`arg`,
    GetLaunchCommandLine) or, game running, as callback 337; it waits for the main menu or the lobby, then net.join.
  * Callbacks: a hand-built CCallbackBase { vtable, flags (8), id (12) }, vtable = run, run, size (MSVC reverses
    the Run overloads; one function serves both). Steam runs them inside the game's own Steam.runCallbacks (steamz,
    every second) and ours, every frame while a Steam session is up (SteamAPI_RunCallbacks).
  * Transport: ISteamNetworkingMessages behind an enet-shaped stand-in (service/flush/destroy/totals; peer
    send/round_trip_time/disconnect_now), so coop_net's guard, chunking and the battle sync are unchanged. Channel 2
    handshake: "\1hi" (repeated) -> "\1ok" = connect; "\1p"/"\1q" each second = keep-alive + round trip; "\1by" =
    leaving (handled after that pump's data, so a "refuse" sent before it arrives first); quiet > TIMEOUT[2] = gone.
    Sends: reliable + no Nagle + auto-restart (41); data on channels 0/1. Session requests (callback 1251) are
    accepted while hosting through Steam (the guard decides who stays) or from the host being joined.
  * Hosting opens both: Steam and the UDP port (LAN, playit). The address shown/copied is "steam:<id>" unless a
    playit address was pasted. Joining "steam:<id>#CODE" uses Steam; anything else enet. Two copies on one PC (one
    Steam account) still use 127.0.0.1.
  * Option steamJoin (on) switches all of it off at the next start. Test: steamtest (a fake Steam routing between
    ids in one process: transport, then the real lobby code on top; struct layouts checked).
  * (1.8.0) OPEN GAMES, the server browser (the owner's point: join strangers without a friend request). A host
    hosting through Steam makes a public ISteamMatchmaking lobby (Matchmaking v009) as a notice board: nobody enters
    it, Steam drops it when the host's game closes. Keys: mnb_coop=1, v, host (Steam id: GetLobbyOwner needs
    membership), name, n, max, where, locked, code (open listing only: a listed open game is meant for anyone),
    ping (GetLocalPingLocation as text; the browser's EstimatePingTimeFromLocalHost gives each row's ping without
    connecting). The list asks worldwide (distance filter 3), mnb_coop=1, at most 50, every 15 s while the offline
    lobby page shows, sorted joinable (same version, a seat free) then nearest. Joining = the usual "steam:<id>#code".
    Call results (LobbyCreated_t 513, LobbyMatchList_t 510) are polled each frame through ISteamUtils v010
    IsAPICallCompleted/GetAPICallResult, and a callback object is also registered (SteamAPI_RegisterCallResult)
    in case the game's own once-a-second callback run takes the answer first. Strangers' text is cleaned (valid
    UTF-8, no control characters, cut) before the font sees it. The list lies over seats 2-3 while not in a lobby.
    Option listLobby: open (1, default) / locked (2: no code on the card, the row puts "steam:<id>#" in the address
    box) / not listed (0). Tests: steamtest (a fake lobby service), hubtest (rows, clicks), lobbyPreview
    lobby_open_games*.png.
- (v1.1.2) Gliding fix: a snap that changes other fields of a moving element no longer finishes its glide at once
  (it jumped to the end of its move: the jitter); untouched gliding fields restart from where they are.
- (v0.9.11) Co-op ribbons (`coop_ribbons.lua`, ids from 201): a registry that defines `_G["rib<id>"]` (png from the mod's
  `sprites/` via io.open; a flat fallback if missing), `ribName_<id>`, `ribDesc_<id>`, so the game's ribbon screen
  (draws every owned ribbon in player.ribs order, 72 slots), tooltip, hasRib and announceRibbon just work. Only awarded in
  co-op play (campaign active, or defense.on). `checkRibCondition` is wrapped: our ids go to the registry, the game's to
  the game; the game's per-wave call for 65 also runs our checks. 201 Two-Front War (wave 100 in a defense): +2 TP cap,
  put back after the game's clamp in the `giveTp` wrap. 202 Hold the Line (wave 50, mnb2Miss 0): award works, the
  free-riflemen effect is a TODO. 203 Brothers in Arms (25 revives, `player.coopStats.revives`): stub until the revive
  hook exists. Art: `tools/ribbons` (LÖVE program, drawn 4x and averaged down, fixed seed). Test: ribtest.
- (v0.9.11) WALLETS (`coop_wallet.lua`): in a co-op Classic battle with teammates each player has their own TP (a shared
  cap of 20 starved three players). The host's wallet is `player.tp`; teammates' are host-side numbers per seat, started
  at the host's TP when the battle begins (new troop list = reset; never saved). Every `giveTp` adds its FULL amount
  to every wallet, each capped at the game's `tpMax` (read after the game's own giveTp ran), not doubled any more;
  solo (a solo defense) keeps one pool, doubled. A teammate's replayed order (`move`, `hud`, `skill` in
  `squad.hostRunOrders`, so every armed prompt, bought unit, strike and gun) runs in `wallet.with(seat, fn)`: their
  wallet is swapped into `player.tp` for the call and stored back, the host's put back even on an error. Direct income
  the game adds to `player.tp` itself (sitrep +5, directive TP Surge, withdrawal refund) lands in whichever wallet is
  in `player.tp` then: the host's, except inside a replayed order. Teammates see their own TP: the host sends `wallet {v}`
  on change and the mirror's `player.tp` is overwritten every frame (`wallet.clientApply`); the mirror never reaches
  saves. G gives 5 TP to the next player (round the table): the teammate sends `givetp` with no fields, the host decides
  amount and receiver, clamps to what the giver has and what fits the receiver's cap, one give per 0.5 s per seat.
  Test: ordertest.
- (v0.9.11) Wave pace: the next Classic wave comes at `deployTimer > 60 + totalAxis()` (urb_engine.lua:6084). The
  defense twins every wave, so twice the Germans stand and waves (and their TP) came slower; a qm.toml regex patch makes
  it `totalAxis() / coopWavePace()` (2 in a defense battle, 1 elsewhere or without the mod). Test: defensetest.
  (Wallets are capped at tpMax + `ribbons.capBonus()`, so Two-Front War's +2 reaches every wallet.)
- (v0.7.0) H halts only the presser's soldiers (`withOnly`: others' playerControlled hidden for the call); Alt clicks
  queue waypoints and each player's Alt release sends only theirs (`withOwnWaypoints`). Pause > Options (saves and
  leaves the battle) is refused while teammates are in.
- (v0.7.0) Sound distance: the host notes the gunScale/stepScale/... call before each setVolume (place + factor);
  teammates recompute the loudness from their own camera.
- (v0.8.0) Face drags for teammates: right-drag own face onto own face → `swap {a, b}` → host swaps the two entries.
- (v0.8.0) HUD buttons for teammates (command abilities `playerSkill_`, Classic mnb2 menus, trench buttons,
  directives, broom). The teammate's window runs the game's buttonEngine on the mirror (soundCpt pushed down so no
  chatter/ambient spawns) to get the buttons and tooltips. Menu pages (mnb2Reinf…mnb2Back, directiveMenu) open
  locally; `mnb2MenuDisplay` and `player.showDirective` (now LOCAL in the sync) are each player's own. Other
  buttons → `hud {label, x, y, cx, cy, ids, menu}`; the host whitelists the label, then swaps in the teammate's
  selection, menu page, camera (player.screenx/y) and mouse for one Button.click, so screen and world buttons
  both land right; prompts go to `seatPrompt`; the teammate gets `ui {m}` (their menu page after).
- (v0.8.0) Classic ownership (TP one shared pool; recruits belong to the recruiter):
  `squad.active()` is also on in a Classic battle hosted with teammates; the starting soldiers are dealt in turn
  (host first) once per battle (`coopOwner`); soldiers a teammate's HUD click brings in get their `coopOwner`; the
  host keeps the game's Ctrl groups. Not yet: delayed arrivals (paradrops landing later) count as the host's.
- Kept on purpose: the shared voice-line throttle (spamTimer). Every voice plays on every machine, so one throttle
  is what keeps the shared soundscape from stacking voices; per-player timers would double the chatter.
- Not yet: r35/brestCannon crew spot follows only the host's selection.

## Co-op Classic: DEFENSE (2026-11-11; built v0.9.0, headless test 26 checks, not yet in-game)
- CO-OP CLASSIC tile (host/offline) → leaves the co-op campaign save → the game's Classic on its own co-op Classic
  profile (`coop/classic/`, v0.9.11; not the host's real Classic rank) → the player picks a Classic mode. Plain modes (0-6, 9) get the defense layout; para (7),
  trench (8, 10) and special events (99) play as usual. TYPE in the ready room turns it off (an option until 1.13.0).
- Layout (after preMNB2Admin): squad (in a ring; since 1.12.2 a line on each side) around a radar at the map's middle (endLine/2, y 360), camera there.
  The radar uses its own placeable names `coopRadar`/`coopRadarTop` (pictures = the game's radarBase/radarTop) so
  the game's radar rules (alliedEw cancelling support, wave-end reveal, capture, destruction) don't touch it.
- Waves with teammates (doubled): every German infantryman a wave makes stays right and
  gets a twin mirrored to the left (copy of his tables, new random id), so each side faces the full wave. Solo
  defense keeps the split below.
- German support, two fronts (`defense.frontLines()` = westmost, eastmost friendly soldier; `mirrorX` mirrors a
  point around their middle, so "front + 1000" east becomes "front - 1000" west): fjDrop paratroopers drop on both
  fronts with teammates (alternate solo); germanArtyPrefire / preAirBurst aimed exactly at alliedFrontLine() alternate
  fronts (strikes called on a spot stay put). Strafes (axisStrafe) stay east: the plane flies right to left.
- Waves solo: spawnMNB2Wave wrapped; every other German it makes is mirrored to the left flank (same distance west of the
  westmost player as the game put him east of the eastmost). `coopSide` "L"/"R" on every German; any German that
  appears without one (map, paradrop, crews, frontal assault) gets the side he's on. Vehicles all stay right
  (their AI has hard left-facing rules, ai.lua:3403 and siblings).
- AI: the Classic branch of axisAI2 (urb_engine.lua:17793) only uses moveForward/axisAdvance/axisInFront/
  axisRetreat for direction; wrapped so "L" Germans go right, retreat left, and count/advance with their own side.
- Score: a German within 130 px of the radar, or past its line to the other side, = one miss (the game's
  `mnb2Miss`, iron crosses on the HUD; 10 = game over, the game's own rule). He's sent back to his side (right:
  x 12000 like the game's misses; left: x 600). "L" Germans are kept right of x 330 so the game's own x<300 miss
  never fires for them. Jagers/zombies don't score (as in the game).
- (v0.9.5) Special waves (one side only): the boss waves spawnMNB2Wave rolls
  (mnb2.lua:750-793, mnb2CreateFJ/SS/Wer/.../Feld) are wrapped (`defense.wrapSpecial`): the whole wave comes from one
  side, alternating, with no twins. They run inside spawnMNB2Wave, so their Germans get a side first and wrapWave
  (which only takes Germans with no side) leaves them alone; a paradrop inside one drops on that side only
  (`defense.specialSide`).
- (v0.9.3) Spawn clearance (Germans spawned on the radar): no new German within `SPAWN_CLEAR` (900 px)
  of the radar. The game aims waves (front + 750), paradrops (front + 0/600/1000, spread ±500) and carts at the
  front line, which here is next to the radar. Waves: right Germans pushed to radar + 900..1100, twins/left ones to
  radar - 900 or further. fjDrop aimed at least radar ± 1400 (900 + the drop's 500 spread). Catch-all in
  defense.update: any German appearing without a side inside the zone moves to its side's edge. Loading a battle
  under way gives the Germans already there a side first, so they're not moved.
- Ownership: the Classic dealing from v0.8.0 (start soldiers in turn, recruits = recruiter's; TP was shared, own wallets since v0.9.11).
- (v0.9.3) TP income doubled in co-op Classic with teammates (the shared pool was too tight for two fronts):
  `giveTp` wrapped (mnb_coop_main.lua), host only. The cap (20 + ribbons) isn't raised, so spend it or lose it.
  The radar can't be destroyed: the game's `destruction()` (particlesSystem.lua:7028) removes placeables by exact
  name only, and nothing else removes `coopRadar`.
- After the battle, Back on the end page → the Multiplayer screen.
- (v0.9.1) The clearing: everything within 260 px of the radar is removed at setup (trees, rocks, placeables,
  leaves, mines, groundType, deco); a building reaching into it goes whole with the pieces within its radius;
  roads, bgPatch and loot stay; `decoStart` is lowered by the deco removed (the game trims battle deco after it).
- (v0.9.1) Friendly arrivals come in at the radar: the game puts hired soldiers at x 10 (mnb2CallReinfButton,
  mnb2.lua:4972) and bought vehicles at the left edge; any allied soldier or vehicle that first appears left of
  x 600 is moved to the radar's x (±150, vehicles ±250) at the top or bottom edge (alternating, like the horse
  cart, germanSideCart mnb2.lua:6761) and walks/drives to the radar. What's on the map at setup is left alone.
- (v0.9.1, review fixes) Loading a Classic battle under way (preMNB2Admin with ui_gameStarted ~= 0) doesn't redo the
  layout; it's a defense again if its `coopRadar` is there. Tactical withdrawal in the defense leaves by the nearest
  top/bottom edge (patch on ai.lua:1690 → defense.withdraw), then the game's own take-off at x < 100 (refund chance
  kept). Left Germans sidestep fire like the game's moveForward. Fixed an `a and b or c` trap in wrapAdvance.
- (v0.9.1, review fixes) Teammates' moves no longer close the host's open promotion/skill panel (panel globals saved
  in the replay). Battle-ending or whole-team HUD buttons (mnb2Retreat, trenchRetreatz, trenchUp, trenchRetreat) are
  host-only. Up to 40 soldiers per order (Classic armies).
- (v0.9.1) Size control (Classic's big-squad punishment, urb_engine.lua:6022-6026) in a co-op Classic battle
  with teammates: starts above 12 soldiers for the whole team instead of 6, and its ten-times step above 24
  instead of 12 (three each). `coopSizeLimit()` in mnb_coop_main.lua; solo stays 6/12.
- (v0.9.1) Teammates' windows start the Classic background loop themselves (bgSound / cologne / night): the host
  starts it in preMNB2Admin, before the sync runs, so it never reached them.
- Ideas for later: vehicles from the left too (needs the vehicle rotation rules mirrored), a points-lost counter of
  its own, radar sprite of our own.
- Each troop gets `coopSeat` (1 = host). Units a player recruits are theirs; the host's starting squad can be split.
- Clients select locally on their mirror (selection never touches the host's flags) and send **orders**:
  `move(ids, wx, wy)`, `recruit(type)`, `skill(id, slot)`, `prompt(N, ids, wx, wy)` in **world** coordinates.
- Host runs an order by swapping state for one call: save the host's `selected` flags / `mousePrompt` / `mousePrompter`,
  set them to the client's, run the action (our own `coopMove` for moves, the game's function or prompt resolver for the
  rest), restore. Orders are queued and run at the start of the host frame, never mid-update.
- TP: shared pool by default (true co-op); option to split TP income per seat.
- A client that leaves gives its troops back to the host.

## Security pass (2026-11-12, after Gamiseus reviewed the code: "how can the built-in systems be used to mess
with the data that DOES get sent?")
Already in place: data-only codec (no load), depth/size limits, the connection guard (join code, hello timeout,
strikes, message/byte rates), ownership checks on every order, host-only buttons, saves blocked while watching,
image paths checked, debrief globals by name pattern, every client draw/update in pcall.
Fixed in v0.9.7:
- **HUD buttons:** a label only names a `<label>Button` function. The host now runs the game's own HUD pass for the
  teammate's menu page, selection and camera and refuses a label that isn't on their screen (any mnb2*/trench* Button
  function could be called before, e.g. main-menu ones mid-battle).
- **Soldiers from the network** (rosters to the host, results to a teammate): fields the game turns into sprite/text
  names must name something loaded (spec, state, face parts, perks 1..21, nextPerk, award icons), the weapon is
  rebuilt from its tag by weaponCreator (no crafted damage/range/rof), numbers finite (|v| <= 1e9), strings <= 64
  (names 40). A bad value used to break the drawing on every machine showing that soldier.
- **Avatars:** the PNG header's pixel size must be <= 512x512 before decoding (a few KB can claim 30000x30000).
- **Coordinates** from teammates: finite and clamped to the map (the codec accepts "inf").
- **Byte guard:** big packets sent in one piece count their bytes (v0.9.6).
Accepted then, low risk: a hostile host could still send huge (bounded: 64 MB, 4M items) or zlib-bomb snapshots to
the teammates who chose to join it, and set `temp*`/`box*Timer`-style debrief globals (drawing errors are caught and
shown; the teammate's own globals come back when they leave). Closed in 1.8.4, below.

## Game 1.0 (1.9.0, 2026-12-21, branch game-1.0; not released, not yet tried in game)
Built against game 1.0a rebuilt from Gamiseus's decompile diffs (`<workspace>/vanilla-src-1.0a`, code only), before
the game is out. Every headless test passes on it (`MNB_VANILLA_DIR=<that>`), gametest on SEED 7 and 21. What changed:
- **Patches.** The selection-ring anchor's first line gained `or i == recruitmentTarget` (a wildcard now). Driving
  moved into `handleRotation` (urb_engine.lua) through `VehicleTraffic.drive` (vehicleTraffic.lua), which also picks
  when a vehicle backs up: the German-vehicles-from-the-left patches got three of their own there; the two in
  vehicleUpdate still hold for its coasting branches.
- **Sectors.** 1.0 split Heart of Germany: Heart of Germany (zone 17, days 268-299), the Magdeburg Corridor (zone 18,
  300-319, the old briefing picture), the Elbe from 320 (zoneNbrTell, sectorTell2). The co-op map has 19 sectors.
  A war saved with 18 is moved over once (`coopFront.v`, ops.progress): the Elbe's wins go to 19 and so does a picked
  Elbe mission; the corridor counts as secured if the old Heart of Germany was; a Heart of Germany mission whose day
  now lies in the corridor comes back to day 299 on a new field. A teammate's front arrives already in today's
  sectors (ops.cleanProgress). The map's Magdeburg town label gave way to the sector's.
- **Saves.** 1.0's ProfileStore writes `<save>.pending`, keeps `.bak` / `.bak2`, reads every write back, and on load
  takes whichever has the highest revision. Those names weren't redirected: a co-op save's backups would have been
  written into the real save folder, where the real campaign's next load could have picked the co-op profile. A
  co-op save's side files now live in memory for the session (coop_campaign.lua, SIDE_FILES; a teammate's kept
  campaign forgets its own when it closes). camptest checks they never reach the real folder.
- **Main menu.** 1.0 draws the main menu and its Career, Squad, Campaign and Classic panels with MainMenu
  (mainMenu.lua), and drawState1 returns before our drawMenu call there: drawMenu now also runs after
  MainMenu.draw. MULTIPLAYER is a tile in the top bar's gap left of CAREER (x 400, 159x50, the tools' look). Our
  header is left off 1.0's panels (it would cover their top bar, and its tabs would go to the panel's clicks); their
  Back still leads to co-op. The co-op Squad screen's GOING / HOME tags and right-drag follow 1.0's roster rows.
  Mazocore (one run of its own, saveMazocore.lua) and Trench (Classic's save) stay closed while co-op is open.
- **Stream.** The service record, miles walked and the Pionier's job cooldown are host-only (6 KB/s together).
  Left: a 1.0 Omaha landing has more moving men (113 in synctest's battle, 74 before), so the positions alone are
  ~27 KB/s at 30 a second; synctest's 30 KB/s line can't carry it (its packets are recorded at full rate: the host's
  automatic rate would step down on such a line, untested).
- **Game wrappers.** 1.0 wraps some of the same functions in love.load (sessionServices.lua: preGameAdmin,
  preMNB2Admin, spawnMNB2Wave, postMNB2Mission; Mazocore: postMissionAdmin, pause_optionButton, menu_backButton),
  after every mod's: theirs run outside ours and call ours, except Mazocore's while a Mazocore run is active.
- **1.9.1 (2026-12-22): after the first evening on 1.0.** The headless tests never ran QuarterMaster's own code
  and never saw the screen; `tests/screentest` does both: the game files as QuarterMaster patched them, in a real
  window, clicked through, with a picture of every page, alone or as two connected games. It found, and these are fixed:
  - QuarterMaster 2.5.0's patches for its options and keybinds pages don't match 1.0's menu: the pages open and
    nothing draws them. coop_qmmenu.lua draws them, and puts MOD SETTINGS and KEYBINDS on the main menu; it steps
    aside when QuarterMaster does it itself. (german-side carries the same file, script_qmMenu.lua: keep them identical.)
  - A double click on CLASSIC landed on the mode select's event card and started it: for 0.45 s after a click changes
    the page, another click on the same spot does nothing (PAGE_REST; anywhere else it counts, or quick tab changes
    lose clicks).
  - A Classic battle left half way was carried on without a word: the lobby asks (CARRY ON / NEW BATTLE, lobby.ask;
    campaign.classic.giveUp).
  - The host with teammates couldn't leave a battle: 1.0's pause menu takes every click, so BACK TO LOBBY was only a
    picture, and the game's own save-and-leave was refused. It is that entry now, SAVE & RETURN TO CO-OP.
  - Omaha asked for the difficulty and the map cycle again, and SHUFFLE would have moved the sector: answered at once
    (answerLanding). "Troops ready?" is still the host's.
  - The mode photos were black (1.0 no longer loads those icons), GOING / HOME lay over long names.
- **1.0 compared with 0.5.3b wherever the mod hooks in (2026-12-22, three read-only passes).** Fixed:
  - protectTeammates never covered support calls: a strike only queues its blasts, which then went off without a cause.
    They are queued as coopAlliedBlast now (coop_guard.lua); a howitzer's or Wespe's shell goes by whose gun it was.
  - A teammate's Omaha approach moved once a second (gameClock is only counted by the host's battle update), a big gun's
    shell case hung over the gun (its flight runs on each machine now, and its smoke is no longer sent), and 1.0's
    status line under the mouse in the tactical view was missing.
  - Enter opened the chat instead of saving a soldier's new name or closing a letter (comms.gameWantsEnter).
  - The Squad screen's SOLDIERS 7-n button was invisible and dead on 1.0's panel.
  - BREAK THROUGH and FORWARD in the trenches move everyone's men: the host's call (co-op has no Trench mode today).
  - Left: a teammate can't right-click the M7 Priest to switch its fire; the ring in the ears after the Omaha hit and the
    muffled voices there are only on the host's machine.
- To look at in game: the MULTIPLAYER tile and the panels, the Omaha landing with teammates (1.0's own strike
  cutscene draws men in the boat, Landing.passenger; co-op's own boats for late joiners are still there), and a
  teammate's service records (they stay on the host's copy; results don't carry them yet).

## Anti-griefing and moderation (1.9.0, 2026-12-21; the owner left the choices to me)
The owner: "someone could kill another player's squad just for funsies and then leave", and for the event with Urb
(he hosts as the Sarge, two bodyguards, spectators): tools for Urb "to deal with dicks", with no setup he'd skip.
- **Players can't hurt each other's soldiers** (coop_guard.lua; host option protectTeammates, ON by default: games
  with strangers are where it matters, and friends who want the chaos turn it off). The game never asks who caused
  a blast (exploDamageCheck; a read of every damage path, 2026-12-21). Found while the blast is made: its shooter,
  its memorial or ribbon source, or the weapon hit / support call making it (wrapped). A player's own blasts hurt
  his own men as in the game; another player's don't; German blasts hurt everyone. A support call's caller isn't
  recorded by the game, so its blasts spare every player's men, the caller's own too. Not covered yet: burning
  ground and flamers, the air burst, mines (each hurts by a loop of its own; next). Every stopped blast is counted
  against the player who caused it: on his lobby card for the host. tests/guardtest (real game): 15 checks.
- **Moderators** (coop_net.lua): the host clicks a card: MAKE MODERATOR, MUTE CHAT, REMOVE FROM LOBBY (two clicks).
  A moderator gets the same menu (not MAKE MODERATOR) and can't act on the host or another moderator. A moderator
  who joined through Steam is remembered (coop/settings.txt, `moderators=id,id`), so he is one again as he joins:
  the whitelist builds itself, and can be typed beforehand. One who joined by address isn't (his id is his word).
  A card can't claim either. Removing bans the Steam id for the rest of the lobby (as before).
- **In battle**, where the cards aren't on screen: chat commands `/kick`, `/mute`, `/unmute` NAME (the start of a
  name, or a seat number), and the host's `/mod`, `/unmod`. Replies only to the one who typed. A muted player's chat
  goes nowhere; his pings and callouts still reach his team. Tests: cooptest (over enet), guardtest.
- **Planned with the spectators and the event queue** (my calls, for the owner to overrule): one watcher place kept
  free for a listed moderator (a full lobby still lets him in); moderators can send a player to the back of the
  queue (the gentle option); the event queue's wipe rotation plus a turn limit set by the host.

## Co-op Mazocore (planned 2026-12-21; step 1 built: the recentring)
Game 1.0's Mazocore (one squad, one 400-mile run; mazocore*.lua) with teammates. The owner's answers:
- **The run:** a shared co-op run kept on the host's PC, starting with a fresh Mazocore squad like solo Mazocore
  (careers aren't brought or touched; no rewards, as solo gives none). Saved on the host's PC; teammates rejoin it,
  only the host continues it later.
- **Squad:** 4 soldiers per player, as in co-op campaign, Germans scaled per extra player like co-op campaign.
- **Recruits** (TAKE CHARGE): to whoever clicks, into one of their own empty slots. The owner's concern: more
  soldiers to keep alive means more recovering. Solo Mazocore has no catch-up of any kind: a Take Charge pickup is a
  5% roll every 1000 px advanced (mazocore.lua lootRules), whatever was lost; the only loss-based rule in the game
  is perk 20 (+5% damage per missing squad member). Decided: fairness only, no mercy. The Take Charge chance is
  multiplied by the number of players (5%, 10%, 15%), so each player gets about solo's share of recruits; with
  the Germans scaled up per player, losses come as fast as in solo or faster. No extra help for a player who is
  losing badly, beyond giving soldiers and fewest-men-first.
- **Commands** picked up on the way: a shared stash, any player uses them.
- **Leaving:** a teammate's soldiers stay in the run under the host until they rejoin. A different player joining
  then (open question, my default): gets recruits for their share; the absent player's men stay theirs.
- **A player with no soldiers left:** giving a soldier (right-click, 1.3.3, Classic only so far) also works in
  Mazocore, a shared run; and the next recruit goes to the player with the fewest men.
- **Late joiners** get recruits for their share. **Start:** a MAZOCORE card in the co-op lobby, ready room first.
- **Step 1, the recentring (built):** 1.0 moves the whole world 4200 px left every so often (worldOrigin.lua).
  Position packets carry the shift so far (`o` of an "mv"); the teammate keeps every place in world x (x + shift)
  and shows it in this screen's x, so a place from before a shift and one from after match whichever comes first
  (coop_motion.lua). The ordered update that brings a new shift first moves what only this screen has (camera,
  its own effects, glides under way, this player's own soldiers' guesses) with the game's own Origin.shift on a
  stand-in profile (coop_battle.lua, shiftWorld). Also: 1.0 parks some men at y 10000, beyond a position packet's
  +-3276 px: those go by the ordered updates alone. tests/mazocoretest (not in run_tests.bat yet: Mazocore isn't
  a co-op mode yet): 200 s of run, 2 recentrings, teammate off by 6 px (99%: 19), no jumps, camera follows,
  nothing wrong at the end; ~27 KB/s.
- Next: Mazocore's own drawing on a teammate's screen (ground, day and night, weather, its HUD), pickups and the
  stash, the squad split and recruits, the save, the lobby card.

## Security pass 2 and fair play (1.8.4, 2026-12-21)
The owner: "make sure the client and the host are not able to harm each other", and cheat detection for "someone
[who] can just give their multiplayer units every single ribbon". Two read-only audits first (client to host, host
to client), then:
- **Zip bomb:** battle messages are packed in 64 KB pieces, each zlib on its own (`battle.unpackZ`). A teammate refuses
  a piece bigger than an honest one can pack to (64 KB + 1 KB), one that unpacks past 64 KB, and a message past 24 MB
  in all; one bad piece costs at most some 70 MB once. LÖVE's zlib has no output limit (it doubles its buffer until it
  fits), and no zlib is reachable by FFI (love.dll doesn't export it), hence pieces. 16 KB pieces packed the first full
  state a quarter bigger (107 KB against 91; synctest's 30 KB/s line then got its first click before the battle).
  A teammate also buffers at most 16 MB of one message (was 64).
- **Plain data:** `copyData` (everything from another machine on its way to a save) keeps keys that are names or whole
  numbers, strings <= 2000, numbers finite, <= 1500 entries a table. Debrief globals only over plain values (never over
  a game function), strings <= 400. The host's name <= 32, `refuse` text <= 200, `welcome` seat 2..MAX, `majorTimer`
  finite. Grades a battle appends: <= 2000. Command points earned: <= 100000. A teammate's command tree that spends
  more than the points his roster says he earned (`cmdEarned`) is dropped (`command.claimed`).
- **Steam ids:** over Steam the connection says who it is (`peer.sid`, checked by Steam), so a joiner's card can't
  claim another id (kicks and a teammate's war kept on the host go by it). By address nothing checks it: his card is
  `verified = false` and its tooltip says so. Only the host sets `verified` and `flags` (`hostCard`).
- **Fair play** (`coop_integrity.lua`): the host checks a teammate's roster as sent (before `sanitize` clamps it) and a
  game host's campaign sheet for what the game never makes: XP above 100 (sanityCheck), a level the XP doesn't reach
  (one per 10 XP), more perks than promotions (one to start, one per promotion), the win-point ribbons 204-207 out of
  order or above his win points (sent as `stats.diffPoints`, sheet `points`), and a soldier this host saw die in its
  own battle, back alive (`p.coopSeenFallen` on the host's save, per Steam id, capped). Found: a "?" on his lobby card
  and chip, the reasons in the tooltip for everyone, a line in the log. Option `refuseEdited` (host, off): he is sent
  away with the first reason. Flag, not block (the owner agreed): a patient cheater can still fake a consistent save;
  only a server keeping every save could stop that, and the owner edits his own saves for tests.
- Left as they were: the save reader runs a save's text with `loadstring` in reach (coop_store `run`) because the
  game's serializer writes functions as `loadstring` of their bytecode (includes/ser.lua:58); nothing from the network
  reaches a save as code (the codec has no functions). "Won the war" (MASTER) and "landed on Omaha" are a teammate's
  word: nothing on the host can check them.
- Tests: tests/integritytest (the checks), squadtest (marked, sent away with refuseEdited, mark gone, the dead back),
  battletest (bomb, oversize piece, too many pieces), cooptest (Steam id from the connection).

## Next: catch-up pause + automatic rate (agreed 2026-11-12, for 0.9.8)
1. Teammates report the last applied update number a few times a second (`ack {n}`); the host knows each teammate's
   backlog in seconds (includes the queue, unlike ping).
2. > ~0.5 s behind: the host steps `syncRate` down 60 → 45 → 30 → 20, back up when settled (one shared stream, so
   it follows the slowest teammate).
3. > ~2 s behind: the host pauses with the game's own pause, "Waiting for <name> to catch up...", and resumes when
   they're current.
4. Never stuck: after ~15 s behind, the pause lifts with a pop-up ("<name>'s connection can't keep up").
Later, 0.10.0: battle updates that skip lost packets (unreliable, acked deltas / per-teammate baselines) instead of
reliable-in-order, which stalls everything behind one lost packet on a lossy line; per-teammate rates come with it.
(1.6.0 does it for positions, the part that hurt: next section.)

## Positions in packets of their own, and orders at once (1.6.0, 2026-12-19)
Owner: "Co-op seems to lose track of where the units are very constantly, to the point that I need to use resyncing
often"; "even if the ping is like 300, I feel like the player should have good response time".

**What was wrong** (measured with `tests/synctest`: a real battle, recorded, played into a teammate's copy over pretend
lines). The copy never drifted: whatever the ping and the loss, every unit ended where the host had it. It fell behind when
the line couldn't carry the updates: 41 KB/s for 60 units, all in one ordered queue, most of it timers nobody sees and
effects with 25 fields each. Then everything waited, positions too, and a resync put another 80 KB in the same queue.

**Less to send** (coop_battle.lua). `holdTimer`: a unit's timers (`*Timer`, `*CoolDown`, `flagged`) go out when they start or run
out, else once they are a second off; `effectCopy`: particles without the fields that are at their start value or read only by
the host; numbers in effects rounded; `view` when it changes. 41 KB/s became 12, plus 10 for the positions.

**Positions** (coop_motion.lua, `net.broadcastLoose`). 30 times a second, unreliable, on a channel of their own (enet holds a
loose packet back behind the ordered ones of its channel; on Steam channel 3, since 2 is the handshake): everyone who
moves, where they ARE, 9 bytes each, and every other unit once a second, so a wrong position mends itself. The
ordered updates leave out a mover's x, y and rotation and bring them once he stands. The teammate's side plays them on
a clock of their own with a shorter delay, and carries a mover on for up to 0.25 s when packets are missing. A
connection that lets no loose packets through (`lag {m = 0}`) gets everything in the updates again, as before.

**Orders at once** (`motion.ordered`, option `instantOrders`). Your own soldier walks on your screen from the click, at the game's
speed (ai.lua:975-999), and is shown one round trip ahead of the host's news until he stops; pinned, hit or refused, he
eases back. The game scatters a group at random within 100 px of the click, so the teammate's window picks the
places and sends them (`spots`); the host checks and uses them, unless another mod took the order over (Wayfinder). The
move mark shows at once, the host's copy of it is dropped. Only movement: shots, deaths and skills are the host's.

| line | average error before / now | order seen after, before / now |
|---|---|---|
| 150 ms, 0.5% lost | 5.5 / 2.9 px | 411 / 317 ms without instant orders |
| 300 ms, 1% lost | 9.1 / 4.4 px | 573 / 33 ms |
| 300 ms, 3% lost | 11.7 / 5.2 px | 729 / 33 ms |
| 150 ms, only 30 KB/s | 147 / 14 px | (24 of 60 units wrong at the end / none) |

(`COOP_DIR=<another copy of the mod> MNB_HEADLESS=... lovec tests/synctest` measures that copy the same way; without the automatic
rate, which nobody answers in the test.)

**Looks made on each machine** (2026-12-19). Owner: after a gib the teammate's game "made me run super slowly"; blood
spatter can be random and differ between players, grenades must be the same. A gib throws 20 to 35 body parts, and each
flying part drops blood behind it (its `trail`: a 1 in 4 chance twice a frame, particlesSystem.lua:6541-6609), some 750 drops,
each sent whole in the ordered stream: the teammate fell behind and the automatic rate slowed their updates. And effects were
most of every update anyway (synctest FIELDS=1: explosions' sparks, specks, fireballs and smoke; missed shots' dirt). Now
(`battle.wrapAddParticle` notes the kind each particle was made as and the fields addParticle gave it):
- trail drops (`TRAIL`) are never sent; each machine drops its own behind whatever flies (`dropTrail` in the mover);
- every other look goes as a seed (`ps`): kind, x, y, angle, plus whatever the game changed on it right after making it
  (an explosion's smoke gets its own size, urb_engine.lua:11754; a vehicle's casing more speed, ai.lua:3722). Each machine
  makes its own with the game's `addParticle`, so the flight is its own;
- what matters goes whole as before (`WHOLE`, `WHOLE_PATTERNS`): grenades and anything flying to a spot, flares, smoke
  screens, parachutes, papers and props, the rounds that land as loot, wreck parts. So does a particle made before the game's
  particle update ran in that frame (`battle.wrapParticleUpdate` counts them): its own changes can't be told from the update's.
- a round that lands as loot leaves the teammate's particles when it stops (the host's `deco` brings it; it lay there twice).
A gib with 300 drops: 413 bytes instead of 5.2 KB (battletest).

**The AI's thoughts stay home** (same day). `tests/synctest READS=1` runs the teammate's frames (drawing, the mouse on one
soldier after another) with every field of every unit behind a watcher and lists what is sent but never read. Of those, the
ones no drawing code, menu or mod we know reads went into `ELEM_HOSTONLY` (tacticScore, stress, seeksCover, the AI timers...,
listed in coop_battle.lua). Panels the test doesn't open (shots, hits, combat time) and fields Modular Soldiers reads (`moving`,
`activeShooter`) are still sent. `confused`, `retreating` and `activeShooter` are countdowns only ever asked "above zero?" on
a teammate's side: they go out when that answer changes (`SIGN_ONLY`).

Both together, the 60-second synctest battle: ordered updates 12.2 → 6.6 KB/s; on a 30 KB/s line soldiers off by 7-10 px
instead of 9-14, no jumps.

## The start screen: single player or multiplayer (1.11.0, 2026-12-22)
Owner: "introduce the 2 buttons of single player and multiplayer that we planned on when the player first joins the game with the
mod ... it always gives the prompt until the person puts the reminder thing" (planned in tools/menuPrototype).
- `coop_gate.lua`, a menu page of our own. `gate.update` opens it the first time the main menu shows after the game started (after the
  intro and the first start's warning); once per start. "Remember my choice" keeps the answer in coop/settings.txt (`startWith` =
  single / multi / empty); remembered, the game goes straight to the main menu or the Multiplayer lobby.
- The game's Options page has the same answer in its top bar: AT START: ASK ME / SINGLE PLAYER / MULTIPLAYER.
- MULTIPLAYER on the main menu moved from the top bar to under MOD SETTINGS and KEYBINDS (owner, after 1.11.0). The menu's QUIT stays
  QUIT: a BACK to this screen was tried and dropped, as MULTIPLAYER is right there.
- Back from the lobby shows the screen again, after leaving co-op as before (`coopBackButton` first).
- The look is the prototype's: the owner showed that picture when a plainer version left things out.
- A Steam join goes past it: `steamJoinNow` takes the page too, and an invite that is quicker than the page keeps it away.
- Only with game 1.0's menus (their kit draws it). Test: screentest step `gate`.

## One top bar on every co-op screen (1.12.0, 2026-12-22)
Owner: "I like how lobby and campaign you just click and it's still like the same interface ... on classic, I need to press return to
MNB. And for squad is the same thing". Since game 1.0 our tabs were only on our own pages: its panels have a bar of their own.
- `drawBar` (coop_lobby.lua) is 1.0's bar (77 high, the logo left) with our tabs in it, the open one lit as 1.0 lights a panel's name.
  Over a panel of the game (Classic, Squad, Career, the ability cards) it covers only the right part; the panel below isn't touched.
  QuarterMaster's options page has it too when it was opened from our OPTIONS tab (`lobby.optionsFrom`).
- A panel's clicks go through `MainMenu.activate`: every id starting with "coop" is ours there (mnb_coop_main.lua).
- RETURN TO MNB is gone on those panels (`lobby.hidesBack`: `Chrome.back` draws nothing, its button is taken out).
- The party is small in the bar: a face each, the seat's colour under it, a green frame for READY; who it is on mouse-over. Offline: none.
- Our own screens kept their places: the row the tabs had holds the screen's name now.
- Test: screentest step `tabs` clicks from every tab to every other and checks which profile is loaded.

## OPEN, LOCKED, HIDDEN in the lobby (1.12.0, 2026-12-22)
Owner: "when you're hosting, there should be an option for the host to change the state of the match to see if it's open, locked".
Three buttons in the HOSTING panel, only while hosting through Steam (nothing else can be on the list). They set the option `listLobby`
through QuarterMaster's own `setOptionValue`, so the options page agrees and it is kept; `lobby.listCard` reads it every frame and
`steam.updateGames` sends the change. LOCKED with join codes switched off makes a code. Players in the lobby stay; the code stays the
same (a teammate who drops out can come back), NEW CODE changes it. Test: screentest step `listing`.

## Omaha: the teammates have the two side boats (1.10.1, 2026-12-22)
Owner: "we need to make the player 2 and 3 fit with the two side boats". Game 1.0's way in (landingSequence.lua) has two escorts,
scenery; the teammates' boats of 1.8.0 lay on top of them. Now a teammate's boat is the escort of its side
(coop_landing.lua): it sails the game's course for it, the game's wake and spray follow it, his men stand in it instead of the
drawn crew, and it draws level with the host's before the ramps drop (`landing.course`).
- Player 2: the lower one (row 2 is y 535 now), so that with two players the shell still gets the upper escort. Player 3: the
  upper one; then `Strike.distance` is put out of reach. It hangs back until "Steady yourself, commander" has faded.
- The game's escort doesn't return to a side whose player left (`player.coopSideUp`, `coopSideLow`).
- What is local in the game's module (`position`, `voice`) is reached with debug.setupvalue; renamed by an update, the old
  way (boats beside the scenery) is what's left, with a line in the log.
- The men move with their boat on the host (`updateBoats`, state "ride"): standing place and target. The game starts the run in
  once six men stand past x 700; `bowsReady` counts a teammate's men in their own boat, or it would never start.
- `lovec tools/boatPreview` (TWO=1: two players, the shell) draws it; screentest's campaign pair checks it on both screens.

## Germans who stood idle in front of a teammate's squad (1.10.1, 2026-12-22)
Owner, after a co-op evening: "germans just having issues with targetting some times, specially when the host's entire squad dies".

A teammate's soldier had id 0, which is the game's "no target" (ai.lua:7127). A German picks the nearest man; when that was
him, he read it as nobody and did nothing, whoever else stood behind. With the host's squad beside it, the nearest man was
often one of the host's, so it hardly showed; with that squad dead or far away it was plain. Cause: `sanitize` (security pass
2026-11-12) made 0 of every number above a billion, and the game's ids go to ten billion: nine in ten. `arrangeSquad` gave
the second, third... of them new ids and took the first 0 as good. It is also the "target whose id is 0" that crashed the
host in 1.2.x (the guards in mnb_coop_main.lua stay).

Now `goodId`: ids come through as they are, a bad one becomes a new one, and `campaign.mendIds` mends battles under way.
`tests/aimtest` (CASE=alive, away, dead, down): Germans with a fair target who did nothing for 6 seconds, four battles, host's
squad dead or far away: 12 to 48% before, 0 to 5% now. Only the host's machine matters.

## Second copies, and positions in turns (1.10.0, 2026-12-22)
Owner: "work on the network for stronger consistency and also better communication? can we use multithreading?"

**Measured first**, with a new test: `tests/linetest` plays a real host and a real teammate over real enet through a relay
that delays, shuffles and loses packets (synctest only imagines the line, so it can't see enet itself).

**Threads: no.** `COST=1 lovec tests/synctest`: the sync costs the host 2 to 2.5 ms a frame with 113 troops; writing and packing
the messages, all a thread could take over, is 0.05 ms of it. The rest reads the game's own tables, which a LÖVE thread can't
see. If the host's frame rate becomes a problem, `capture` is the place (compare fewer units each frame).

**Second copies** (coop_net.lua). A lost ordered packet comes again a round trip later and everything behind it waits. Now each
one goes again a moment later in the loose lane; the first to arrive counts. Both sides count the ordered packets, so
nothing is added to them. One copy; a second to a teammate whose window reports losses (`l` in "lag"); a teammate's orders
always two. Bursts (up to 4 KB) only on a line that loses packets, none during a whole battle, none on a full line.

| line | updates too late for the smoothing, before / now |
|---|---|
| 150 ms, 2% lost | 12.9% / 0.8 to 2.8% |
| 150 ms, 5% lost | 29.7% / 6.2% |
| 300 ms, 3% lost, very uneven | 39.6% / 17.7% |
| 150 ms, 60 KB/s, 0.5% lost | 4.0% / 4.4% (three runs each) |

It costs up to about 10 KB/s more for each teammate, twice that on a lossy line.

**Positions** went "unreliable": enet throws such a packet away when a later one overtook it, 10% of them on an uneven line. Now
"unsequenced" (99.8% arrive); the places are sorted out unit by unit anyway. (enet's own throttle was a suspect: no difference.)

**Positions in turns** (coop_motion.lua, `CROWD`). 113 men walking off the boats took 28 KB/s. Above 40 movers each is in every
second packet, above 120 in every third: 15 KB/s, and nobody further off on any line. At 30 KB/s that landing was 401 px off
with 81 of 113 men wrong at the end; now 31 px and none (synctest's old failing check).

Also: a player who dropped halfway through a big message left its pieces to whoever took the slot next.

## Campaign map, remade screens, final deaths, German front line (1.6.0, 2026-12-19)
Owner, after playing with a friend as host: soldiers the host lost were back after the mission; with all the host's
soldiers down the Germans lost track of the teammate's; and "rework entirely the lobby", with a map to pick from
"somewhat like Destiny 2" and difficulties that cap the level and raise the number of Germans.

**Deaths.** What was wrong, all in coop_campaign.lua:
- The host's dead stayed on the roster (and showed as GOING) until the next mission started; a teammate's were replaced
  at once. Now `settleMission` → `replaceFallen` does it for the host too.
- Carrying on a saved battle (BACK TO LOBBY, the game closed) dealt the squad out again: recruits stood in for the dead.
  Now `underWay` / `reseat`: the squad stays as it is, slots find their people by Steam id, and the host commands those
  of someone who isn't there.
- Opening a save with a battle in it ran `normalize`, which made all six (teammates' too) the host's roster and lost the
  ones at home. Skipped while `coopMission` is there.
- A teammate's changes other than sorting (New squad, names, promotions) never reached the host, who then fielded the
  old soldiers; the results put those back and buried the new ones. Found in the owner's own save: three rookies on the
  memorial who had never fought. Now `watchRoster` sends any change, and `applyResults` matches by `coopUid` only.
- Results went out when the host left the report, so a host who quit there never sent them, and a teammate who left
  early kept his dead. Now `kia {uid, soldier}` at the moment of death and `results` in the postMissionAdmin wrapper
  (`missionOver`); both are applied at once, also while watching.
- Kept: the wounded (health 1-10) come home, the game's own rule. A fallen one's battlefield replacement (ribbons, battle
  condition 7) takes his card: the recruit put there first remembers whose it was (`coopFor`).
- Headstones without a place stopped the game on mouse-over (urb_engine.lua:8625): `mendMemorial`.

**The Germans** (coop_frontline.lua). They steer by `alliedFrontLine()`, the furthest soldier ahead. A downed man counts
(health > 0), and bleeding flags him (ai.lua:1883), so the host's wounded far ahead were the front line: Germans walked to
them (axisAI2: "getting back in the fight") or held still (isInFightBubble, 2000 px) while the teammate's squad stood
elsewhere. Two squads far apart had the same trouble with everyone standing. Now downed men don't count while anyone
stands, and inside `soldierAI` and the vehicle AIs the front line is that of the squad nearest to the German deciding.
Hosting teammates only; alone it is the game's rule; the defense has its own.

**Sectors and difficulties** (coop_operations.lua). The game's 18 sectors in five areas, 1-3 missions each. A mission sets
`gainz` to a day inside the sector (the last one for the mission that secures it, so the sector ribbons come) and
`dayz` behind it by the difficulty's `ahead` (merit ribbons want 4 days, honour 8). Extra Germans go into
`bcModAxisTroopBonus` after affectBc; `tough` is the game's player.diff. Level caps replace the old day cap. Lost: the same
field again (the game's rule); another sector or difficulty: a fresh one. A win is recorded on every player's own map
(`front`), also in a sector they haven't reached. The game can end a mission twice in one moment (a downed man past the
finish): it counts once. Progress of older saves comes from how far their war was.

**Battle conditions per difficulty** (owner: "choosing easy would have a set of battle conditions, medium would have
another"). `player.coopBc[difficulty]` = three ids, rolled by the game's `setNewBc` (so a mod's conditions count), plain
random on every difficulty. A win rolls new ones for the difficulty it was won on and leaves the other three; a loss
keeps them (reopening the save too). The map has the game's Tactical Advantage reroll (its briefing page, where that
ability lived, isn't used any more), for the picked difficulty, not after a lost battle under them.

**Whose difficulty?** The host's pick for that mission, and nothing else: neither player's solo campaign mode counts
(co-op has its own save), and `ops.prepare` overwrites the +1 the game gives player.diff after the Elbe. The game's modes
are normal, hard, unfair, brutal, masters (player.diff 0-4); ours use 0, 0, 0, 0 and 4. **Since 1.8.2 HARD and BRUTAL
don't use the game's step** (it was 1 and 2 before): each step is +15 aim on a German whose aim starts at 6, so HARD had
every German hitting three and a half times as often as the game's own first campaign. The owner's first Omaha on HARD
(2026-12-20): 29 Wehrmacht at aim 21, 9 SS at 31 and 165 HP, 8 FJ at 26; five of six men lost, a level 11 commando
among them. HARD now adds +5 aim and +15 health to each German, BRUTAL +10 and +25 (`ops.DIFFS` aim/health, put on in
a `spawnAxisTroops` wrapper, so the game's SS/FJ made from them add theirs on top). The game's creep (`skillCreep`:
+2 a man for two of one class, the winning streak; `combatCreep`: the squad's XP), which it adds to German aim and
health, counted every player's soldiers together; it is each player's own now, the highest goes, grunts left out.
New game plus here is MASTER
(diff 4, BRUTAL's number of Germans), which the owner agreed opens only when everyone in the lobby has secured all 18
sectors: a newbie is never taken there. Teammates say so with their roster (`finished`); checked when the mission is
picked and again at START (`campaign.closedFor`). Whoever joins a MASTER battle without it watches, no soldiers in.

**Assist XP** (coop_campaign.lua). Owner: without it "it would be impossible for a newbie to play with a friend. Because
the friend would most likely steal the majority of kills". A hit is worth damage/10 XP, which the game divides by the
shooter's level. Every standing soldier of the other players within 2000 px of the shooter gets 10% of that worth,
divided by his own level: 100 damage by a level 11 soldier is 1 XP for a level 1 one. The shooter loses
nothing, his own player's other soldiers get nothing, a shooter over the level cap still gives it, and the cap holds
for those who receive. Shots (`soldierHit`) and close combat (`cqc`) only: in the game explosions give no XP, and a
Campaign Star hit (`groupXp`) already pays everybody. Campaign only. Soldiers at home still get half the average gain of
their OWN player's survivors: with the whole team's average, a newcomer's men at home could out-earn his men in the field.

**Server host and game host** (coop_campaign.lua "THE GAME HOST", coop_lobby.lua, `net.leader`). Owner: "you have the
server host and then you have the game host. I want the ability to change the game host so that the save or the campaign
is from the game host, but a person could still stay as the server host because he's the perfect medium".
- The server host is the PC everyone connects to, and it always runs the battle (moving the simulation would give up the
  good line, which is the point). On the lobby's cards he makes any teammate the game host. That player picks sector and
  difficulty on their own map and presses START; the server host presses READY like everybody else. Either can cancel.
- The game host's machine sends a **sheet** on DEPLOY: map progress, battle conditions, rank, ribbons, commander
  abilities. Never the save: a saved game can hold `delayedAction`, names of functions the game calls, so loading a
  received one could run code. `cleanSheet` keeps known values in range and nothing else.
- START puts a profile made from the sheet (`openGuest`) in the place of the server host's own, which waits in
  `campaign.own`. No slot is "the host's" then: his soldiers come and go as a teammate's do, with the same messages (`tell`
  hands him his without the network). The game's saves go to the store's "guest" part, never to his campaign.
- At the end the sector, the soldiers and the career XP go to everyone as always, and `campaign {ribs, grades, skill uses,
  conditions}` to the game host, whose machine adds it to his own save.
- A battle left half way, or lost, stays on the server host's PC (one, the last game host's): he finds it on his map when he is the game
  host there again. If he leaves in the middle, the battle goes on, and the next mission is the server host's own.
- Pausing, Back to lobby and co-op Classic stay the server host's.

**Screens** (coop_lobby.lua, coop_ui.lua, coop_map.lua). Lobby, map and ready room cover the whole window, with one
header (party, tabs); it also lies over the game's Career, Squad and Classic screens. A campaign mission always starts
from the ready room, where everyone picks who goes (it was a right-drag on the Squad screen, which nobody found). The
map is drawn from coordinates traced by hand, no picture files. The game clicks every button under the mouse, so no two
may overlap (hubtest checks it). `lovec tools/lobbyPreview` renders every screen.

**Tests.** `gametest` plays the real game code headless (game-versions/current + the stand-ins of mnb-tools/tools/vcBot): every
sector won, deaths, a battle left and carried on, a lost mission, the front line. SEED=n for another run.

**Squad size, grunts, joining and leaving a battle** (1.7.0, plans/front-line.md topics 10-12; coop_campaign.lua "host:
joining and leaving a battle", coop_lobby.lua "the pre-join screen"). Headless: squadtest, and a battle on the real game
code in gametest; not tried in game yet.
- **Four each**, however many play (`campaign.SHARE`): 8 for two, 12 for three. Owner: a fixed four keeps every player's
  good options whoever joins. A player alone gets **two grunts** beside his four: `newGrunt`, plain riflemen with no perks,
  no veterancy saves (`maxSave` 0) and 100 health, slot pos nil, uid `grunt:...`. Nobody's: no results, no memorial
  (`watchCasualties` takes the game's headstone off again; a replacement the game sends into a grunt's slot is a grunt).
  They pull out when a teammate comes in and two fresh ones come back when one player is left (`gruntsAway`), near the
  front from the top or the bottom edge, never at the far left (topic 10). On D-Day the game's perk for slots 1-6 is taken off them.
  Since 1.8.2 (owner) a grunt aims as well as the middle man of the player's soldiers in the squad: their **median
  skill** (in the campaign `skill` is the whole of a soldier's aim and never grows for a player's soldier). His XP stays
  0: 1.8.2 also gave him the median XP and its level, which the owner caught as worse than useless (1.8.3): a level set
  by hand brings no promotion, and a soldier's speciality and skills (the calls among them) come from promotions, while
  a hit pays XP divided by level. From 0 a grunt levels up in the battle like any rookie (in the owner's HARD Omaha
  both grunts became a gunner and a sniper that way). No veterancy saves. Grunts are left out of the game's creep.
- **Germans follow players.** `campaign.menShare` = a quarter of the field's (30 or 45 plus the conditions' and the
  difficulty's, rounded): 8 on a plain NORMAL field. A new field gets it once per player past the first (the
  `resetEnemies` wrapper adds it to `bcModAxisTroopBonus` for that call only). After that `updateFight` compares the players
  fighting (`fightingCount`: people with soldiers of their own in the squad who haven't pulled out) with `menFor`: a
  joiner draws his share in ahead of the front (`spawnAxisTroops`, 900-1800 px past it); when one goes, as many Germans
  with nobody in sight (`enemyDetected` 0), the furthest first, walk off the nearest top or bottom edge and are taken out
  of the list (`coopChase`; 40 s at most). Leaving and coming back gains nothing.
- **Joining a battle under way.** A teammate watching a campaign battle with no soldiers of his in it gets the pre-join
  screen over the battle: his six cards, pick up to four, DEPLOY (or LATER, a small button at the top). It reorders his
  roster, sends it, then `joinFight {n}`. The host brings them in once there is room (a slot whose soldier has gone, or a
  new slot after the last, up to 12, whoever stood there moved to the end of the list), near the front (x front-260 and
  on) from the top or the bottom edge. Refused (`joinNo`, said on the screen): not landed on Omaha, MASTER without the war
  won, or pulled back from this battle. On Omaha Beach he comes by boat (since 1.8.0; before, he waited for the landing:
  see "A boat for each player"). A roster that arrives alone brings nobody any more.
- **A player pulls back alone** (`watchRetreats`): everyone of his still standing behind the start line (x < 300, the
  game's own retreat line) for a second, after he had been past it (x >= 320), while a teammate still fights further on.
  His men walk off the left edge; a teammate's results go to him at once (`results`, then `pulledBack`), the owner's wait
  in `coopMission.backHome` for the settle. No day lost; he watches the rest of it. Everyone back together is the game's
  own retreat.
- Those walking off still count in the game's squad (`squadSize`), so a win or the team's retreat waited up to 30 s for
  them: once everyone else is past the end line or back past the start line they are taken off at once.
- Found while building: the game clears its NPCs in the middle of its loop over the troops the moment a mission is won
  (`clearNPCs`, urb_engine.lua:6749). Soldiers parked in squad slots (leavers, since 1.0) were NPCs then: taking them out
  shifted everyone after them, the loop read past the end of the list and stopped the game, and the slots no longer matched
  their players. Our `clearNPCs` wrapper leaves the squad slots alone (`holdSlots`).
- Old: until 1.6 the six were shared out (solo 6, duo 3+3, trio 2+2+2), and a teammate who joined during a battle came
  in from the left edge into slots a leaver had freed, as soon as his roster arrived.
- Rosters carry all six since 1.7.0 (in order; a mission takes the top four, a Hold all six) and the player's co-op
  ribbons (`campaign.coopRibs`), whose bonuses the host gives his soldiers.

**Days ahead, the front line, Encircled** (1.7.0, plans/front-line.md topics 2, 5, 6; coop_operations.lua "days ahead, the
pocket"). Headless: squadtest, gametest (an encircled battle and its flank attack on the real game code).
- `player.coopAhead` (0-10) is counted: a first-try win +1 (`op.retry` marks a field fought again), after a retry 0, a loss
  or the whole team falling back -1. `ops.prepare` puts it between gainz and dayz, so the game's own sector ribbons (Merit
  at 4, Honor at 8, urb_engine.lua:39340-39600) and Tip of the Spear mean what they did. (Before, days ahead came from the
  difficulty: 0/4/8/10.) Every battle's result goes to everyone it counts for (`front {won, kind}`, also for a loss now;
  `ops.countsFor`: in your own sector or ahead of it).
- At 8 the war is **Encircled** (`coopEncircled`, its own state: falling below 8 doesn't end it). Its battles: every 90 s of
  battle a chance (1 in 3 at 8 days, half at 10) of 2-4 Germans from the top or bottom edge a little ahead of the squad
  (`flankAttacks`); no condition that brings friendlies overland is rolled (Replacements 7, Stray Cat 15, Motorized
  Infantry 32, Gravy Train 60, Tiger Hunt 68: a stored set with one is rolled again).
- The map draws the front line across the way just ahead of the war's sector, or a broken red ring and ENCIRCLED; the info
  panel and the footer give the days ahead.
- **Parachutes** (topic 2; a real drop since 1.8.0, the owner's ask): a teammate's squad in a battle ahead of his own war,
  or in a pocket (a Hold too), comes down by parachute, at the battle's start or when he joins. The game's C-47
  (`spawnAlliedCargo`) starts 2400 px behind the drop and crosses the screen; each man's parachute opens as its middle
  passes over him, and he is in the battle when it lands, 5 s later (the game's chute life), with the game's landing
  sound and a parachute left on the ground. Until then he keeps his squad slot but is parked off the map, not
  player-controlled (`t.coopDrop`, so the game's win and retreat checks and the lone retreat leave him out; a battle saved
  half way carries on). The particle is renamed `coopChute`, since the game's `parachuteAllied` lands a paratrooper of its
  own when it ends (particlesSystem.lua:73-86).

**The Hold** (topic 7; coop_campaign.lua "the Hold"). HOLD beside PUSH ON on the map while encircled. A campaign battle on
the sector's own ground: `resetEnemies` skipped (no Germans), the camp built where the squad stands with Classic's own
builders (the HQ tent, two trench pieces on the right, wooden bunkers top and bottom, wire in front; the strip cleared of the
map's houses, trees, cover and mines first), everyone in it, `endLine` out of reach. Three waves of Classic's blitzes made
here with `spawnAxisTroops` and the game's `volksify` / `grenify` (no TP, no Classic counters): Wehrmacht 15; Wehrmacht 12 and
Volksgrenadiers 20; Grenadiers 14 with an officer and two halftracks (`spawnSdkfz`). Sizes times the difficulty's men and
+25% per extra player; a third of the infantry from the top and bottom. The next wave comes when a quarter of the last is
left or after 150 s; won 3 s after the last wave's last man, through the game's own end of a won mission (`winHold`).
Everyone brings six (18 at most), no grunts. Fought on the sector's first day (no sector ribbon from it). Won: out of the
pocket, map and days as they were, 5 first-try wins before it can close again; teammates get `front {kind = "hold"}`
(points, Relief Column, nothing on their maps); a game host's own war hears it in `campaign {brokeOut}`.
Headless: gametest plays a whole Hold on the real game code (camp, three waves, the win).

**Ribbons 204-211** (topic 8; coop_ribbons.lua, pictures by tools/ribbons, all on one sheet with `lovec tools/ribbonSheet`).
Difficulty points for every mission won (EASY 1 ... MASTER 5; tiers at 34, 68, 102, 136: Front Line Service honour,
Assault +5% XP, Breakthrough +10%, Iron Line +15%), Pocket Survivor (your Hold won: one more veterancy save per co-op battle),
Relief Column (a teammate's Hold won: assist XP x1.5), Ten Days Ahead (+5% XP), Pathfinder (5 teammates pulled forward,
honour). Bonuses for that player's own soldiers (`campaign.ribsOf`, the XP in `xpFactor`).

## The command tree (built 2026-12-20, switched off in 1.8.3, not yet tried in game)
**Off for now** (owner, 2026-12-20: "disable command screen for now"; they find it too exotic and may redo it in a
Payday 2 style, with doctrines and effects that shape the battle beyond the player's own soldiers).
`command.ENABLED = false`: no COMMAND tab, `command.ranks` reads every tree as empty and `command.credit` banks nothing,
so none of it reaches a battle; ranks already on a save are left alone. The tests switch it on and still check its rules.
The owner: the career gives benefits once requirements are met, but the co-op campaign gives the player himself nothing;
"a tech tree on the side, which gives a number of points... so the player is able to get some benefits, like an extra
grunt". Ribbons stay as they are. `coop_command.lua` holds the tree, its rules and its screen (the COMMAND tab, page
"command"); the campaign applies it.

- **Points** come from the XP the player's own soldiers earn in co-op campaign battles: one per 50 XP
  (`XP_PER_POINT`, a guess: XP per mission was never measured; about a point a mission). Counted per seat as the game gives it
  (`campaign.tallyEarned` in the giveXp wrapper, after the difficulty and front rates, assist XP included; a level 11
  soldier's too; the home share and grunts not). The host's own are paid in `settleMission`, a teammate's ride on his
  `results` (`earned`) and are paid on his own save. Kills were the other option: I chose XP because a veteran takes
  most kills, a medic or comms player gets none, and long flank fights would become a farm; XP already carries the
  difficulty, the assist share and the position rates, and the forward-only campaign can't be farmed.
- **Sixteen nodes, four branches of four rows; every rank costs one point** (owner, after the first draft of nine
  nodes at 2-5 points: "more options, make the points more worth"). A row opens with `GATE` = 2 points per row above
  it in its branch (row 2 needs 2, row 3 needs 4, the one-rank capstone 6), so a branch is a path with choices on the
  way, not a chain. COMMAND: Extra Grunt (+1/+2 grunts alone), Picked Men (grunts +4/+8/+12 aim over the median),
  Hardened Grunts (grunts get 1/2 veterancy saves), Old Hands (capstone: +1 veterancy save each battle). LOGISTICS:
  Field Hospital (wounded heal 25/50 after a mission), Home Drill (home men 3/4 / all of the field's average instead of
  half), Better Recruits (replacements +5/+10 aim), Field Training (capstone: +15% XP, in `xpFactor`). FIREPOWER:
  Marksmanship (skillBonus +4/8/12 %: the game multiplies a shot's chance by it, urb_engine.lua:9923), Quick Reactions
  (reactionBonus 10/20 %), Sharp Eyes (detectBonus 10/20 %), Heavy Hitters (capstone: damageBonus +10 %). SUPPORT: Radio
  Drill (comms +10/+20 on calls, a qm.toml patch after `local chances = soldier.xp`), Steady Nerves (pin resist
  +10/+20), Combat Medics (medics' healBonus +50/+100), Flak Vests (capstone: damageResist 10 %). The whole tree is 30
  points; **at most 18 in use** (`CAP`), so a player picks a build (two capstones and change). Respec is free and
  takes two clicks, never during a mission (`campaign.commandLocked`).
- **Each player's tree touches only his own soldiers and grunts** (`campaign.commandOf(seat)`, like `ribsOf`): a
  teammate's ranks come with his roster (`command`), the game host's with his sheet. A full tree joining a newbie's
  battle changes nothing for the newbie.
- In-battle nodes are put on at the battle's start (`campaign.commandStart`, after Pocket Survivor) and in `bringIn`
  for late arrivals. The FIREPOWER/SUPPORT stats are one permanent buff marked `coopCommand` (the game rebuilds those
  fields from buffs once a second, urb_engine.lua:28142; `command.buffFor`), the radio bonus is `coopRadio`;
  `untag`/`plainSoldier` take both off. Grunt nodes work when a grunt is made (`gruntLike`).
- Saved as `p.coopCommand = { earned, bank, ranks }`, a career key: a new war keeps it, a new career starts again.
- FIREPOWER is raw stats, kept small (percent of the soldier's own aim, not points of it) so the HARD/BRUTAL work of
  1.8.2 isn't undone. Not yet: tuning the rate after real sessions.

## The team panel (2026-12-25)
Owner: a key for the leaderboards ("Maybe L"), and the same beside the pause menu for host and client. `coop_score.lua`.
- One row a player in lobby order: kills, men standing, men lost, TP (Classic), ping. No ranking: a team list, so nobody
  races for kills. Tab stays the game's (faces and minimap).
- The host counts and sends the rows once a second. A kill goes to whoever's man hurt the enemy last (soldierHit, cqc, and
  blasts through coop_guard's cause), found when the enemy is dead: bleeding out counts. Vehicles, planes and support calls
  count for nobody. The game's own soldier.kills only knows bullets, and is a career number.
- `death()` isn't wrapped: German Side wraps it five times, and burns and gibs go past it anyway.
- For Classic, `CampaignMemorial.grenade` notes who threw a grenade there too, so protectTeammates now covers those. Rifle
  grenades in Classic still count for nobody (their note goes through `launch`, which must stay empty there).
- Happi Tweaks' message log had L: it is on K now. Tests: guardtest, screentest/pairScore.lua.

## Letters home (2026-12-25)
Owner: "the death cards for campaign mode, it has 0 support, unsynchronized". `coop_letters.lua`. Game 1.0 writes a letter
for every man lost (campaignMemorial.lua, condolence.lua), read on the mission report and on his cross in the memorial.
- What was wrong for a teammate: his man's letter was cut to 64 characters (`sanitize` does that to a soldier's texts), sent
  before the game had finished it (how many fell, whom a medic had saved), and the report's LETTERS HOME couldn't be clicked.
- Now the letter goes beside the soldier in `kia`, and once more, finished, in `{t = "letters", list}` after the results
  (`campaign.sendLetters`, each player his own men's). Whole UTF-8, 8000 bytes at most. On the report a click opens the
  letters of all who fell, the arrows turn, Esc or a click closes.
- Letters cut short by 1.16.0 and older can't be brought back: `letters.mend` takes them off, the cross keeps his record.
- Our pop-ups wait while a letter is open: they lay over its date.
- German Side draws them on its own paper (its script_warHonours.lua).
- Tests: `gametest`, `squadtest`, two windows with `screentest/pairLetters.lua` (SIDE=german for the German war).

## System messages (2026-12-25)
Owner: "player X joined your game, player Y left your game", kept, and a warning that names the missing mods. They are chat
lines without a name in front (`comms.system`, so no player can fake one): gold for news (12 s), orange and red for mods
(25 s, CHECK and SERIOUS); Enter shows the last 12 lines again. In the menus the chat has a dark box behind it.
- The host decides and tells everyone (`net.announce`, `{t = "sys", text}`): joined, left the game, lost connection, was
  removed by X, was disconnected (bad messages), left the battle (his place goes from "battle" to elsewhere while the
  battle runs, `net.onSeatWhere`; Recon has its own notice). Left or lost: a teammate who leaves says goodbye with
  enet's disconnect data 1 (Steam: its "bye"); a crash or a dead line has none, and shows after `net.TIMEOUT`.
- Mods (`modcheck.messages`): only CHECK and SERIOUS ones, each side told in its own words, nobody else. It replaced the
  "hover the card" pop-up. The card's tooltip still lists the harmless ones.
- Tests: `modtest`, `commstest`, `cooptest`, two windows with `screentest/pairSystem.lua`.

## Teammate communication: pings, callout wheels, chat (1.8.0, 2026-12-20)
The owner's ask: "middle mouse for pinging... once for attention and twice for danger", wheels of specific messages on
keys, Enter for chat, the game's own icons. `coop_comms.lua`; headless `tests/commstest`; drawn on the real game by
`lovec tools/boatPreview` (comms_*.png).
- **Keys** (checked free 2026-12-20): the game uses A/D and arrows, 1-7, H, R, Tab, Space, Backspace, Esc, F1-F9; the
  co-op G; Wayfinder's Direct Move is **X** (held while ordering), so the wheels are **Z / C / V**, not X. The cinema
  editor's C, X and Enter only count while its F11 editor is open. Nothing used the middle button, but the game's
  mousepressed starts a selection box on any button (main.lua:4410), so both the press and the release are taken.
- **Ping**: middle click = "look here" (the game's `attention` mark, the seat's colour, 5 s); a second click within
  0.35 s and 40 px = DANGER at the first click's spot (`designate` + the red `actionableIntelligenceCursor` ring, 7 s),
  taking the first ping's place. Three a player at once. Off the screen: an arrow at its edge.
- **Wheels**: hold the key, the wheel opens at the mouse (kept 130 px from the edges), let go on a callout (or left
  click; right click / the middle cancels). Eight each, from the top clockwise, opposites facing: COMBAT (Attack here,
  Go go go!, Covering fire, Armour here, Fall back, Hold here, Watch the flank, Sniper here), SUPPLY (Ammo here, Weapon
  here, Supplies here, Calling support, Need TP, Wire here, Mines here, Need a medic), TALK (Yes, Thanks, Nice one,
  Ready, No, Sorry, Wait, Help!). Combat and supply are pinned where the wheel opened (6 s); every callout is a bubble over
  the caller's soldier nearest that spot (3.5 s, one a player); talk callouts go in the chat. Icons: the game's
  46 px round UI badges and speciality marks.
- **Chat**: Enter opens it anywhere while connected (lobby, room, battle, report). While it is open every key is the
  chat's, and the camera is put back after each frame's update (`comms.holdCamera`: the game's camera reads A/D straight
  from the keyboard, urb_engine.lua:17196). **Never wrap `love.keyboard.isDown`**: 1.8.0 did (false while typing), and
  QuarterMaster's input layer wraps it too and re-installs itself: it took ours for the game's, ours called it back, and
  every battle frame overflowed the stack in screenControl (the 1.8.0 crash, fixed in 1.8.1). Esc may never
  arrive under QuarterMaster 2 (it takes Escape for the pause), so Enter on an empty line closes too. Lines: 120 letters,
  valid UTF-8, no control characters; shown 10 s above the game's tip line, 8 while typing.
- **Network**: `{t = "comm", k = ping|call|chat}` to the host, who checks it (`comms.check`: places clamped, wheel and
  item numbers that exist, text cleaned), rate-limits it (6 at once, then 2 a second, per seat), shows it and passes it
  to the others with `s` = the sender. The sender shows his own at once. Nothing touches the battle.
- Sounds: the game's `mapClick` (ping), `backLine` (danger), `perkClick` (callout, chat), played as this window's own.

## Saves in QuarterMaster's slots, and held keys (1.5.0, 2026-12-19)
- Owner: "right now the save system is pretty odd, we need to make it work with the Quartermaster save system". QM
  switches, backs up, restores, resets and copies a slot by a fixed list of top-level files (profiles.rs `SAVE_FILES`);
  `coop/` is not on it, so all slots shared one co-op career and no backup had it. Asked whether co-op Classic should
  play on your own Classic careers instead, the owner chose: a **separate co-op career, per slot**.
- `coop_store.lua`: the three co-op saves (campaign, backUp, classic) are one file, `saveMNBclassic.lua`: a name QM has
  carried since its first version and the game has never used, so it works with every QM release. Each part is the game's
  own save text, zlib + base64 (704 KB of real saves = 313 KB). Written through QM's guarded `fs.write` (a `.prev` copy
  each time); read with plain `fs.read`, since QM's guarded `fs.load` would tell mods that a save was loaded. If a later
  game version starts using the name, its file is left alone and ours go to `coop/own-*.lua`.
- `coop_campaign.lua`'s redirect now answers the game's save calls from the store (`COOP_FS`), and tells QM.Events about
  those saves as QM does for the game's. The campaign and Classic share one Classic save (the campaign had an unused one
  of its own). 1.4's files go into the first slot co-op is opened in, once, and stay as a copy
  (`coop/moved-into-save-slots.txt`). A restart's safety copies stay plain files in `coop/`. `coop/settings.txt` (lobby
  settings) is still one for all slots.
- **Starting over (after 1.17.0, 2026-12-26).** A player: "the classic career always shows i have ribbons unlocked and deleting all save data
  or making new save slots ... still doesnt let me start a new game". Three causes:
  - The game's ProfileStore loads whichever copy of a save has the highest number: the save, `.pending`, `.bak`, `.bak2`. Co-op keeps those copies in
    memory (`SIDE_FILES`), and a restart left them: the old Classic career was back the next time Classic opened in that session, and went from there to
    the campaign's page. A reset clears them now (`forgetSideFiles`).
  - The same on the player's own saves: QuarterMaster 3.1.0 and older clear a slot without the `.bak` files. 3.2.0 (2026-12-23) clears them. Not ours.
  - The game's global list of the last Classic's ribbons (`tempRibs`) went from your own career to co-op's and back (pause, Options). Each has its own.
  And only somebody on the campaign map ever saw the restarts. So **Reset co-op data** is in the lobby, beside Back: Classic, campaign or everything, both
  sides' with German Side (`campaign.wipe`). Classic numbers are sorted from the campaign's by name (`classicKey`), because both campaign profiles carry a copy.
  Test: `tests/resettest` (GERMAN=1 with German Side), screentest's `reset`.
- German Side's two careers in co-op ("so classic germans can also work with the saves of the german classic"):
  - a teammate's career XP says which side the battle was (`career.side`) and goes to that career, on the profile
    (`showingSide`) and in the Classic save. It went to whichever side the teammate had played last;
  - a teammate with no Classic save for that side gets one with the profile's numbers (`newCareer`). Without it, the
    first game they hosted started at rank 0 and copied that over the rank earned with others;
  - New war keeps both careers and which one shows; New career and Fresh start clear both (`CAREER_KEYS`);
  - "carry on" looks for a battle under way on the side that would open;
  - in German Side 0.18.5: opening co-op Classic on the other side took the first side's best wave along.
- Side switch on the Multiplayer page (owner: "can we switch the faction inside the multiplayer screen?"): the host's, drawn
  with German Side's own button (`drawSideButton`, 0.18.5). One pick for the main menu and co-op
  (`campaign.chooseSide` turns your own profile and, if open, the co-op's); the careers stay apart. Career shows the
  picked side. Teammates see the host's pick (`net.side`, on the lobby update), and the ready room names it. Placed
  between the cards and the title: the game's title ends at y 134 and its red line is at y 160, so nothing fits over the
  tiles. `lovec tools/lobbyPreview` draws the page with the game's art.
- Host's mod settings (`coop_settings.lua`). Owner: "what about mod config sync?"; I argued against writing the host's
  over a teammate's; owner: "unless you make the setting sync separate from the user's choices, so if a crash happens
  the game recovers it". So it is an overlay: QM keeps `QM.settings` (live, what mods read) apart from
  `QM.Menu.savedSettings` (what it saves), and only the live table (and its copies, `modSettings` and the mirror's
  `option_*`) gets the host's values, from startView to stopView. Nothing is written, so a crash has nothing to undo.
  - Why it matters though the host runs the battle: some mods build buttons, prices and tooltips from settings on each
    window (happiTweaks' weapon chests and their prices).
  - Never taken over: `PERSONAL` (views and performance, per mod), a mod's `coopOwn` / `"coop": "any"`, `debug`, the
    co-op's own options, text fields, and values this machine's definition of the option doesn't have (the host's
    message is checked against it).
  - A mod's `set` function is not called (it may write files or other options), so an option that works only through
    one is not synced.
  - The host sends on join and on change (looked at once a second). Option `hostSettings` (on).
  - Tests: hostsettingstest, with QM's real menu code and a crash in the middle.
- Held keys. Owner: "it doesn't forward CTRL bindings, so doing something like CTRL + Click doesn't work". The host replays
  a teammate's click, and mods ask the host's keyboard then (Squad Tactics 2.2: Ctrl = move without stopping). Now every
  click carries `keys` (Ctrl, Shift, Alt, and the id of each held keybind other mods registered with QM), and
  `withKeys` answers `love.keyboard.isDown` and `QM.Input.isDown` from it during the replay. No mod is named, so new ones
  work too; it replaces 1.4.1's Wayfinder special case. The host's own held keys no longer leak into teammates' orders.
- Ctrl + 1..6 makes groups on a teammate's window in Classic, as the game does for the host.
- Tests: storetest (QM's real save guard in front, slots switched as its launcher does), camptest, ordertest.

## Automatic resync, and a stuck resync banner (1.4.2, 2026-12-18)
- Owner: "The message resync with host stayed even after the resync". The host dropped an ask that came less than
  `RESYNC_GAP` (5 s) after the last by its own clock; the teammate waits 5 s between asks, so a quicker trip for the
  second ask got it dropped and `C.resync` (the "Resyncing with the host..." banner) was never cleared. The host's
  gap is now `RESYNC_GAP_HOST` 3 s, and the teammate gives up after `RESYNC_WAIT` 10 s ("try Resync again").
- Owner: "can we get auto resync?" Every `CHECK_EVERY` s a snap carries `ck`, a fingerprint of the host's battle
  (`fingerprint`: troop and vehicle ids in order, whole health points of the sent (q-rounded) value, dead; fields the
  teammate's side never smooths or changes). The teammate's `applySnap` compares its mirror (`checkFingerprint`);
  `CHECK_MISSES` (2) misses in a row ask for a resync by themselves, at most once per `AUTO_GAP` 30 s (each resync
  holds everyone's battle for a moment). Option `autoResync` (on). Updates are reliable and in order, so a mismatch
  means a real fault in the mirror, not a lost packet.

## Resync hold, and Esc under QuarterMaster 2 (1.3.4, 2026-12-15)
- Owner: "does it pause the game until it syncs?" Now the battle holds: a resync request puts the seat in `H.hold`
  (deadline `RESYNC_HOLD_MAX` 8 s); our `runTime0` wrapper skips the game's battle step while `battle.resyncHolding()`
  names someone; the teammate's window sends `resynced` once the full state is in (startView with `C.resync`), which
  lifts it; a teammate who leaves lifts it too. Not the game's `pause` (it opens the host's pause screen): a banner,
  "Waiting for Ann to resync..." on the host (`drawHostOverlay`) and other teammates (`view.rs`), "Resyncing with the
  host..." on Ann's own. Tests: battletest.
- Esc never opened the teammate's menu: QuarterMaster 2.x's input layer sits in front of ours and binds Escape as the
  game's pause, handing it on as "space" (input_runtime.lua, action "pause", vanillaKey space). Space is a menu key on
  a teammate's window now (a teammate can't pause the host's battle anyway); Esc/Space also closes an open give menu.

## The German campaign (1.14.0, 2026-12-23)
Owner: "the US and German toggle, selecting the unit group ... it opens up like a tab". Needs German Side 0.23.0 (`G.coopWar`).
- A second co-op career for the Germans (`campaign.warSide`; store parts `german`, `germanBackup`), with its own squad, map and
  rank. The lobby's switch turns it for the host, and teammates follow with their own German career (`followSide`).
- UNIT tab: every player belongs to a unit (`p.gsUnit`); the six of a unit he leaves wait in `p.coopUnits`.
- No map of sectors (owner, 2026-12-24: "the campaign screen will kinda need to be different"; until then the Germans "secured"
  Omaha and marched on Berlin): the same page as a German war alone, `registerWar` / `drawWar`, its cards drawn by German Side.
  Every player has his own war (`p.gsWar`: day, front, three missions for his unit; `bc`, today's conditions for all three;
  `ops.warOf`). The game host takes one (`ops.offer`), and its end moves the front of everyone who was there by the same
  (`{ t = "front", war = kind, won }`, `campaign.warDay`). Won or lost the day is over: no second try. Giving a battle up is a
  lost day. ASK FOR OTHERS: a day and +5. Changing the unit shows that unit's three, never a new roll (`war.kept`).
- No EASY to BRUTAL there: the card's difficulty is what German Side makes the Americans (none of our `bump` or `men`), and it pays
  like ours: 0.5x, 1x, 1.5x, 2x XP. No days ahead, pocket, Hold or parachutes for latecomers either.
- German Side sets the field and runs the mission (`coopOp.war`, `player.gsSpecial`), and the co-op ends the battle once it says
  won or lost (`campaign.winHold`, `loseField`); those with an end line are won by the game. 30% more Americans for each player
  past the first. Every window starts at its own men (`gsSpecial.look`, read in startView).
- A teammate as the game host: his offer comes with DEPLOY and is checked (`ops.cleanOffer`); his sheet says his unit and day.
- The Paradrop: only the Fallschirmjäger jump; the others' squads come on foot behind the Americans on one side (owner: "kind of
  like a link up").
- Westpointer: teammates' commander abilities count down in battle too (`campaign.coolDown`); they stood at 60:00 before.
- Tests: germantest, hubtest; two games: tests/screentest/pairGerman.lua, pairDrop.lua and pairSpecial.lua (UNIT=).

## Type, map and difficulty in the ready room (1.13.0, 2026-12-23)
Owner: "a little panel to set changes on the game mode without needing to go to options much, so Type, Map and maybe even a
difficulty". Mock-up agreed first (tools/roomPrototype). For the modes with the defense layout (0-6, 9).
- `defense.SETTINGS` holds the three and their texts; the host's last pick is in coop/settings.txt, a battle's in its save
  (`player.coopClassic`), so one carried on shows its own, unchangeable. The option `classicDefense` is gone (TYPE).
- A new battle always opens the ready room now, alone too (`lobby.gate(title, retry, "pick")`; START passes it with
  `lobby.passing`). A change takes the READYs back. Teammates get the pick on the lobby update (`net.classic`).
- TYPE: the defense, or the game's own start on the left (`startLeft`: with teammates three men each there too).
- MAP: createMNB2Map wrapped (`wrapMap`). Open fields leave out houses, hedges and most trees; Woods and Village add the
  game's own trees or houses, in the 5,600 px that are fought over (`inZone` steers the builders' dice).
- DIFFICULTY: the campaign's HARD and BRUTAL: 1.35 and 1.75 times a normal wave's men (alone too), +5/+10 aim and
  +15/+25 health on every German. No extra XP or TP for it.
- Tests: defensetest, hubtest; tests/screentest/classicSetup.lua (alone, pictures of each map) and pairSetup.lua (two games).

## Vehicles and items for everyone (1.12.2, 2026-12-23)
From a player: "can't use items without passing the troop to your buddy, your coop buddy that doesn't host can't use the
vehicles that are called in".
- Items: the give menu (next section) took every right click on your own soldier, host and teammate alike, so what the
  game uses on the man himself or at his feet (cam net, camouflage, shovel, medic bag, toolbox, mines, smoke...) did
  nothing. With him selected and such an item next in the game's order (`ITEMS`), the click is the item's now; with nobody
  selected, nothing to use, or something thrown or fired, it opens the menu.
- Vehicles (Classic; the game drives none in the campaign): a teammate's window could not select one, and the host's replay
  cleared the selection. Click or box selects them there as in the game, `move` carries their ids (`veh`), the host checks
  them (`squad.canDrive`). They are the whole team's: no owner, the host could always drive them all.
- The defense's start (owner, 2026-12-23): with teammates every player has three riflemen (`defense.START_MEN`; the game's
  four were shared out), in a line on each side of the radar, facing out (`placeSquad`; it was a ring): the host's left, the
  second player's right, a third player's on both. Alone: the game's four, two a side. The added men are no Victoria Cross deploys.
- The map's own Germans near the radar start outside the clear zone (900 px) too; one 300 px off had shot a man of
  ours four seconds into a test battle.
- Size limits: `coopSizeLimit` is 6 a player, at least 12 (was 12 for any team): three players 18, ten times as likely and
  the Combined Force above 36. The most players the battle has had count, so one who leaves doesn't lower it. German
  Side's crowd scales by it too.
- Tests: ordertest, defensetest; two connected real games with tests/screentest/pairItems.lua (STEPS_FILE, STEPS=pairhost and
  STEPS=pairjoin, two SLOTs, no ROLE).

## Giving a soldier (1.3.3, 2026-12-15)
Owner: "right click units in classic to give them to one of the players". Right-click one of your own soldiers on the
battlefield (Classic with teammates; not the face bar, not the end of a face drag): `squad.openGive` opens a small menu
by him listing the other connected players in their seat colours (`squad.drawGive`, every window); a name gives him
(`coopOwner` = that seat), any other click closes it. The game's own right-click does nothing on a soldier (main.lua
4416, 6901: face drags only), so nothing is lost; a right-click on no soldier of yours is the game's as before. The host
decides (`squad.hostGive`): the giver owns him, he can be selected (alive, standing), he's a Classic soldier (campaign
squads are per-player rosters), the receiver is connected. Teammates send `give {id, to}`. Tests: ordertest.
- 2026-12-24, owner as a teammate: the right click did nothing. `squad.giveAvailable` said no while `campaign.active`, and a
  teammate's own co-op campaign stays open behind the host's Classic battle if he was on CAMPAIGN, SQUAD, CAREER or UNIT
  before it. While watching, only the battle's own type counts now. Test: tests/screentest/pairGive.lua (two games).

## Resync (1.3.2, 2026-12-15)
Owner, as a teammate over Steam (150 ms, not far behind): soldiers sometimes jump and seem to ignore orders, "backed
up network". The teammate's menu (Esc / F10) has **Resync with the host**: `battle.requestResync` sends `resync`
(at most one per `RESYNC_GAP` 5 s); the host puts the seat in `H.joiners`, the mid-battle joiner path, so the
whole state goes out right after its next update (that update itself skips them: the shared baseline matches).
`startView` then rebuilds the mirror and drops the playout queue, keeping the teammate's own camera (`C.resync`).
It cures a copy that went wrong or a backlog on this side; a backlog in the reliable channel itself waits like any
message (the real cure is still the unreliable / acked updates under "Next"). Tests: battletest.

## Less upload, and lobbies of up to 48 (1.18.0, 2026-12-26)
Aim: 48 players in one battle on a home line. Before, the host sent everybody the whole battle, thirty times a second.

| battle | 1.17.0 | 1.18.0 |
|---|---|---|
| 48 players, 200 people | 3,424 KB/s (28 Mbit/s) | 759 KB/s (6.2 Mbit/s) |
| 3 players, 50 people | 73.9 KB/s | 26.6 KB/s |

Real games over enet on one PC, 46 of the 48 players programs that answer like a teammate's window. On a teammate's screen
units are 0.12 px off on average (95 in 100 under 0.5), and no unit was missing. The host's work for it is 2.6 ms an update.
The Steam side ran only against the stand-in in `tests/steamtest`, not between two Steam accounts.

**Each teammate's own update** (coop_battle.lua). A teammate's window says which part of the map it shows (`v` in "lag"). What
happens within 450 px of it, and to his own men, goes at once. Units further off are "far": their changes wait in his box and
go once a second, merged into one, or at once when they come near. So every copy is still the whole battle, and the
fingerprint is checked right after what waited has gone. Sounds out of earshot aren't sent, and looks that are over soon
aren't either; blood and debris wait until their place comes near. A teammate for whom nothing is far gets the same message
as the others, written once.

**Places** (coop_motion.lua). An entry has the speed as well (12 bytes, `ENTRY`), and a unit is named only when the teammate's
guess is off by 1.5 px or 2 of 256 parts of a turn (more with over 40 and over 120 movers), after a second at the latest
while it moves and after three while it stands. Far units every 2 seconds.

**Shorter words.** The names an update says all the time are two bytes each (`NAMES` in coop_codec.lua). Looks and sounds go as
a few bytes with a number for the name (`Short`). Counters only a panel shows (shots, hits, kills) go every 48 updates, or 144
for men nobody commands. The stars over a dazed man turn on each machine by themselves. A shot of QuarterMaster's keeps the
soldier who fired it in `qmBy`: that whole soldier went along with every shot and doesn't now.

**The lobby list** goes out when something in it is new and every 30 seconds; the pings have a small message of their own. It
was 2.5 Mbit/s alone with 48 players.

**Spare copies** ("Second copies" above): on a line that has lost nothing for 20 seconds only every fourth packet gets one.
The first loss brings them all back.

**Many players.** Above 4, one slow line no longer slows everybody: that teammate gets each unit's changes in every second or
fourth update (`box.pace`), and a resync doesn't hold the battle. Above 8 the host sends 20 updates a second. A full socket
is an error to enet and ended the lobby for everybody; now only one that lasts 5 seconds does (`net.TROUBLE`).

**Steam** (coop_steam.lua). What goes to one player in a frame shares a packet: only the last message is sent with "no Nagle".
Steam takes 512 KB waiting for one player and refuses the rest. A refused reliable message was lost, which broke a joiner's
stream for good; it waits in order now and goes when there is room.

**Seats.** Option `seats` (3, 6, 12, 24 or 48; default 3), or `mnbCoopExtensions.seats` from a mod; the larger counts, 64 at
most. Above 3 the lobby shows everybody but the host on small tiles. The co-op's own campaign and DEFENSE still give soldiers
to the first three; the others watch. More than 3 is for battles of other mods.

**A battle of another mod's mode** (`player.qmMode`) isn't held in the ready room, and the campaign's clock doesn't run in it.
Its map types' pictures are put in place on a teammate's window too.

## Other mods: the extension table (1.3.0, 2026-12-14, built for German Side)
A mod that changes the Classic battle can tell the co-op three things through one global table, which the co-op reads
when it needs it (so the load order doesn't matter; each mod appends, never replaces):
- `mnbCoopExtensions.hudLabels = { { pattern = "^gsReinfJob_[%w_]+$", isLocal = false }, ... }`: battle buttons of
  its own. `isLocal` ones only open or close that mod's own menu page on the clicking player's window (like
  `mnb2Reinf`); the others run on the host like the game's buttons (`squad.hudLabelOk`, offered on the teammate's
  menu page by the host's own HUD pass). So a mod keeps whatever its page depends on in `mnb2MenuDisplay`: that number
  is all the host gets. German Side's bar: 44 = groups, 45-52 = a group's jobs.
- `mnbCoopExtensions.hudMenus = { { 44, 52 } }` (1.3.1): those menu pages. The host only replays a teammate's click
  on a page it knows (`squad.hudMenuOk`: the game's 0-8, plus these). 1.3.0 turned every other page into 0, so the
  host's HUD pass never offered German Side's job buttons and teammates couldn't buy (found by the owner's friend
  in the first real game; ordertest now runs a click on page 47 end to end).
- `mnbCoopExtensions.watchFrame = { function(dt) ... end }`: looks-only work on a teammate's window, every frame
  while watching (its own update, and every mod's behind it, doesn't run then): pictures, names.
- `mnbCoopExtensions.sourceNames[src] = "globalName"`: a Source the mod made itself, under the global it keeps it in
  on every machine. The host names every other Source by the global it was loaded into (`nameOf`), so a mod that
  moves the game's Sources between globals must not do that on a teammate's window: the game's own names then
  play the same lines there. Checked before `nameOf` (`extName`), also for clones.
- `mnbCoopExtensions.seats = 48` (1.18.0): how many players a lobby has room for, 64 at most. Read when a lobby is hosted.
- `mnbCoopExtensions.watchOver = { function() ... end }` (1.18.0): when a teammate's window stops showing the battle.
- `mnbCoopExtensions.sync = { rules, ... }` (1.18.0): what needn't be sent of the fields a mod keeps in a battle:
  `{ battle = { myMod = { plans = "host" } }, units = { myMod = { path = "host", rest = "down" } }, lists = { myMarks = { left = "slow" } } }`.
  `battle` is about `player`, `units` about each soldier, vehicle and neutral, `lists` about any other list of `player` by its
  name. A table goes one level deeper; the key `"#"` stands for every number. A field without a rule goes as before.

  | rule | what happens |
  |---|---|
  | `"host"` | never sent: only the host's rules read it. A field somebody draws must not have it |
  | `"slow"` | sent some seconds late |
  | `"down"`, `"up"` | seconds that run by themselves: the teammate's window counts them, and hears of it when its count is off |
  | a number | sent when it has changed by that much. 0 always goes |

- `mnbCoopExtensions.cues[mod] = function(name, volume, pitch, spot) ... end` (1.18.0): plays a sound of the mod's own on this
  window, for mods whose sounds are picked by chance or made of several files. The host calls
  `mnbCoop.battle.cue(mod, name, place, volume, pitch)` for each, `place` being `{ x, y }`, what
  `mnbCoop.battle.takePlace(volume)` gives, or nil; and sets `mnbCoop.battle.unheard = true` while it plays its own Sources, so
  they don't go as well.
German Side's side: `script_coop.lua` there. Its gameplay stays on the host by itself (the mirror carries
`player.gsSide`, so its looks show on teammates' windows); in co-op Classic its crowd thresholds scale with
`coopSizeLimit()`, and the defense's west-side Americans (`coopSide == "L"`) rout west. It says `"coop": "both"`.
Tests: ordertest (labels), battletest (source names).

## Other mods: compat files (1.18.0, 2026-12-27, built for SNAFU)
For what the extension table has no key for, a mod can bring a file that changes the co-op. It is a module of that mod
named `coop_compat/<mod id>`, and only the co-op loads it, so without the co-op it never runs:

```toml
[[patches]]
[patches.module]
source = "compat/mnb_coop.lua"
before = "main.lua"
name = "coop_compat/my_mod"
```

The file returns `function(mnbCoop) ... end`. `mnb_coop_main.lua` runs each once at its end, in the order of their names;
one that fails is named in the log and the co-op goes on. Mods later in the load order aren't there yet at that moment.

SNAFU's: the host plays a teammate's click through the game's release handler (`runMove`). A SNAFU fix calls
`buttonEngine` there, whose wrapper deselects teammates' soldiers (`hostAfterButtonEngine`), so every order beyond the
100 px that the spots cover was lost and the men slid back. Its file rests `buttonEngine` during `squad.hostRunOrders`.

## Scope and phases
1. **Lobby + connection** (built 2026-11-11, v0.2.0; headless tests pass, not yet tried in-game). Main-menu entry is
   "Multiplayer" on the bottom bar, placed right of whatever buttons are there: CO-OP tile, lobby page, 4 cards (avatar, name, showcase), host/join/leave, ready, handshake.
   Testable on one PC with two game windows or on LAN.
2. **Spectate:** Classic mode only. Clients see the host's battle live with their own camera, explosions, cues, sounds.
3. **Command:** seats, ownership, move/recruit/skills/prompts from clients.
4. **Polish:** seat colours in battle, map pings, chat, split-TP option, campaign mode, reconnect.

## Testing
- Net core and codec: headless with `lovec` (two processes on localhost).
- Game behaviour: two machines, or two copies of the game on one PC (Steam may refuse a second instance; then a teammate).
