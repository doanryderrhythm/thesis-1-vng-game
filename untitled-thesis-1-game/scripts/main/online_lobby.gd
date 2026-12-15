extends Control
class_name OnlineLobby

@onready var username_label: Label = $LobbyUI/UsernameLabel

@onready var title_label: Label = $LobbyUI/Title
@onready var room_name_label: Label = $LobbyUI/RoomName
@onready var room_name_input: LineEdit = $LobbyUI/NewRoomPanel/VBoxContainer/RoomNameInputBox/LineEdit
@onready var update_room_button: Button = $LobbyUI/NewRoomPanel/CreateRoomButton
@onready var status_label: Label = $LobbyUI/PlayersInfoPanel/VBoxContainer/StatusLabel
@onready var back_button: Button = $LobbyUI/BackButton
@onready var play_button: Button = $LobbyUI/PlayButton

@onready var room_type_normal: TextureButton = $LobbyUI/NewRoomPanel/VBoxContainer/RoomTypeSelection/HBoxContainer/RoomTypeNormal
@onready var room_type_terrain: TextureButton = $LobbyUI/NewRoomPanel/VBoxContainer/RoomTypeSelection/HBoxContainer/RoomTypeTerrain
@onready var room_type_icy: TextureButton = $LobbyUI/NewRoomPanel/VBoxContainer/RoomTypeSelection/HBoxContainer/RoomTypeIcy

@onready var player_labels: Array[Label] = [
	$LobbyUI/PlayersInfoPanel/VBoxContainer/VBoxContainer/PlayerLabel0,
	$LobbyUI/PlayersInfoPanel/VBoxContainer/VBoxContainer/PlayerLabel1,
	$LobbyUI/PlayersInfoPanel/VBoxContainer/VBoxContainer/PlayerLabel2,
	$LobbyUI/PlayersInfoPanel/VBoxContainer/VBoxContainer/PlayerLabel3,
]

var selected_room_type: GameManager.LevelType
var room_update_pending: bool = false
var room_leave_pending: bool = false
var game_start_pending: bool = false

func _ready() -> void:
	RenderingServer.set_default_clear_color(Color(0.191, 0.191, 0.191, 1.0))
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	
	MusicManager.reset_pitch()
	MusicManager.toggle_filter_effect(false)
	MusicManager.change_music(MusicManager.main_menu_music)
	
	room_type_normal.pressed.connect(_on_room_type_normal_pressed)
	room_type_terrain.pressed.connect(_on_room_type_terrain_pressed)
	room_type_icy.pressed.connect(_on_room_type_icy_pressed)
	update_room_button.pressed.connect(_on_update_room_pressed)
	back_button.pressed.connect(_on_back_button_pressed)
	play_button.pressed.connect(start_game)
	update_room_button.visible = false
	Server.room_details_changed.connect(_on_room_details_changed)
	Server.room_leave_completed.connect(_on_room_leave_completed)
	Server.room_update_completed.connect(_on_room_update_completed)
	Server.game_start_completed.connect(_on_game_start_completed)
	username_label.text = GameManager.player_name
	if not Server.current_room.is_empty():
		_update_room_info(Server.current_room)
	else:
		push_error("Cannot update the room without joining a room first")

func _exit_tree() -> void:
	if Server.room_details_changed.is_connected(_on_room_details_changed):
		Server.room_details_changed.disconnect(_on_room_details_changed)
	if Server.room_leave_completed.is_connected(_on_room_leave_completed):
		Server.room_leave_completed.disconnect(_on_room_leave_completed)
	if Server.room_update_completed.is_connected(_on_room_update_completed):
		Server.room_update_completed.disconnect(_on_room_update_completed)
	if Server.game_start_completed.is_connected(_on_game_start_completed):
		Server.game_start_completed.disconnect(_on_game_start_completed)

func _on_room_details_changed(room_info: Dictionary) -> void:
	_update_room_info(room_info)

