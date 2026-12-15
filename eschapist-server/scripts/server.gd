extends Node

var network = ENetMultiplayerPeer.new()
var port = 1909
var max_players = 100

const TOKEN_LIFETIME_SECONDS: int = 24 * 60 * 60
const PROFILE_DATABASE_PATH: String = "user://account_profiles.json"
const ONLINE_COLLECTIBLE_SCENE_PATHS := [
	"res://scenes/collectibles/coin.tscn",
	"res://scenes/collectibles/heal_collectible.tscn",
	"res://scenes/collectibles/shoot_collectible.tscn",
	"res://scenes/collectibles/dash_collectible.tscn",
	"res://scenes/collectibles/damage_collectible.tscn",
	"res://scenes/collectibles/speed_collectible.tscn"
]

var expected_tokens: Dictionary = {}
var authenticated_accounts: Dictionary = {}
var account_profiles: Dictionary = {}
var rooms: Dictionary = {}
var last_player_transform_update_usec: Dictionary = {}
var last_enemy_transform_update_usec: Dictionary = {}
var last_weapon_transform_update_usec: Dictionary = {}
var next_room_id: int = 1
var profile_database_ready: bool = false
@onready var player_verification_process = $PlayerVerification

const PLAYER_TRANSFORM_UPDATE_INTERVAL_USEC: int = 30000
const ENEMY_TRANSFORM_UPDATE_INTERVAL_USEC: int = 50000

func _ready():
	_load_profile_database()
	start_server()

func start_server() -> void:
	var response := network.create_server(port, max_players)
	
	if response != OK:
		print("Failed to start server: ", response)
		return
	
	print("Server started")
	
	multiplayer.multiplayer_peer = network
	multiplayer.peer_connected.connect(_peer_connected)
	multiplayer.peer_disconnected.connect(_peer_disconnected)
	
	print("Server started on port " + str(port))
	
func _peer_connected(player_id) -> void:
	print("User " + str(player_id) + " connected")
	player_verification_process.start(player_id)
	
func _peer_disconnected(player_id) -> void:
	print("User " + str(player_id) + " disconnected")
	player_verification_process.cancel(player_id)
	authenticated_accounts.erase(player_id)
	last_player_transform_update_usec.erase(player_id)
	for update_key in last_weapon_transform_update_usec.keys():
		if update_key.begins_with("%d:" % player_id):
			last_weapon_transform_update_usec.erase(update_key)
	if _remove_player_from_room(player_id):
		_broadcast_room_list()

func _on_token_expiration_timeout() -> void:
	var current_time = Time.get_unix_time_from_system()
	var token_time
	for token in expected_tokens.keys():
		var token_timestamp = token.substr(64)
		if not token_timestamp.is_valid_int():
			expected_tokens.erase(token)
			continue
		token_time = token_timestamp.to_int()
		if token_time > current_time or is_token_expired(token_time, current_time):
			expected_tokens.erase(token)
	print("Expected Tokens: ")
	print(expected_tokens.keys())

func is_token_expired(token_timestamp: int, current_time: int) -> bool:
	return current_time - token_timestamp >= TOKEN_LIFETIME_SECONDS

func request_token(player_id) -> void:
	rpc_id(player_id, "fetch_token")

@rpc("authority") func fetch_token() -> void:
	pass

@rpc("any_peer") func return_token(token) -> void:
	var player_id = multiplayer.get_remote_sender_id()
	player_verification_process.verify(player_id, token)

func send_token_verification_result(player_id, result) -> void:
	rpc_id(player_id, "return_token_verification_results", result)

@rpc("any_peer") func request_profile(request_id: int) -> void:
	var player_id = multiplayer.get_remote_sender_id()
	if not authenticated_accounts.has(player_id):
		_send_profile_response(player_id, request_id, false, {})
		return
	if not profile_database_ready:
		_send_profile_response(player_id, request_id, false, {})
		return

	var account_name: String = authenticated_accounts[player_id]
	var profile: Dictionary = account_profiles.get(account_name, {})
	_send_profile_response(player_id, request_id, true, profile)

@rpc("any_peer") func save_profile(profile: Dictionary) -> void:
	var player_id = multiplayer.get_remote_sender_id()
	if not authenticated_accounts.has(player_id):
		_send_profile_save_result(player_id, false, "Player is not authenticated")
		return
	if not profile_database_ready:
		_send_profile_save_result(player_id, false, "Profile database is unavailable")
		return
	if not _is_valid_profile(profile):
		_send_profile_save_result(player_id, false, "Profile data has an invalid format")
		return

	var account_name: String = authenticated_accounts[player_id]
	var had_previous_profile: bool = account_profiles.has(account_name)
	var previous_profile: Dictionary = account_profiles.get(account_name, {})
	account_profiles[account_name] = profile.duplicate(true)
	var error: Error = _save_profile_database()
	if error != OK:
		if had_previous_profile:
			account_profiles[account_name] = previous_profile
		else:
			account_profiles.erase(account_name)
		_send_profile_save_result(player_id, false, "Could not write profile database (error %d)" % error)
		return

	_send_profile_save_result(player_id, true, "")

func _send_profile_response(player_id: int, request_id: int, success: bool, profile: Dictionary) -> void:
	rpc_id(player_id, "profile_response", request_id, success, profile)

func _send_profile_save_result(player_id: int, success: bool, message: String) -> void:
	rpc_id(player_id, "profile_save_result", success, message)

@rpc("any_peer") func request_room_list() -> void:
	var player_id: int = multiplayer.get_remote_sender_id()
	if not authenticated_accounts.has(player_id):
		return
	rpc_id(player_id, "room_list_updated", _get_room_list())

@rpc("any_peer") func create_room(room_name: String, room_type: int, max_players: int) -> void:
	var player_id: int = multiplayer.get_remote_sender_id()
	if not authenticated_accounts.has(player_id):
		_send_room_creation_result(player_id, false, "Player is not authenticated", {})
		return
	if _find_player_room_id(player_id) != -1:
		_send_room_creation_result(player_id, false, "Player is already in a room", {})
		return

	room_name = room_name.strip_edges()
	if room_name.is_empty() or room_name.length() > 40:
		_send_room_creation_result(player_id, false, "Room name must be between 1 and 40 characters", {})
		return
	if room_type < 0 or room_type > 2:
		_send_room_creation_result(player_id, false, "Room type is invalid", {})
		return
	if max_players not in [2, 3, 4]:
		_send_room_creation_result(player_id, false, "Maximum player count is invalid", {})
		return

	var room_id: int = next_room_id
	next_room_id += 1
	rooms[room_id] = {
		"room_id": room_id,
		"room_name": room_name,
		"room_type": room_type,
		"current_players": 1,
		"max_players": max_players,
		"owner_id": player_id,
		"members": [player_id],
		"game_started": false,
		"game_in_progress": false,
		"team_score": 0,
		"dead_players": {},
		"retry_players": {},
		"current_room_x": 0,
		"current_room_y": 0,
		"player_room_entries": {},
		"spawned_enemy_ids": {},
		"killed_enemy_ids": {},
		"spawned_collectible_ids": {},
		"picked_collectible_ids": {},
		"spawned_weapon_ids": {},
		"finished_weapon_ids": {},
		"activated_weapon_ids": {}
	}

	_send_room_creation_result(player_id, true, "", _get_room_details(room_id))
	_broadcast_room_list()

