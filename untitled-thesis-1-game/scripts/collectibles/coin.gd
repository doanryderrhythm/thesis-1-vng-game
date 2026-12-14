extends BaseCollectible
class_name Coin

func _ready() -> void:
	interact_collision.disabled = true
	if online_collectible_id >= 0:
		linear_velocity = online_initial_velocity
	else:
		linear_velocity = Vector2(
			randf_range(-700, 700),
			randf_range(-700, 700)
		)

func take_effect() -> void:
	GameManager.add_coin(1)
	if is_instance_valid(self):
		queue_free()
	pass

func _on_interact_area_2d_interact(_area: Area2D) -> void:
	try_collect(_area)

func get_collectible_audio() -> AudioStreamWAV:
	return AudioStorer.coin_collect
