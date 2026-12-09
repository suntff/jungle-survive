extends Node2D

@export var coin_scene: PackedScene
@export var bonus_coin_scene: PackedScene
@export var spike_scene: PackedScene
@export var teleport_scene: PackedScene
@export var tilemap: TileMapLayer
@export var player_path: NodePath

@export_range(0.1, 30.0, 0.1) var coin_interval := 2.0
@export_range(0.1, 30.0, 0.1) var spike_interval := 3.0
@export var spawn_radius := 300.0
@export var min_spawn_radius := 60.0
@export var coin_lifetime := 6.0
@export var spike_lifetime := 8.0
@export var interval_variance := 0.5
@export var surface_mask: int = 1

# Fairness settings. The first hazard is delayed so the player can learn movement
# and coin collection before being asked to react to spikes.
@export_range(0.0, 30.0, 0.5) var opening_safe_time := 5.0
@export_range(0.5, 3.0, 0.05) var spike_warning_time := 1.3
# Keep hazards close enough to matter, but never inside the player's immediate body/landing space.
@export_range(70.0, 220.0, 5.0) var spike_min_horizontal_distance := 105.0
@export_range(100.0, 260.0, 5.0) var spike_max_horizontal_distance := 185.0
@export_range(70.0, 220.0, 5.0) var spike_min_separation := 92.0
@export_range(65.0, 150.0, 5.0) var player_spike_clearance := 92.0
@export_range(0.1, 1.0, 0.05) var landing_prediction_seconds := 0.45

# Portals are a temporary escape route, not permanent map furniture.
@export_range(5.0, 40.0, 1.0) var portal_lifetime := 10.0
@export_range(5.0, 60.0, 1.0) var portal_respawn_cooldown := 7.0
@export_range(50.0, 180.0, 10.0) var portal_entry_min_distance := 75.0
@export_range(80.0, 220.0, 10.0) var portal_entry_max_distance := 135.0
@export_range(180.0, 500.0, 10.0) var portal_exit_min_distance := 260.0
@export_range(240.0, 600.0, 10.0) var portal_exit_max_distance := 380.0

var _player: CharacterBody2D
var _coin_timer: Timer
var _spike_timer: Timer
var _bonus_coin_timer: Timer
var _spawning_enabled := true
var _difficulty_level := 3
var _max_active_spikes := 2
var _run_elapsed := 0.0
var _last_portal_spawn_time := -10000.0
var _portal_spawn_pending := false
var _spawn_epoch := 0
var _next_spike_direction := 1.0
var _difficulty_stage := 0
var _base_coin_interval := 2.0
var _base_spike_interval := 1.65
var _base_coin_lifetime := 4.8
var _base_spike_lifetime := 4.5
var _base_max_active_spikes := 4
var _difficulty_tick := 0.0

func set_difficulty(level: int) -> void:
	_difficulty_level = clampi(level, 1, 5)
	match _difficulty_level:
		1: # Very Easy: a visible but forgiving hazard rhythm.
			coin_interval = 1.45
			spike_interval = 3.6
			coin_lifetime = 8.5
			spike_lifetime = 4.2
			interval_variance = 0.20
			_max_active_spikes = 2
		2: # Easy: hazards recur regularly, with room to react.
			coin_interval = 1.7
			spike_interval = 2.7
			coin_lifetime = 4.8
			spike_lifetime = 4.4
			interval_variance = 0.20
			_max_active_spikes = 3
		3: # Normal: steady pressure from both sides.
			coin_interval = 2.0
			spike_interval = 1.65
			coin_lifetime = 4.8
			spike_lifetime = 4.5
			interval_variance = 0.18
			_max_active_spikes = 4
		4: # Hard: frequent threats and a crowded active limit.
			coin_interval = 2.35
			spike_interval = 1.0
			coin_lifetime = 4.8
			spike_lifetime = 4.6
			interval_variance = 0.12
			_max_active_spikes = 5
		5: # Expert: very dense hazards, still protected by the clearance checks.
			coin_interval = 2.7
			spike_interval = 0.65
			coin_lifetime = 4.8
			spike_lifetime = 4.8
			interval_variance = 0.10
			_max_active_spikes = 6

	_base_coin_interval = coin_interval
	_base_spike_interval = spike_interval
	_base_coin_lifetime = coin_lifetime
	_base_spike_lifetime = spike_lifetime
	_base_max_active_spikes = _max_active_spikes
	_difficulty_stage = 0
	_difficulty_tick = 0.0

	if is_instance_valid(_coin_timer):
		_coin_timer.wait_time = coin_interval
	if is_instance_valid(_spike_timer):
		_spike_timer.wait_time = spike_interval
	if is_instance_valid(_bonus_coin_timer):
		_bonus_coin_timer.wait_time = _get_bonus_coin_interval()

