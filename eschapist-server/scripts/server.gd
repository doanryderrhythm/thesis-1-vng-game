extends Node

var network = ENetMultiplayerPeer.new()
var port = 1909
var max_players = 100

const TOKEN_LIFETIME_SECONDS: int = 24 * 60 * 60
const PROFILE_DATABASE_PATH: String = "user://account_profiles.json"

var expected_tokens: Dictionary = {}
var authenticated_accounts: Dictionary = {}
var account_profiles: Dictionary = {}
var rooms: Dictionary = {}
var next_room_id: int = 1
var profile_database_ready: bool = false
@onready var player_verification_process = $PlayerVerification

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
		"members": [player_id]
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
		rooms[room_id] = room
		_broadcast_room_details(room_id)
	return true

func _send_room_creation_result(player_id: int, success: bool, message: String, room_info: Dictionary) -> void:
	rpc_id(player_id, "room_creation_result", success, message, room_info)

func _send_room_join_result(player_id: int, success: bool, message: String, room_info: Dictionary) -> void:
	rpc_id(player_id, "room_join_result", success, message, room_info)

func _send_room_leave_result(player_id: int, success: bool, message: String) -> void:
	rpc_id(player_id, "room_leave_result", success, message)

func _send_room_update_result(player_id: int, success: bool, message: String) -> void:
	rpc_id(player_id, "room_update_result", success, message)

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
		var room: Dictionary = rooms[room_id].duplicate(true)
		room.erase("owner_id")
		room.erase("members")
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
