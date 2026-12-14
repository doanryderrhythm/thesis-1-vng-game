extends Node

enum LevelType
{
	LEVEL_NORMAL,
	LEVEL_TERRAIN,
	LEVEL_ICY,
}

enum CollectibleType
{
	NONE,
	DASH_LENGTH,
	WALK_SPEED,
	SHOOT_SPEED,
	HEALTH,
}

var font_index: int = 0

var level_type: LevelType

var current_id_x: int = 0
var current_id_y: int = 0

var player: Player
var player_name = ""
var is_login: bool = false

var total_score: int = 0
var survival_time: float = 0.0
var total_destroyed_enemies: int = 0
var total_successful_phases: int = 0

var current_level: int = 0
var current_actual_level: int = 0
var current_phase: int = 0
var max_phase: int = 0

var enemies_num: int
var current_enemies_num: int

var is_lazer: bool
var is_spike: bool
var is_bomb: bool
var is_bomb_four: bool
var is_bomb_pellet: bool
var is_bomb_move: bool

var is_icy: bool

var enemy_particles: PackedScene = preload("res://effects/base_enemy_spawn.tscn")
var enemy_scenes: Array[PackedScene] = []
var room_scenes: Array[PackedScene] = []

var base_room: PackedScene
var rooms: Array[Room] = []
var used_rooms: Array[Dictionary] = []
var active_room_generation_seed: int = -1
var room_completion_pending: bool = false
var next_online_enemy_id: int = 0
var online_enemies: Dictionary = {}
var defeated_online_enemy_ids: Dictionary = {}
var next_online_collectible_id: int = 0
var online_collectibles: Dictionary = {}
var collected_online_collectible_ids: Dictionary = {}

# STATS
var is_going: bool = false
var stage_stats: Array[StageStats]
var in_level_coins: int = 0

var is_gameplay: bool = false
var is_locked: bool = false

signal health_change
signal dash_change
signal state_lose_change
signal score_change
signal phase_change(is_ongoing: bool)
signal start_level
signal end_level
signal room_start
signal delete_bullets
signal coin_change
signal stats_change
signal online_host_changed(previous_host_id: int, new_host_id: int)

func _ready() -> void:
	Server.enemy_spawn_received.connect(_on_online_enemy_spawn_received)
	Server.enemy_transform_received.connect(_on_online_enemy_transform_received)
	Server.enemy_killed_received.connect(_on_online_enemy_killed_received)
	Server.team_score_received.connect(_on_online_team_score_received)
	Server.enemy_health_received.connect(_on_online_enemy_health_received)
	Server.enemy_damage_request_received.connect(_on_online_enemy_damage_requested)
	Server.collectible_spawn_received.connect(_on_online_collectible_spawn_received)
	Server.collectible_pickup_received.connect(_on_online_collectible_pickup_received)
	online_host_changed.connect(_on_online_host_changed)

func reset() -> void:
	is_gameplay = true
	is_going = false
	is_locked = false
	in_level_coins = 0
	room_completion_pending = false
	next_online_enemy_id = 0
	online_enemies.clear()
	defeated_online_enemy_ids.clear()
	next_online_collectible_id = 0
	online_collectibles.clear()
	collected_online_collectible_ids.clear()
	active_room_generation_seed = Server.starting_room_seed
	Server.starting_room_seed = -1
	
	current_id_x = 0
	current_id_y = 0
	
	total_score = 0
	survival_time = 0.0
	total_destroyed_enemies = 0
	total_successful_phases = 0

	current_level = 0
	current_actual_level = 0
	current_phase = 0
	max_phase = 0

	enemy_particles = preload("res://effects/base_enemy_spawn.tscn")
	enemy_scenes = []
	room_scenes = []

	if level_type == LevelType.LEVEL_NORMAL:
		base_room = preload("res://scenes/rooms/base_room.tscn")
	elif level_type == LevelType.LEVEL_TERRAIN:
		base_room = preload("res://scenes/rooms/base_terrain_room.tscn")
	elif level_type == LevelType.LEVEL_ICY:
		base_room = preload("res://scenes/rooms/base_icy_room.tscn")
	rooms = []
	used_rooms.clear()
	
	set_up_stage_stats()
	set_up_rooms()
	set_up_enemies()
	
	create_room(0, 0)
	create_available_rooms(current_id_x, current_id_y)
	used_rooms.append({
		ValueStorer.used_room_x: 0,
		ValueStorer.used_room_y: 0
		})
	
	health_change.emit()
	dash_change.emit()
	score_change.emit()