@rpc("any_peer") func join_room(room_id: int) -> void:
	var player_id: int = multiplayer.get_remote_sender_id()
	if not authenticated_accounts.has(player_id):
		_send_room_join_result(player_id, false, "Player is not authenticated", {})
		return
	if not rooms.has(room_id):
		_send_room_join_result(player_id, false, "Room no longer exists", {})
		return
	if rooms[room_id].get("game_started", false):
		_send_room_join_result(player_id, false, "Room is already in a game", {})
		return

	var current_room_id := _find_player_room_id(player_id)
	if current_room_id == room_id:
		_send_room_join_result(player_id, true, "", _get_room_details(room_id))
		return
	if current_room_id != -1:
		_send_room_join_result(player_id, false, "Player is already in another room", {})
		return

	var room: Dictionary = rooms[room_id]
	var members: Array = room["members"]
	if members.size() >= room["max_players"]:
		_send_room_join_result(player_id, false, "Room is full", {})
		return

	members.append(player_id)
	room["members"] = members
	room["current_players"] = members.size()
	rooms[room_id] = room
	_send_room_join_result(player_id, true, "", _get_room_details(room_id))
	_broadcast_room_details(room_id)
	_broadcast_room_list()

@rpc("any_peer") func update_room(room_name: String, room_type: int) -> void:
	var player_id: int = multiplayer.get_remote_sender_id()
	if not authenticated_accounts.has(player_id):
		_send_room_update_result(player_id, false, "Player is not authenticated")
		return

	var room_id := _find_player_room_id(player_id)
	if room_id == -1:
		_send_room_update_result(player_id, false, "Player is not in a room")
		return
	if rooms[room_id]["owner_id"] != player_id:
		_send_room_update_result(player_id, false, "Only the room owner can update room information")
		return

	room_name = room_name.strip_edges()
	if room_name.is_empty() or room_name.length() > 40:
		_send_room_update_result(player_id, false, "Room name must be between 1 and 40 characters")
		return
	if room_type < 0 or room_type > 2:
		_send_room_update_result(player_id, false, "Room type is invalid")
		return

	var room: Dictionary = rooms[room_id]
	room["room_name"] = room_name
	room["room_type"] = room_type
	rooms[room_id] = room
	_send_room_update_result(player_id, true, "")
	_broadcast_room_details(room_id)
	_broadcast_room_list()

@rpc("any_peer") func leave_room() -> void:
	var player_id: int = multiplayer.get_remote_sender_id()
	if not authenticated_accounts.has(player_id):
		_send_room_leave_result(player_id, false, "Player is not authenticated")
		return
	if not _remove_player_from_room(player_id):
		_send_room_leave_result(player_id, false, "Player is not in a room")
		return

	_broadcast_room_list()
	_send_room_leave_result(player_id, true, "")

@rpc("any_peer") func request_start_game() -> void:
	var player_id: int = multiplayer.get_remote_sender_id()
	if not authenticated_accounts.has(player_id):
		_send_game_start_result(player_id, false, "Player is not authenticated")
		return

	var room_id := _find_player_room_id(player_id)
	if room_id == -1:
		_send_game_start_result(player_id, false, "Player is not in a room")
		return

	var room: Dictionary = rooms[room_id]
	if room["owner_id"] != player_id:
		_send_game_start_result(player_id, false, "Only the room owner can start the game")
		return

	var players: Array[Dictionary] = []
	for member_id in room["members"]:
		if not authenticated_accounts.has(member_id):
			_send_game_start_result(player_id, false, "A room player is no longer authenticated")
			return

		var account_name: String = authenticated_accounts[member_id]
		var profile: Dictionary = account_profiles.get(account_name, {})
		var player_code: Variant = profile.get("equipped_player", "")
		if typeof(player_code) != TYPE_STRING:
			_send_game_start_result(player_id, false, "A room player has an invalid character selection")
			return

		players.append({
			"player_id": member_id,
			"player_name": account_name,
			"player_code": player_code
		})

	var room_seed: int = randi()
	room["game_started"] = true
	room["game_in_progress"] = false
	room["team_score"] = 0
	room["dead_players"] = {}
	room["retry_players"] = {}
	room["current_room_x"] = 0
	room["current_room_y"] = 0
	room["player_room_entries"] = {}
	room["spawned_enemy_ids"] = {}
	room["enemy_healths"] = {}
	room["killed_enemy_ids"] = {}
	room["spawned_collectible_ids"] = {}
	room["picked_collectible_ids"] = {}
	room["spawned_weapon_ids"] = {}
	room["finished_weapon_ids"] = {}
	room["activated_weapon_ids"] = {}
	rooms[room_id] = room
	_broadcast_room_list()
	for member_id in room["members"]:
		rpc_id(member_id, "start_game_started", room["room_type"], room_seed, players)
	_send_game_start_result(player_id, true, "")

@rpc("any_peer") func request_retry_to_lobby() -> void:
	var player_id: int = multiplayer.get_remote_sender_id()
	if not authenticated_accounts.has(player_id):
		_send_retry_vote_result(player_id, false, "Player is not authenticated")
		return

	var room_id := _find_player_room_id(player_id)
	if room_id == -1:
		_send_retry_vote_result(player_id, false, "Player is not in a room")
		return

	var room: Dictionary = rooms[room_id]
	if not room.get("game_started", false):
		_send_retry_vote_result(player_id, false, "The game is not over")
		return

	var members: Array = room.get("members", [])
	var dead_players: Dictionary = room.get("dead_players", {})
	var retry_players: Dictionary = room.get("retry_players", {})
	for member_id in members:
		if not dead_players.has(member_id):
			_send_retry_vote_result(player_id, false, "Not all players have finished the game")
			return

	retry_players[player_id] = true
	room["retry_players"] = retry_players
	rooms[room_id] = room
	_send_retry_vote_result(player_id, true, "")

	for member_id in members:
		if not retry_players.has(member_id):
			return

	room["game_started"] = false
	room["game_in_progress"] = false
	room["dead_players"] = {}
	room["retry_players"] = {}
	room["player_room_entries"] = {}
	rooms[room_id] = room
	_broadcast_room_list()
	for member_id in members:
		rpc_id(member_id, "return_to_online_lobby")

