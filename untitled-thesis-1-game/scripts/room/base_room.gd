extends Node2D
class_name Room

enum WeaponType {
	SPIKE,
	BOMB,
	BOMB_FOUR,
	LAZER,
	BOMB_PELLETS,
	BOMB_MOVE,
}

var id_x: int
var id_y: int

var is_executed: bool
var next_online_weapon_id: int = 0
var online_weapons: Dictionary = {}

var lazer_warn_time: float
var lazer_harm_time: float

var spike_warn_time: float
var spike_harm_time: float

var bomb_warn_time: float
var bomb_harm_time: float

var bomb_four_warn_time: float
var bomb_four_harm_time: float

var bomb_pellet_warn_time: float
var bomb_pellet_harm_time: float
var bomb_pellet_shoot_attempts: int

var bomb_move_warn_time: float

var snow_count: int

@onready var first_point: Marker2D = $WayPoints/FirstPoint
@onready var last_point: Marker2D = $WayPoints/LastPoint

@onready var doors: Node2D = $Doors
@onready var corridors: Node2D = $Corridors

@onready var start_area_collision: CollisionShape2D = $StartArea2D/CollisionShape2D
@onready var start_area: Area2D = $StartArea2D
@onready var nav_region: NavigationRegion2D = $NavigationRegion2D

@onready var room_particles: Node2D = $RoomParticles
@onready var text_check_player: Node2D = $TextCheckPlayer2D
@onready var text_check_player_label: Label = $TextCheckPlayer2D/TextCheckPlayerLabel

@onready var lazer_scene: PackedScene = preload("res://scenes/lazers/lazer_test.tscn")
@onready var lazer_timer: Timer = $LazerTimer

@onready var spike_scene: PackedScene = preload("res://scenes/spikes/big_spike.tscn")
@onready var spike_timer: Timer = $SpikeTimer
@onready var spike_way_points: Node2D = $SpikeWayPoints

@onready var bomb_scene: PackedScene = preload("res://scenes/bombs/bomb.tscn")
@onready var bomb_timer: Timer = $BombTimer
@onready var bomb_four_scene: PackedScene = preload("res://scenes/bombs/bomb_four.tscn")
@onready var bomb_four_timer: Timer = $BombFourTimer
@onready var bomb_pellet_scene: PackedScene = preload("res://scenes/bombs/bomb_pellets.tscn")
@onready var bomb_pellet_timer: Timer = $BombPelletTimer
@onready var bomb_move_scene: PackedScene = preload("res://scenes/bombs/bomb_move.tscn")
@onready var bomb_move_timer: Timer = $BombMoveTimer
@onready var bomb_way_points: Node2D = $BombWayPoints

@onready var snow_scene: PackedScene = preload("res://scenes/bombs/snow.tscn")

@onready var all_spikes: Node2D = $Spikes
@onready var all_bombs: Node2D = $Bombs
@onready var all_lazers: Node2D = $Lazers
@onready var all_snows: Node2D = $Snows

@onready var anim_player: AnimationPlayer = $RoomAnimationPlayer

@onready var door_close_audio: AudioStreamPlayer = $DoorCloseAudio

func _ready() -> void:
	if not start_area.area_exited.is_connected(_on_start_area_2d_area_exited):
		start_area.area_exited.connect(_on_start_area_2d_area_exited)
	Server.weapon_event_received.connect(_on_weapon_event_received)
	Server.weapon_transform_received.connect(_on_weapon_transform_received)
	GameManager.online_host_changed.connect(_on_online_host_changed)
	start_stage(false, true)
	if GameManager.is_online_session() and not GameManager.is_going:
		update_online_player_entry_count(0, Server.starting_players.size(), true)
	pass

func _exit_tree() -> void:
	if Server.weapon_event_received.is_connected(_on_weapon_event_received):
		Server.weapon_event_received.disconnect(_on_weapon_event_received)
	if Server.weapon_transform_received.is_connected(_on_weapon_transform_received):
		Server.weapon_transform_received.disconnect(_on_weapon_transform_received)
	if GameManager.online_host_changed.is_connected(_on_online_host_changed):
		GameManager.online_host_changed.disconnect(_on_online_host_changed)