func is_online_session() -> bool:
	return Server.is_authenticated and not Server.current_room.is_empty()

func is_online_enemy_authority() -> bool:
	if not is_online_session():
		return true
	return Server.current_room.get("host_id", -1) == multiplayer.get_unique_id()

func _on_online_host_changed(_previous_host_id: int, _new_host_id: int) -> void:
	if not is_online_session():
		return

	var highest_enemy_id: int = -1
	for enemy_id in online_enemies.keys():
		if typeof(enemy_id) == TYPE_INT:
			highest_enemy_id = maxi(highest_enemy_id, enemy_id)
	for enemy_id in defeated_online_enemy_ids.keys():
		if typeof(enemy_id) == TYPE_INT:
			highest_enemy_id = maxi(highest_enemy_id, enemy_id)
	next_online_enemy_id = highest_enemy_id + 1

	var highest_collectible_id: int = -1
	for collectible_id in online_collectibles.keys():
		if typeof(collectible_id) == TYPE_INT:
			highest_collectible_id = maxi(highest_collectible_id, collectible_id)
	for collectible_id in collected_online_collectible_ids.keys():
		if typeof(collectible_id) == TYPE_INT:
			highest_collectible_id = maxi(highest_collectible_id, collectible_id)
	next_online_collectible_id = highest_collectible_id + 1

func _process(delta: float) -> void:
	if is_going:
		survival_time += delta
		EventBus.survival_time_added.emit(delta)

func set_up_rooms() -> void:
	var listener: RoomsListener
	if level_type == LevelType.LEVEL_NORMAL:
		listener = load("res://resources/rooms/room_normal_listener.tres")
	elif level_type == LevelType.LEVEL_TERRAIN:
		listener = load("res://resources/rooms/room_terrain_listener.tres")
	elif level_type == LevelType.LEVEL_ICY:
		listener = load("res://resources/rooms/room_icy_listener.tres")
	room_scenes = listener.rooms
	
func set_up_stage_stats() -> void:
	var listener: StageStatsListener
	if level_type == LevelType.LEVEL_NORMAL:
		listener = load("res://resources/stages/normal_stage_stats_listener.tres")
	elif level_type == LevelType.LEVEL_TERRAIN:
		listener = load("res://resources/stages/terrain_stage_stats_listener.tres")
	elif level_type == LevelType.LEVEL_ICY:
		listener = load("res://resources/stages/icy_stage_stats_listener.tres")
	stage_stats = listener.stages

func set_up_enemies() -> void:
	var listener: EnemiesListener = load("res://resources/enemies/enemies_listener.tres")
	enemy_scenes = listener.enemies

func add_score(num: int) -> void:
	if is_online_session():
		var error: Error = Server.rpc_id(1, "request_team_score_change", num)
		if error != OK:
			push_error("Could not send team score change (error %d)" % error)
		return

	total_score += num
	score_change.emit()

func _on_online_team_score_received(score: int) -> void:
	if not is_online_session():
		return
	total_score = score
	score_change.emit()
	
func add_coin(num: int) -> void:
	in_level_coins += num
	coin_change.emit()

func request_online_collectible_pickup(collectible: BaseCollectible) -> bool:
	if not is_online_session() or collectible.online_collectible_id < 0:
		return false

	var error: Error = Server.rpc_id(
		1,
		"request_collectible_pickup",
		current_id_x, current_id_y,
		collectible.online_collectible_id
	)
	if error != OK:
		push_error("Could not request collectible pickup (error %d)" % error)
		return false
	return true

