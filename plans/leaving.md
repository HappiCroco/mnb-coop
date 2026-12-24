# When a player leaves a battle (agreed 2026-12-24, nothing built yet)

The owner's point: someone starts a massive fight and leaves, and the host has to deal with it ("basically sabotages the host save").
The host must not be punished for it.

## To build (the small version, campaign)

1. **The fight shrinks.** The leaver's share of the Germans falls back, the spotted ones too, furthest first, seen walking off. Today
   `germansOut` (coop_campaign.lua, called by `updateFight`) only takes ones nobody has in sight, so in the middle of a fight they all stay.
2. **A leaver or a crashed player keeps the XP his men had earned.** His own PC sees it during the battle (the mirror): it saves it itself.
   To check first: that the copy has each man's XP and `coopUid`, and that results arriving later can't pay twice.

## To look into first: deaths

Owner: "death should be handled better... sometimes the player still leaves out with alive squad members for some reason. It's really weird."
Not reproduced yet, and not clear which case they mean; ask for an example if the code doesn't show it. Places to look: `kia` is sent the
frame a man falls (`watchCasualties`); what of a man who falls while his player is loading, resyncing or already gone; a man down but not dead
(health 10 or less) when his player leaves; men shot while they walk off (`pullOut`: today that never counts).

## Recon (coop_recon.lua)

- Disconnected: his men become the host's (built).
- "Leave the battle" but still in the lobby: his men become the host's too, and he gets no report (built, 1.15.0).

## Dropped

A lock on men "in the field" with a note from the host and a time limit: too much for what it gives. Only if people abuse leaving.