@rpc("any_peer") func request_enter_game_room(id_x: int, id_y: int) -> void:
	var player_id: int = multiplayer.get_remote_sender_id()
	if not authenticated_accounts.has(player_id):
		return

	var room_id := _find_player_room_id(player_id)
	if room_id == -1:
		return

	var room: Dictionary = rooms[room_id]
	if not room.get("game_started", false) or room.get("game_in_progress", false):
		return
	if not _get_active_room_members(room).has(player_id):
		return

	var current_x: int = room.get("current_room_x", 0)
	var current_y: int = room.get("current_room_y", 0)
	if abs(id_x - current_x) + abs(id_y - current_y) != 1:
		return

	var player_room_entries: Dictionary = room.get("player_room_entries", {})
	player_room_entries[player_id] = {"id_x": id_x, "id_y": id_y}
	room["player_room_entries"] = player_room_entries
	rooms[room_id] = room
	_broadcast_game_room_entries(room)
	if _get_room_entry_count(room, id_x, id_y) == _get_active_room_members(room).size():
		_start_game_room(room_id, room, id_x, id_y)

@rpc("any_peer") func request_exit_game_room(id_x: int, id_y: int) -> void:
	var player_id: int = multiplayer.get_remote_sender_id()
	if not authenticated_accounts.has(player_id):
		return

	var room_id := _find_player_room_id(player_id)
	if room_id == -1:
		return

	var room: Dictionary = rooms[room_id]
	if room.get("game_in_progress", false):
		return
	if not _get_active_room_members(room).has(player_id):
		return

	var player_room_entries: Dictionary = room.get("player_room_entries", {})
	var player_entry: Dictionary = player_room_entries.get(player_id, {})
	if player_entry.get("id_x") != id_x or player_entry.get("id_y") != id_y:
		return

	player_room_entries.erase(player_id)
	room["player_room_entries"] = player_room_entries
	rooms[room_id] = room
	_broadcast_game_room_entries(room)

@rpc("any_peer") func request_complete_game_room(id_x: int, id_y: int) -> void:
	var player_id: int = multiplayer.get_remote_sender_id()
	if not authenticated_accounts.has(player_id):
		return

	var room_id := _find_player_room_id(player_id)
	if room_id == -1:
		return

	var room: Dictionary = rooms[room_id]
	if room.get("owner_id") != player_id \
		or not room.get("game_in_progress", false) \
		or room["current_room_x"] != id_x \
		or room["current_room_y"] != id_y:
		return

	room["game_in_progress"] = false
	room["player_room_entries"] = {}
	rooms[room_id] = room
	for member_id in room["members"]:
		rpc_id(member_id, "game_room_completed", id_x, id_y)

@rpc("any_peer", "call_remote", "unreliable_ordered") func update_player_transform(
	position: Vector2, rotation: float) -> void:
	var player_id: int = multiplayer.get_remote_sender_id()
	if not authenticated_accounts.has(player_id):
		return
	if not position.is_finite() or not is_finite(rotation):
		return

	var room_id := _find_player_room_id(player_id)
	if room_id == -1:
		return

	var current_time_usec: int = Time.get_ticks_usec()
	var previous_update_usec: int = last_player_transform_update_usec.get(player_id, 0)
	if current_time_usec - previous_update_usec < PLAYER_TRANSFORM_UPDATE_INTERVAL_USEC:
		return
	last_player_transform_update_usec[player_id] = current_time_usec

	var room: Dictionary = rooms[room_id]
	for member_id in room["members"]:
		if member_id != player_id:
			rpc_id(member_id, "player_transform_updated", player_id, position, rotation)

@rpc("any_peer") func report_player_death() -> void:
	var player_id: int = multiplayer.get_remote_sender_id()
	if not authenticated_accounts.has(player_id):
		return

	var room_id := _find_player_room_id(player_id)
	if room_id == -1:
		return

	var room: Dictionary = rooms[room_id]
	if not room.get("game_started", false):
		return

	var dead_players: Dictionary = room.get("dead_players", {})
	if dead_players.has(player_id):
		return
	dead_players[player_id] = true
	room["dead_players"] = dead_players
	var player_room_entries: Dictionary = room.get("player_room_entries", {})
	player_room_entries.erase(player_id)
	room["player_room_entries"] = player_room_entries
	var host_changed: bool = false
	if room.get("owner_id") == player_id:
		var active_members: Array = _get_active_room_members(room)
		if not active_members.is_empty():
			room["owner_id"] = active_members[0]
			host_changed = true
	rooms[room_id] = room
	_broadcast_player_death_state(room, player_id)
	if host_changed:
		_broadcast_room_details(room_id)

	if not room.get("game_in_progress", false):
		_broadcast_game_room_entries(room)
		var ready_room: Dictionary = _get_ready_game_room(room)
		if not ready_room.is_empty():
			_start_game_room(
				room_id, room, ready_room["id_x"], ready_room["id_y"]
			)

func _broadcast_player_death_state(room: Dictionary, inactive_player_id: int) -> void:
	var members: Array = room.get("members", [])
	var dead_players: Dictionary = room.get("dead_players", {})
	var all_players_dead: bool = not members.is_empty()
	for member_id in members:
		if not dead_players.has(member_id):
			all_players_dead = false
			break

	for member_id in members:
		rpc_id(
			member_id,
			"online_player_death_updated",
			inactive_player_id,
			all_players_dead
		)

@rpc("any_peer") func request_player_bullet(
	position: Vector2, speed: float, angle: float, damage: float, texture_path: String, angular_velocity: float) -> void:
	var player_id: int = multiplayer.get_remote_sender_id()
	if not authenticated_accounts.has(player_id) \
		or not position.is_finite() \
		or not is_finite(speed) \
		or speed <= 0.0 \
		or not is_finite(angle) \
		or not is_finite(damage) \
		or damage < 0.0 \
		or not is_finite(angular_velocity) \
		or not texture_path.begins_with("res://sprites/bullets/"):
		return

	var room_id := _find_player_room_id(player_id)
	if room_id == -1:
		return
	var room: Dictionary = rooms[room_id]
	if not room.get("game_started", false):
		return

	for member_id in room["members"]:
		if member_id != player_id:
			rpc_id(
				member_id, "player_bullet_spawned", player_id, \
				position, speed, angle, damage, texture_path, angular_velocity
			)

