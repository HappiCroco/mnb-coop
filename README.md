# Mud and Blood Co-op

Play Mud and Blood together: up to 3 players, one host running the battle, everyone commanding their own soldiers.

- **Co-op Campaign**: a map of the front, 18 sectors from Omaha Beach to the Elbe. The host picks a sector and a
  difficulty, everyone brings soldiers from their own squad of six, and a win counts on everyone's map. A soldier who
  falls is gone for good. Your single-player campaign is never touched.
- **Co-op Classic (Defense)**: start in the middle around a radar, the Germans come from both sides. Ten Germans at the
  radar and it's over. The host picks the type, the map and the difficulty in the ready room. With the [German Side](https://github.com/HappiCroco/german-side) mod the host picks U.S. Army or
  Germans under the lobby's tiles, for Classic and Campaign both. In a German campaign everyone picks a unit on the UNIT
  tab and has a front of his own; the host takes one of three missions, and its end moves everyone's front. Harder
  missions give more XP.
- **Recon**: with cheeki's [Recon](https://github.com/cheekistrelok/MudandBloodRecon) mod on for everyone, RECON shows
  in the lobby. The host picks the mission, each of you brings three Rangers, and everyone has a Huey, a landing zone
  and support of his own. Everyone needs the same Recon version.

Your co-op career (the war, your soldiers, your Classic rank) is part of your QuarterMaster **save slot**: each slot has
its own, and the slot's backup, restore, copy and reset include it. Your own campaign and Classic ranks are never
touched. Co-op saves from before 1.5.0 move into the first slot you open co-op in.

**Starting over:** *Reset co-op data*, at the bottom of the lobby, resets your co-op Classic career, your co-op campaign or
both. A copy of the old save goes in the `coop` folder of the game's save folder.

Needs the [QuarterMaster](https://github.com/Gamiseus/QuarterMaster) mod loader.

## Install
- **QuarterMaster launcher:** Mods > Browse > Mud and Blood Co-op > Install. Updates come the same way.
- **By hand:** download `mnb_coop.zip` from [Releases](https://github.com/HappiCroco/mnb-coop/releases) and extract it
  into the game's `Mods` folder, so you get `Mods/mnb_coop/qm.toml`.

Everyone playing together needs the same version. The co-op's options (port, join code, updates per second...) are on
QuarterMaster's Mod Options screen (QuarterMaster 1.8 or newer); without it the defaults are used.

## Play
The game asks at the start: **Single player** or **Multiplayer** (tick *Remember my choice* to stop it asking; Back from
the Multiplayer screen shows the question again). Later: main menu → **Multiplayer**. The host clicks HOST A LOBBY. The game connects through Steam: teammates accept the host's
invite (**INVITE A FRIEND**), click **Join Game** on the host in their Steam friends list, or paste the
`steam:...#CODE` address the host copied and click JOIN. No port forwarding or tunnel needed. (A local address like
`192.168.0.10:47913`, or a [playit.gg](https://playit.gg) UDP tunnel, still works too.) Each player's card shows where
they are (lobby, campaign, battle report...).

**Open games.** Every lobby hosted through Steam shows in everyone's **OPEN GAMES** list on the Multiplayer screen,
with what the host is doing, the free seats and the ping. Click one to join, no friend request needed. A host picks how
it is listed right in the lobby: **OPEN** to anyone (the default), **LOCKED** (players also type the join code you send
them), or **HIDDEN**.

**Campaign.** Your war only goes forward: you fight the sector it is at, and securing it opens the next one. Everyone's
war starts with a win on Omaha Beach. Pick a difficulty, then DEPLOY. Everyone lands in the ready room and picks who
goes: click one of your soldiers who is going, then one who stays home, and they trade places. Each player brings four
of his six; alone, two grunts come along. Teammates press **READY**, the host presses **START**. A win in your own
sector counts on your map whoever hosts it; one in a teammate's war ahead of yours moves you one step forward. On
Omaha Beach each player rides a landing craft of his own; one who joins on the way in catches up with the others, or
lands a little after them.

| Difficulty | Germans | XP per German |
|---|---|---|
| EASY | a fifth fewer | half |
| NORMAL | as in the game | as in the game |
| HARD | a third more, tougher | one and a half times |
| BRUTAL | three quarters more, veterans | double |
| MASTER | as many as BRUTAL, far tougher; opens when everyone in the lobby has won the war once | double |

**Days ahead.** A first-try win puts your war a day ahead, a lost battle a day behind. At 8 days ahead the line closes
behind you: **Encircled**. Germans then hit your flanks, and no help comes overland until you win a **Hold**, a defence
of a camp against three big waves where everyone brings all six. A teammate can join a battle under way from the
**JOIN THE FIGHT** screen, and one player can pull his soldiers back past the start line alone. Eight new ribbons go
with all this.

**Whose campaign?** The host's, unless they click **MAKE GAME HOST** on a teammate's card in the lobby. Then that
teammate's campaign is played: their map, picks, battle conditions, commander abilities and ribbons, and they press
START. The battle still runs on the host's PC, so the player with the best connection can stay the host. A battle left
half way is kept on that PC and can only be carried on there.

The host's pick is the difficulty for everyone. Fighting in a teammate's war ahead of your own pays a quarter more XP
per area (at most half more); behind it, a quarter less. Each difficulty has
its own three random battle conditions, which change when you win a mission on it.

Soldiers who die are lost, the host's and everyone else's, from the moment they fall: leaving the battle doesn't bring
them back. The wounded come home, as in the game. The ones who stayed home get half of what your own soldiers in the
field earned on average. Everyone can read the letters home on the mission report, and your own men's stay in your
memorial.

When a soldier hits a German, the other players' soldiers fighting near him earn some XP too (a tenth of what the hit is
worth), so newcomers level up next to a veteran. The veteran loses nothing.

Your soldiers set off the moment you click, whatever your ping (option **Instant orders**); the host still decides
what happens to them.

In the host's battle, a teammate's **Esc** (or F10, or Space) opens their own menu. If your soldiers start jumping
around or seem to ignore your orders, pick **Resync with the host**: your game gets the whole battle from the host
again, and the battle waits for you meanwhile (a few seconds at most). Your game also does this by itself when its
copy of the battle stops matching the host's (option **Automatic resync**, on by default).
**L** opens and closes the team panel: every player's kills, men standing, men lost and ping, and TP in Classic. It is
beside the pause menu too, for the host and for teammates.
**Ctrl+F8** shows the connection (ping, how far behind you are).

**Talking to your team.** **Middle mouse** puts a ping where you click; click twice quickly for **DANGER**. Hold **Z**
(combat), **C** (supply) or **V** (talk) for a wheel of callouts and let go on one, or click it. Combat and supply
callouts are pinned where the wheel opened, your nearest soldier shouts every callout, and talk ones go in the chat.
Pings off the screen show as arrows at its edge. **Enter** opens the chat: Enter sends, Esc or Enter on an empty line
closes it. The chat also says who joined, left, left the battle or lost connection; open it to read older lines again.

In co-op Classic, **right-click one of your soldiers** to give him to another player: pick their name in the little
menu, and he's theirs to command. **Ctrl and a number** (1 to 6) makes a group of your selected soldiers; the number
selects it.

**More than three players.** The option *Players in a lobby (host)* makes room for 6, 12, 24 or 48. It is meant for mods with
battles for that many: in the co-op's own battles the first three bring soldiers and the others watch. Each player needs
about 130 kbit/s of the host's upload in a battle of 200 people, so 48 need a line with 8 Mbit/s up or better.

## Other mods: do we all need the same ones?
Not always. The host's game runs the battle; everyone else sees it and sends orders. That decides what matters:

- **Pictures and sounds** (art packs, new uniforms, sound packs): fine either way. Each player sees their own.
- **A mod only a teammate has** runs on their screen only. It can't change the host's battle: the host checks every order
  a teammate sends. A teammate with a spawn menu can open it, but nothing they spawn reaches the host's battle.
- **A mod only the host has** changes the battle for everyone. That's often fine (a host's F7 spawn menu, a balance
  tweak). But if it **adds new things** (new soldiers, weapons, vehicles, pictures), a teammate without it may see missing
  pictures or errors. Then everyone should install it.
- **Different versions** of the same mod: update so everyone has the same one, to be safe.

The game checks this for you when someone joins. The chat names the mods that need a look, for the host and for the one
who joined: missing ones, on whose side, and different versions. A **!** appears on the player's card too (orange: check
it, red: serious). Hover the card to see every difference, the harmless ones too:

| Says | Means |
|---|---|
| FINE | pictures or sounds only, a mod only a teammate has, or a mod that says only the host needs it |
| CHECK | a mod with code only the host has: if it adds new things, teammates need it too |
| SERIOUS | a mod that says everyone needs it, missing on one side or in a different version |

**Mod settings:** in the host's battle your mods use the host's settings, since those are the rules of the battle. Yours
come back after it and are never overwritten on your disk, even if the game crashes. What only changes your own view
stays yours. Hover the host's card to see what differs (option **Play with the host's mod settings**, on by default).

