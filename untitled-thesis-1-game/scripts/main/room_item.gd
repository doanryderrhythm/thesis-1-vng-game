extends TextureButton
class_name RoomItem

@onready var name_label: Label = $NameLabel
@onready var room_type_label: Label = $RoomTypeLabel
@onready var players_label: Label = $PlayersLabel

var room_id: int

signal join_requested(room_id: int)

func update_room_info(_id: int, room_name: String, room_type: int, current_players: int, max_players: int) -> void:
	room_id = _id
	name_label.text = room_name
	if room_type == GameManager.LevelType.LEVEL_NORMAL:
		room_type_label.text = "NORMAL"
	elif room_type == GameManager.LevelType.LEVEL_TERRAIN:
		room_type_label.text = "TERRAIN"
	elif room_type == GameManager.LevelType.LEVEL_ICY:
		room_type_label.text = "ICY"
	else:
		push_error("Received an unknown room type: %d" % room_type)
		return
	players_label.text = "%d / %d players" % [current_players, max_players]

func _on_room_item_pressed() -> void:
	join_requested.emit(room_id)