@rpc("any_peer") func request_enemy_bullet(
	id_x: int, id_y: int,
	position: Vector2, speed: float, angle: float, damage: float,
	texture_path: String, angular_velocity: float, bullet_color: Color) -> void:
	var player_id: int = multiplayer.get_remote_sender_id()
	if not authenticated_accounts.has(player_id) \
		or not position.is_finite() \
		or not is_finite(speed) \
		or speed <= 0.0 \
		or not is_finite(angle) \
		or not is_finite(damage) \
		or damage < 0.0 \
		or not is_finite(angular_velocity) \
		or not is_finite(bullet_color.r) \
		or not is_finite(bullet_color.g) \
		or not is_finite(bullet_color.b) \
		or not is_finite(bullet_color.a) \
		or not texture_path.begins_with("res://sprites/bullets/"):
		return

	var room_id := _find_player_room_id(player_id)
	if room_id == -1:
		return
	var room: Dictionary = rooms[room_id]
	if room.get("owner_id") != player_id \
		or not room.get("game_in_progress", false) \
		or room.get("current_room_x") != id_x \
		or room.get("current_room_y") != id_y:
		return

	for member_id in room["members"]:
		if member_id != player_id:
			rpc_id(
				member_id, "enemy_bullet_spawned",
				id_x, id_y,
				position, speed, angle, damage,
				texture_path, angular_velocity, bullet_color
			)

@rpc("any_peer", "call_remote", "unreliable_ordered") func update_snow_position(
	id_x: int, id_y: int, snowball_index: int, position: Vector2) -> void:
	var player_id: int = multiplayer.get_remote_sender_id()
	if not authenticated_accounts.has(player_id) \
		or snowball_index < 0 \
		or not position.is_finite():
		return

	var room_id := _find_player_room_id(player_id)
	if room_id == -1:
		return

	var room: Dictionary = rooms[room_id]
	if room.get("owner_id") != player_id \
		or not room.get("game_in_progress", false) \
		or room.get("current_room_x") != id_x \
		or room.get("current_room_y") != id_y:
		return

	for member_id in room["members"]:
		if member_id != player_id:
			rpc_id(member_id, "snow_position_updated",
				id_x, id_y, snowball_index, position)

@rpc("any_peer") func request_weapon_event(
	id_x: int, id_y: int, event: Dictionary) -> void:
	var player_id: int = multiplayer.get_remote_sender_id()
	if not authenticated_accounts.has(player_id):
		return

	var room_id := _find_player_room_id(player_id)
	if room_id == -1:
		return
	var room: Dictionary = rooms[room_id]
	if room.get("owner_id") != player_id \
		or not room.get("game_in_progress", false) \
		or room.get("current_room_x") != id_x \
		or room.get("current_room_y") != id_y:
		return

	var action: Variant = event.get("action")
	if typeof(action) != TYPE_STRING:
		return

	if action == "spawn":
		var spawn_weapon_id: Variant = event.get("weapon_id")
		var spawn_weapon_type: Variant = event.get("weapon_type")
		var spawn_position: Variant = event.get("position")
		var spawn_rotation: Variant = event.get("rotation")
		var spawn_warning_time: Variant = event.get("warning_time")
		var spawn_harmful_time: Variant = event.get("harmful_time")
		var spawn_behavior_a: Variant = event.get("behavior_a")
		var spawn_behavior_b: Variant = event.get("behavior_b")
		var spawn_shoot_attempts: Variant = event.get("shoot_attempts")
		if typeof(spawn_weapon_id) != TYPE_INT or spawn_weapon_id < 0 \
			or typeof(spawn_weapon_type) != TYPE_INT or spawn_weapon_type < 0 or spawn_weapon_type > 5 \
			or typeof(spawn_position) != TYPE_VECTOR2 or not spawn_position.is_finite() \
			or not _is_finite_number(spawn_rotation) \
			or not _is_finite_number(spawn_warning_time) \
			or spawn_warning_time <= 0.0 or spawn_warning_time > 60.0 \
			or not _is_finite_number(spawn_harmful_time) \
			or spawn_harmful_time < 0.0 or spawn_harmful_time > 60.0 \
			or not _is_finite_number(spawn_behavior_a) \
			or not _is_finite_number(spawn_behavior_b) \
			or typeof(spawn_shoot_attempts) != TYPE_INT \
			or spawn_shoot_attempts < 0 or spawn_shoot_attempts > 20:
			return

		var spawned_ids: Dictionary = room.get("spawned_weapon_ids", {})
		if spawned_ids.has(spawn_weapon_id):
			return
		spawned_ids[spawn_weapon_id] = spawn_weapon_type
		room["spawned_weapon_ids"] = spawned_ids
		rooms[room_id] = room
	elif action == "remove":
		var remove_weapon_id: Variant = event.get("weapon_id")
		var remove_position: Variant = event.get("position")
		var remove_spawned_ids: Dictionary = room.get("spawned_weapon_ids", {})
		var finished_ids: Dictionary = room.get("finished_weapon_ids", {})
		if typeof(remove_weapon_id) != TYPE_INT \
			or not remove_spawned_ids.has(remove_weapon_id) \
			or finished_ids.has(remove_weapon_id) \
			or typeof(event.get("exploded")) != TYPE_BOOL \
			or typeof(remove_position) != TYPE_VECTOR2 or not remove_position.is_finite():
			return
		finished_ids[remove_weapon_id] = true
		room["finished_weapon_ids"] = finished_ids
		rooms[room_id] = room
	elif action == "activate":
		var activation_weapon_id: Variant = event.get("weapon_id")
		var activation_weapon_type: Variant = event.get("weapon_type")
		var activation_spawned_ids: Dictionary = room.get("spawned_weapon_ids", {})
		var activated_ids: Dictionary = room.get("activated_weapon_ids", {})
		var finished_ids: Dictionary = room.get("finished_weapon_ids", {})
		if typeof(activation_weapon_id) != TYPE_INT \
			or typeof(activation_weapon_type) != TYPE_INT \
			or activation_spawned_ids.get(activation_weapon_id) != activation_weapon_type \
			or activation_weapon_type not in [0, 3] \
			or activated_ids.has(activation_weapon_id) \
			or finished_ids.has(activation_weapon_id):
			return
		activated_ids[activation_weapon_id] = true
		room["activated_weapon_ids"] = activated_ids
		rooms[room_id] = room
	elif action == "lazer_geometry":
		var lazer_weapon_id: Variant = event.get("weapon_id")
		var lazer_point_a: Variant = event.get("point_a")
		var lazer_point_b: Variant = event.get("point_b")
		var lazer_spawned_ids: Dictionary = room.get("spawned_weapon_ids", {})
		var lazer_finished_ids: Dictionary = room.get("finished_weapon_ids", {})
		if typeof(lazer_weapon_id) != TYPE_INT \
			or lazer_spawned_ids.get(lazer_weapon_id) != 3 \
			or lazer_finished_ids.has(lazer_weapon_id) \
			or typeof(lazer_point_a) != TYPE_VECTOR2 or not lazer_point_a.is_finite() \
			or typeof(lazer_point_b) != TYPE_VECTOR2 or not lazer_point_b.is_finite():
			return
	elif action == "projectile":
		var projectile_weapon_id: Variant = event.get("weapon_id")
		var projectile_position: Variant = event.get("position")
		var projectile_speed: Variant = event.get("speed")
		var projectile_angle: Variant = event.get("angle")
		var projectile_damage: Variant = event.get("damage")
		var projectile_texture_path: Variant = event.get("texture_path")
		var projectile_angular_velocity: Variant = event.get("angular_velocity")
		var projectile_color: Variant = event.get("color")
		var projectile_spawned_ids: Dictionary = room.get("spawned_weapon_ids", {})
		if typeof(projectile_weapon_id) != TYPE_INT \
			or not projectile_spawned_ids.has(projectile_weapon_id) \
			or typeof(projectile_position) != TYPE_VECTOR2 or not projectile_position.is_finite() \
			or not _is_finite_number(projectile_speed) or projectile_speed <= 0.0 \
			or not _is_finite_number(projectile_angle) \
			or not _is_finite_number(projectile_damage) or projectile_damage < 0.0 \
			or typeof(projectile_texture_path) != TYPE_STRING \
			or not projectile_texture_path.begins_with("res://sprites/bullets/") \
			or not _is_finite_number(projectile_angular_velocity) \
			or typeof(projectile_color) != TYPE_COLOR:
			return
	else:
		return

	for member_id in room["members"]:
		if member_id != player_id:
			rpc_id(member_id, "weapon_event_relayed", id_x, id_y, event)

