extends CharacterBody2D

# Movement is tuned to the player's 22x42 px sprite and the 16 px tile grid.
const SPEED := 170.0
const GROUND_ACCELERATION := 1600.0
const AIR_ACCELERATION := 950.0
const GROUND_FRICTION := 1800.0
const AIR_FRICTION := 500.0
const JUMP_VELOCITY := -315.0
const MAX_FALL_SPEED := 535.0
const DROP_VELOCITY := 220.0

const DAMAGE_COOLDOWN := 0.85
const GRAB_RETRY_DELAY := 0.16
const CLIMB_DURATION := 0.24
const CLIMB_HEIGHT := 40.0
const CLIMB_FORWARD := 18.0

@onready var animation: AnimatedSprite2D = $AnimatedSprite2D
@onready var ray_wall: RayCast2D = $RayCast2D_wall
@onready var ray_top: RayCast2D = $RayCast2D_top
@onready var body_collision: CollisionShape2D = $CollisionShape2D

@export var max_health: int = 4

var health: int
var coins := 0
var start_position: Vector2
var is_grabbing := false
var _is_climbing := false
var _climb_elapsed := 0.0
var _climb_origin := Vector2.ZERO
var _last_direction := 1.0
var _damage_locked := false
var _is_dead := false
var _grab_retry_timer := 0.0

signal health_changed(new_health: int)
signal coin_collected(total_coins: int)
signal died(final_coins: int)

func _ready() -> void:
    start_position = global_position
    add_to_group("player")
    health = max_health
    health_changed.emit(health)

func reset_for_new_game() -> void:
    _is_dead = false
    _damage_locked = false
    is_grabbing = false
    _is_climbing = false
    _climb_elapsed = 0.0
    _grab_retry_timer = 0.0
    velocity = Vector2.ZERO
    health = max_health
    coins = 0
    global_position = start_position
    visible = true
    set_physics_process(true)
    set_process(true)
    collision_layer = 1
    collision_mask = 1
    body_collision.set_deferred("disabled", false)
    animation.play("idle")
    health_changed.emit(health)

func add_coin(value: int = 1) -> void:
    if _is_dead or value <= 0:
        return
    coins += value
    var sound: AudioStreamPlayer2D = get_node_or_null("/root/Main/Audio/Sounds/CoinSound")
    if sound:
        sound.play()
    coin_collected.emit(coins)

func take_damage(amount: int = 1) -> bool:
    # Return whether damage was actually accepted. Hazards use this to avoid
    # consuming their one hit while the player is still in the brief i-frame window.
    if _is_dead or _damage_locked or amount <= 0:
        return false
    health = clampi(health - amount, 0, max_health)
    _damage_locked = true
    var sound: AudioStreamPlayer2D = get_node_or_null("/root/Main/Audio/Sounds/HitSound")
    if sound:
        sound.play()
    health_changed.emit(health)
    if health <= 0:
        die()
    else:
        # Unlock asynchronously without turning take_damage into a coroutine;
        # callers need its immediate bool result to know whether a hit landed.
        get_tree().create_timer(DAMAGE_COOLDOWN, false).timeout.connect(_release_damage_lock)
    return true

func _release_damage_lock() -> void:
    if is_inside_tree() and not _is_dead:
        _damage_locked = false

func die() -> void:
    if _is_dead:
        return
    _is_dead = true
    is_grabbing = false
    _is_climbing = false
    velocity = Vector2.ZERO
    set_physics_process(false)
    set_process(false)
    body_collision.set_deferred("disabled", true)
    died.emit(coins)
    visible = false

func _physics_process(delta: float) -> void:
    if _is_dead:
        return

    _grab_retry_timer = maxf(0.0, _grab_retry_timer - delta)

    var direction := Input.get_axis("ui_left", "ui_right")
    if direction != 0.0:
        _last_direction = signf(direction)
        animation.flip_h = direction < 0.0
    _update_rays()

    if _is_climbing:
        _process_climb(delta)
        return

    if is_grabbing:
        if not ray_wall.is_colliding() or is_on_floor():
            is_grabbing = false
        else:
            velocity = Vector2.ZERO
            move_and_slide()
            if Input.is_action_just_pressed("ui_up"):
                _begin_climb()
            elif Input.is_action_just_pressed("ui_down"):
                # Drop decisively and prevent the wall sensor from grabbing again
                # during the first part of the fall.
                is_grabbing = false
                _grab_retry_timer = GRAB_RETRY_DELAY
                velocity.y = DROP_VELOCITY
                move_and_slide()
            else:
                _play_grab_animation()
            return

    if not is_on_floor():
        velocity.y = minf(velocity.y + get_gravity().y * delta, MAX_FALL_SPEED)

    if _grab_retry_timer <= 0.0 and not is_on_floor() and velocity.y > 0.0:
        if ray_wall.is_colliding() and not ray_top.is_colliding():
            is_grabbing = true
            velocity = Vector2.ZERO
            _play_grab_animation()
            move_and_slide()
            return

    if Input.is_action_just_pressed("ui_accept") and is_on_floor():
        velocity.y = JUMP_VELOCITY

    var on_floor := is_on_floor()
    if direction != 0.0:
        var acceleration := GROUND_ACCELERATION if on_floor else AIR_ACCELERATION
        velocity.x = move_toward(velocity.x, direction * SPEED, acceleration * delta)
    else:
        var friction := GROUND_FRICTION if on_floor else AIR_FRICTION
        velocity.x = move_toward(velocity.x, 0.0, friction * delta)

    move_and_slide()
    _update_animation(direction)

func _update_rays() -> void:
    ray_wall.target_position.x = absf(ray_wall.target_position.x) * _last_direction
    ray_top.position.x = absf(ray_top.position.x) * _last_direction
    ray_wall.force_raycast_update()
    ray_top.force_raycast_update()

func _begin_climb() -> void:
    is_grabbing = false
    _is_climbing = true
    _climb_elapsed = 0.0
    _climb_origin = global_position
    velocity = Vector2.ZERO
    animation.play("grab")

func _process_climb(delta: float) -> void:
    _climb_elapsed += delta
    var progress := clampf(_climb_elapsed / CLIMB_DURATION, 0.0, 1.0)

    # Raise the body clear of the ledge first, then move it onto the platform.
    var lift_progress := minf(progress / 0.76, 1.0)
    var forward_progress := clampf((progress - 0.76) / 0.24, 0.0, 1.0)
    var eased_lift := 1.0 - pow(1.0 - lift_progress, 2.0)
    var eased_forward := forward_progress * forward_progress * (3.0 - 2.0 * forward_progress)
    var target := _climb_origin + Vector2(_last_direction * CLIMB_FORWARD * eased_forward, -CLIMB_HEIGHT * eased_lift)
    var motion := target - global_position

    # Small substeps keep the ledge motion smooth and respect solid tile collisions.
    var steps := maxi(1, ceili(motion.length() / 3.0))
    for _step in range(steps):
        var collision := move_and_collide(motion / float(steps))
        if collision:
            break

    if progress >= 1.0:
        _is_climbing = false
        velocity = Vector2.ZERO
        animation.play("idle" if is_on_floor() else "jump")

func _play_grab_animation() -> void:
    if animation.animation != "grab":
        animation.play("grab")

func _update_animation(direction: float) -> void:
    if is_grabbing or _is_climbing:
        return
    if not is_on_floor():
        if animation.animation != "jump":
            animation.play("jump")
    elif absf(velocity.x) > 5.0 or direction != 0.0:
        if animation.animation != "run":
            animation.play("run")
    elif animation.animation != "idle":
        animation.play("idle")