func _on_online_host_changed(_previous_host_id: int, _new_host_id: int) -> void:
	if not GameManager.is_online_session() \
		or is_executed \
		or id_x != GameManager.current_id_x \
		or id_y != GameManager.current_id_y:
		return

	var highest_weapon_id: int = -1
	for weapon_id in online_weapons.keys():
		if typeof(weapon_id) == TYPE_INT:
			highest_weapon_id = maxi(highest_weapon_id, weapon_id)
	next_online_weapon_id = highest_weapon_id + 1

	if not _can_spawn_online_weapons():
		return

	if GameManager.is_lazer:
		lazer_timer.start()
	if GameManager.is_spike:
		spike_timer.start()
	if GameManager.is_bomb:
		bomb_timer.start()
	if GameManager.is_bomb_four:
		bomb_four_timer.start()
	if GameManager.is_bomb_pellet:
		bomb_pellet_timer.start()
	if GameManager.is_bomb_move:
		bomb_move_timer.start()

func init_detail(_id_x: int, _id_y: int, _is_executed: bool = false) -> void:
	id_x = _id_x
	id_y = _id_y
	position = ValueStorer.room_distance * Vector2(float(id_x), float(id_y))
	is_executed = _is_executed

func update_online_player_entry_count(
	entered_count: int, total_count: int, is_visible: bool) -> void:
	if id_x == 0 and id_y == 0:
		return

	text_check_player_label.text = "%d/%d" % [entered_count, total_count]
	text_check_player.visible = is_visible and not is_executed

func start_stage(is_toggled: bool, is_game_start: bool = false) -> void:
	doors.visible = is_toggled
	corridors.visible = !is_toggled
	if is_toggled:
		door_close_audio.play()
		nav_region.bake_navigation_polygon()
		GameManager.room_start.emit()
		if _can_spawn_online_weapons():
			if GameManager.is_lazer: lazer_timer.start()
			if GameManager.is_spike: spike_timer.start()
			if GameManager.is_bomb: bomb_timer.start()
			if GameManager.is_bomb_four: bomb_four_timer.start()
			if GameManager.is_bomb_pellet: bomb_pellet_timer.start()
			if GameManager.is_bomb_move: bomb_move_timer.start()
		if GameManager.is_icy: respawn_snow()
		doors.process_mode = Node.PROCESS_MODE_INHERIT
		
		if GameManager.level_type == GameManager.LevelType.LEVEL_NORMAL:
			RenderingServer.set_default_clear_color(Color(0.1, 0.1, 0.1, 1.0))
		elif GameManager.level_type == GameManager.LevelType.LEVEL_TERRAIN:
			RenderingServer.set_default_clear_color(Color(0.171, 0.1, 0.0, 1.0))
		elif GameManager.level_type == GameManager.LevelType.LEVEL_ICY:
			RenderingServer.set_default_clear_color(Color(0.0, 0.12, 0.178, 1.0))
	else:
		lazer_timer.stop()
		spike_timer.stop()
		bomb_timer.stop()
		bomb_four_timer.stop()
		bomb_pellet_timer.stop()
		bomb_move_timer.stop()
		
		for obj in all_bombs.get_children():
			if is_instance_valid(obj): obj.queue_free()
		for obj in all_spikes.get_children():
			if is_instance_valid(obj): obj.queue_free()
		for obj in all_lazers.get_children():
			if is_instance_valid(obj): obj.queue_free()
		for obj in all_snows.get_children():
			if is_instance_valid(obj): obj.queue_free()
			
		doors.process_mode = Node.PROCESS_MODE_DISABLED
		
		if GameManager.level_type == GameManager.LevelType.LEVEL_NORMAL:
			RenderingServer.set_default_clear_color(Color(0.3, 0.3, 0.3, 1.0))
		elif GameManager.level_type == GameManager.LevelType.LEVEL_TERRAIN:
			RenderingServer.set_default_clear_color(Color(0.29, 0.169, 0.0, 1.0))
		elif GameManager.level_type == GameManager.LevelType.LEVEL_ICY:
			RenderingServer.set_default_clear_color(Color(0.0, 0.196, 0.29, 1.0))
		
		if not is_game_start:
			anim_player.play("finished")
			for particle in room_particles.get_children():
				particle.emitting = true
			
			var used_room: Dictionary = {
				ValueStorer.used_room_x: id_x,
				ValueStorer.used_room_y: id_y
			}
			GameManager.used_rooms.append(used_room)
	start_area_collision.disabled = is_toggled
	
