extends Area2D

@export_range(1, 10, 1) var damage := 1

@onready var sprite: AnimatedSprite2D = $AnimatedSprite2D
@onready var warning_sound: AudioStreamPlayer = $WarningSound

const APPEARANCE_SOUND_PATH := "res://assets/audio/spike_appearance_rock_crack.wav"
const DISAPPEARANCE_SOUND_PATH := "res://assets/audio/spike_disappearance_metal_scrape.wav"

var _disappearance_sound: AudioStreamPlayer
var _warning_tween: Tween
var _is_armed := false
var _base_scale := Vector2.ONE
var _damage_delivered := false

func _ready() -> void:
    collision_layer = 0
    collision_mask = 1
    monitoring = false
    monitorable = true
    add_to_group("hazard")
    body_entered.connect(_on_body_entered)
    sprite.modulate = Color(1.0, 0.62, 0.16, 1.0)
    _base_scale = sprite.scale

    # These two original replacement effects are shipped with the project.
    if ResourceLoader.exists(APPEARANCE_SOUND_PATH):
        warning_sound.stream = load(APPEARANCE_SOUND_PATH) as AudioStream
    else:
        warning_sound.stop()
        warning_sound.stream = null

    _disappearance_sound = AudioStreamPlayer.new()
    _disappearance_sound.name = "DisappearanceSound"
    _disappearance_sound.bus = "SFX"
    _disappearance_sound.volume_db = -6.0
    add_child(_disappearance_sound)
    if ResourceLoader.exists(DISAPPEARANCE_SOUND_PATH):
        _disappearance_sound.stream = load(DISAPPEARANCE_SOUND_PATH) as AudioStream

func begin_warning(warning_seconds: float, active_seconds: float) -> void:
    # The visible orange pulse gives the player time to recognize and avoid the
    # exact surface that is about to become dangerous.
    monitoring = false
    sprite.visible = true
    sprite.modulate = Color(1.0, 0.72, 0.18, 1.0)
    sprite.scale = _base_scale * 1.25
    if warning_sound != null:
        warning_sound.play()

    _warning_tween = create_tween().set_loops()
    _warning_tween.tween_property(sprite, "modulate", Color(1.0, 0.18, 0.08, 1.0), 0.22)
    _warning_tween.tween_property(sprite, "modulate", Color(1.0, 0.72, 0.18, 0.75), 0.22)

    await get_tree().create_timer(maxf(0.1, warning_seconds), false).timeout
    if not is_inside_tree():
        return

    _is_armed = true
    if is_instance_valid(_warning_tween):
        _warning_tween.kill()
    sprite.modulate = Color.WHITE
    sprite.scale = _base_scale
    set_deferred("monitoring", true)
    # A body already overlapping when monitoring is enabled may not emit
    # body_entered. Check overlaps explicitly on the next physics frame.
    await get_tree().physics_frame
    _check_overlapping_player()

    await get_tree().create_timer(maxf(0.1, active_seconds), false).timeout
    if is_instance_valid(self):
        # Remove the hazard immediately, but keep the node alive just long
        # enough for the scrape to finish so the sound is not cut off.
        monitoring = false
        monitorable = false
        _is_armed = false
        visible = false
        if _disappearance_sound != null and _disappearance_sound.stream != null:
            _disappearance_sound.play()
            await _disappearance_sound.finished
        if is_instance_valid(self):
            queue_free()

func _physics_process(_delta: float) -> void:
    if _is_armed and not _damage_delivered:
        _check_overlapping_player()

func _try_damage_player(body: Node2D) -> void:
    if _damage_delivered or not _is_armed or not is_instance_valid(body):
        return
    if not body.is_in_group("player") or not body.has_method("take_damage"):
        return

    # Do not mark the spike as spent if the player's damage cooldown rejects
    # this contact. The overlap check will retry while the player remains inside.
    var accepted: Variant = body.call("take_damage", damage)
    if accepted == true:
        _damage_delivered = true

func _check_overlapping_player() -> void:
    if _damage_delivered or not is_inside_tree():
        return
    for body in get_overlapping_bodies():
        _try_damage_player(body)
        if _damage_delivered:
            return

func _on_body_entered(body: Node2D) -> void:
    _try_damage_player(body)