func spawn_online_collectible(reward: PackedScene, spawn_position: Vector2) -> void:
	if not is_online_session() or not is_online_enemy_authority():
		return

	var parent = get_tree().current_scene.find_child(ValueStorer.rewards_node)
	if parent == null:
		push_error("Rewards node not found!")
		return

	var collectible: BaseCollectible = reward.instantiate() as BaseCollectible
	if collectible == null:
		push_error("Reward scene '%s' is not a BaseCollectible" % reward.resource_path)
		return

	var collectible_id: int = next_online_collectible_id
	next_online_collectible_id += 1
	collectible.online_collectible_id = collectible_id
	if collectible is Coin:
		collectible.online_initial_velocity = Vector2(
			randf_range(-700.0, 700.0),
			randf_range(-700.0, 700.0)
		)
	collectible.position = spawn_position
	online_collectibles[collectible_id] = collectible
	parent.call_deferred("add_child", collectible)

	var error: Error = Server.rpc_id(
		1,
		"request_collectible_spawn",
		current_id_x, current_id_y,
		collectible_id, reward.resource_path, spawn_position,
		collectible.online_initial_velocity
	)
	if error != OK:
		push_error("Could not send collectible spawn (error %d)" % error)

func _on_online_collectible_spawn_received(
	room_x: int, room_y: int, collectible_id: int, scene_path: String,
	position: Vector2, velocity: Vector2) -> void:
	if not is_online_session() \
		or current_id_x != room_x \
		or current_id_y != room_y \
		or collectible_id < 0 \
		or collected_online_collectible_ids.has(collectible_id):
		return
	var existing: BaseCollectible = online_collectibles.get(collectible_id)
	if is_instance_valid(existing):
		return
	if not scene_path.begins_with("res://scenes/collectibles/"):
		return
	var collectible_scene: PackedScene = load(scene_path) as PackedScene
	if collectible_scene == null:
		return

	var parent = get_tree().current_scene.find_child(ValueStorer.rewards_node)
	if parent == null:
		return
	var collectible: BaseCollectible = collectible_scene.instantiate() as BaseCollectible
	if collectible == null:
		return
	collectible.online_collectible_id = collectible_id
	collectible.online_initial_velocity = velocity
	parent.add_child(collectible)
	collectible.global_position = position
	online_collectibles[collectible_id] = collectible

func _on_online_collectible_pickup_received(
	room_x: int, room_y: int, collectible_id: int, player_id: int) -> void:
	if current_id_x != room_x or current_id_y != room_y:
		return
	collected_online_collectible_ids[collectible_id] = true
	var collectible: BaseCollectible = online_collectibles.get(collectible_id)
	online_collectibles.erase(collectible_id)
	if is_instance_valid(collectible):
		collectible.on_online_collected(player_id)

func start_stage() -> void:
	current_phase = stage_stats[current_level].phase_count
	max_phase = stage_stats[current_level].phase_count
	is_lazer = stage_stats[current_level].is_lazer
	is_spike = stage_stats[current_level].is_spike
	is_bomb = stage_stats[current_level].is_bomb
	is_bomb_four = stage_stats[current_level].is_bomb_four
	is_bomb_pellet = stage_stats[current_level].is_bomb_pellet
	is_bomb_move = stage_stats[current_level].is_bomb_move
	
	is_icy = stage_stats[current_level].is_icy
	
	is_going = true
	start_level.emit()
	phase_change.emit(true)
	
	MusicManager.toggle_filter_effect(false)
	pass

func spawn_enemies(first_point: Vector2, last_point: Vector2) -> void:
	if is_online_session() and not is_online_enemy_authority():
		return

	var parent = get_tree().current_scene.find_child(ValueStorer.enemy_particles_node)
	if parent == null:
		push_error("Enemy particles node not found!")
		return
	
	enemies_num = randi_range(
		stage_stats[current_level].min_enemy, 
		stage_stats[current_level].max_enemy
		)
	current_enemies_num = 0
	
	for i in range(enemies_num):
		var rand_enemy = enemy_scenes[randi_range(0, enemy_scenes.size() - 1)]
		var confirmed_pos = Vector2(
			randf_range(first_point.x, last_point.x),
			randf_range(first_point.y, last_point.y))
			
		var current_room: Room = find_room(current_id_x, current_id_y)
		while !current_room.is_valid_position(confirmed_pos, ValueStorer.enemy_radius):
			confirmed_pos = Vector2(
			randf_range(first_point.x, last_point.x),
			randf_range(first_point.y, last_point.y))
		
		var particles: EnemySpawnEffects = enemy_particles.instantiate()
		particles.enemy_scene = rand_enemy
		particles.first_point = first_point
		particles.last_point = last_point
		particles.position = confirmed_pos
		particles.is_moving = randf() > 0.5
		particles.movement_assigned = true
		if is_online_session():
			particles.online_enemy_id = next_online_enemy_id
			next_online_enemy_id += 1
			var template: BaseEnemy = rand_enemy.instantiate() as BaseEnemy
			var enemy_health: float = template.enemy_stats.health if template != null else 100.0
			template.free()
			var error: Error = Server.rpc_id(
				1,
				"request_enemy_spawn",
				current_id_x,
				current_id_y,
				particles.online_enemy_id,
				rand_enemy.resource_path,
				confirmed_pos,
				particles.is_moving,
				enemy_health
			)
			if error != OK:
				push_error("Could not send enemy spawn (error %d)" % error)
		
		parent.call_deferred("add_child", particles)