func _on_start_area_2d_area_entered(_area: Area2D) -> void:
	if _area.name != "StartArea2D" or not (_area.get_parent() is Player):
		return
	if is_executed or (id_x == 0 and id_y == 0):
		return

	if GameManager.is_online_session():
		var error: Error = Server.rpc_id(1, "request_enter_game_room", id_x, id_y)
		if error != OK:
			push_error("Could not send the room entry request (error %d)" % error)
		return

	GameManager.enter_room(id_x, id_y)
	pass # Replace with function body.

func _on_start_area_2d_area_exited(_area: Area2D) -> void:
	if _area.name != "StartArea2D" or not (_area.get_parent() is Player):
		return
	if not GameManager.is_online_session() or is_executed or (id_x == 0 and id_y == 0):
		return

	var error: Error = Server.rpc_id(1, "request_exit_game_room", id_x, id_y)
	if error != OK:
		push_error("Could not send the room exit request (error %d)" % error)

func is_valid_position(pos: Vector2, radius: float) -> bool:
	var space_state = get_world_2d().direct_space_state
	
	var query = PhysicsShapeQueryParameters2D.new()
	query.transform = Transform2D(0, pos)
	query.shape = CircleShape2D.new()
	query.shape.radius = radius
	query.collide_with_bodies = true
	
	var result = space_state.intersect_shape(query)
	if result.is_empty():
		return true
		
	return false

func _on_lazer_timer_timeout() -> void:
	if is_executed:
		return
	
	if not _can_spawn_online_weapons():
		return

	var spawn_position: Vector2
	if GameManager.is_online_session():
		var player_spawner: OnlinePlayerSpawner = get_tree().current_scene.find_child(
			"OnlinePlayers") as OnlinePlayerSpawner
		if not is_instance_valid(player_spawner):
			return
		var surviving_player_positions: Array[Vector2] = \
			player_spawner.get_surviving_player_positions()
		if surviving_player_positions.is_empty():
			return
		spawn_position = surviving_player_positions.pick_random()
	else:
		if not is_instance_valid(GameManager.player):
			return
		spawn_position = GameManager.player.global_position
	
	_spawn_weapon(
		WeaponType.LAZER,
		spawn_position,
		randf_range(0.0, TAU),
		lazer_warn_time,
		lazer_harm_time
	)
	pass # Replace with function body.

func _on_spike_timer_timeout() -> void:
	if is_executed:
		return
	
	if not _can_spawn_online_weapons():
		return

	if not is_instance_valid(GameManager.player):
		return
	
	var random_side: int = randi_range(0, 3)
	var node_side = spike_way_points.get_child(random_side)
	
	var side_first_point: Vector2 = node_side.get_child(0).position
	var side_last_point: Vector2 = node_side.get_child(1).position
	var confirmed_position: Vector2 = Vector2(
		randf_range(side_first_point.x, side_last_point.x),
		randf_range(side_first_point.y, side_last_point.y)
	)
	var confirmed_rotation: float = 90 * float(random_side)
	_spawn_weapon(
		WeaponType.SPIKE,
		to_global(confirmed_position),
		deg_to_rad(confirmed_rotation),
		spike_warn_time,
		spike_harm_time
	)
	pass # Replace with function body.

func _on_bomb_timer_timeout() -> void:
	respawn_bomb(WeaponType.BOMB)
	pass # Replace with function body.

func _on_bomb_four_timer_timeout() -> void:
	respawn_bomb(WeaponType.BOMB_FOUR)
	pass # Replace with function body.

func _on_bomb_pellet_timer_timeout() -> void:
	respawn_bomb(WeaponType.BOMB_PELLETS)
	pass # Replace with function body.

func _on_bomb_move_timer_timeout() -> void:
	respawn_bomb(WeaponType.BOMB_MOVE)
	pass # Replace with function body.