@rpc("any_peer", "call_remote", "unreliable_ordered") func update_weapon_transform(
	id_x: int, id_y: int, weapon_id: int, position: Vector2, rotation: float) -> void:
	var player_id: int = multiplayer.get_remote_sender_id()
	if not authenticated_accounts.has(player_id) \
		or weapon_id < 0 \
		or not position.is_finite() \
		or not is_finite(rotation):
		return

	var room_id := _find_player_room_id(player_id)
	if room_id == -1:
		return
	var room: Dictionary = rooms[room_id]
	if room.get("owner_id") != player_id \
		or not room.get("game_in_progress", false) \
		or room.get("current_room_x") != id_x \
		or room.get("current_room_y") != id_y:
		return

	var spawned_weapon_ids: Dictionary = room.get("spawned_weapon_ids", {})
	if spawned_weapon_ids.get(weapon_id) != 5:
		return

	var update_key: String = "%d:%d:%d:%d" % [player_id, id_x, id_y, weapon_id]
	var current_time_usec: int = Time.get_ticks_usec()
	var previous_update_usec: int = last_weapon_transform_update_usec.get(update_key, 0)
	if current_time_usec - previous_update_usec < ENEMY_TRANSFORM_UPDATE_INTERVAL_USEC:
		return
	last_weapon_transform_update_usec[update_key] = current_time_usec
	for member_id in room["members"]:
		if member_id != player_id:
			rpc_id(member_id, "weapon_transform_updated",
				id_x, id_y, weapon_id, position, rotation)

func _is_finite_number(value: Variant) -> bool:
	return typeof(value) in [TYPE_INT, TYPE_FLOAT] and is_finite(float(value))

@rpc("any_peer") func request_enemy_spawn(
	id_x: int, id_y: int, enemy_id: int, scene_path: String, position: Vector2, is_moving: bool, health: float) -> void:
	var player_id: int = multiplayer.get_remote_sender_id()
	if not authenticated_accounts.has(player_id) \
		or enemy_id < 0 \
		or not scene_path.begins_with("res://scenes/enemies/") \
		or not position.is_finite() \
		or not _is_finite_number(health) \
		or health <= 0.0:
		return

	var room_id := _find_player_room_id(player_id)
	if room_id == -1:
		return
	var room: Dictionary = rooms[room_id]
	if room.get("owner_id") != player_id \
		or not room.get("game_in_progress", false) \
		or room.get("current_room_x") != id_x \
		or room.get("current_room_y") != id_y:
		return

	var spawned_enemy_ids: Dictionary = room.get("spawned_enemy_ids", {})
	if spawned_enemy_ids.has(enemy_id):
		return
	spawned_enemy_ids[enemy_id] = true
	var enemy_healths: Dictionary = room.get("enemy_healths", {})
	enemy_healths[enemy_id] = health
	room["spawned_enemy_ids"] = spawned_enemy_ids
	room["enemy_healths"] = enemy_healths
	rooms[room_id] = room

	for member_id in room["members"]:
		if member_id != player_id:
			rpc_id(member_id, "enemy_spawned", id_x, id_y, enemy_id, scene_path, position, is_moving, health)

@rpc("any_peer") func request_enemy_killed(id_x: int, id_y: int, enemy_id: int) -> void:
	var player_id: int = multiplayer.get_remote_sender_id()
	if not authenticated_accounts.has(player_id) or enemy_id < 0:
		return

	var room_id := _find_player_room_id(player_id)
	if room_id == -1:
		return
	var room: Dictionary = rooms[room_id]
	if not room.get("game_in_progress", false) \
		or room.get("current_room_x") != id_x \
		or room.get("current_room_y") != id_y:
		return

	var spawned_enemy_ids: Dictionary = room.get("spawned_enemy_ids", {})
	var killed_enemy_ids: Dictionary = room.get("killed_enemy_ids", {})
	if not spawned_enemy_ids.has(enemy_id) or killed_enemy_ids.has(enemy_id):
		return
	killed_enemy_ids[enemy_id] = true
	room["killed_enemy_ids"] = killed_enemy_ids
	rooms[room_id] = room

	for member_id in room["members"]:
		if member_id != player_id:
			rpc_id(member_id, "enemy_killed", id_x, id_y, enemy_id)

@rpc("any_peer") func request_team_score_change(score_delta: int) -> void:
	var player_id: int = multiplayer.get_remote_sender_id()
	if not authenticated_accounts.has(player_id) \
		or score_delta not in [-25, 1, 20, 100]:
		return

	var room_id := _find_player_room_id(player_id)
	if room_id == -1:
		return
	var room: Dictionary = rooms[room_id]
	if not room.get("game_started", false) \
		or (score_delta > 0 and room.get("owner_id") != player_id):
		return

	var team_score: int = int(room.get("team_score", 0)) + score_delta
	room["team_score"] = team_score
	rooms[room_id] = room
	for member_id in room["members"]:
		rpc_id(member_id, "team_score_updated", team_score)