func spawn_online_enemy(
	id_x: int, id_y: int,
	enemy_id: int, scene_path: String, spawn_position: Vector2,
	is_moving: bool, network_health: float = -1.0) -> void:
	if not is_online_session() \
		or is_online_enemy_authority() \
		or current_id_x != id_x \
		or current_id_y != id_y \
		or defeated_online_enemy_ids.has(enemy_id) \
		or online_enemies.has(enemy_id):
		return

	if not scene_path.begins_with("res://scenes/enemies/"):
		push_error("Received invalid online enemy scene path: " + scene_path)
		return
	var enemy_scene: PackedScene = load(scene_path) as PackedScene
	if enemy_scene == null:
		push_error("Received invalid online enemy scene: " + scene_path)
		return

	var parent = get_tree().current_scene.find_child(ValueStorer.enemy_particles_node)
	if parent == null:
		push_error("Enemy particles node not found!")
		return

	var particles: EnemySpawnEffects = enemy_particles.instantiate()
	particles.enemy_scene = enemy_scene
	particles.position = spawn_position
	particles.is_moving = is_moving
	particles.movement_assigned = true
	particles.online_enemy_id = enemy_id
	particles.network_health = network_health
	parent.add_child(particles)

func register_online_enemy(enemy_id: int, enemy: BaseEnemy) -> void:
	if enemy_id >= 0:
		online_enemies[enemy_id] = enemy

func unregister_online_enemy(enemy_id: int, enemy: BaseEnemy) -> void:
	if online_enemies.get(enemy_id) == enemy:
		online_enemies.erase(enemy_id)

func mark_online_enemy_killed(enemy_id: int) -> void:
	defeated_online_enemy_ids[enemy_id] = true
	_remove_online_enemy_spawn_effects(enemy_id)

func remove_online_enemy(enemy_id: int) -> void:
	if defeated_online_enemy_ids.has(enemy_id):
		return
	defeated_online_enemy_ids[enemy_id] = true

	var parent = get_tree().current_scene.find_child(ValueStorer.enemy_particles_node)
	var has_pending_spawn: bool = false
	if parent != null:
		for spawn_effect in parent.get_children():
			if spawn_effect is EnemySpawnEffects and spawn_effect.online_enemy_id == enemy_id:
				has_pending_spawn = true
				spawn_effect.queue_free()

	var enemy: BaseEnemy = online_enemies.get(enemy_id)
	if is_instance_valid(enemy):
		online_enemies.erase(enemy_id)
		if not enemy.is_dead:
			enemy.is_dead = true
			enemy.spawn_killed_particles()
			enemy.call_deferred("emit_dead_signal")
		enemy.queue_free()
	elif has_pending_spawn:
		current_enemies_num += 1
		deduct_enemies()

func _remove_online_enemy_spawn_effects(enemy_id: int) -> void:
	var parent = get_tree().current_scene.find_child(ValueStorer.enemy_particles_node)
	if parent == null:
		return
	for spawn_effect in parent.get_children():
		if spawn_effect is EnemySpawnEffects and spawn_effect.online_enemy_id == enemy_id:
			spawn_effect.queue_free()

func apply_online_enemy_transform(enemy_id: int, enemy_position: Vector2, enemy_rotation: float) -> void:
	var enemy: BaseEnemy = online_enemies.get(enemy_id)
	if is_instance_valid(enemy):
		enemy.receive_network_transform(enemy_position, enemy_rotation)

