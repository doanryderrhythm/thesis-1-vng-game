extends Bomb
class_name BombMove

var rotate_value: float = -1.0
var force_value: float = -1.0
var transform_sync_elapsed: float = 0.0
var target_position: Vector2
var target_rotation: float = 0.0

@onready var shoot_markers: Node2D = $Markers

@export var bullet_scene: PackedScene
@export var glow_scene: PackedScene
@export var bullet_stats: BulletStats

@onready var raycast: RayCast2D = $RayCast
@onready var warning_line: Line2D = $WarningLine

var is_exploded: bool = false

func _ready() -> void:
	warning_sprite.visible = true
	harmful_sprite.visible = false
	bomb_glow.visible = false
	bomb_collision.disabled = true
	
	if rotate_value < 0.0:
		rotate_value = randf_range(0.0, 360.0)
	if force_value < 0.0:
		force_value = randf_range(1000.0, 2000.0)
	
	rotation_degrees = rotate_value
	target_position = global_position
	target_rotation = global_rotation
	if _is_remote_weapon():
		freeze = true
	GameManager.online_host_changed.connect(_on_online_host_changed)

func _exit_tree() -> void:
	if GameManager.online_host_changed.is_connected(_on_online_host_changed):
		GameManager.online_host_changed.disconnect(_on_online_host_changed)

func _on_online_host_changed(_previous_host_id: int, _new_host_id: int) -> void:
	if GameManager.is_online_session() and GameManager.is_online_enemy_authority():
		freeze = false
	
func _physics_process(delta: float) -> void:
	if is_ready:
		if _is_remote_weapon():
			global_position = global_position.lerp(
				target_position, 1.0 - exp(-12.0 * delta))
			global_rotation = lerp_angle(global_rotation, target_rotation, 1.0 - exp(-12.0 * delta))
		else:
			apply_central_force(Vector2(force_value * cos(rotation), force_value * sin(rotation)))
			var collision = move_and_collide(linear_velocity * delta)
			if collision != null:
				show_glow()
				shoot_bullets()
				execute_collision()
			elif GameManager.is_online_session():
				transform_sync_elapsed += delta
				if transform_sync_elapsed >= 0.05:
					transform_sync_elapsed = 0.0
					var current_room: Room = get_parent().get_parent() as Room
					if current_room != null:
						current_room.publish_weapon_transform(
							online_weapon_id, global_position, global_rotation
						)

	if raycast.is_colliding():
		var collide_pos = raycast.get_collision_point()
		warning_line.clear_points()
		warning_line.add_point(Vector2.ZERO)
		warning_line.add_point(to_local(collide_pos))
		anim_player.play("default")

func execute_collision() -> void:
	if is_exploded:
		return
	is_exploded = true
	if GameManager.is_online_session() and GameManager.is_online_enemy_authority():
		var current_room: Room = get_parent().get_parent() as Room
		if current_room != null:
			current_room.publish_weapon_removal(online_weapon_id, true, global_position)
	if is_instance_valid(self):
		queue_free()
	pass

func shoot_bullets() -> void:
	if GameManager.is_online_session() and not GameManager.is_online_enemy_authority():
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
			) * 2.0
		bullet.angle = atan2(
			(marker.global_position.y - global_position.y),
			(marker.global_position.x - global_position.x)
			)
		bullet.damage = bullet_stats.damage
		bullet.reenable_bullet()
		
		var parent = get_tree().current_scene.find_child(ValueStorer.bullets_node)
		bullet.reparent(parent)
		bullet.modulate = Color("c4ffe6ff")
		synchronize_projectile(bullet)

func show_glow() -> void:
	var glow = glow_scene.instantiate()
	var parent = get_tree().current_scene.find_child(ValueStorer.enemy_particles_node)
	parent.add_child(glow)
	glow.global_position = global_position
	glow.set_color(bomb_glow.self_modulate)

func _on_warning_timer_timeout() -> void:
	is_ready = true
	warning_sprite.visible = false
	harmful_sprite.visible = true
	bomb_glow.visible = true
	bomb_collision.disabled = false
	anim_player.play("default")
	pass

func _is_remote_weapon() -> bool:
	return GameManager.is_online_session() and not GameManager.is_online_enemy_authority()

func receive_network_transform(weapon_position: Vector2, weapon_rotation: float) -> void:
	target_position = weapon_position
	target_rotation = weapon_rotation
