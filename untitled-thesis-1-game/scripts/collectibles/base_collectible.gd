extends RigidBody2D
class_name BaseCollectible

@onready var interact_collision: CollisionShape2D = $InteractArea2D/CollisionShape2D
var current_time: float = 0
var online_collectible_id: int = -1
var online_initial_velocity: Vector2 = Vector2.ZERO
var pickup_pending: bool = false

func _ready() -> void:
	interact_collision.disabled = true

func _process(delta: float) -> void:
	current_time += delta
	if current_time >= ValueStorer.reward_enable_time and interact_collision.disabled:
		interact_collision.disabled = false

func take_effect() -> void:
	pass

func _on_interact_area_2d_interact(_area: Area2D) -> void:
	try_collect(_area)

func try_collect(area: Area2D) -> void:
	var audio: AudioStreamWAV = get_collectible_audio()
	if GameManager.is_online_session():
		if pickup_pending:
			return
		if online_collectible_id < 0:
			return
		pickup_pending = true
		interact_collision.set_deferred("disabled", true)
		if not GameManager.request_online_collectible_pickup(self):
			pickup_pending = false
			interact_collision.set_deferred("disabled", false)
			return
		return

	take_effect()
	if audio != null:
		play_audio(audio, area)

func get_collectible_audio() -> AudioStreamWAV:
	return AudioStorer.collectible_collect

func on_online_collected(player_id: int) -> void:
	if player_id == multiplayer.get_unique_id():
		take_effect()
		var audio: AudioStreamWAV = get_collectible_audio()
		if audio != null and is_instance_valid(GameManager.player):
			GameManager.player._collectible_audio.stream = audio
			GameManager.player._collectible_audio.play()
	queue_free()

func play_audio(_audio: AudioStreamWAV, _area: Area2D) -> void:
	var temp = _area
	while temp.get_parent() != null:
		temp = temp.get_parent()
		if temp is Player:
			break
	if temp is Player:
		temp._collectible_audio.stream = _audio
		temp._collectible_audio.play()
	pass