func apply_online_enemy_health(enemy_id: int, enemy_health: float) -> void:
	var enemy: BaseEnemy = online_enemies.get(enemy_id)
	if is_instance_valid(enemy):
		enemy.receive_network_health(enemy_health)

func _on_online_enemy_spawn_received(
	id_x: int, id_y: int, enemy_id: int, scene_path: String,
	spawn_position: Vector2, is_moving: bool, health: float) -> void:
	spawn_online_enemy(id_x, id_y, enemy_id, scene_path, spawn_position, is_moving, health)

func _on_online_enemy_transform_received(
	id_x: int,
	id_y: int,
	enemy_id: int,
	enemy_position: Vector2,
	enemy_rotation: float
) -> void:
	if current_id_x == id_x and current_id_y == id_y:
		apply_online_enemy_transform(enemy_id, enemy_position, enemy_rotation)

func _on_online_enemy_killed_received(id_x: int, id_y: int, enemy_id: int) -> void:
	if current_id_x == id_x and current_id_y == id_y:
		remove_online_enemy(enemy_id)

func _on_online_enemy_health_received(
	id_x: int, id_y: int, enemy_id: int, health: float) -> void:
	if current_id_x == id_x and current_id_y == id_y:
		apply_online_enemy_health(enemy_id, health)

func _on_online_enemy_damage_requested(
	id_x: int, id_y: int, enemy_id: int, damage: float) -> void:
	if not is_online_enemy_authority() \
		or current_id_x != id_x \
		or current_id_y != id_y:
		return
	var enemy: BaseEnemy = online_enemies.get(enemy_id)
	if is_instance_valid(enemy):
		enemy.take_damage(damage)

func create_room(id_x: int, id_y: int) -> void:
	var parent = get_tree().current_scene.find_child(ValueStorer.rooms_node)
	if parent == null:
		push_error("Rooms node not found!")
		return
	
	var new_room: Room = null
	if id_x == 0 and id_y == 0:
		new_room = base_room.instantiate()
	else:
		var room_index: int
		if active_room_generation_seed >= 0:
			var room_rng := RandomNumberGenerator.new()
			room_rng.seed = active_room_generation_seed + id_x * 73856093 + id_y * 19349663
			room_index = room_rng.randi_range(0, room_scenes.size() - 1)
		else:
			room_index = randi_range(0, room_scenes.size() - 1)
		var random_room: PackedScene = room_scenes[room_index]
		new_room = random_room.instantiate()
	
	var is_used: bool = false
	for room in used_rooms:
		if room[ValueStorer.used_room_x] == id_x and room[ValueStorer.used_room_y] == id_y:
			is_used = true
			break
			
	new_room.init_detail(id_x, id_y, is_used)
	parent.add_child(new_room)
	if is_used:
		new_room.doors.visible = true
		new_room.doors.process_mode = Node.PROCESS_MODE_INHERIT
	rooms.append(new_room)

func create_available_rooms(id_x: int, id_y: int) -> void:
	var is_left_available: bool = true
	var is_right_available: bool = true
	var is_up_available: bool = true
	var is_down_available: bool = true
	
	rooms = rooms.filter(func(room):
		return is_instance_valid(room)
	)
	
	for room in rooms:
		if id_x == room.id_x and id_y == room.id_y:
			continue
		
		if id_x == room.id_x:
			if id_y - 1 == room.id_y:
				is_down_available = false
			elif id_y + 1 == room.id_y:
				is_up_available = false
		elif id_y == room.id_y:
			if id_x - 1 == room.id_x:
				is_left_available = false
			elif id_x + 1 == room.id_x:
				is_right_available = false
	
	if is_left_available:
		call_deferred("create_room", id_x - 1, id_y)
	if is_right_available:
		call_deferred("create_room", id_x + 1, id_y)
	if is_up_available:
		call_deferred("create_room", id_x, id_y + 1)
	if is_down_available:
		call_deferred("create_room", id_x, id_y - 1)