Gamiseus's **Wayfinder**, **TrueSight** and **Squad Tactics** work in co-op. Only the host's copy steers soldiers and
decides who sees whom. The keys you hold while you give an order go with it: with the same mod on your side, Wayfinder's
Direct Move and Squad Tactics' Ctrl (move without stopping) work for your soldiers too.

**Mod makers:** you can tell the co-op what your mod needs by adding `"coop"` to its `mod.json`:
`"coop": "host"` (only the host needs it), `"both"` (everyone needs the same version) or `"any"` (doesn't matter).
Options that should stay each player's own go in `"coopOwn": ["optionId", ...]`; with `"any"` all of them do. A mod with
battles of its own can also say what needn't be sent, play its own sounds on everybody's window and ask for more seats:
"Other mods: the extension table" in DESIGN.md on the `dev` branch.

## For developers
`main` holds only what players get. Work happens on the
[`dev` branch](https://github.com/HappiCroco/mnb-coop/tree/dev), which also has the design notes (DESIGN.md), the
headless tests (`tests/run_tests.bat`, needs LÖVE's `lovec.exe`) and `Launch Two Games.bat` for testing on one PC.

## Special Thanks To
- [URB](https://x.com/urban_prophet), creator of Mud and Blood and its series, and helping with questions of balancing.
- [Gamiseus](https://github.com/Gamiseus), developer of QuarterMaster, for making this powerful harness.

## AI Disclosure
The code was written by Claude, but the code was checked and tested, design choices were also made by me, overall Claude is the main contributor to the project.

## Licence
MIT with the Commons Clause ([LICENSE](LICENSE)): use it, change it, share it, build on it, put it in your own
mods, all free. You can't sell it, or sell something whose value is mostly this mod. Keep the licence with copies.
It covers this mod's own code only. Mud and Blood and its files belong to their owners; nothing here includes or
grants rights to the game.
