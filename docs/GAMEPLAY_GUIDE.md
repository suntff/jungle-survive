# Gameplay Guide

## Core loop

1. Move between platforms and use ledge grabbing/climbing to reach higher routes.
2. Collect regular coins to increase the run score.
3. Watch for the orange pulsing spike warning. Move away before the warning ends.
4. Avoid active spikes; accepted hits reduce health. A short damage cooldown prevents repeated damage from a single overlap.
5. Use paired portals as temporary escape routes when a nearby hazard makes the current route unsafe.
6. Survive as long as possible and build the highest score you can.

## Collectibles

### Regular coin

- Standard collectible.
- Adds 1 point to the run score.
- Spawns on reachable platform surfaces around the player.

### Ancient Relic

- Larger than a regular coin and tinted gold to distinguish it at a glance.
- Adds 5 points to the run score.
- Uses the same platform-surface placement checks as regular coins.
- Is intentionally rare. Base spawn intervals by difficulty are:

| Difficulty | Base interval |
| --- | ---: |
| Very Easy | 13 seconds |
| Easy | 17 seconds |
| Normal | 23 seconds |
| Hard | 31 seconds |
| Expert | 40 seconds |

- Every 25 seconds of a run, the relic interval increases by a further 16% per escalation stage (up to the configured stage cap). Thus, relics become less frequent both at higher starting difficulties and later in a run.
- A relic remains in the world for 8 seconds if not collected.

## Hazards and portals

Spikes appear with a visible warning phase before becoming dangerous. Spawn placement alternates between the player's left and right sides when a valid platform is found, and includes distance/landing clearance checks. Paired portals provide a temporary escape option; they are not permanent safe zones.

## Difficulty

The selected difficulty controls the starting rates for regular coins, spikes, active spike limits, and Ancient Relics. The game also increases pressure during a long run: spike timing and active limits escalate while regular coin frequency decreases. The relic interval grows as well.

## Menu and pause navigation

Use arrow keys or Tab / Shift+Tab to cycle through visible buttons. Navigation wraps at both ends. Enter or Space activates the focused button. Escape pauses/resumes during a run and closes modal submenus.
