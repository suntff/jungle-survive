extends CanvasLayer

@onready var anim: AnimatedSprite2D = $AnimatedSprite2D
var _player: Node

func _ready() -> void:
    _player = get_node_or_null("/root/Main/Game/Player")
    if _player == null:
        push_warning("HealthBar: Player node was not found.")
        return
    if not _player.is_connected("health_changed", Callable(self, "_on_health_changed")):
        _player.connect("health_changed", Callable(self, "_on_health_changed"))
    _on_health_changed(int(_player.get("health")))

func _on_health_changed(new_health: int) -> void:
    var frame_count := anim.sprite_frames.get_frame_count("default")
    if frame_count <= 0:
        return
    var max_health := int(_player.get("max_health")) if _player != null else frame_count - 1
    var lost_health := clampi(max_health - new_health, 0, frame_count - 1)
    if anim.animation != "default":
        anim.play("default")
    anim.set_frame_and_progress(lost_health, 0.0)
