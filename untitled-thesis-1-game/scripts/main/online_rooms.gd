extends Control
class_name OnlineRooms

@onready var room_item_scene: PackedScene = preload("res://scenes/main/room_item.tscn")
@onready var rooms_list_container: VBoxContainer = $OnlineRoomsUI/RoomsPanel/ScrollContainer/VBoxContainer
@onready var room_name_input: LineEdit = $OnlineRoomsUI/NewRoomPanel/VBoxContainer/RoomNameInputBox/LineEdit
@onready var create_room_button: Button = $OnlineRoomsUI/NewRoomPanel/CreateRoomButton

var selected_room_type: GameManager.LevelType
@onready var room_type_normal: TextureButton = $OnlineRoomsUI/NewRoomPanel/VBoxContainer/RoomTypeSelection/HBoxContainer/RoomTypeNormal
@onready var room_type_terrain: TextureButton = $OnlineRoomsUI/NewRoomPanel/VBoxContainer/RoomTypeSelection/HBoxContainer/RoomTypeTerrain
@onready var room_type_icy: TextureButton = $OnlineRoomsUI/NewRoomPanel/VBoxContainer/RoomTypeSelection/HBoxContainer/RoomTypeIcy

var selected_max_players: int
@onready var max_players_two: TextureButton = $"OnlineRoomsUI/NewRoomPanel/VBoxContainer/PlayerNumSelection/HBoxContainer/2P"
@onready var max_players_three: TextureButton = $"OnlineRoomsUI/NewRoomPanel/VBoxContainer/PlayerNumSelection/HBoxContainer/3P"
@onready var max_players_four: TextureButton = $"OnlineRoomsUI/NewRoomPanel/VBoxContainer/PlayerNumSelection/HBoxContainer/4P"

var room_creation_pending: bool = false
var room_join_pending: bool = false

func _ready() -> void:
	RenderingServer.set_default_clear_color(Color(0.086, 0.0, 0.184, 1.0))
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

	Server.room_list_changed.connect(_on_room_list_changed)
	Server.room_creation_completed.connect(_on_room_creation_result)
	Server.room_join_completed.connect(_on_room_join_result)
	switch_room_type(GameManager.LevelType.LEVEL_NORMAL)
	switch_max_players(2)

	if Server.is_authenticated:
		var error: Error = Server.rpc_id(1, "request_room_list")
		if error != OK:
			push_error("Could not request the online room list (error %d)" % error)
	else:
		push_error("Cannot load online rooms before connecting to the game server")

func _exit_tree() -> void:
	if Server.room_list_changed.is_connected(_on_room_list_changed):
		Server.room_list_changed.disconnect(_on_room_list_changed)
	if Server.room_creation_completed.is_connected(_on_room_creation_result):
		Server.room_creation_completed.disconnect(_on_room_creation_result)
	if Server.room_join_completed.is_connected(_on_room_join_result):
		Server.room_join_completed.disconnect(_on_room_join_result)

func switch_room_type(level_type: GameManager.LevelType) -> void:
	selected_room_type = level_type
	switch_room_type_buttons()

func switch_max_players(max_players: int) -> void:
	selected_max_players = max_players
	switch_max_players_buttons()

func switch_room_type_buttons() -> void:
	room_type_normal.button_pressed = (selected_room_type == GameManager.LevelType.LEVEL_NORMAL)
	room_type_terrain.button_pressed = (selected_room_type == GameManager.LevelType.LEVEL_TERRAIN)
	room_type_icy.button_pressed = (selected_room_type == GameManager.LevelType.LEVEL_ICY)

func switch_max_players_buttons() -> void:
	max_players_two.button_pressed = (selected_max_players == 2)
	max_players_three.button_pressed = (selected_max_players == 3)
	max_players_four.button_pressed = (selected_max_players == 4)

func create_room() -> void:
	if room_creation_pending or room_join_pending:
		return
	if not Server.is_authenticated:
		push_error("Cannot create a room before connecting to the game server")
		return

	var room_name := room_name_input.text.strip_edges()
	if room_name.is_empty():
		push_error("Room name cannot be empty")
		return
	if room_name.length() > 40:
		push_error("Room name cannot be longer than 40 characters")
		return

	room_creation_pending = true
	create_room_button.disabled = true
	var error: Error = Server.rpc_id(
		1,
		"create_room",
		room_name,
		selected_room_type,
		selected_max_players
	)
	if error != OK:
		room_creation_pending = false
		create_room_button.disabled = false
		push_error("Could not send the room creation request (error %d)" % error)

func _on_room_creation_result(success: bool, message: String, room_info: Dictionary) -> void:
	room_creation_pending = false
	create_room_button.disabled = false
	_handle_room_entry_result(success, message, room_info, "Room creation failed")

func _on_room_join_result(success: bool, message: String, room_info: Dictionary) -> void:
	room_join_pending = false
	_handle_room_entry_result(success, message, room_info, "Could not join room")

func _handle_room_entry_result(success: bool, message: String, room_info: Dictionary, failure_prefix: String) -> void:
	if not success:
		push_error(failure_prefix + ": " + message)
		return
	if typeof(room_info.get("room_id")) != TYPE_INT:
		push_error("The server returned invalid room details")
		return

	Server.current_room = room_info
	var error := get_tree().change_scene_to_file("res://scenes/main_scenes/online_lobby.tscn")
	if error != OK:
		push_error("Could not open the online lobby (error %d)" % error)

func _on_room_list_changed(rooms: Array[Dictionary]) -> void:
	for existing_item in rooms_list_container.get_children():
		existing_item.queue_free()

	for room_data: Dictionary in rooms:
		var room_id: Variant = room_data.get("room_id")
		var room_name: Variant = room_data.get("room_name")
		var room_type: Variant = room_data.get("room_type")
		var current_players: Variant = room_data.get("current_players")
		var max_players: Variant = room_data.get("max_players")
		if typeof(room_id) != TYPE_INT \
			or typeof(room_name) != TYPE_STRING \
			or typeof(room_type) != TYPE_INT \
			or typeof(current_players) != TYPE_INT \
			or typeof(max_players) != TYPE_INT:
			push_error("Received invalid room data from the game server")
			continue

		var room_item: RoomItem = room_item_scene.instantiate()
		rooms_list_container.add_child(room_item)
		room_item.update_room_info(
			room_id,
			room_name,
			room_type,
			current_players,
			max_players
		)
		room_item.join_requested.connect(_on_room_item_join_requested)

func _on_room_item_join_requested(room_id: int) -> void:
	if room_creation_pending or room_join_pending:
		return
	if not Server.is_authenticated:
		push_error("Cannot join a room before connecting to the game server")
		return
	
	room_join_pending = true
	var error: Error = Server.rpc_id(1, "join_room", room_id)
	if error != OK:
		room_join_pending = false
		push_error("Could not send the room join request (error %d)" % error)

func _on_back_button_pressed() -> void:
	var error := get_tree().change_scene_to_file("res://scenes/main_scenes/main_menu.tscn")

func _on_room_type_normal_pressed() -> void:
	switch_room_type(GameManager.LevelType.LEVEL_NORMAL)

func _on_room_type_terrain_pressed() -> void:
	switch_room_type(GameManager.LevelType.LEVEL_TERRAIN)

func _on_room_type_icy_pressed() -> void:
	switch_room_type(GameManager.LevelType.LEVEL_ICY)

func _on_two_player_pressed() -> void:
	switch_max_players(2)

func _on_three_player_pressed() -> void:
	switch_max_players(3)

func _on_four_player_pressed() -> void:
	switch_max_players(4)
