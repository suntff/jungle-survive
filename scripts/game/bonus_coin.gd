extends Area2D

## A rare ancient jungle relic worth five regular coins.
const BONUS_VALUE := 5

@onready var anim: AnimatedSprite2D = $AnimatedSprite2D
var _collected := false

func _ready() -> void:
    collision_layer = 0
    collision_mask = 1
    monitoring = true
    monitorable = true
    anim.play("run")
    body_entered.connect(_on_body_entered)

func _on_body_entered(body: Node2D) -> void:
    if _collected or not body.is_in_group("player") or not body.has_method("add_coin"):
        return
    _collected = true
    body.call("add_coin", BONUS_VALUE)
    queue_free()