func respawn_bomb(weapon_type: WeaponType) -> void:
	if is_executed:
		return
	
	if not _can_spawn_online_weapons():
		return

	if not is_instance_valid(GameManager.player):
		return
	
	var begin_point: Vector2 = bomb_way_points.get_child(0).position
	var end_point: Vector2 = bomb_way_points.get_child(1).position
	var confirmed_position: Vector2 = Vector2(
		randf_range(begin_point.x, end_point.x),
		randf_range(begin_point.y, end_point.y)
	)
	while not is_valid_position(confirmed_position, ValueStorer.bomb_radius):
		confirmed_position = Vector2(
			randf_range(begin_point.x, end_point.x),
			randf_range(begin_point.y, end_point.y)
		)
	
	var warning_time: float = bomb_warn_time
	var harmful_time: float = bomb_harm_time
	var behavior_a: float = 0.0
	var behavior_b: float = 0.0
	var shoot_attempts: int = 0
	match weapon_type:
		WeaponType.BOMB_FOUR:
			warning_time = bomb_four_warn_time
			harmful_time = bomb_four_harm_time
			behavior_a = randf_range(30.0, 150.0)
		WeaponType.BOMB_PELLETS:
			warning_time = bomb_pellet_warn_time
			harmful_time = bomb_pellet_harm_time
			shoot_attempts = bomb_pellet_shoot_attempts
			behavior_a = randf_range(30.0, 150.0)
		WeaponType.BOMB_MOVE:
			warning_time = bomb_move_warn_time
			behavior_a = randf_range(0.0, 360.0)
			behavior_b = randf_range(1000.0, 2000.0)

	_spawn_weapon(
		weapon_type,
		to_global(confirmed_position),
		deg_to_rad(behavior_a) if weapon_type == WeaponType.BOMB_MOVE else 0.0,
		warning_time,
		harmful_time,
		behavior_a,
		behavior_b,
		shoot_attempts
	)
	pass

func _can_spawn_online_weapons() -> bool:
	return not GameManager.is_online_session() or GameManager.is_online_enemy_authority()

func _spawn_weapon(
	weapon_type: int,
	spawn_position: Vector2, spawn_rotation: float,
	warning_time: float, harmful_time: float,
	behavior_a: float = 0.0, behavior_b: float = 0.0,
	shoot_attempts: int = 0,
	weapon_id: int = -1) -> void:
	if GameManager.is_online_session() and weapon_id < 0:
		weapon_id = next_online_weapon_id
		next_online_weapon_id += 1
		_publish_weapon_event({
			"action": "spawn",
			"weapon_id": weapon_id,
			"weapon_type": weapon_type,
			"position": spawn_position,
			"rotation": spawn_rotation,
			"warning_time": warning_time,
			"harmful_time": harmful_time,
			"behavior_a": behavior_a,
			"behavior_b": behavior_b,
			"shoot_attempts": shoot_attempts,
		})
	elif weapon_id >= 0:
		next_online_weapon_id = maxi(next_online_weapon_id, weapon_id + 1)

	var hazard: Node2D = null
	match weapon_type:
		WeaponType.SPIKE:
			var new_spike: BigSpike = spike_scene.instantiate()
			new_spike.ready_timer = warning_time
			new_spike.spawn_timer = harmful_time
			new_spike.online_weapon_id = weapon_id
			hazard = new_spike
		WeaponType.BOMB:
			hazard = bomb_scene.instantiate()
		WeaponType.BOMB_FOUR:
			var new_bomb_four: BombFour = bomb_four_scene.instantiate()
			new_bomb_four.rotate_rate = behavior_a
			hazard = new_bomb_four
		WeaponType.BOMB_PELLETS:
			var new_bomb_pellets: BombPellets = bomb_pellet_scene.instantiate()
			new_bomb_pellets.shoot_attempts = shoot_attempts
			new_bomb_pellets.rotate_rate = behavior_a
			hazard = new_bomb_pellets
		WeaponType.BOMB_MOVE:
			var new_bomb_move: BombMove = bomb_move_scene.instantiate()
			new_bomb_move.rotate_value = behavior_a
			new_bomb_move.force_value = behavior_b
			hazard = new_bomb_move
		WeaponType.LAZER:
			var new_lazer: BaseLazer = lazer_scene.instantiate()
			new_lazer.warning_timer_value = warning_time
			new_lazer.finish_timer_value = harmful_time
			new_lazer.online_weapon_id = weapon_id
			hazard = new_lazer
		_:
			push_error("Cannot spawn an unknown online weapon type")
			return

	hazard.position = to_local(spawn_position)
	hazard.rotation = spawn_rotation
	if hazard is Bomb:
		var bomb: Bomb = hazard
		bomb.online_weapon_id = weapon_id
		var warning_timer: Timer = bomb.get_node("WarningTimer")
		warning_timer.wait_time = warning_time
		var harmful_timer: Timer = bomb.get_node_or_null("HarmfulTimer")
		if harmful_timer != null:
			harmful_timer.wait_time = harmful_time
		if bomb is BombPellets and shoot_attempts > 0:
			var shoot_timer: Timer = bomb.get_node("ShootTimer")
			shoot_timer.wait_time = harmful_time / float(shoot_attempts)

	var parent_name: String
	match weapon_type:
		WeaponType.SPIKE:
			parent_name = ValueStorer.spikes_node
		WeaponType.LAZER:
			parent_name = ValueStorer.lazers_node
		_:
			parent_name = ValueStorer.bombs_node
	var parent: Node = find_child(parent_name)
	if parent == null:
		push_error("Could not find the parent node for an online weapon")
		hazard.free()
		return
	parent.add_child(hazard)
	if weapon_id >= 0:
		online_weapons[weapon_id] = hazard
		hazard.tree_exiting.connect(_on_online_weapon_tree_exiting.bind(weapon_id))

