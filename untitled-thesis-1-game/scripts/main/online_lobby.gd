extends Control
class_name OnlineLobby

@onready var title_label: Label = $LobbyUI/Title
@onready var room_name_label: Label = $LobbyUI/RoomName
@onready var room_name_input: LineEdit = $LobbyUI/NewRoomPanel/VBoxContainer/RoomNameInputBox/LineEdit
@onready var update_room_button: Button = $LobbyUI/NewRoomPanel/CreateRoomButton
@onready var status_label: Label = $LobbyUI/PlayersInfoPanel/VBoxContainer/StatusLabel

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

func _ready() -> void:
	RenderingServer.set_default_clear_color(Color(0.191, 0.191, 0.191, 1.0))
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	room_type_normal.pressed.connect(_on_room_type_normal_pressed)
	room_type_terrain.pressed.connect(_on_room_type_terrain_pressed)
	room_type_icy.pressed.connect(_on_room_type_icy_pressed)
	update_room_button.pressed.connect(_on_update_room_pressed)
	update_room_button.visible = false
	Server.room_details_changed.connect(_on_room_details_changed)
	Server.room_update_completed.connect(_on_room_update_completed)
	if not Server.current_room.is_empty():
		_update_room_info(Server.current_room)
	else:
		push_error("Cannot update the room without joining a room first")

func _exit_tree() -> void:
	if Server.room_details_changed.is_connected(_on_room_details_changed):
		Server.room_details_changed.disconnect(_on_room_details_changed)
	if Server.room_update_completed.is_connected(_on_room_update_completed):
		Server.room_update_completed.disconnect(_on_room_update_completed)

func _on_room_details_changed(room_info: Dictionary) -> void:
	_update_room_info(room_info)

func _update_room_info(room_info: Dictionary) -> void:
	update_room_button.visible = false
	var room_name: Variant = room_info.get("room_name")
	var host_id: Variant = room_info.get("host_id")
	var room_type: Variant = room_info.get("room_type")
	var current_players: Variant = room_info.get("current_players")
	var max_players: Variant = room_info.get("max_players")
	var players: Variant = room_info.get("players")
	if typeof(room_name) != TYPE_STRING \
		or typeof(host_id) != TYPE_INT \
		or typeof(room_type) != TYPE_INT \
		or typeof(current_players) != TYPE_INT \
		or typeof(max_players) != TYPE_INT \
		or typeof(players) != TYPE_ARRAY \
		or room_type < GameManager.LevelType.LEVEL_NORMAL \
		or room_type > GameManager.LevelType.LEVEL_ICY \
		or current_players != players.size() \
		or current_players > max_players \
		or players.size() > player_labels.size():
		push_error("Received invalid room details from the game server")
		return

	for player_name in players:
		if typeof(player_name) != TYPE_STRING:
			push_error("Received an invalid player name in room details")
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
