# Technical Overview

## Engine target

The project configuration targets Godot Engine 4.7 (`config/features`). It uses GDScript, 2D physics, TileMapLayer, AnimatedSprite2D, Area2D, timers, tweens, and built-in UI controls.

## Main systems

- `scripts/main.gd` coordinates menu states, difficulty selection, pause, Game Over, and run lifecycle.
- `scripts/game/player.gd` implements movement, ledge grabbing/climbing, health, damage cooldown, and score.
- `scripts/game/spawn_controller.gd` manages regular coins, Ancient Relics, spikes, and paired portals. Timers are stopped and transient objects cleared when a run ends or returns to the menu.
- `scripts/game/coin.gd` handles regular coin collection.
- `scripts/game/bonus_coin.gd` handles Ancient Relic collection and awards five points.
- `scripts/game/spike.gd` handles warning, activation, overlap damage checks, and removal effects.
- `scripts/game/teleport.gd` handles portal pairing and teleport cooldown behavior.
- `scripts/database_manager.gd` uses SQLite when a compatible SQLite GDExtension is present and falls back to Godot ConfigFile storage otherwise.

## Save data

The fallback save file is written to `user://jungle_survivor.cfg`. It stores selected difficulty, master volume, the record-saving preference, last-run details, and leaderboard records. If an older `user://jungle_save.cfg` exists and no new fallback save exists, the legacy settings and records are imported on first fallback initialization.

When a compatible SQLite extension is installed, the database path is `user://jungle.db`. The game does not require that extension to launch or save basic progress.

## Audio

Music tracks are discovered from `assets/audio/seamless_loop/` at runtime. Spike warning and disappearance effects are loaded from `assets/audio/`. Audio players belonging to transient spawned objects are stopped when the run is cleared.

## Validation notes

The project files and `res://` references are checked as part of packaging. A Godot editor/runtime validation should still be performed on the target operating system before release, including a full playthrough of each difficulty, pause/resume, Game Over, menu return, save/load, and collectible spawning.
