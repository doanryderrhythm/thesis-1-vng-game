extends Node

var network = ENetMultiplayerPeer.new()
var ip = "127.0.0.1"
var port = 1909

var token
var is_authenticated: bool = false
var next_profile_request_id: int = 0

signal profile_received(request_id: int, success: bool, profile: Dictionary)

func _ready():
	pass
	
func connect_to_server() -> void:
	is_authenticated = false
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

@rpc("any_peer") func request_profile(_request_id: int) -> void:
	pass

@rpc("any_peer") func save_profile(_profile: Dictionary) -> void:
	pass

@rpc("authority") func profile_response(request_id: int, success: bool, profile: Dictionary) -> void:
	profile_received.emit(request_id, success, profile)

@rpc("authority") func profile_save_result(success: bool, message: String) -> void:
	if not success:
		push_error("Profile save failed: " + message)
