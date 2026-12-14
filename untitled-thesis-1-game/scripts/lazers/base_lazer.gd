extends Node2D
class_name BaseLazer

@onready var raycast_A: RayCast2D = $RayCasts/RayCastA
@onready var raycast_B: RayCast2D = $RayCasts/RayCastB

@onready var point_A: Sprite2D = $LazerPoints/PointA
@onready var point_B: Sprite2D = $LazerPoints/PointB

@onready var warning_lazer: Line2D = $WarningLazer
@onready var finish_lazer: Line2D = $FinishLazer
@onready var glow_lazer: Line2D = $GlowLazer

@onready var warning_timer: Timer = $WarningTimer
@onready var finish_timer: Timer = $FinishTimer

@onready var lazer_hit_collision: CollisionShape2D = $HitArea2D/CollisionShape2D

@onready var lazer_shoot_audio: AudioStreamPlayer2D = $LazerShootAudio

var is_spawned: bool = false;

var warning_timer_value: float = 1.5
var finish_timer_value: float = 1
var online_weapon_id: int = -1

@onready var anim_player: AnimationPlayer = $AnimationPlayer

var damage: float = 12.5

func _ready() -> void:
	lazer_hit_collision.disabled = true
	
	warning_timer.wait_time = warning_timer_value
	warning_timer.one_shot = true
	finish_timer.wait_time = finish_timer_value
	finish_timer.one_shot = true
	
	warning_timer.start()

func _process(_delta: float) -> void:
	warning_lazer.default_color = Color(1, 1, 1, 0.5 * (1 - warning_timer.time_left / warning_timer_value))
	pass

func _physics_process(_delta: float) -> void:
	if _is_remote_online_weapon():
		return
	if raycast_A.is_colliding() and raycast_B.is_colliding() and !is_spawned:
		var pos_A = raycast_A.get_collision_point()
		var pos_B = raycast_B.get_collision_point()
		apply_network_geometry(pos_A, pos_B)
		if GameManager.is_online_session():
			_get_room().publish_lazer_geometry(online_weapon_id, pos_A, pos_B)

func apply_network_geometry(pos_A: Vector2, pos_B: Vector2) -> void:
	point_A.position = to_local(pos_A)
	point_B.position = to_local(pos_B)
	anim_player.play("default")
	warning_lazer.clear_points()
	warning_lazer.add_point(to_local(pos_A))
	warning_lazer.add_point(to_local(pos_B))
	finish_lazer.clear_points()
	finish_lazer.add_point(to_local(pos_A))
	finish_lazer.add_point(to_local(pos_B))
	glow_lazer.clear_points()
	glow_lazer.add_point(to_local(pos_A))
	glow_lazer.add_point(to_local(pos_B))
	lazer_hit_collision.shape.a = to_local(pos_A)
	lazer_hit_collision.shape.b = to_local(pos_B)
	is_spawned = true

func _on_warning_timer_timeout() -> void:
	if _is_remote_online_weapon():
		return
	if GameManager.is_online_session():
		_get_room().publish_weapon_activation(online_weapon_id, Room.WeaponType.LAZER)
	activate(true)

func activate(start_finish_timer: bool) -> void:
	finish_lazer.visible = true
	finish_lazer.process_mode = Node.PROCESS_MODE_INHERIT
	glow_lazer.visible = true
	glow_lazer.process_mode = Node.PROCESS_MODE_INHERIT
	if start_finish_timer:
		finish_timer.start()
	lazer_shoot_audio.play()
	
	lazer_hit_collision.disabled = false
	pass # Replace with function body.

func receive_network_activation() -> void:
	activate(false)

func _on_finish_timer_timeout() -> void:
	if _is_remote_online_weapon():
		return
	if GameManager.is_online_session():
		_get_room().publish_weapon_removal(online_weapon_id, false, global_position)
	queue_free()
	pass # Replace with function body.

func _is_remote_online_weapon() -> bool:
	return online_weapon_id >= 0 and GameManager.is_online_session() \
		and not GameManager.is_online_enemy_authority()

func _get_room() -> Room:
	return get_parent().get_parent() as Room
