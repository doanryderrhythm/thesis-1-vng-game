extends CPUParticles2D
class_name EnemySpawnEffects

var enemy_scene: PackedScene

var first_point: Vector2
var last_point: Vector2

var is_moving: bool = false
var movement_assigned: bool = false
var online_enemy_id: int = -1
var network_health: float = -1.0

@onready var glow: Sprite2D = $Glow

var inst_enemy: BaseEnemy = null

@onready var anim_player: AnimationPlayer = $AnimationPlayer

func _ready() -> void:
	anim_player.play("default")
	if not movement_assigned:
		is_moving = randf() > 0.5
	
	inst_enemy = enemy_scene.instantiate()
	if network_health >= 0.0:
		inst_enemy.network_health = network_health
	if is_moving:
		color = inst_enemy.enemy_stats.enemy_color_moving
	else:
		color = inst_enemy.enemy_stats.enemy_color
	glow.self_modulate = color
	
	emitting = true
	pass

func spawn_enemy() -> void:
	GameManager.current_enemies_num += 1
	var parent = get_tree().current_scene.find_child(ValueStorer.enemies_node)
	if parent == null:
		push_error("Enemies node not found!")
		return

	inst_enemy.position = self.position
	inst_enemy.is_moving = is_moving
	inst_enemy.online_enemy_id = online_enemy_id
	
	parent.call_deferred("add_child", inst_enemy)
	GameManager.register_online_enemy(online_enemy_id, inst_enemy)

func _on_wait_timer_timeout() -> void:
	spawn_enemy()
	pass # Replace with function body.

func _on_finished() -> void:
	call_deferred("queue_free")
	pass # Replace with function body.
