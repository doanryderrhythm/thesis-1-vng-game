extends Control
class_name OnlineLobby

@onready var title_label: Label = $LobbyUI/Title
@onready var room_name_label: Label = $LobbyUI/RoomName
@onready var status_label: Label = $LobbyUI/PlayersInfoPanel/VBoxContainer/StatusLabel
@onready var player_labels: Array[Label] = [
	$LobbyUI/PlayersInfoPanel/VBoxContainer/VBoxContainer/PlayerLabel0,
	$LobbyUI/PlayersInfoPanel/VBoxContainer/VBoxContainer/PlayerLabel1,
	$LobbyUI/PlayersInfoPanel/VBoxContainer/VBoxContainer/PlayerLabel2,
	$LobbyUI/PlayersInfoPanel/VBoxContainer/VBoxContainer/PlayerLabel3,
]

func _ready() -> void:
	RenderingServer.set_default_clear_color(Color(0.191, 0.191, 0.191, 1.0))
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	Server.room_details_changed.connect(_on_room_details_changed)
	if not Server.current_room.is_empty():
		_update_room_info(Server.current_room)

func _exit_tree() -> void:
	if Server.room_details_changed.is_connected(_on_room_details_changed):
		Server.room_details_changed.disconnect(_on_room_details_changed)

func _on_room_details_changed(room_info: Dictionary) -> void:
	_update_room_info(room_info)

func _update_room_info(room_info: Dictionary) -> void:
	var room_name: Variant = room_info.get("room_name")
	var room_type: Variant = room_info.get("room_type")
	var current_players: Variant = room_info.get("current_players")
	var max_players: Variant = room_info.get("max_players")
	var players: Variant = room_info.get("players")
	if typeof(room_name) != TYPE_STRING \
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
	status_label.text = "number of players: %d / %d" % [current_players, max_players]
	for index in player_labels.size():
		var player_label: Label = player_labels[index]
		player_label.visible = index < players.size()
		player_label.text = players[index] if index < players.size() else ""
