extends Node2D
class_name BigSpike

@onready var spike_ready: AnimatedSprite2D = $SpikeReady
@onready var spike_spawn: Sprite2D = $SpikeSpawn
@onready var spike_blur: Sprite2D = $SpikeBlur

@onready var spawn_collider: CollisionShape2D = $HitArea2D/CollisionShape2D

@onready var anim_player: AnimationPlayer = $AnimationPlayer

var damage: float = 7.5

var ready_timer: float
var spawn_timer: float
var current_timer: float = 0
var online_weapon_id: int = -1

enum SpikeState {
	READY,
	SPAWN,
}

var state: SpikeState = SpikeState.READY

func _ready() -> void:
	spike_ready.play("default")
	
	spike_spawn.visible = false
	spike_blur.visible = false
	spawn_collider.disabled = true

func _process(delta: float) -> void:
	if _is_remote_online_weapon():
		return

	current_timer += delta
	if state == SpikeState.READY and current_timer >= ready_timer:
		if GameManager.is_online_session():
			_get_room().publish_weapon_activation(online_weapon_id, Room.WeaponType.SPIKE)
		activate()
	elif state == SpikeState.SPAWN and current_timer >= spawn_timer:
		if GameManager.is_online_session():
			_get_room().publish_weapon_removal(online_weapon_id, false, global_position)
		queue_free()

func activate() -> void:
	if state != SpikeState.READY:
		return
	anim_player.play("default")
	current_timer -= ready_timer
	state = SpikeState.SPAWN
	spike_spawn.visible = true
	spike_blur.visible = true
	spawn_collider.disabled = false

func receive_network_activation() -> void:
	activate()

func _is_remote_online_weapon() -> bool:
	return online_weapon_id >= 0 and GameManager.is_online_session() \
		and not GameManager.is_online_enemy_authority()

func _get_room() -> Room:
	return get_parent().get_parent() as Room
