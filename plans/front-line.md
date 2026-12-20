# The co-op front line: plan (talked over 2026-12-19)

Everything here is built (2026-12-19, headless tests only, not tried in game): step 1, the forward-only campaign (topics 1,
3, 4, 9); step 2, squad size, grunts, joining and leaving a battle, the lone retreat (topics 10-12); step 3, days ahead, the
front line on the map, Encircled with flank attacks, the parachute look (topics 2, 5, 6); step 4, the Hold (topic 7); step 5,
the ribbons (topic 8, my draft: see "The ribbons as built" at the end). Not done: the XP-per-mission measurement of topics
3-4 (the headless battles don't fight long enough to say anything; a real session will).

The owner's idea, as told to URB: "now that the co-op has a map I'll start making a frontline system (that is also a
visual), and if the player starts getting a lot of days ahead the Tip of the Spear becomes Encircled, which means enemies
have odds of showing up on the top or bottom of the player even if no calls happened by the enemy, and battle conditions
that cause friendlies to show up become ineligible."

Each topic says what is agreed and what is still open. "Agreed" means the owner said so in the talk.

## 1. A campaign that moves forward (agreed)
Your campaign is a march, not a menu. Your own map only moves when you play the sector your war is at, and the war hardens
as it goes. Earlier sectors are reachable only as a guest in a teammate's game, with them as game host. A win in the
sector your own war is at moves your map, whoever hosts it: two players at the same sector who win together both move on.
A win in a sector ahead of yours (joining a teammate further on) also counts as one win in your own current sector: playing
with someone ahead always pulls you forward, one step at a time, never skipping a sector. A win behind your war doesn't move
your map. Wherever you fight, your soldiers keep everything they earned: XP, ribbons, career, commander abilities. Days
ahead go by the battle, one result for everyone it counts for (a guest who joins the host's second try gets no first-try
day either). The gap between two friends closes when the one behind hosts.

**Omaha Beach first, always** (owner): a player who has never landed on Omaha Beach fights his trial of fire there before
anything else, whoever he plays with. His first battle is his own Omaha with him as the game host (teammates can join him
as guests); nothing else opens before he has won it. When Omaha Beach is won, every soldier of his roster gets the game's
Original Six award (urb_engine.lua:6711, `og`), the ones who stayed home too (owner: with four men each in co-op, two always
stay home, and leaving them out of the medal would be dumb). The award's bonus, +2% combat per Original Six man on the
field (numberOfOGs, urb_engine.lua:28050), counts only the soldier's own player's Original Six: at most +12%, as solo
(three players' men would have made it +24%). XP depends on where
you fight against your own war: +25% per area ahead (at most +50%), -25% when behind, by area (Normandy, Brittany, West Wall,
Ardennes and Roer, Into Germany), stacked with the difficulty's XP. The penalty is small on purpose so helping a newbie is
cheap (field your mid-level men; career XP and abilities still come). A player whose squad is wiped deep in the war rebuilds
on EASY in his own current sector.

## 2. Joining teammates: the lore (agreed)
Joining someone ahead of you: your squad parachutes in. Behind you: your squad is attached to their company and walks in.
Joining someone encircled: always by parachute. The parachute is a look only: the men land where they would have walked
in, so it never changes the battle.

## 3. Difficulty and XP (agreed)
Difficulty is still picked per mission: which part of the line you hit (EASY a gap, BRUTAL a strongpoint). Harder means more
Germans and more XP per German: EASY x0.5, NORMAL x1, HARD x1.5, BRUTAL x2, MASTER x2 (a strong squad by then). To measure
what a mission pays with tests/gametest before the numbers are final.

## 4. Level caps (agreed)
No level caps at all, EASY included: they existed against replaying easy sectors to level 11, which a forward-only campaign
rules out. EASY's price is its XP instead, and it is still a newbie's trap: x0.5 XP and a fifth fewer Germans to shoot,
-25% more in a friend's older sector (x0.375). Harder roads are rewarded by ribbons (topic 8).
The maths: XP per hit is divided by the soldier's level (damage / 10 / level) and levels come every 10 XP, so levels grow
about with the square root of XP earned. Over a long campaign EASY (x0.5 x 0.8 Germans = 40% of NORMAL's XP) ends at about
63% of NORMAL's level. In co-op the four fielded men earn about what a solo soldier does (8 men, 25% more Germans, plus
assist XP); the two at home, at half the average, end at about 70% of their level. To Brest Fortress is 14 missions.
To measure (headless battles, sectors 1-8, EASY and NORMAL, solo and two players) before the numbers are final.

## 5. Days ahead (counting agreed)
A first-try win +1, a win after a retry 0, a loss -1, at most 10. What days ahead do is topics 6 to 8.

## 6. Front line, Tip of the Spear, Encircled (agreed)
A front line drawn on the map. Tip of the Spear stays as the game has it (a condition rolled now and then). At 8 days ahead
the line closes around you: Encircled, guaranteed on your missions while the map shows it. Encircled: Germans can come from
the top or bottom edge with no call needed; conditions that bring friendlies overland are never rolled (Stray Cat, Motorized
Infantry, Tiger Hunt, Replacements, Gravy Train). Still allowed: H-Hour, A Bridge Too Far, Link Up (paras), Partisans,
Maverick (fighters).
The flank attacks (agreed pace): about every 90 seconds of battle a chance that 2 to 4 Germans come in from the top or
bottom edge near the squad, a little ahead of it; about 1 in 3 at 8 days ahead, rising to about half at 10. Enough to watch
the flanks, not a stream that drowns the main fight.

## 7. Getting out of a pocket (agreed)
Encircled is its own state, set on reaching 8 days ahead; getting out doesn't take days away (no lost ribbons). Pushing on
to 10 days ahead is the campaign owner's choice; his teammates follow him through it until he decides to hold.

**Hold** is the only way out. A mission in your current sector where you dig in and survive Classic-style waves (tanks,
SS...): your home under attack, so the campaign owner brings **his whole platoon of six**, and the teammates who join him
are the relief that breaks through to the pocket. A won Hold breaks the encirclement. A normal mission won while encircled,
with teammates or not, breaks nothing: they only joined the fight and pushed on with you.

The fight (agreed): three heavy waves made of Classic's own blitzes, won when every German on the field is dead. For
example: a Wehrmacht blitz; then Wehrmacht and Volksgrenadiers; then one armored or nasty one that fits the sector
(Panzergrenadiers, Jagers...). Infantry, and at most one armored blitz. Never the V1 blitz (it would wreck the camp the
Hold is built around) nor the Special Weapons blitz (flamethrowers: unfair). Blitz sizes go by the difficulty and the
number of players, like everything else. Part of a wave comes from the top or bottom: you're encircled.

The camp (agreed): HQ in the middle, a trench on the right facing the main attack, ruins or bunkers on the top and bottom
sides. Built as a co-op Classic battle dressed as your sector (its ground and weather), your campaign soldiers, a fixed
blitz script instead of endless waves, the camp pre-built: new setup on code that works. The biggest piece of work here.

The owner can hold alone (agreed): Classic is made for six men and blitzes are doable with six; on MASTER it takes cover,
trees and commander abilities. After a won Hold, **5 first-try wins** before the pocket can close again (agreed).
Everyone brings six (agreed): the owner and every teammate who joins the Hold field their whole platoon, no picking. A
teammate who doesn't want to risk his best men doesn't join (a "minimum of three, pick who" rule was talked over and left).

## 8. Ribbons (agreed in outline; the exact ribbons are mine to draft)
- The game's sector ribbons stay, judged as the game does when you pass a sector (plain, Merit 5-8, Honor 8+ days ahead).
  With a real days-ahead count they mean what they meant in the base game; holding never takes days away, so never costs
  one. D-Day's (time, no casualties) work as before.
- Difficulty tiers: every mission won gives points by difficulty (say EASY 1, NORMAL 2, HARD 3, BRUTAL 4, MASTER 5);
  thresholds by the end of the campaign give tier ribbons, a higher tier including the lower ones. EASY all the way still
  earns one.
- Ribbons for the new moments: surviving a Hold, relieving a teammate's pocket, reaching 10 days ahead, pulling a teammate
  forward.
- Bonuses scale with how hard a ribbon is to get (owner): the hardest give strong bonuses, the straightforward ones simple
  ones. Mostly honour on the easy end, so the co-op squad doesn't snowball.

## 9. New game plus / MASTER (agreed: it stacks)
Winning at the Elbe lets you start a new war: the map back to Omaha, your soldiers, levels and career kept, the war count
up (War 2, War 3...). Omaha's trial of fire is once per player ever. Each war finished adds one step of German toughness
(the game's `player.diff`: +25 health, +15 skill, ai.lua:2632-2753) on top of the difficulty picked, up to the game's top
of 4: War 2 NORMAL plays like the first war's HARD. Today co-op throws the game's own new game plus step away
(ops.prepare sets player.diff from the difficulty alone). EASY stays the gap in the line, just a tougher gap: fewer
Germans, but veterans (the owner: "31 combat Germans, but less of them"). From about War 3, BRUTAL and MASTER differ only
in numbers; then the ribbons and the XP rate tell the difficulties apart. MASTER still opens only when everyone in the lobby
has won the war once.

## 10. Retreat (agreed)
The game already ends a campaign battle as a retreat when every fielded soldier walks back to the left edge (x < 300,
urb_engine.lua:6753): soldiers kept, mission not won. Co-op adds: one player can retreat alone (all his men to the left
edge). That costs the game host no day: only the whole team retreating (the game's rule) or losing the mission does. A
lone retreat is a bad moment, not a defeat; the others can still win it. When he leaves, his share of the Germans leaves
too (topic 11), and if one player is left, his two grunts come back (topic 12), arriving near the front, behind the line
(never at the far left).

## 11. Joining a battle under way (agreed)
Today a mid-battle joiner only gets soldiers into slots a leaver freed, walking in from the far left. Plan, Helldivers style:
a pre-join screen (the ready room with a live view) while the battle runs, where he picks his four; DEPLOY brings them in
near the front from the top or bottom edge, or by parachute (topic 2). Nobody rotates out: a solo host's two grunts pull
out (topic 12), and with two or more players there are no grunts and no swap.
**The Germans follow the players** (owner): the extra +25% per player is not only counted at the start. A joiner's
arrival draws his share of Germans onto the field (fresh ones coming in), so joining late is no way around it (leaving
before START, then joining with the pre-join screen, would otherwise dodge the extra Germans). When a player's squad leaves
(retreat, or he quits), his share of Germans goes after it: that many leave the field, chasing him, picked from those not
in the fight, so the ones who stay aren't buried under Germans meant for a bigger team.

## 12. Squad size (agreed)
Alone: your four chosen men plus **two grunts**: generic riflemen who aren't on your roster, weaker (100 health, no
veterancy saves), gone when the mission ends; meat shields, so solo isn't punished. When a teammate joins, the grunts pull
out and his four come in: no real soldier ever has to give up his place. Co-op: four each (eight for two players, twelve for
three), no grunts. Hold is the exception: everyone's whole six, no grunts (topic 7). Why a fixed four (owner): every player keeps the
same good options for himself, whoever joins; a share that hangs on the other players' numbers is hard to explain. The
balance comes from the rest: difficulty, extra Germans, extra XP. Germans +25% per extra player on top of the
difficulty (three players on BRUTAL: about 79), and they follow players who join or leave during the battle (topic 11).
Measure speed and line traffic while building. Touches the Squad screen's six cards, the report's six places and the D-Day
boat. A "three each, always" hardcore mode could be a lobby option later.

## The ribbons as built (my draft of topic 8, for the owner to judge)
Points: every mission won, by its difficulty (EASY 1 ... MASTER 5); a war is 34 missions, so the tiers sit at a war's worth
of EASY, NORMAL, HARD and BRUTAL. Bonuses only for that player's own soldiers, in co-op campaign battles.
- 204 Front Line Service: 34 points. Honour.
- 205 Assault Ribbon: 68 points. +5% XP.
- 206 Breakthrough Ribbon: 102 points. +10% XP (the best tier counts, they don't add up).
- 207 Iron Line: 136 points. +15% XP.
- 208 Pocket Survivor: win a Hold in your own war. One more veterancy save in every co-op battle.
- 209 Relief Column: fight in a teammate's Hold and win it. Half again the assist XP (15% of a hit instead of 10%).
- 210 Ten Days Ahead: take your war to 10 days ahead. +5% XP, on top of the tiers.
- 211 Pathfinder: pull teammates forward 5 times (win in your war with teammates whose own war is behind). Honour.