func _ready() -> void:
	if tilemap == null:
		push_error("SpawnController: TileMapLayer is not assigned.")
		set_process(false)
		return

	if not player_path.is_empty():
		_player = get_node_or_null(player_path) as CharacterBody2D
	if _player == null:
		var players := get_tree().get_nodes_in_group("player")
		if not players.is_empty():
			_player = players[0] as CharacterBody2D
	if _player == null:
		push_error("SpawnController: Player was not found.")
		set_process(false)
		return

	if _player.has_signal("health_changed"):
		_player.connect("health_changed", Callable(self, "_on_player_health_changed"))

	_coin_timer = _make_timer(coin_interval, _spawn_coin, _randomized_interval(coin_interval))
	_spike_timer = _make_timer(spike_interval, _spawn_spike, opening_safe_time)
	_bonus_coin_timer = _make_timer(_get_bonus_coin_interval(), _spawn_bonus_coin, _get_bonus_coin_interval() * randf_range(0.55, 1.0))

	if teleport_scene == null:
		push_warning("SpawnController: Teleport scene is not assigned; dynamic escape portals are disabled.")

func _process(delta: float) -> void:
	if not _spawning_enabled:
		return
	_run_elapsed += delta
	_difficulty_tick += delta
	# Every 25 seconds the run gets more demanding, regardless of selected tier.
	if _difficulty_tick >= 25.0:
		_difficulty_tick -= 25.0
		_difficulty_stage += 1
		_apply_run_escalation()

func _apply_run_escalation() -> void:
	var stage := mini(_difficulty_stage, 8)
	var pressure := 1.0 + float(stage) * 0.055
	coin_interval = _base_coin_interval * (1.0 + float(stage) * 0.045)
	spike_interval = maxf(0.38, _base_spike_interval / pressure)
	coin_lifetime = maxf(2.4, _base_coin_lifetime - float(stage) * 0.28)
	spike_lifetime = minf(7.0, _base_spike_lifetime + float(stage) * 0.22)
	_max_active_spikes = mini(10, _base_max_active_spikes + int(stage / 2))
	portal_respawn_cooldown = maxf(4.5, 7.0 - float(stage) * 0.35)
	if is_instance_valid(_coin_timer):
		_coin_timer.wait_time = coin_interval
	if is_instance_valid(_spike_timer):
		_spike_timer.wait_time = spike_interval
	if is_instance_valid(_bonus_coin_timer):
		_bonus_coin_timer.wait_time = _get_bonus_coin_interval()

func _get_bonus_coin_interval() -> float:
	# Relics are deliberately scarcer at higher starting difficulties.
	var base_intervals := [13.0, 17.0, 23.0, 31.0, 40.0]
	var base_interval: float = base_intervals[_difficulty_level - 1]
	return base_interval * (1.0 + float(mini(_difficulty_stage, 8)) * 0.16)

func _make_timer(interval: float, callback: Callable, first_delay: float) -> Timer:
	var timer := Timer.new()
	timer.one_shot = true
	timer.wait_time = maxf(0.1, interval)
	timer.timeout.connect(callback)
	add_child(timer)
	timer.start(maxf(0.1, first_delay))
	return timer

