extends Node2D
class_name Room

var id_x: int
var id_y: int

var is_executed: bool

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
	start_stage(false, true)
	if GameManager.is_online_session() and not GameManager.is_going:
		update_online_player_entry_count(0, Server.starting_players.size(), true)
	pass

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
	
	if not is_instance_valid(GameManager.player):
		return
	
	var new_lazer: BaseLazer = lazer_scene.instantiate()
	var parent = self.find_child(ValueStorer.lazers_node)
	parent.add_child(new_lazer)
	new_lazer.warning_timer_value = lazer_warn_time
	new_lazer.finish_timer_value = lazer_harm_time
	new_lazer.global_position = GameManager.player.global_position
	new_lazer.rotation = randf_range(0, 360)
	pass # Replace with function body.

func _on_spike_timer_timeout() -> void:
	if is_executed:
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
	
	var new_spike: BigSpike = spike_scene.instantiate()
	var parent = find_child(ValueStorer.spikes_node)
	parent.add_child(new_spike)
	new_spike.ready_timer = spike_warn_time
	new_spike.spawn_timer = spike_harm_time
	new_spike.position = confirmed_position
	new_spike.rotation = deg_to_rad(confirmed_rotation)
	pass # Replace with function body.

func _on_bomb_timer_timeout() -> void:
	respawn_bomb(bomb_scene)
	pass # Replace with function body.

func _on_bomb_four_timer_timeout() -> void:
	respawn_bomb(bomb_four_scene)
	pass # Replace with function body.

func _on_bomb_pellet_timer_timeout() -> void:
	respawn_bomb(bomb_pellet_scene)
	pass # Replace with function body.

func _on_bomb_move_timer_timeout() -> void:
	respawn_bomb(bomb_move_scene)
	pass # Replace with function body.

func respawn_bomb(scene: PackedScene) -> void:
	if is_executed:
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
	
	var new_bomb = scene.instantiate()
	var parent = find_child(ValueStorer.bombs_node)
	parent.add_child(new_bomb)
	if new_bomb is BombFour:
		new_bomb.warning_timer.wait_time = bomb_four_warn_time
		new_bomb.harmful_timer.wait_time = bomb_four_harm_time
	elif new_bomb is BombPellets:
		new_bomb.shoot_attempts = bomb_pellet_shoot_attempts
		new_bomb.warning_timer.wait_time = bomb_pellet_warn_time
		new_bomb.harmful_timer.wait_time = bomb_pellet_harm_time
		new_bomb.shoot_timer.wait_time = bomb_pellet_harm_time / float(bomb_pellet_shoot_attempts)
	elif new_bomb is BombMove:
		new_bomb.warning_timer.wait_time = bomb_move_warn_time
	else:
		new_bomb.warning_timer.wait_time = bomb_warn_time
		new_bomb.harmful_timer.wait_time = bomb_harm_time
	new_bomb.position = confirmed_position
	pass

func respawn_snow() -> void:
	if is_executed:
		return
	
	if not is_instance_valid(GameManager.player):
		return
	
	for i in snow_count:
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
		
		var new_snow = snow_scene.instantiate()
		var parent = find_child(ValueStorer.snows_node)
		new_snow.room_x = id_x
		new_snow.room_y = id_y
		new_snow.snowball_index = i
		new_snow.position = confirmed_position
		parent.add_child(new_snow)
	pass