@rpc("any_peer") func request_collectible_spawn(
	id_x: int, id_y: int, collectible_id: int, scene_path: String,
	position: Vector2, velocity: Vector2) -> void:
	var player_id: int = multiplayer.get_remote_sender_id()
	if not authenticated_accounts.has(player_id) \
		or collectible_id < 0 \
		or scene_path not in ONLINE_COLLECTIBLE_SCENE_PATHS \
		or not position.is_finite() \
		or not velocity.is_finite():
		return

	var room_id := _find_player_room_id(player_id)
	if room_id == -1:
		return
	var room: Dictionary = rooms[room_id]
	if room.get("owner_id") != player_id \
		or not room.get("game_in_progress", false) \
		or room.get("current_room_x") != id_x \
		or room.get("current_room_y") != id_y:
		return

	var spawned_collectible_ids: Dictionary = room.get("spawned_collectible_ids", {})
	if spawned_collectible_ids.has(collectible_id):
		return
	spawned_collectible_ids[collectible_id] = true
	room["spawned_collectible_ids"] = spawned_collectible_ids
	rooms[room_id] = room

	for member_id in room["members"]:
		if member_id != player_id:
			rpc_id(
				member_id, "collectible_spawned",
				id_x, id_y, collectible_id,
				scene_path, position, velocity
			)

@rpc("any_peer") func request_collectible_pickup(
	id_x: int, id_y: int, collectible_id: int) -> void:
	var player_id: int = multiplayer.get_remote_sender_id()
	if not authenticated_accounts.has(player_id) or collectible_id < 0:
		return

	var room_id := _find_player_room_id(player_id)
	if room_id == -1:
		return
	var room: Dictionary = rooms[room_id]
	if not room.get("game_started", false) \
		or room.get("current_room_x") != id_x \
		or room.get("current_room_y") != id_y:
		return

	var spawned_collectible_ids: Dictionary = room.get("spawned_collectible_ids", {})
	var picked_collectible_ids: Dictionary = room.get("picked_collectible_ids", {})
	if not spawned_collectible_ids.has(collectible_id) \
		or picked_collectible_ids.has(collectible_id):
		return
	picked_collectible_ids[collectible_id] = true
	room["picked_collectible_ids"] = picked_collectible_ids
	rooms[room_id] = room

	for member_id in room["members"]:
		rpc_id(member_id, "collectible_picked_up", id_x, id_y, collectible_id, player_id)

@rpc("any_peer") func request_enemy_damaged(
	id_x: int, id_y: int, enemy_id: int, damage: float) -> void:
	var player_id: int = multiplayer.get_remote_sender_id()
	if not authenticated_accounts.has(player_id) \
		or enemy_id < 0 \
		or not _is_finite_number(damage) \
		or damage <= 0.0:
		return

	var room_id := _find_player_room_id(player_id)
	if room_id == -1:
		return
	var room: Dictionary = rooms[room_id]
	if not room.get("game_in_progress", false) \
		or room.get("current_room_x") != id_x \
		or room.get("current_room_y") != id_y:
		return

	var spawned_enemy_ids: Dictionary = room.get("spawned_enemy_ids", {})
	var killed_enemy_ids: Dictionary = room.get("killed_enemy_ids", {})
	if not spawned_enemy_ids.has(enemy_id) or killed_enemy_ids.has(enemy_id):
		return
	rpc_id(room["owner_id"], "enemy_damage_requested",
		id_x, id_y, enemy_id, damage)

@rpc("any_peer") func request_enemy_health_update(
	id_x: int, id_y: int, enemy_id: int, health: float) -> void:
	var player_id: int = multiplayer.get_remote_sender_id()
	if not authenticated_accounts.has(player_id) \
		or enemy_id < 0 \
		or not _is_finite_number(health) \
		or health < 0.0:
		return

	var room_id := _find_player_room_id(player_id)
	if room_id == -1:
		return
	var room: Dictionary = rooms[room_id]
	if room.get("owner_id") != player_id \
		or not room.get("game_in_progress", false) \
		or room.get("current_room_x") != id_x \
		or room.get("current_room_y") != id_y:
		return

	var enemy_healths: Dictionary = room.get("enemy_healths", {})
	if not enemy_healths.has(enemy_id):
		return
	enemy_healths[enemy_id] = health
	room["enemy_healths"] = enemy_healths
	rooms[room_id] = room

	for member_id in room["members"]:
		rpc_id(member_id, "enemy_health_updated", id_x, id_y, enemy_id, health)

@rpc("any_peer", "call_remote", "unreliable_ordered") func update_enemy_transform(
	id_x: int, id_y: int, enemy_id: int, position: Vector2, rotation: float) -> void:
	var player_id: int = multiplayer.get_remote_sender_id()
	if not authenticated_accounts.has(player_id) \
		or enemy_id < 0 \
		or not position.is_finite() \
		or not is_finite(rotation):
		return

	var room_id := _find_player_room_id(player_id)
	if room_id == -1:
		return
	var room: Dictionary = rooms[room_id]
	if room.get("owner_id") != player_id \
		or not room.get("game_in_progress", false) \
		or room.get("current_room_x") != id_x \
		or room.get("current_room_y") != id_y:
		return

	var update_key: String = "%d:%d" % [player_id, enemy_id]
	var current_time_usec: int = Time.get_ticks_usec()
	var previous_update_usec: int = last_enemy_transform_update_usec.get(update_key, 0)
	if current_time_usec - previous_update_usec < ENEMY_TRANSFORM_UPDATE_INTERVAL_USEC:
		return
	last_enemy_transform_update_usec[update_key] = current_time_usec
	for member_id in room["members"]:
		if member_id != player_id:
			rpc_id(member_id, "enemy_transform_updated", id_x, id_y, enemy_id, position, rotation)

func _remove_player_from_room(player_id: int) -> bool:
	var room_id := _find_player_room_id(player_id)
	if room_id == -1:
		return false

	var room: Dictionary = rooms[room_id]
	room["members"].erase(player_id)
	if room["members"].is_empty():
		rooms.erase(room_id)
	else:
		if room["owner_id"] == player_id:
			room["owner_id"] = room["members"][0]
		room["current_players"] = room["members"].size()
		var player_room_entries: Dictionary = room.get("player_room_entries", {})
		player_room_entries.erase(player_id)
		room["player_room_entries"] = player_room_entries
		rooms[room_id] = room
		_broadcast_room_details(room_id)
		if room.get("game_started", false):
			_broadcast_player_death_state(room, player_id)
		if room.get("game_started", false) and not room.get("game_in_progress", false):
			_broadcast_game_room_entries(room)
			var ready_room: Dictionary = _get_ready_game_room(room)
			if not ready_room.is_empty():
				_start_game_room(
					room_id, room, ready_room["id_x"], ready_room["id_y"]
				)
	return true

