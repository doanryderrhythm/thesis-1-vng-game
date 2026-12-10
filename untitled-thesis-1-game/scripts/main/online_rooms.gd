extends Control
class_name OnlineRooms

func _ready() -> void:
	RenderingServer.set_default_clear_color(Color(0.086, 0.0, 0.184, 1.0))
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
