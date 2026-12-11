extends Control
class_name OnlineLobby

func _ready() -> void:
	RenderingServer.set_default_clear_color(Color(0.191, 0.191, 0.191, 1.0))
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
