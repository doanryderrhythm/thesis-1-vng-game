extends RigidBody2D
class_name Bomb

@onready var warning_sprite: Sprite2D = $WarningSprite
@onready var harmful_sprite: Sprite2D = $HarmfulSprite
@onready var bomb_glow: Sprite2D = $BombGlow

@onready var bomb_collision: CollisionShape2D = $HitArea2D/CollisionShape2D

@onready var warning_timer: Timer = $WarningTimer
@onready var harmful_timer: Timer = $HarmfulTimer

@onready var anim_player: AnimationPlayer = $AnimationPlayer

var is_ready: bool = false
var online_weapon_id: int = -1

var damage: float = 10

func _ready() -> void:
	warning_sprite.visible = true
	harmful_sprite.visible = false
	bomb_glow.visible = false
	bomb_collision.disabled = true

# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(delta: float) -> void:
	if not is_ready:
		warning_sprite.rotate(deg_to_rad(60) * delta)
	pass

func _on_warning_timer_timeout() -> void:
	is_ready = true
	warning_sprite.visible = false
	harmful_sprite.visible = true
	bomb_glow.visible = true
	bomb_collision.disabled = false
	anim_player.play("default")
	harmful_timer.start()
	pass # Replace with function body.

func _on_harmful_timer_timeout() -> void:
	if GameManager.is_online_session() and GameManager.is_online_enemy_authority() \
		and online_weapon_id >= 0:
		var current_room: Room = get_parent().get_parent() as Room
		if current_room != null:
			current_room.publish_weapon_removal(online_weapon_id,
				false, global_position
			)
	if is_instance_valid(self):
		queue_free()
	pass # Replace with function body.

func synchronize_projectile(bullet: BaseBullet) -> void:
	if online_weapon_id < 0 or not GameManager.is_online_session() \
		or not GameManager.is_online_enemy_authority():
		return
	var current_room: Room = get_parent().get_parent() as Room
	if current_room == null or bullet.texture == null:
		return
	current_room.publish_weapon_projectile(
		online_weapon_id,
		bullet.global_position,
		bullet.speed,
		bullet.angle,
		bullet.damage,
		bullet.texture.resource_path,
		bullet.angular_velocity,
		bullet.modulate
	)
