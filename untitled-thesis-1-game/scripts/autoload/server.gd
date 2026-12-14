extends Node

var network = ENetMultiplayerPeer.new()
var ip = "127.0.0.1"
var port = 1909

var token
var is_authenticated: bool = false
var next_profile_request_id: int = 0
var logout_in_progress: bool = false
var show_login_after_logout: bool = false
var current_room: Dictionary = {}
var starting_players: Array[Dictionary] = []
var starting_room_seed: int = -1

signal profile_received(request_id: int, success: bool, profile: Dictionary)
signal logged_out
signal room_list_changed(rooms: Array[Dictionary])
signal room_creation_completed(success: bool, message: String, room_info: Dictionary)
signal room_join_completed(success: bool, message: String, room_info: Dictionary)
signal room_leave_completed(success: bool, message: String)
signal room_update_completed(success: bool, message: String)
signal room_details_changed(room_info: Dictionary)
signal game_start_completed(success: bool, message: String)
signal retry_vote_completed(success: bool, message: String)
signal online_player_death_state_changed(inactive_player_id: int, all_players_dead: bool)
signal team_score_received(score: int)
signal remote_player_transform_received(player_id: int, position: Vector2, rotation: float)
signal remote_player_bullet_received(position: Vector2, speed: float, angle: float, damage: float, texture_path: String, angular_velocity: float)
signal enemy_bullet_received(room_x: int, room_y: int, position: Vector2, speed: float, angle: float, damage: float, texture_path: String, angular_velocity: float, bullet_color: Color)
signal snow_position_received(room_x: int, room_y: int, snowball_index: int, position: Vector2)
signal enemy_spawn_received(room_x: int, room_y: int, enemy_id: int, scene_path: String, position: Vector2, is_moving: bool, health: float)
signal enemy_transform_received(room_x: int, room_y: int, enemy_id: int, position: Vector2, rotation: float)
signal enemy_killed_received(room_x: int, room_y: int, enemy_id: int)
signal enemy_health_received(room_x: int, room_y: int, enemy_id: int, health: float)
signal enemy_damage_request_received(room_x: int, room_y: int, enemy_id: int, damage: float)
signal collectible_spawn_received(room_x: int, room_y: int, collectible_id: int, scene_path: String, position: Vector2, velocity: Vector2)
signal collectible_pickup_received(room_x: int, room_y: int, collectible_id: int, player_id: int)
signal weapon_event_received(room_x: int, room_y: int, event: Dictionary)
signal weapon_transform_received(room_x: int, room_y: int, weapon_id: int, position: Vector2, rotation: float)

func _ready():
	pass
	
func connect_to_server() -> void:
	is_authenticated = false
	network = ENetMultiplayerPeer.new()
	var response := network.create_client(ip, port)
	if response != OK:
		print("Player connection failed: ", response)
		return
		
	multiplayer.multiplayer_peer = network
	
	multiplayer.connected_to_server.connect(_on_connection_succeeded)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_connection_failed)
	
func _on_connection_succeeded() -> void:
	print("Connection succeeded")

func _on_connection_failed() -> void:
	print("Connection failed")
	is_authenticated = false

func logout() -> void:
	if logout_in_progress:
		return
	logout_in_progress = true

	SaveSystem.save_game()
	if is_authenticated:
		await get_tree().process_frame

	if multiplayer.connected_to_server.is_connected(_on_connection_succeeded):
		multiplayer.connected_to_server.disconnect(_on_connection_succeeded)
	if multiplayer.connection_failed.is_connected(_on_connection_failed):
		multiplayer.connection_failed.disconnect(_on_connection_failed)
	if multiplayer.server_disconnected.is_connected(_on_connection_failed):
		multiplayer.server_disconnected.disconnect(_on_connection_failed)
	multiplayer.multiplayer_peer = null
	network = ENetMultiplayerPeer.new()

	token = null
	is_authenticated = false
	current_room.clear()
	starting_players.clear()
	starting_room_seed = -1
	next_profile_request_id = 0
	GameManager.is_login = false
	GameManager.player_name = ""
	GameManager.font_index = 0
	ProfileManager.reset_profile()

	show_login_after_logout = true
	logout_in_progress = false
	logged_out.emit()

	var current_scene := get_tree().current_scene
	if current_scene == null or current_scene.scene_file_path != "res://scenes/main_scenes/main_menu.tscn":
		var error := get_tree().change_scene_to_file("res://scenes/main_scenes/main_menu.tscn")
		if error != OK:
			push_error("Could not return to the login screen (error %d)" % error)

