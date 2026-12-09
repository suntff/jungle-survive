# Jungle Survivor

A 2D jungle platform-survival game built with Godot Engine 4.7.

## Open the project

1. Install Godot Engine 4.7 or a compatible 4.x release.
2. Extract the complete project folder.
3. In Godot Project Manager, choose **Import** and select `project.godot`.
4. Open the project and press **F6** to run the current main scene, or **F5** to run the project.

The project uses built-in Godot resources and does not require a third-party SQLite extension. Settings and leaderboard records are stored through Godot's built-in `ConfigFile` save system when the optional SQLite extension is unavailable.

## Controls

| Action | Keyboard |
| --- | --- |
| Move left / right | Left / Right arrows |
| Jump | Space / Enter (`ui_accept`) |
| Grab / climb | Up arrow (`ui_up`) |
| Drop from a ledge | Down arrow (`ui_down`) |
| Pause / resume / return from Game Over | Escape (`ui_cancel`) |
| Navigate menus | Arrow keys, Tab, Shift+Tab |
| Activate selected button | Enter / Space |

Menu navigation wraps from the last button to the first and vice versa.

## Gameplay

Collect regular coins, avoid warning-marked spikes, and use temporary paired portals to escape dangerous positions. Ancient Relics are larger golden collectibles worth **5 regular coins**. Their appearance interval increases with selected difficulty and becomes longer as a run progresses, so they are rarer in harder sessions.

## Project structure

- `scenes/` — gameplay, UI, player, hazards, collectibles, portals, and audio scenes.
- `scripts/` — gameplay logic, spawning, persistence, audio, and interface behavior.
- `assets/` — sprites, tiles, fonts, sound effects, and music.
- `docs/` — gameplay and technical documentation.

See `docs/GAMEPLAY_GUIDE.md` and `docs/TECHNICAL_OVERVIEW.md` for more detail.