func _randomized_interval(base: float) -> float:
	return maxf(0.1, base + randf_range(-interval_variance, interval_variance))

func set_spawning_enabled(enabled: bool) -> void:
	_spawning_enabled = enabled
	if not is_instance_valid(_coin_timer) or not is_instance_valid(_spike_timer) or not is_instance_valid(_bonus_coin_timer):
		return

	if enabled:
		if _coin_timer.is_stopped():
			_coin_timer.start(_randomized_interval(coin_interval))
		if _bonus_coin_timer.is_stopped():
			_bonus_coin_timer.start(_get_bonus_coin_interval() * randf_range(0.55, 1.0))
		if _spike_timer.is_stopped():
			var remaining_safe_time := maxf(0.2, opening_safe_time - _run_elapsed)
			var next_delay := remaining_safe_time if _run_elapsed < opening_safe_time else _randomized_interval(spike_interval)
			_spike_timer.start(next_delay)
	else:
		_coin_timer.stop()
		_spike_timer.stop()
		_bonus_coin_timer.stop()

func stop_spawning_and_clear() -> void:
	# Invalidate any portal pair waiting for the current physics step to finish.
	_spawn_epoch += 1
	_portal_spawn_pending = false
	# Used when a run ends or the player returns to the menu. Stop audio on
	# every transient object before freeing it so warning/scrape tails cannot
	# leak into the menu or the next run.
	set_spawning_enabled(false)
	for item in get_tree().get_nodes_in_group("runtime_spawn"):
		if not is_instance_valid(item):
			continue
		_stop_audio_recursive(item)
		item.queue_free()

func _stop_audio_recursive(node: Node) -> void:
	if node is AudioStreamPlayer or node is AudioStreamPlayer2D or node is AudioStreamPlayer3D:
		node.stop()
	for child in node.get_children():
		_stop_audio_recursive(child)

func reset_for_new_game() -> void:
	stop_spawning_and_clear()

	_spawning_enabled = true
	_run_elapsed = 0.0
	_difficulty_tick = 0.0
	_difficulty_stage = 0
	coin_interval = _base_coin_interval
	spike_interval = _base_spike_interval
	coin_lifetime = _base_coin_lifetime
	spike_lifetime = _base_spike_lifetime
	_max_active_spikes = _base_max_active_spikes
	portal_respawn_cooldown = 7.0
	_last_portal_spawn_time = -10000.0
	_next_spike_direction = _get_player_facing_direction()

	if is_instance_valid(_coin_timer):
		_coin_timer.wait_time = coin_interval
		_coin_timer.stop()
		_coin_timer.start(_randomized_interval(coin_interval))
	if is_instance_valid(_spike_timer):
		_spike_timer.wait_time = spike_interval
		_spike_timer.stop()
		_spike_timer.start(opening_safe_time)
	if is_instance_valid(_bonus_coin_timer):
		_bonus_coin_timer.wait_time = _get_bonus_coin_interval()
		_bonus_coin_timer.stop()
		_bonus_coin_timer.start(_get_bonus_coin_interval() * randf_range(0.55, 1.0))

func _spawn_coin() -> void:
	if not _spawning_enabled:
		return
	_spawn_with_lifetime(coin_scene, coin_lifetime, true)
	_coin_timer.start(_randomized_interval(coin_interval))

func _spawn_bonus_coin() -> void:
	if not _spawning_enabled:
		return
	_spawn_with_lifetime(bonus_coin_scene, 8.0, true)
	if is_instance_valid(_bonus_coin_timer):
		_bonus_coin_timer.start(_get_bonus_coin_interval() * randf_range(0.85, 1.15))