@rpc("authority") func fetch_token() -> void:
	rpc_id(1, "return_token", token)

@rpc("any_peer") func return_token(_token) -> void:
	pass

@rpc("authority") func return_token_verification_results(result) -> void:
	if result == true:
		is_authenticated = true
		print("Successful token verification")
		await LoadSystem.load_game()
	else:
		is_authenticated = false
		print("Login failed, please try again")

func fetch_profile() -> int:
	next_profile_request_id += 1
	rpc_id(1, "request_profile", next_profile_request_id)
	return next_profile_request_id

func submit_profile(profile: Dictionary) -> void:
	if is_authenticated:
		rpc_id(1, "save_profile", profile)

@rpc("any_peer") func request_room_list() -> void:
	pass

@rpc("any_peer") func create_room(_room_name: String, _room_type: int, _max_players: int) -> void:
	pass

@rpc("any_peer") func join_room(_room_id: int) -> void:
	pass

@rpc("any_peer") func update_room(_room_name: String, _room_type: int) -> void:
	pass

@rpc("any_peer") func leave_room() -> void:
	pass

@rpc("any_peer") func request_retry_to_lobby() -> void:
	pass

@rpc("any_peer") func request_start_game() -> void:
	pass

@rpc("any_peer") func request_enter_game_room(_id_x: int, _id_y: int) -> void:
	pass

@rpc("any_peer") func request_exit_game_room(_id_x: int, _id_y: int) -> void:
	pass

@rpc("any_peer") func request_complete_game_room(_id_x: int, _id_y: int) -> void:
	pass

@rpc("any_peer") func request_enemy_spawn(
	_room_x: int, _room_y: int, _enemy_id: int, _scene_path: String, _position: Vector2, _is_moving: bool, _health: float) -> void:
	pass

@rpc("any_peer") func request_enemy_killed(_room_x: int, _room_y: int, _enemy_id: int) -> void:
	pass

@rpc("any_peer") func request_team_score_change(_score_delta: int) -> void:
	pass

@rpc("any_peer") func request_enemy_damaged(
	_room_x: int, _room_y: int, _enemy_id: int, _damage: float) -> void:
	pass

@rpc("any_peer") func request_enemy_health_update(
	_room_x: int, _room_y: int, _enemy_id: int, _health: float) -> void:
	pass

@rpc("any_peer") func request_collectible_spawn(
	_room_x: int, _room_y: int, _collectible_id: int, _scene_path: String,
	_position: Vector2, _velocity: Vector2) -> void:
	pass

@rpc("any_peer") func request_collectible_pickup(
	_room_x: int, _room_y: int, _collectible_id: int) -> void:
	pass

@rpc("any_peer", "call_remote", "unreliable_ordered") func update_enemy_transform(
	_room_x: int, _room_y: int, _enemy_id: int, _position: Vector2, _rotation: float) -> void:
	pass

@rpc("any_peer", "call_remote", "unreliable_ordered") func update_player_transform(
	_position: Vector2, _rotation: float) -> void:
	pass

@rpc("any_peer") func request_player_bullet(
	_position: Vector2, _speed: float, _angle: float, _damage: float, _texture_path: String, _angular_velocity: float) -> void:
	pass

@rpc("any_peer") func request_enemy_bullet(
	_room_x: int, _room_y: int, _position: Vector2, _speed: float, _angle: float, _damage: float,
	_texture_path: String, _angular_velocity: float, _bullet_color: Color) -> void:
	pass

@rpc("any_peer", "call_remote", "unreliable_ordered") func update_snow_position(
	_room_x: int, _room_y: int, _snowball_index: int, _position: Vector2) -> void:
	pass