func deduct_enemies() -> void:
	if not is_going or room_completion_pending:
		return

	current_enemies_num -= 1
	total_destroyed_enemies += 1
	if current_enemies_num <= 0:
		current_phase -= 1
		total_successful_phases += 1
		EventBus.phase_finished_added.emit(1)
		if current_phase > 0:
			phase_change.emit(true)
			var current_room = find_room(current_id_x, current_id_y)
			spawn_enemies(
				current_room.first_point.global_position,
				current_room.last_point.global_position
				)
			return

		if is_online_session():
			if not is_online_enemy_authority():
				return
			room_completion_pending = true
			var error: Error = Server.rpc_id(
				1,
				"request_complete_game_room",
				current_id_x,
				current_id_y
			)
			if error != OK:
				room_completion_pending = false
				push_error("Could not send the room completion request (error %d)" % error)
			return

		_complete_current_room()

func enter_room(id_x: int, id_y: int) -> void:
	if is_going:
		return

	if is_online_session():
		set_online_room_entry_labels_visible(false)

	var room: Room = find_room(id_x, id_y)
	if room == null:
		push_error("Cannot enter missing room at (%d, %d)" % [id_x, id_y])
		return

	delete_room(id_x, id_y)
	current_id_x = id_x
	current_id_y = id_y
	room_completion_pending = false
	start_stage()
	confirm_stage(room)
	room.call_deferred("start_stage", true)
	spawn_enemies(room.first_point.global_position, room.last_point.global_position)

func update_online_room_entries(entries: Array[Dictionary], total_count: int) -> void:
	rooms = rooms.filter(func(room):
		return is_instance_valid(room)
	)

	for room in rooms:
		if room.id_x == 0 and room.id_y == 0:
			continue
		var room_entered_count: int = 0
		for entry in entries:
			if entry.get("id_x") == room.id_x and entry.get("id_y") == room.id_y:
				room_entered_count += 1
		room.update_online_player_entry_count(room_entered_count, total_count, true)

func set_online_room_entry_labels_visible(is_visible: bool) -> void:
	rooms = rooms.filter(func(room):
		return is_instance_valid(room)
	)

	for room in rooms:
		room.update_online_player_entry_count(
			0,
			Server.starting_players.size(),
			is_visible
		)

func reset_online_room_entry_labels() -> void:
	if not is_online_session():
		return
	set_online_room_entry_labels_visible(true)

func complete_online_room(id_x: int, id_y: int) -> void:
	if current_id_x != id_x or current_id_y != id_y:
		push_error("Received a room completion for a room that is not active")
		return
	_complete_current_room()

func _complete_current_room() -> void:
	var room: Room = find_room(current_id_x, current_id_y)
	if room == null:
		push_error("Cannot complete missing room at (%d, %d)" % [current_id_x, current_id_y])
		return

	room_completion_pending = false
	room.is_executed = true
	room.call_deferred("start_stage", false)
	is_going = false
	if is_online_session():
		destroy_everything(false)
		current_enemies_num = 0
	end_level.emit()
	if current_level < stage_stats.size() - 1:
		current_level += 1
	current_actual_level += 1
	EventBus.room_no_dash_added.emit(1)
	EventBus.room_no_shoot_added.emit(1)

	if is_instance_valid(player) and player.health >= 0 and player.health <= 10:
		EventBus.clutch.emit()
	phase_change.emit(false)
	delete_bullets.emit()
	if is_all_surroundings_locked(current_id_x, current_id_y):
		if is_instance_valid(player):
			EventBus.lock_yourself.emit()
			player.call_deferred("set_process_mode", Node.PROCESS_MODE_DISABLED)
			player.call_deferred("set_physics_process", false)
			is_locked = true
			state_lose_change.emit()
	create_available_rooms(current_id_x, current_id_y)
	reset_online_room_entry_labels()
	MusicManager.toggle_filter_effect(true)