func _spawn_spike() -> void:
	if not _spawning_enabled:
		return

	if _count_runtime_spikes() >= _max_active_spikes:
		_spike_timer.start(_randomized_interval(maxf(0.65, spike_interval * 0.55)))
		return

	var surface_position: Variant = _find_spike_surface_position()
	if surface_position == null:
		# Retry soon. A failed search must not turn into a long, silent gap.
		_spike_timer.start(_randomized_interval(maxf(0.7, spike_interval * 0.45)))
		return

	if spike_scene != null:
		var spike := spike_scene.instantiate() as Node2D
		if spike != null:
			add_child(spike)
			spike.add_to_group("runtime_spawn")
			spike.add_to_group("runtime_spike")
			spike.global_position = surface_position + Vector2(0.0, -2.0)
			if spike.has_method("begin_warning"):
				spike.call("begin_warning", spike_warning_time, spike_lifetime)
			_maybe_spawn_portal_pair()

	# No extra multi-second pause after a small batch: the active-spike cap
	# already prevents unlimited stacking while keeping the rhythm consistent.
	_spike_timer.start(_randomized_interval(spike_interval))

func _spawn_with_lifetime(scene: PackedScene, lifetime: float, is_coin: bool) -> void:
	if scene == null:
		return

	var surface_position: Variant = _find_coin_surface_position()
	if surface_position == null:
		return

	var instance := scene.instantiate() as Node2D
	if instance == null:
		return

	add_child(instance)
	instance.add_to_group("runtime_spawn")
	instance.global_position = surface_position + Vector2(0.0, -20.0 if is_coin else -2.0)

	var lifetime_timer := Timer.new()
	lifetime_timer.one_shot = true
	lifetime_timer.wait_time = maxf(0.1, lifetime)
	instance.add_child(lifetime_timer)
	lifetime_timer.timeout.connect(instance.queue_free)
	lifetime_timer.start()

func _find_coin_surface_position() -> Variant:
	if not is_instance_valid(_player):
		return null

	var space := get_world_2d().direct_space_state
	var excluded: Array[RID] = [_player.get_rid()]
	for attempt in range(40):
		var angle := randf_range(0.0, TAU)
		var distance := randf_range(min_spawn_radius, maxf(min_spawn_radius, spawn_radius))
		var offset := Vector2(cos(angle), sin(angle)) * distance
		var ray_start := _player.global_position + offset + Vector2(0.0, -180.0)
		var ray_end := ray_start + Vector2(0.0, 900.0)
		var query := PhysicsRayQueryParameters2D.create(ray_start, ray_end, surface_mask, excluded)
		query.collide_with_areas = false
		query.collide_with_bodies = true
		var hit := space.intersect_ray(query)
		if hit.is_empty():
			continue
		var normal: Vector2 = hit.normal
		if normal.y > -0.7:
			continue
		return hit.position
	return null

func _get_player_facing_direction() -> float:
	if not is_instance_valid(_player):
		return 1.0
	if absf(_player.velocity.x) > 18.0:
		return signf(_player.velocity.x)
	var facing := float(_player.get("_last_direction"))
	return -1.0 if facing < 0.0 else 1.0

func _find_spike_surface_position() -> Variant:
	if not is_instance_valid(_player):
		return null

	var space := get_world_2d().direct_space_state
	var excluded: Array[RID] = [_player.get_rid()]
	var preferred_direction := _next_spike_direction

	# Alternate left/right on successful spawns. If the preferred side has no
	# valid platform (for example near a map edge), search the opposite side.
	for side_index in range(2):
		var direction := preferred_direction if side_index == 0 else -preferred_direction
		for attempt in range(32):
			# Half-normal distance distribution: close placements are common,
			# distant placements remain possible but uncommon.
			var distance := clampf(randfn(105.0, 38.0), 72.0, 205.0)
			var candidate_x := _player.global_position.x + direction * distance
			if candidate_x < 16.0 or candidate_x > 2288.0:
				continue

			var ray_start := Vector2(candidate_x, _player.global_position.y - 190.0)
			var ray_end := ray_start + Vector2(0.0, 520.0)
			var query := PhysicsRayQueryParameters2D.create(ray_start, ray_end, surface_mask, excluded)
			query.collide_with_areas = false
			query.collide_with_bodies = true
			var hit := space.intersect_ray(query)
			if hit.is_empty() or hit.normal.y > -0.7:
				continue

			var position: Vector2 = hit.position
			var vertical_delta := position.y - _player.global_position.y
			if vertical_delta < -145.0 or vertical_delta > 115.0:
				continue

			# Never place a spike in the player's immediate body/landing space.
			if position.distance_to(_player.global_position) < player_spike_clearance:
				continue
			if absf(position.x - _player.global_position.x) < player_spike_clearance:
				continue

			if not _player.is_on_floor():
				var predicted_landing_x := _player.global_position.x + _player.velocity.x * landing_prediction_seconds
				if absf(position.x - predicted_landing_x) < player_spike_clearance + 18.0:
					continue

			if _is_near_runtime_spike(position, spike_min_separation):
				continue

			_next_spike_direction = -direction
			return position
	return null

