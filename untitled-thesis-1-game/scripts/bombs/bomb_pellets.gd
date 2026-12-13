extends Bomb
class_name BombPellets

@onready var cannons: Node2D = $Cannons
@onready var shoot_markers: Node2D = $Markers

@export var bullet_scene: PackedScene
@export var bullet_stats: BulletStats

@onready var shoot_timer: Timer = $ShootTimer

var rotate_rate: float

var shoot_attempts: int

func _ready() -> void:
	if rotate_rate <= 0.0:
		rotate_rate = randf_range(30, 150)
	
	warning_sprite.visible = true
	harmful_sprite.visible = false
	bomb_glow.visible = false
	cannons.visible = false
	bomb_collision.disabled = true

func _process(delta: float) -> void:
	rotate(deg_to_rad(rotate_rate) * delta)

func _on_warning_timer_timeout() -> void:
	is_ready = true
	cannons.visible = true
	warning_sprite.visible = false
	harmful_sprite.visible = true
	bomb_glow.visible = true
	bomb_collision.disabled = false
	anim_player.play("default")
	harmful_timer.start()
	shoot_timer.start()
	shoot_bullets()
	pass # Replace with function body.

func _on_shoot_timer_timeout() -> void:
	shoot_bullets()
	pass

func shoot_bullets() -> void:
	if GameManager.is_online_session() and not GameManager.is_online_enemy_authority():
		return
	if shoot_attempts == 0:
		return
		
	for marker in shoot_markers.get_children():
		var bullet: BaseBullet = ObjectPoolManager.get_bullet_from_enemy_pool()
		if bullet == null or !is_instance_valid(bullet):
			return
		bullet.global_position = marker.global_position
		bullet.texture = bullet_stats.texture
		bullet.speed = randf_range(
			bullet_stats.min_speed,
			bullet_stats.max_speed
			) * 1.25
		bullet.angle = atan2(
			(marker.global_position.y - global_position.y),
			(marker.global_position.x - global_position.x)
			)
		bullet.damage = bullet_stats.damage
		bullet.reenable_bullet()
		
		var parent = get_tree().current_scene.find_child(ValueStorer.bullets_node)
		bullet.reparent(parent)
		bullet.modulate = Color("ffc4ffff")
		synchronize_projectile(bullet)
		
	shoot_attempts -= 1