func _on_online_weapon_tree_exiting(weapon_id: int) -> void:
	online_weapons.erase(weapon_id)

func _publish_weapon_event(event: Dictionary) -> void:
	var error: Error = Server.rpc_id(1, "request_weapon_event", id_x, id_y, event)
	if error != OK:
		push_error("Could not synchronize weapon event (error %d)" % error)

func publish_weapon_transform(
	weapon_id: int, weapon_position: Vector2, weapon_rotation: float) -> void:
	if weapon_id < 0 or not GameManager.is_online_session() \
		or not GameManager.is_online_enemy_authority():
		return
	var error: Error = Server.rpc_id(
		1, "update_weapon_transform", id_x, id_y, weapon_id,
		weapon_position, weapon_rotation
	)
	if error != OK:
		push_error("Could not synchronize moving weapon (error %d)" % error)

func publish_weapon_removal(
	weapon_id: int, exploded: bool, weapon_position: Vector2) -> void:
	if weapon_id < 0 or not GameManager.is_online_session() \
		or not GameManager.is_online_enemy_authority():
		return
	_publish_weapon_event({
		"action": "remove",
		"weapon_id": weapon_id,
		"exploded": exploded,
		"position": weapon_position,
	})

func publish_weapon_activation(weapon_id: int, weapon_type: int) -> void:
	if weapon_id < 0 or not GameManager.is_online_session() \
		or not GameManager.is_online_enemy_authority():
		return
	_publish_weapon_event({
		"action": "activate",
		"weapon_id": weapon_id,
		"weapon_type": weapon_type,
	})

func publish_lazer_geometry(
	weapon_id: int, point_a: Vector2, point_b: Vector2) -> void:
	if weapon_id < 0 or not GameManager.is_online_session() \
		or not GameManager.is_online_enemy_authority():
		return
	_publish_weapon_event({
		"action": "lazer_geometry",
		"weapon_id": weapon_id,
		"point_a": point_a,
		"point_b": point_b,
	})

func publish_weapon_projectile(
	weapon_id: int, projectile_position: Vector2,
	speed: float, angle: float, damage: float,
	texture_path: String,
	angular_velocity: float, color: Color) -> void:
	if weapon_id < 0 or not GameManager.is_online_session() \
		or not GameManager.is_online_enemy_authority():
		return
	_publish_weapon_event({
		"action": "projectile",
		"weapon_id": weapon_id,
		"position": projectile_position,
		"speed": speed,
		"angle": angle,
		"damage": damage,
		"texture_path": texture_path,
		"angular_velocity": angular_velocity,
		"color": color,
	})