func _count_runtime_spikes() -> int:
	var count := 0
	for spike in get_tree().get_nodes_in_group("runtime_spike"):
		if is_instance_valid(spike) and spike.is_inside_tree():
			count += 1
	return count

func _count_nearby_runtime_spikes(max_distance: float) -> int:
	if not is_instance_valid(_player):
		return 0
	var count := 0
	for spike in get_tree().get_nodes_in_group("runtime_spike"):
		if is_instance_valid(spike) and spike.is_inside_tree():
			if spike.global_position.distance_to(_player.global_position) <= max_distance:
				count += 1
	return count

func _is_near_runtime_spike(position: Vector2, minimum_distance: float) -> bool:
	for spike in get_tree().get_nodes_in_group("runtime_spike"):
		if is_instance_valid(spike) and spike.is_inside_tree():
			if spike.global_position.distance_to(position) < minimum_distance:
				return true
	return false

func _on_player_health_changed(new_health: int) -> void:
	if not _spawning_enabled or new_health <= 0 or new_health > 2:
		return
	if _count_nearby_runtime_spikes(520.0) >= 1:
		_maybe_spawn_portal_pair()

func _maybe_spawn_portal_pair() -> void:
	if teleport_scene == null or not _spawning_enabled or _portal_spawn_pending or not is_instance_valid(_player):
		return
	if _run_elapsed < opening_safe_time or _run_elapsed - _last_portal_spawn_time < portal_respawn_cooldown:
		return
	if not get_tree().get_nodes_in_group("runtime_portal").is_empty():
		return

	# Count threats on either side. The closest one determines which side gets
	# the entrance; the exit is placed farther along that same direction.
	var nearby_threats := 0
	var nearest_threat_distance := INF
	var threat_direction := _get_player_facing_direction()
	for spike in get_tree().get_nodes_in_group("runtime_spike"):
		if not is_instance_valid(spike) or not spike.is_inside_tree():
			continue
		var offset: Vector2 = spike.global_position - _player.global_position
		var horizontal_distance := absf(offset.x)
		if horizontal_distance > 520.0 or absf(offset.y) > 180.0:
			continue
		nearby_threats += 1
		if horizontal_distance < nearest_threat_distance:
			nearest_threat_distance = horizontal_distance
			if absf(offset.x) > 12.0:
				threat_direction = signf(offset.x)

	var health_is_low := int(_player.get("health")) <= 2 and nearby_threats >= 1
	var one_threat_is_close := nearby_threats >= 1 and nearest_threat_distance <= 340.0
	var route_is_pressured := nearby_threats >= 2
	if not health_is_low and not one_threat_is_close and not route_is_pressured:
		return

	# Keep the entrance between the player and the nearest threat where possible.
	var entry_max := minf(portal_entry_max_distance, maxf(portal_entry_min_distance + 20.0, nearest_threat_distance - 35.0))
	var entry_min := minf(portal_entry_min_distance, maxf(45.0, entry_max - 40.0))
	var entry_surface: Variant = _find_directed_portal_surface(
		threat_direction, entry_min, entry_max, []
	)
	if entry_surface == null:
		return

	# The entrance is between player and spikes; the paired exit is behind
	# the player, so taking it actually escapes the hazard instead of crossing it.
	var exit_min := 150.0
	var exit_max := 290.0
	var exit_surface: Variant = _find_directed_portal_surface(
		-threat_direction, exit_min, exit_max, [entry_surface]
	)
	if exit_surface == null or entry_surface.distance_to(exit_surface) < 190.0:
		return

	var entry := teleport_scene.instantiate() as Area2D
	var portal_b := teleport_scene.instantiate() as Area2D
	if entry == null or portal_b == null:
		if is_instance_valid(entry): entry.queue_free()
		if is_instance_valid(portal_b): portal_b.queue_free()
		return

	# Adding Area2D nodes changes physics-server state. The health signal can
	# arrive from body_entered while the physics server is flushing queries, so
	# perform the actual insertion after the current physics step has finished.
	_portal_spawn_pending = true
	call_deferred(
		"_add_portal_pair",
		entry,
		portal_b,
		entry_surface,
		exit_surface,
		_spawn_epoch
	)