func _broadcast_game_room_entries(room: Dictionary) -> void:
	var player_room_entries: Dictionary = room.get("player_room_entries", {})
	var entries: Array[Dictionary] = []
	var active_members: Array = _get_active_room_members(room)
	for member_id in active_members:
		var entry: Dictionary = player_room_entries.get(member_id, {})
		if not entry.is_empty():
			entries.append(entry.duplicate())

	var total_count: int = active_members.size()
	for member_id in room["members"]:
		rpc_id(
			member_id,
			"game_room_entries_updated",
			entries,
			total_count
		)

func _get_room_entry_count(room: Dictionary, id_x: int, id_y: int) -> int:
	var entered_count: int = 0
	var player_room_entries: Dictionary = room.get("player_room_entries", {})
	for member_id in _get_active_room_members(room):
		var entry: Dictionary = player_room_entries.get(member_id, {})
		if entry.get("id_x") == id_x and entry.get("id_y") == id_y:
			entered_count += 1
	return entered_count

func _get_active_room_members(room: Dictionary) -> Array:
	var active_members: Array = []
	var dead_players: Dictionary = room.get("dead_players", {})
	for member_id in room.get("members", []):
		if not dead_players.has(member_id):
			active_members.append(member_id)
	return active_members

func _get_ready_game_room(room: Dictionary) -> Dictionary:
	var members: Array = _get_active_room_members(room)
	if members.is_empty():
		return {}

	var player_room_entries: Dictionary = room.get("player_room_entries", {})
	var ready_entry: Dictionary = {}
	for member_id in members:
		var entry: Dictionary = player_room_entries.get(member_id, {})
		if entry.is_empty():
			return {}
		if ready_entry.is_empty():
			ready_entry = entry
		elif entry.get("id_x") != ready_entry.get("id_x") \
			or entry.get("id_y") != ready_entry.get("id_y"):
			return {}
	return ready_entry

func _start_game_room(room_id: int, room: Dictionary, id_x: int, id_y: int) -> void:
	room["game_in_progress"] = true
	room["current_room_x"] = id_x
	room["current_room_y"] = id_y
	room["player_room_entries"] = {}
	room["spawned_weapon_ids"] = {}
	room["finished_weapon_ids"] = {}
	room["activated_weapon_ids"] = {}
	rooms[room_id] = room
	for member_id in room["members"]:
		rpc_id(member_id, "game_room_entered", id_x, id_y)

func _send_room_creation_result(player_id: int, success: bool, message: String, room_info: Dictionary) -> void:
	rpc_id(player_id, "room_creation_result", success, message, room_info)

func _send_room_join_result(player_id: int, success: bool, message: String, room_info: Dictionary) -> void:
	rpc_id(player_id, "room_join_result", success, message, room_info)

func _send_room_leave_result(player_id: int, success: bool, message: String) -> void:
	rpc_id(player_id, "room_leave_result", success, message)

func _send_retry_vote_result(player_id: int, success: bool, message: String) -> void:
	rpc_id(player_id, "retry_vote_result", success, message)

func _send_room_update_result(player_id: int, success: bool, message: String) -> void:
	rpc_id(player_id, "room_update_result", success, message)

func _send_game_start_result(player_id: int, success: bool, message: String) -> void:
	rpc_id(player_id, "start_game_result", success, message)

@rpc("authority") func start_game_started(
	_level_type: int, _room_seed: int, _players: Array[Dictionary]) -> void:
	pass

@rpc("authority", "call_remote", "unreliable_ordered") func player_transform_updated(
	_player_id: int, _position: Vector2, _rotation: float) -> void:
	pass

@rpc("authority") func player_bullet_spawned(
	_player_id: int, _position: Vector2, _speed: float, _angle: float, _damage: float, _angular_velocity: float) -> void:
	pass

@rpc("authority") func enemy_bullet_spawned(
	_room_x: int, _room_y: int,
	_position: Vector2, _speed: float, _angle: float, _damage: float,
	_texture_path: String, _angular_velocity: float, _bullet_color: Color) -> void:
	pass

@rpc("authority", "call_remote", "unreliable_ordered") func snow_position_updated(
	_room_x: int, _room_y: int, _snowball_index: int, _position: Vector2
) -> void:
	pass

@rpc("authority") func weapon_event_relayed(
	_room_x: int, _room_y: int, _event: Dictionary) -> void:
	pass

@rpc("authority", "call_remote", "unreliable_ordered") func weapon_transform_updated(
	_room_x: int, _room_y: int, _weapon_id: int, _position: Vector2, _rotation: float) -> void:
	pass

@rpc("authority") func enemy_spawned(
	_room_x: int, _room_y: int, _enemy_id: int, _scene_path: String, _position: Vector2, _is_moving: bool, _health: float) -> void:
	pass

@rpc("authority", "call_remote", "unreliable_ordered") func enemy_transform_updated(
	_room_x: int, _room_y: int, _enemy_id: int, _position: Vector2, _rotation: float) -> void:
	pass

@rpc("authority") func enemy_killed(_room_x: int, _room_y: int, _enemy_id: int) -> void:
	pass

@rpc("authority") func team_score_updated(_score: int) -> void:
	pass

@rpc("authority") func enemy_damage_requested(
	_room_x: int, _room_y: int, _enemy_id: int, _damage: float) -> void:
	pass

@rpc("authority") func enemy_health_updated(
	_room_x: int, _room_y: int, _enemy_id: int, _health: float) -> void:
	pass

@rpc("authority") func collectible_spawned(
	_room_x: int, _room_y: int, _collectible_id: int, _scene_path: String,
	_position: Vector2, _velocity: Vector2) -> void:
	pass

@rpc("authority") func collectible_picked_up(
	_room_x: int, _room_y: int, _collectible_id: int, _player_id: int) -> void:
	pass

@rpc("authority") func start_game_result(_success: bool, _message: String) -> void:
	pass

@rpc("authority") func retry_vote_result(_success: bool, _message: String) -> void:
	pass

@rpc("authority") func return_to_online_lobby() -> void:
	pass

@rpc("authority") func game_room_entered(_id_x: int, _id_y: int) -> void:
	pass

@rpc("authority") func game_room_entries_updated(
	_entries: Array[Dictionary], _total_count: int) -> void:
	pass

@rpc("authority") func game_room_completed(_id_x: int, _id_y: int) -> void:
	pass

@rpc("authority") func online_player_death_updated(
	_inactive_player_id: int, _all_players_dead: bool) -> void:
	pass

func _find_player_room_id(player_id: int) -> int:
	for room_id in rooms:
		if rooms[room_id]["members"].has(player_id):
			return room_id
	return -1