func _on_weapon_event_received(
	room_x: int, room_y: int, event: Dictionary) -> void:
	if not GameManager.is_online_session() \
		or GameManager.is_online_enemy_authority() \
		or room_x != id_x or room_y != id_y:
		return

	match event.get("action"):
		"spawn":
			_spawn_weapon(
				int(event["weapon_type"]),
				event["position"],
				float(event["rotation"]),
				float(event["warning_time"]),
				float(event["harmful_time"]),
				float(event["behavior_a"]),
				float(event["behavior_b"]),
				int(event["shoot_attempts"]),
				int(event["weapon_id"])
			)
		"remove":
			var weapon_id: int = int(event["weapon_id"])
			var weapon: Node2D = online_weapons.get(weapon_id)
			if is_instance_valid(weapon):
				weapon.global_position = event["position"]
				if bool(event["exploded"]) and weapon is BombMove:
					weapon.show_glow()
				weapon.queue_free()
			online_weapons.erase(weapon_id)
		"activate":
			var weapon: Node2D = online_weapons.get(int(event["weapon_id"]))
			if weapon is BigSpike:
				weapon.receive_network_activation()
			elif weapon is BaseLazer:
				weapon.receive_network_activation()
		"lazer_geometry":
			var lazer: BaseLazer = online_weapons.get(int(event["weapon_id"]))
			if is_instance_valid(lazer):
				lazer.apply_network_geometry(event["point_a"], event["point_b"])
		"projectile":
			_spawn_remote_weapon_projectile(event)

func _on_weapon_transform_received(
	room_x: int, room_y: int, weapon_id: int, weapon_position: Vector2, weapon_rotation: float) -> void:
	if room_x != id_x or room_y != id_y:
		return
	var weapon: Node2D = online_weapons.get(weapon_id)
	if is_instance_valid(weapon) and weapon is BombMove:
		weapon.receive_network_transform(weapon_position, weapon_rotation)

func _spawn_remote_weapon_projectile(event: Dictionary) -> void:
	var texture_path: String = event["texture_path"]
	var bullet_texture: Texture2D = load(texture_path) as Texture2D
	if bullet_texture == null:
		push_error("Received invalid weapon projectile texture: " + texture_path)
		return
	var parent: Node = get_tree().current_scene.find_child(ValueStorer.bullets_node)
	if parent == null:
		push_error("Bullets node not found for a remote weapon projectile")
		return
	var bullet: BaseBullet = ObjectPoolManager.get_bullet_from_enemy_pool()
	if bullet == null or not is_instance_valid(bullet):
		push_error("Could not allocate a remote weapon projectile")
		return
	bullet.global_position = event["position"]
	bullet.texture = bullet_texture
	bullet.speed = float(event["speed"])
	bullet.angle = float(event["angle"])
	bullet.damage = float(event["damage"])
	bullet.reenable_bullet()
	bullet.angular_velocity = float(event["angular_velocity"])
	bullet.modulate = event["color"]
	bullet.reparent(parent)

func _get_snow_spawn_position(
	begin_point: Vector2, end_point: Vector2, snow_rng: RandomNumberGenerator
) -> Vector2:
	if snow_rng == null:
		return Vector2(
			randf_range(begin_point.x, end_point.x),
			randf_range(begin_point.y, end_point.y)
		)
	return Vector2(
		snow_rng.randf_range(begin_point.x, end_point.x),
		snow_rng.randf_range(begin_point.y, end_point.y)
	)

func respawn_snow() -> void:
	if is_executed:
		return
	
	if not is_instance_valid(GameManager.player):
		return
	
	for i in snow_count:
		var snow_rng: RandomNumberGenerator
		if GameManager.is_online_session() and GameManager.active_room_generation_seed >= 0:
			snow_rng = RandomNumberGenerator.new()
			snow_rng.seed = GameManager.active_room_generation_seed \
				+ id_x * 73856093 + id_y * 19349663 + i * 83492791

		var begin_point: Vector2 = bomb_way_points.get_child(0).position
		var end_point: Vector2 = bomb_way_points.get_child(1).position
		var confirmed_position: Vector2 = _get_snow_spawn_position(
			begin_point, end_point, snow_rng
		)
		while not is_valid_position(confirmed_position, ValueStorer.bomb_radius):
			confirmed_position = _get_snow_spawn_position(
				begin_point, end_point, snow_rng
			)
		
		var new_snow = snow_scene.instantiate()
		var parent = find_child(ValueStorer.snows_node)
		new_snow.room_x = id_x
		new_snow.room_y = id_y
		new_snow.snowball_index = i
		new_snow.position = confirmed_position
		parent.add_child(new_snow)
	pass
