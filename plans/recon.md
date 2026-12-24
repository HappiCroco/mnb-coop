# Co-op in Recon (plan, started 2026-12-24)

Recon is cheeki's Vietnam mod (`recon`, github.com/cheekistrelok/MudandBloodRecon, read at 0.70.0).
cheeki knows about this and agreed to the rules below. Their code is never copied or changed: we read it while it runs.

**Built 2026-12-24 in one file, `coop_recon.lua`** (owner: "just make one lua file called coop_recon.lua, and have it active if the user
has Recon enabled"); its header says how it works. Two real games play it in `tests/screentest/pairRecon.lua` (reconhost + reconjoin,
latehost + latejoin): a Recce from Huey in to Huey out, a second patrol on foot with a fight, falling trees and a teammate who leaves, a
teammate who comes in late.

Still untried: three players, the internet, the other missions to their end, a Huey shot down, medevac, carrying the wounded, traps, knife, photo, Cobra
and fast air by a teammate. A new Recon version can rename something we need: then RECON doesn't show in the lobby and the log says why.

## Decided

- **Three Rangers a player** (owner and cheeki, 2026-12-24: "to keep it balanced").
- **Every player has his own Huey, picks his own landing zone, and has his own support cooldowns** (cheeki; owner: "sounds good to me").
- **The door is a file inside the co-op**, asleep unless Recon is installed; not a mod of its own (owner: "a file inside the co-op
  to have a door from Recon"). Before a patrol it checks that every name it needs is there; if not, "this Recon version isn't
  supported yet", never a crash half way.

- **An alarm for each player, not one for the map** (owner, 2026-12-24: "so that a player from far doesnt get fucked, a loud decoy also
  means potential death"). A noise is heard by enemies within one square of the sector map (2,520 px, my number) and makes everyone overt who
  has a man that close: together you are found out together, far apart you aren't. An enemy is alert when somebody overt is within that
  distance of him. Everything else in Recon that grows with it (how often you were overt) is counted for each player too.
- Follows from it (my pick, not asked): each player his own fire order (`squad.ROE`), and reinforcements on a clock of their own for each
  player, or one player's shot would call away what is coming for another. The men come out of the one pool, so a loud player uses up what
  would have come for the others.

## Built my way, not confirmed by the owner

1. Careers: objective, coverage, kills and heat are shared; a success needs one of your own men flown out. A day passes for everyone; only the
   host's board is used up. The host ends the patrol early ("Leave Recon"): the host's Rangers are MIA, the teammates' are back at base. A teammate
   who disconnects keeps his roster as it was; his men on the field become the host's.
2. Radio: Recon already asks for a man with one before a patrol, so every player brings one.

## Tried in the real game window (2026-12-24, throwaway scripts)

- Recon's patches and ours fit on game 1.0 together (`tests/screentest/build.py` with the recon folder: nothing missed).
- Its private names are all locals of one file. From `love.update` and `love.draw`, `debug.getupvalue` reaches 129 of them: `session`,
  `R`, `squad`, `HELI`, `JUNGLE`, `RADIO`, `WEATHER`, `CLOCK`, `REPORT`, `ZOOM`, `BOARD`, `start`, `leave`, `pendingLeave`... A patrol
  can be started and ended from outside. (`drawMap` wasn't reached that way.)
- The ground (about 8,000 trees, rivers, buildings) comes out the same from a mission's seed, whatever was made before and whatever
  the heat: `R.selMission = { seed = }`, `R.plan = nil`, `JUNGLE.ensurePlan()`. So the seed is sent, not the trees; trees
  destroyed in the battle have to be sent.
- Plain data in a patrol: Huey 2 KB, radio 6 KB, buildings 16 KB, hidden and spotted things 7 KB, the rest under 4 KB each.
- **Two Hueys with its one:** `HELI` is a table with one flight in it. Its fields take turns: one player's in, `HELI.update` (and
  `updateGuns`, `protect`, `draw`, `drawDust`, `drawSmoke`), out, the next player's in, with `R.mainLZ` alongside. While a Huey waits,
  only its own player's men are in the list it loads from. Two flights came in at two landing zones, each let its men out, one player
  was flown out while the other stayed and the patrol went on. 60 fps. Not tried: a crash, medevac, the pickup by smoke, the many places that
  ask `HELI` directly (the ZSU, spotting, the sector map).
- **An alarm each out of its one number:** `R.tension` taken out of `R`, and a metatable answers for it by who asks: the enemy whose turn it
  is (`squad.VC.brain` wrapped), a player (for his COVERT / OVERT), or the place of a noise (`QRF.explosion`, `hueyDown`, `hueyWaits`; the
  shots by calling `QRF.watchShots` once a player). Its own countdown in `QRF.update` must be kept from writing. Two squads 6,500 px apart: a
  blast or a shot by one left the other covert and the enemies near him calm; side by side both were overt. 60 fps. Not tried: the flare
  trap, the M203, and the enemy's sight check outside `brain` (recon.lua 19572), which need the same.
- The same should do for `RADIO` (channel, battery, popup, cooldowns) and `squad.ROE` (one mode for the squad). Not tried.

## What a patrol is, in its code

- It plays on a throwaway profile (`player` is swapped, gameType 2), so our battle sync carries its soldiers as it does the game's.
- The alert, alone, is one number for the whole map: `R.tension`, 100 s after an unsuppressed shot, a blast, a Huey on the ground, a trap or being
  seen. The enemy's reaction force (`squad.QRF`) is one pool that heads for the spot of the last noise.
- Two or three Hueys landing are two or three such noises.
- The map is 12,600 x 12,600 with a zoom; our teammates' windows have only known a map 720 high.