@rpc("any_peer") func request_weapon_event(
	_room_x: int, _room_y: int, _event: Dictionary) -> void:
	pass

@rpc("any_peer", "call_remote", "unreliable_ordered") func update_weapon_transform(
	_room_x: int, _room_y: int, _weapon_id: int, _position: Vector2, _rotation: float) -> void:
	pass

@rpc("authority") func room_list_updated(rooms: Array[Dictionary]) -> void:
	room_list_changed.emit(rooms)

@rpc("authority") func room_creation_result(success: bool, message: String, room_info: Dictionary) -> void:
	room_creation_completed.emit(success, message, room_info)

@rpc("authority") func room_join_result(success: bool, message: String, room_info: Dictionary) -> void:
	room_join_completed.emit(success, message, room_info)

@rpc("authority") func room_leave_result(success: bool, message: String) -> void:
	room_leave_completed.emit(success, message)

@rpc("authority") func room_update_result(success: bool, message: String) -> void:
	room_update_completed.emit(success, message)

@rpc("authority") func room_details_updated(room_info: Dictionary) -> void:
	if room_info.get("room_id") == current_room.get("room_id"):
		var previous_host_id: Variant = current_room.get("host_id", -1)
		var new_host_id: Variant = room_info.get("host_id", -1)
		current_room = room_info
		room_details_changed.emit(room_info)
		if typeof(previous_host_id) == TYPE_INT \
			and typeof(new_host_id) == TYPE_INT \
			and previous_host_id != new_host_id:
			GameManager.online_host_changed.emit(previous_host_id, new_host_id)

@rpc("authority") func start_game_started(level_type: int, room_seed: int, players: Array[Dictionary]) -> void:
	var player_ids: Dictionary = {}
	var has_local_player := false
	for player_info in players:
		var player_id: Variant = player_info.get("player_id")
		var player_name: Variant = player_info.get("player_name")
		var player_code: Variant = player_info.get("player_code")
		if typeof(player_id) != TYPE_INT \
			or typeof(player_name) != TYPE_STRING \
			or typeof(player_code) != TYPE_STRING \
			or player_ids.has(player_id):
			push_error("Received invalid player details from the game server")
			return

		player_ids[player_id] = true
		has_local_player = has_local_player or player_id == multiplayer.get_unique_id()

	if players.is_empty() or not has_local_player:
		push_error("The game server returned an incomplete player list")
		return

	starting_players = players.duplicate(true)
	starting_room_seed = room_seed
	GameManager.level_type = level_type
	var error: Error = get_tree().change_scene_to_file("res://scenes/main_scenes/play_scene.tscn")
	if error != OK:
		push_error("Could not open the play scene (error %d)" % error)

@rpc("authority") func start_game_result(success: bool, message: String) -> void:
	game_start_completed.emit(success, message)

@rpc("authority") func retry_vote_result(success: bool, message: String) -> void:
	retry_vote_completed.emit(success, message)

@rpc("authority") func return_to_online_lobby() -> void:
	var current_scene := get_tree().current_scene
	if current_scene == null or current_scene.scene_file_path != "res://scenes/main_scenes/play_scene.tscn":
		push_error("Cannot return to the online lobby from the current scene")
		return

	GameManager.destroy_everything()
	starting_players.clear()
	starting_room_seed = -1
	get_tree().paused = false
	var error: Error = get_tree().change_scene_to_file(
		"res://scenes/main_scenes/online_lobby.tscn"
	)
	if error != OK:
		push_error("Could not return to the online lobby (error %d)" % error)

@rpc("authority") func game_room_entered(id_x: int, id_y: int) -> void:
	GameManager.enter_room(id_x, id_y)

@rpc("authority") func game_room_entries_updated(
	entries: Array[Dictionary], total_count: int) -> void:
	GameManager.update_online_room_entries(entries, total_count)

@rpc("authority") func game_room_completed(id_x: int, id_y: int) -> void:
	GameManager.complete_online_room(id_x, id_y)

@rpc("any_peer") func report_player_death() -> void:
	pass

