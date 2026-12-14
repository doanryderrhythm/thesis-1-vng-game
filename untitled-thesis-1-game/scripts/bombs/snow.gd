extends Bomb
class_name Snow

const transform_sync_interval: float = 0.05
const remote_interpolation_speed: float = 12.0

@onready var snow_particles: CPUParticles2D = $SnowParticles

var move_speed: float = 325.0
var room_x: int
var room_y: int
var snowball_index: int
var target_position: Vector2
var transform_sync_elapsed: float = 0.0

func _ready() -> void:
	warning_sprite.visible = true
	harmful_sprite.visible = false
	bomb_glow.visible = false
	bomb_collision.disabled = true
	snow_particles.visible = false
	snow_particles.emitting = false
	target_position = global_position
	Server.snow_position_received.connect(_on_snow_position_received)
	GameManager.online_host_changed.connect(_on_online_host_changed)
	
	linear_velocity = Vector2.ZERO

func _exit_tree() -> void:
	if Server.snow_position_received.is_connected(_on_snow_position_received):
		Server.snow_position_received.disconnect(_on_snow_position_received)
	if GameManager.online_host_changed.is_connected(_on_online_host_changed):
		GameManager.online_host_changed.disconnect(_on_online_host_changed)

func _on_online_host_changed(_previous_host_id: int, _new_host_id: int) -> void:
	if is_ready \
		and GameManager.is_online_session() \
		and not _is_remote_snowball() \
		and linear_velocity == Vector2.ZERO:
		linear_velocity = Vector2(
			randf_range(-move_speed, move_speed),
			randf_range(-move_speed, move_speed)
		)

func _on_warning_timer_timeout() -> void:
	is_ready = true
	warning_sprite.visible = false
	harmful_sprite.visible = true
	bomb_glow.visible = true
	bomb_collision.disabled = false
	snow_particles.visible = true
	snow_particles.emitting = true
	anim_player.play("default")
	if not _is_remote_snowball():
		linear_velocity = Vector2(
			randf_range(-move_speed, move_speed),
			randf_range(-move_speed, move_speed))
	pass # Replace with function body.

func _physics_process(delta: float) -> void:
	if is_ready:
		if _is_remote_snowball():
			global_position = global_position.lerp(
				target_position, 1.0 - exp(-remote_interpolation_speed * delta))
			return
		
		var collision = move_and_collide(linear_velocity * delta)
		if collision:
			var new_direction = linear_velocity.bounce(collision.get_normal()).normalized()
			linear_velocity = new_direction * move_speed
	
		if GameManager.is_online_session():
			transform_sync_elapsed += delta
			if transform_sync_elapsed >= transform_sync_interval:
				transform_sync_elapsed = 0.0
				var error: Error = Server.rpc_id(
					1, "update_snow_position", room_x, room_y, snowball_index, global_position
				)
				if error != OK:
					push_error("Could not send snowball movement (error %d)" % error)

func _is_remote_snowball() -> bool:
	if not GameManager.is_online_session():
		return false
	return Server.current_room.get("host_id", -1) != multiplayer.get_unique_id()

func _on_snow_position_received(
	received_room_x: int, received_room_y: int, received_snowball_index: int, pos: Vector2) -> void:
	if received_room_x == room_x \
		and received_room_y == room_y \
		and received_snowball_index == snowball_index:
		target_position = pos