func _add_portal_pair(
	entry: Area2D,
	portal_b: Area2D,
	entry_surface: Vector2,
	exit_surface: Vector2,
	spawn_epoch: int
) -> void:
	if spawn_epoch != _spawn_epoch:
		if is_instance_valid(entry):
			entry.queue_free()
		if is_instance_valid(portal_b):
			portal_b.queue_free()
		return

	_portal_spawn_pending = false
	if (
		not _spawning_enabled
		or not is_instance_valid(entry)
		or not is_instance_valid(portal_b)
		or not get_tree().get_nodes_in_group("runtime_portal").is_empty()
	):
		if is_instance_valid(entry):
			entry.queue_free()
		if is_instance_valid(portal_b):
			portal_b.queue_free()
		return

	add_child(entry)
	add_child(portal_b)
	entry.add_to_group("runtime_spawn")
	portal_b.add_to_group("runtime_spawn")
	entry.add_to_group("runtime_portal")
	portal_b.add_to_group("runtime_portal")
	entry.global_position = entry_surface + Vector2(0.0, -18.0)
	portal_b.global_position = exit_surface + Vector2(0.0, -18.0)
	entry.call("set_paired_teleport", portal_b)
	portal_b.call("set_paired_teleport", entry)

	_last_portal_spawn_time = _run_elapsed
	_expire_portal_pair(entry, portal_b)

func _find_directed_portal_surface(direction: float, min_distance: float, max_distance: float, avoid_positions: Array) -> Variant:
	if not is_instance_valid(_player):
		return null

	var space := get_world_2d().direct_space_state
	var excluded: Array[RID] = [_player.get_rid()]
	for attempt in range(48):
		var candidate_x := _player.global_position.x + direction * randf_range(min_distance, max_distance)
		if candidate_x < 16.0 or candidate_x > 2288.0:
			continue
		var ray_start := Vector2(candidate_x, _player.global_position.y - 190.0)
		var ray_end := ray_start + Vector2(0.0, 520.0)
		var query := PhysicsRayQueryParameters2D.create(ray_start, ray_end, surface_mask, excluded)
		query.collide_with_areas = false
		query.collide_with_bodies = true
		var hit := space.intersect_ray(query)
		if hit.is_empty() or hit.normal.y > -0.7:
			continue

		var position: Vector2 = hit.position
		var vertical_delta := position.y - _player.global_position.y
		if vertical_delta < -145.0 or vertical_delta > 115.0:
			continue
		if _is_near_runtime_spike(position, 125.0):
			continue

		var too_close := false
		for other_position in avoid_positions:
			if position.distance_to(other_position) < 190.0:
				too_close = true
				break
		if too_close:
			continue
		return position
	return null

func _expire_portal_pair(entry: Area2D, portal_b: Area2D) -> void:
	await get_tree().create_timer(portal_lifetime, false).timeout
	if is_instance_valid(entry):
		entry.queue_free()
	if is_instance_valid(portal_b):
		portal_b.queue_free()