@rpc("authority") func online_player_death_updated(
	inactive_player_id: int, all_players_dead: bool) -> void:
	for player_index in range(starting_players.size() - 1, -1, -1):
		var player_info: Dictionary = starting_players[player_index]
		if player_info.get("player_id") == inactive_player_id:
			starting_players.remove_at(player_index)
	online_player_death_state_changed.emit(inactive_player_id, all_players_dead)

@rpc("authority") func team_score_updated(score: int) -> void:
	team_score_received.emit(score)

@rpc("authority", "call_remote", "unreliable_ordered") func player_transform_updated(
	player_id: int, position: Vector2, rotation: float) -> void:
	remote_player_transform_received.emit(player_id, position, rotation)

@rpc("authority") func player_bullet_spawned(
	player_id: int, position: Vector2, speed: float, angle: float, damage: float, texture_path: String, angular_velocity: float) -> void:
	if player_id != multiplayer.get_unique_id():
		remote_player_bullet_received.emit(
			position, speed, angle, damage, texture_path, angular_velocity
		)

@rpc("authority") func enemy_bullet_spawned(
	room_x: int, room_y: int, position: Vector2, speed: float, angle: float, damage: float,
	texture_path: String, angular_velocity: float, bullet_color: Color) -> void:
	enemy_bullet_received.emit(
		room_x, room_y, position, speed, angle, damage, texture_path, angular_velocity, bullet_color
	)

@rpc("authority", "call_remote", "unreliable_ordered") func snow_position_updated(
	room_x: int, room_y: int, snowball_index: int, position: Vector2) -> void:
	snow_position_received.emit(room_x, room_y, snowball_index, position)

@rpc("authority") func weapon_event_relayed(
	room_x: int, room_y: int, event: Dictionary) -> void:
	weapon_event_received.emit(room_x, room_y, event)

@rpc("authority", "call_remote", "unreliable_ordered") func weapon_transform_updated(
	room_x: int, room_y: int, weapon_id: int, position: Vector2, rotation: float) -> void:
	weapon_transform_received.emit(room_x, room_y, weapon_id, position, rotation)

@rpc("authority") func enemy_spawned(
	room_x: int, room_y: int, enemy_id: int, scene_path: String, position: Vector2, is_moving: bool, health: float) -> void:
	enemy_spawn_received.emit(room_x, room_y, enemy_id, scene_path, position, is_moving, health)

@rpc("authority", "call_remote", "unreliable_ordered") func enemy_transform_updated(
	room_x: int, room_y: int, enemy_id: int, position: Vector2, rotation: float ) -> void:
	enemy_transform_received.emit(room_x, room_y, enemy_id, position, rotation)

@rpc("authority") func enemy_killed(room_x: int, room_y: int, enemy_id: int) -> void:
	enemy_killed_received.emit(room_x, room_y, enemy_id)

@rpc("authority") func enemy_health_updated(
	room_x: int, room_y: int, enemy_id: int, health: float) -> void:
	enemy_health_received.emit(room_x, room_y, enemy_id, health)

@rpc("authority") func collectible_spawned(
	room_x: int, room_y: int, collectible_id: int, scene_path: String,
	position: Vector2, velocity: Vector2) -> void:
	collectible_spawn_received.emit(
		room_x, room_y, collectible_id, scene_path, position, velocity
	)

@rpc("authority") func collectible_picked_up(
	room_x: int, room_y: int, collectible_id: int, player_id: int) -> void:
	collectible_pickup_received.emit(room_x, room_y, collectible_id, player_id)

@rpc("authority") func enemy_damage_requested(
	room_x: int, room_y: int, enemy_id: int, damage: float) -> void:
	enemy_damage_request_received.emit(room_x, room_y, enemy_id, damage)

@rpc("any_peer") func request_profile(_request_id: int) -> void:
	pass

@rpc("any_peer") func save_profile(_profile: Dictionary) -> void:
	pass

@rpc("authority") func profile_response(request_id: int, success: bool, profile: Dictionary) -> void:
	profile_received.emit(request_id, success, profile)

@rpc("authority") func profile_save_result(success: bool, message: String) -> void:
	if not success:
		push_error("Profile save failed: " + message)
