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

signal profile_received(request_id: int, success: bool, profile: Dictionary)
signal logged_out
signal room_list_changed(rooms: Array[Dictionary])
signal room_creation_completed(success: bool, message: String, room_info: Dictionary)
signal room_join_completed(success: bool, message: String, room_info: Dictionary)
signal room_leave_completed(success: bool, message: String)
signal room_update_completed(success: bool, message: String)
signal room_details_changed(room_info: Dictionary)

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
		current_room = room_info
		room_details_changed.emit(room_info)

@rpc("any_peer") func request_profile(_request_id: int) -> void:
	pass

@rpc("any_peer") func save_profile(_profile: Dictionary) -> void:
	pass

@rpc("authority") func profile_response(request_id: int, success: bool, profile: Dictionary) -> void:
	profile_received.emit(request_id, success, profile)

@rpc("authority") func profile_save_result(success: bool, message: String) -> void:
	if not success:
		push_error("Profile save failed: " + message)
