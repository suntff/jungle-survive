extends Area2D

@export var paired_teleport: NodePath
@export_range(0.05, 2.0, 0.05) var teleport_delay := 0.3

@onready var sprite: AnimatedSprite2D = $AnimatedSprite2D
@onready var collision: CollisionShape2D = $CollisionShape2D
@onready var teleport_sound: AudioStreamPlayer = $TeleportSound

var _paired_teleport_instance: Area2D
var _teleport_locked := false
var _effect_playing := false
var _base_scale := Vector2.ONE

func _ready() -> void:
    add_to_group("teleport")
    _base_scale = sprite.scale
    collision_layer = 0
    collision_mask = 1
    body_entered.connect(_on_body_entered)
    body_exited.connect(_on_body_exited)

func set_paired_teleport(other_portal: Area2D) -> void:
    # Runtime-spawned portals are paired by object reference because they do not
    # have a stable NodePath in the scene file.
    _paired_teleport_instance = other_portal

func _get_destination() -> Node2D:
    if is_instance_valid(_paired_teleport_instance):
        return _paired_teleport_instance
    if not paired_teleport.is_empty():
        return get_node_or_null(paired_teleport) as Node2D
    for candidate in get_tree().get_nodes_in_group("teleport"):
        if candidate != self:
            return candidate as Node2D
    return null

func _on_body_entered(body: Node2D) -> void:
    if _teleport_locked or not body.is_in_group("player"):
        return
    var now_ms := Time.get_ticks_msec()
    var next_allowed_ms := int(body.get_meta("next_teleport_allowed_ms", 0))
    if now_ms < next_allowed_ms:
        return

    var destination := _get_destination()
    if destination == null or not destination.is_inside_tree():
        push_warning("Teleport destination is missing.")
        return

    _teleport_locked = true
    # Shared player cooldown prevents bouncing immediately between A and B.
    body.set_meta("next_teleport_allowed_ms", now_ms + 1400)
    if teleport_sound != null:
        teleport_sound.play()
    collision.set_deferred("disabled", true)
    _play_effect()
    await get_tree().create_timer(teleport_delay, false).timeout
    if not is_instance_valid(body) or not is_instance_valid(destination):
        _teleport_locked = false
        if is_inside_tree():
            collision.set_deferred("disabled", false)
        return

    body.global_position = destination.global_position + Vector2(0.0, -12.0)
    if destination.has_method("_play_arrival_effect"):
        destination.call("_play_arrival_effect")
    _teleport_locked = false
    if is_inside_tree():
        collision.set_deferred("disabled", false)

func _play_effect() -> void:
    sprite.play("run")
    var tween := create_tween()
    tween.tween_property(sprite, "scale", _base_scale * 1.12, 0.12).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
    tween.tween_property(sprite, "scale", _base_scale, 0.18).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
    await get_tree().create_timer(teleport_delay, false).timeout
    if is_instance_valid(sprite):
        sprite.play("idle")

func _play_arrival_effect() -> void:
    if _effect_playing:
        return
    _effect_playing = true
    collision.set_deferred("disabled", true)
    sprite.play("run")
    var tween := create_tween()
    tween.tween_property(sprite, "scale", _base_scale * 1.12, 0.12).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
    tween.tween_property(sprite, "scale", _base_scale, 0.18).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
    await get_tree().create_timer(teleport_delay, false).timeout
    if is_instance_valid(self):
        sprite.play("idle")
        collision.set_deferred("disabled", false)
        _effect_playing = false

func _on_body_exited(body: Node2D) -> void:
    if body.is_in_group("player"):
        _teleport_locked = false