func confirm_stage(room: Room) -> void:
	if is_lazer:
		room.lazer_timer.wait_time = stage_stats[current_level].lazer_spawn_rate
		room.lazer_warn_time = stage_stats[current_level].lazer_warn_time
		room.lazer_harm_time = stage_stats[current_level].lazer_stay_time
	if is_spike:
		room.spike_timer.wait_time = stage_stats[current_level].spike_spawn_rate
		room.spike_warn_time = stage_stats[current_level].spike_warn_time
		room.spike_harm_time = stage_stats[current_level].spike_stay_time
	if is_bomb:
		room.bomb_timer.wait_time = stage_stats[current_level].bomb_spawn_rate
		room.bomb_warn_time = stage_stats[current_level].bomb_warn_time
		room.bomb_harm_time = stage_stats[current_level].bomb_stay_time
	if is_bomb_four:
		room.bomb_four_timer.wait_time = stage_stats[current_level].bomb_four_spawn_rate
		room.bomb_four_warn_time = stage_stats[current_level].bomb_four_warn_time
		room.bomb_four_harm_time = stage_stats[current_level].bomb_four_stay_time
	if is_bomb_pellet:
		room.bomb_pellet_timer.wait_time = stage_stats[current_level].bomb_pellet_spawn_rate
		room.bomb_pellet_warn_time = stage_stats[current_level].bomb_pellet_warn_time
		room.bomb_pellet_harm_time = stage_stats[current_level].bomb_pellet_stay_time
		room.bomb_pellet_shoot_attempts = stage_stats[current_level].bomb_pellet_shoot_attempts
	if is_bomb_move:
		room.bomb_move_timer.wait_time = stage_stats[current_level].bomb_move_spawn_rate
		room.bomb_move_warn_time = stage_stats[current_level].bomb_move_warn_time
	if is_icy:
		room.snow_count = stage_stats[current_level].number_of_snowball
	
func is_all_surroundings_locked(_id_x: int, _id_y: int) -> bool:
	if find_used_room(_id_x - 1, _id_y) and \
		find_used_room(_id_x + 1, _id_y) and \
		find_used_room(_id_x, _id_y - 1) and \
		find_used_room(_id_x, _id_y + 1):
		return true
	return false

func find_room(_id_x: int, _id_y: int) -> Room:
	rooms = rooms.filter(func(room):
		return is_instance_valid(room)
	)
	
	for room in rooms:
		if room.id_x == _id_x and room.id_y == _id_y:
			return room
	return null

func find_used_room(_id_x: int, _id_y: int) -> bool:
	for room in used_rooms:
		if room[ValueStorer.used_room_x] == _id_x and \
		room[ValueStorer.used_room_y] == _id_y:
			return true
	return false

func delete_room(_id_x: int, _id_y: int) -> void:	
	rooms = rooms.filter(func(room):
		return is_instance_valid(room)
	)
	
	for room in rooms:
		if _id_x == room.id_x and _id_y == room.id_y:
			continue
		room.queue_free()
	
	rooms = rooms.filter(func(room):
		return is_instance_valid(room)
	)

func destroy_everything(clear_rewards: bool = true) -> void:
	var play_scene = get_tree().current_scene
	
	var enemies_node = play_scene.find_child(ValueStorer.enemies_node)
	var enemy_particles_node = play_scene.find_child(ValueStorer.enemy_particles_node)
	var rewards_node = play_scene.find_child(ValueStorer.rewards_node)
	var bullet_node = play_scene.find_child(ValueStorer.bullets_node)
	
	for obj in enemies_node.get_children():
		if is_instance_valid(obj): obj.queue_free()
	for obj in enemy_particles_node.get_children():
		if is_instance_valid(obj): obj.queue_free()
	if clear_rewards:
		for obj in rewards_node.get_children():
			if is_instance_valid(obj): obj.queue_free()
	for obj in bullet_node.get_children():
		if is_instance_valid(obj): obj.reset_bullet()
	
	var room: Room = find_room(current_id_x, current_id_y)
	if room != null and is_instance_valid(room):
		for obj in room.all_bombs.get_children():
			if is_instance_valid(obj): obj.queue_free()
		for obj in room.all_spikes.get_children():
			if is_instance_valid(obj): obj.queue_free()
		for obj in room.all_lazers.get_children():
			if is_instance_valid(obj): obj.queue_free()
		for obj in room.all_snows.get_children():
			if is_instance_valid(obj): obj.queue_free()
		room.spike_timer.stop()
		room.lazer_timer.stop()
		room.bomb_timer.stop()
		room.bomb_four_timer.stop()
		room.bomb_pellet_timer.stop()
		room.bomb_move_timer.stop()

func update_profile() -> void:
	var total_coins: int = ProfileManager.total_coins
	EventBus.coin_check.emit(total_coins)