func _update_room_info(room_info: Dictionary) -> void:
	update_room_button.visible = false
	var room_name: Variant = room_info.get("room_name")
	var host_id: Variant = room_info.get("host_id")
	var room_type: Variant = room_info.get("room_type")
	var current_players: Variant = room_info.get("current_players")
	var max_players: Variant = room_info.get("max_players")
	var player_ids: Variant = room_info.get("player_ids")
	var players: Variant = room_info.get("players")
	if typeof(room_name) != TYPE_STRING \
		or typeof(host_id) != TYPE_INT \
		or typeof(room_type) != TYPE_INT \
		or typeof(current_players) != TYPE_INT \
		or typeof(max_players) != TYPE_INT \
		or typeof(player_ids) != TYPE_ARRAY \
		or typeof(players) != TYPE_ARRAY \
		or room_type < GameManager.LevelType.LEVEL_NORMAL \
		or room_type > GameManager.LevelType.LEVEL_ICY \
		or current_players != players.size() \
		or current_players > max_players \
		or player_ids.size() != players.size() \
		or not player_ids.has(host_id) \
		or players.size() > player_labels.size():
		push_error("Received invalid room details from the game server")
		return

	for index in players.size():
		if typeof(player_ids[index]) != TYPE_INT or typeof(players[index]) != TYPE_STRING:
			push_error("Received invalid player details from the game server")
			return

	var room_type_name: String
	match room_type:
		GameManager.LevelType.LEVEL_NORMAL:
			room_type_name = "NORMAL"
		GameManager.LevelType.LEVEL_TERRAIN:
			room_type_name = "TERRAIN"
		GameManager.LevelType.LEVEL_ICY:
			room_type_name = "ICY"

	title_label.text = "Lobby - " + room_type_name
	room_name_label.text = room_name
	update_room_button.visible = host_id == multiplayer.get_unique_id()
	play_button.visible = host_id == multiplayer.get_unique_id()
	play_button.disabled = current_players < 2
	room_name_input.text = room_name
	selected_room_type = room_type
	room_type_normal.button_pressed = room_type == GameManager.LevelType.LEVEL_NORMAL
	room_type_terrain.button_pressed = room_type == GameManager.LevelType.LEVEL_TERRAIN
	room_type_icy.button_pressed = room_type == GameManager.LevelType.LEVEL_ICY
	status_label.text = "number of players: %d / %d" % [current_players, max_players]
	for index in player_labels.size():
		var player_label: Label = player_labels[index]
		player_label.visible = index < players.size()
		player_label.text = players[index] if index < players.size() else ""
		if index < player_ids.size() and player_ids[index] == host_id:
			player_label.modulate = Color.YELLOW
		else:
			player_label.modulate = Color.WHITE

func start_game() -> void:
	if game_start_pending:
		return
	if ProfileManager.player_code == "":
		push_error("Cannot start a game without a selected player")
		return

	if not Server.is_authenticated:
		push_error("Cannot start a game before connecting to the game server")
		return

	game_start_pending = true
	play_button.disabled = true
	GameManager.level_type = selected_room_type
	var error: Error = Server.rpc_id(1, "request_start_game")
	if error != OK:
		game_start_pending = false
		play_button.disabled = false
		push_error("Could not send the game start request (error %d)" % error)

func _on_game_start_completed(success: bool, message: String) -> void:
	if success:
		return

	game_start_pending = false
	play_button.disabled = false
	push_error("Could not start the game: " + message)

func _on_room_type_normal_pressed() -> void:
	selected_room_type = GameManager.LevelType.LEVEL_NORMAL

func _on_room_type_terrain_pressed() -> void:
	selected_room_type = GameManager.LevelType.LEVEL_TERRAIN

func _on_room_type_icy_pressed() -> void:
	selected_room_type = GameManager.LevelType.LEVEL_ICY

func _on_update_room_pressed() -> void:
	if room_update_pending:
		return
	if not Server.is_authenticated:
		push_error("Cannot update a room before connecting to the game server")
		return

	var room_name := room_name_input.text.strip_edges()
	if room_name.is_empty():
		push_error("Room name cannot be empty")
		return
	if room_name.length() > 40:
		push_error("Room name cannot be longer than 40 characters")
		return

	room_update_pending = true
	update_room_button.disabled = true
	var error: Error = Server.rpc_id(1, "update_room", room_name, selected_room_type)
	if error != OK:
		room_update_pending = false
		update_room_button.disabled = false
		push_error("Could not send the room update request (error %d)" % error)

func _on_room_update_completed(success: bool, message: String) -> void:
	room_update_pending = false
	update_room_button.disabled = false
	if not success:
		push_error("Room update failed: " + message)

func _on_back_button_pressed() -> void:
	if room_leave_pending:
		return
	if not Server.is_authenticated:
		push_error("Cannot leave a room before connecting to the game server")
		return

	room_leave_pending = true
	back_button.disabled = true
	var error: Error = Server.rpc_id(1, "leave_room")
	if error != OK:
		room_leave_pending = false
		back_button.disabled = false
		push_error("Could not send the room leave request (error %d)" % error)

func _on_room_leave_completed(success: bool, message: String) -> void:
	room_leave_pending = false
	back_button.disabled = false
	if not success:
		push_error("Could not leave room: " + message)
		return

	Server.current_room.clear()
	var error := get_tree().change_scene_to_file("res://scenes/main_scenes/online_rooms.tscn")
	if error != OK:
		push_error("Could not return to the online rooms (error %d)" % error)