func _get_room_details(room_id: int) -> Dictionary:
	if not rooms.has(room_id):
		return {}

	var room: Dictionary = rooms[room_id]
	var players: Array[String] = []
	var player_ids: Array[int] = []
	for member_id in room["members"]:
		player_ids.append(member_id)
		players.append(authenticated_accounts.get(member_id, "Player"))
	return {
		"room_id": room_id,
		"host_id": room["owner_id"],
		"room_name": room["room_name"],
		"room_type": room["room_type"],
		"current_players": players.size(),
		"max_players": room["max_players"],
		"player_ids": player_ids,
		"players": players
	}

func _get_room_list() -> Array[Dictionary]:
	var room_list: Array[Dictionary] = []
	var room_ids: Array = rooms.keys()
	room_ids.sort()
	for room_id in room_ids:
		if rooms[room_id].get("game_started", false):
			continue
		var room: Dictionary = rooms[room_id].duplicate(true)
		room.erase("owner_id")
		room.erase("members")
		room.erase("game_started")
		room.erase("game_in_progress")
		room.erase("current_room_x")
		room.erase("current_room_y")
		room.erase("player_room_entries")
		room.erase("dead_players")
		room.erase("spawned_enemy_ids")
		room.erase("killed_enemy_ids")
		room.erase("spawned_weapon_ids")
		room.erase("finished_weapon_ids")
		room.erase("activated_weapon_ids")
		room["current_players"] = rooms[room_id]["members"].size()
		room_list.append(room)
	return room_list

func _broadcast_room_details(room_id: int) -> void:
	var room_info := _get_room_details(room_id)
	for player_id in rooms[room_id]["members"]:
		rpc_id(player_id, "room_details_updated", room_info)

func _broadcast_room_list() -> void:
	var room_list := _get_room_list()
	for player_id in authenticated_accounts.keys():
		rpc_id(player_id, "room_list_updated", room_list)

func _load_profile_database() -> void:
	if not FileAccess.file_exists(PROFILE_DATABASE_PATH):
		profile_database_ready = true
		return

	var file := FileAccess.open(PROFILE_DATABASE_PATH, FileAccess.READ)
	if file == null:
		push_error("Could not open profile database (error %d)" % FileAccess.get_open_error())
		return

	var parsed_data = JSON.parse_string(file.get_as_text())
	file.close()
	if typeof(parsed_data) != TYPE_DICTIONARY:
		push_error("Profile database is not a valid JSON object")
		return

	for account_name in parsed_data:
		if typeof(account_name) != TYPE_STRING or typeof(parsed_data[account_name]) != TYPE_DICTIONARY:
			push_error("Profile database contains an invalid account record")
			return
		parsed_data[account_name] = _normalize_profile(parsed_data[account_name])
		if not _is_valid_profile(parsed_data[account_name]):
			push_error("Profile database contains invalid profile data for account " + account_name)
			return

	account_profiles = parsed_data
	profile_database_ready = true

func _save_profile_database() -> Error:
	var file := FileAccess.open(PROFILE_DATABASE_PATH, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()

	file.store_string(JSON.stringify(account_profiles))
	var error: Error = file.get_error()
	file.close()
	return error

func _normalize_profile(profile: Dictionary) -> Dictionary:
	var normalized := profile.duplicate(true)
	normalized["font_index"] = normalized.get("font_index", 0)
	normalized["is_tutorial_finished"] = normalized.get("is_tutorial_finished", false)
	normalized["total_coins"] = normalized.get("total_coins", 0)
	normalized["unlocked_players"] = normalized.get("unlocked_players", [])
	normalized["unlocked_achs"] = normalized.get("unlocked_achs", [])
	normalized["equipped_player"] = normalized.get("equipped_player", "")

	for field in ["font_index", "total_coins"]:
		if typeof(normalized[field]) == TYPE_FLOAT and normalized[field] >= 0.0 and normalized[field] == floor(normalized[field]):
			normalized[field] = int(normalized[field])

	for result_name in ["normal_result", "terrain_result", "icy_result"]:
		if not normalized.has(result_name):
			normalized[result_name] = {}
		if typeof(normalized[result_name]) != TYPE_DICTIONARY:
			continue
		var result: Dictionary = normalized[result_name]
		for result_field in ["best_score", "best_phase", "best_level", "best_enemies_destroyed"]:
			result[result_field] = result.get(result_field, 0)
			if typeof(result[result_field]) == TYPE_FLOAT and result[result_field] >= 0.0 and result[result_field] == floor(result[result_field]):
				result[result_field] = int(result[result_field])

	return normalized

func _is_valid_profile(profile: Dictionary) -> bool:
	var required_integer_fields := ["font_index", "total_coins"]
	for field in required_integer_fields:
		if not profile.has(field) or typeof(profile[field]) != TYPE_INT or profile[field] < 0:
			return false
	if not profile.has("is_tutorial_finished") or typeof(profile["is_tutorial_finished"]) != TYPE_BOOL:
		return false
	if not profile.has("equipped_player") or typeof(profile["equipped_player"]) != TYPE_STRING:
		return false
	for field in ["unlocked_players", "unlocked_achs"]:
		if not profile.has(field) or typeof(profile[field]) != TYPE_ARRAY or profile[field].size() > 1000:
			return false
		for value in profile[field]:
			if typeof(value) != TYPE_STRING or value.length() > 100:
				return false
	for field in ["normal_result", "terrain_result", "icy_result"]:
		if not profile.has(field) or typeof(profile[field]) != TYPE_DICTIONARY:
			return false
		for result_field in ["best_score", "best_phase", "best_level", "best_enemies_destroyed"]:
			if not profile[field].has(result_field) or typeof(profile[field][result_field]) != TYPE_INT or profile[field][result_field] < 0:
				return false
	return JSON.stringify(profile).length() <= 65536

@rpc("authority") func return_token_verification_results(_result) -> void:
	pass

@rpc("authority") func profile_response(_request_id, _success, _profile) -> void:
	pass

@rpc("authority") func profile_save_result(_success, _message) -> void:
	pass

@rpc("authority") func room_list_updated(_rooms: Array[Dictionary]) -> void:
	pass

@rpc("authority") func room_creation_result(_success: bool, _message: String, _room_info: Dictionary) -> void:
	pass

@rpc("authority") func room_join_result(_success: bool, _message: String, _room_info: Dictionary) -> void:
	pass

@rpc("authority") func room_leave_result(_success: bool, _message: String) -> void:
	pass

@rpc("authority") func room_update_result(_success: bool, _message: String) -> void:
	pass

@rpc("authority") func room_details_updated(_room_info: Dictionary) -> void:
	pass
