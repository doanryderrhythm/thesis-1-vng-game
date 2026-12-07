extends ColorRect
class_name InputBox

@onready var secret_button: TextureButton = $LineEdit/SecretButton
@onready var secret_line_edit: LineEdit = $LineEdit

@onready var secret_sprite: Texture2D = preload("res://sprites/secret_password/secret.png")
@onready var non_secret_sprite: Texture2D = preload("res://sprites/secret_password/non-secret.png")

func _ready() -> void:
	if secret_button.visible == false:
		return
	
	secret_button.toggled.connect(toggle_secret)
	toggle_secret(secret_button.button_pressed)

func toggle_secret(is_secret: bool) -> void:
	secret_line_edit.secret = is_secret
	if secret_line_edit.secret:
		secret_button.texture_normal = secret_sprite
	else:
		secret_button.texture_normal = non_secret_sprite
