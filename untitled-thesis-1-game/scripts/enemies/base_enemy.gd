extends BaseCharacter
class_name BaseEnemy

const ENEMY_TRANSFORM_SYNC_INTERVAL: float = 0.1
const REMOTE_INTERPOLATION_SPEED: float = 12.0

var damage: float
var online_enemy_id: int = -1
var remote_target_position: Vector2
var remote_target_rotation: float = 0.0
var transform_sync_elapsed: float = 0.0
var network_health: float = -1.0

@onready var sprite: Sprite2D = $Sprite2D

@onready var shoot_markers_storer = $ShootingMarkers
var shoot_markers: Array[Marker2D]

@export var enemy_stats: EnemyStats

@onready var shoot_delay_timer: Timer = $ShootingDelayTimer
@onready var navigation_timer: Timer = $NavigationTimer

var is_moving: bool = false
@onready var navigation_agent: NavigationAgent2D = $NavigationAgent2D
var goal: Node2D

@onready var anim: AnimationPlayer = $AnimationPlayer
@onready var shoot_audio: AudioStreamPlayer2D = $ShootAudio
@onready var hurt_audio: AudioStreamPlayer2D = $HurtAudio
@onready var dead_audio: AudioStreamPlayer2D = $DeadAudio

@onready var enemy_killed_particles: PackedScene = preload("res://effects/killed_particles.tscn")

@onready var reward_listener: RewardListener = load("res://resources/rewards/reward_listener.tres")

@onready var health_bar_sub_viewport: EnemyHealthBar = $HealthBarSubViewport/EnemyHealthBar
@onready var health_bar_sprite: Sprite2D = $HealthBarViewport

func _ready() -> void:
	anim.play("default")
	health = network_health if network_health >= 0.0 else enemy_stats.health
	damage = enemy_stats.damage
	health_bar_sub_viewport.set_up_health(enemy_stats.health, health)
	GameManager.online_host_changed.connect(_on_online_host_changed)
	
	dead.connect(GameManager.deduct_enemies)
	goal = GameManager.player
	if GameManager.is_online_session() and GameManager.is_online_enemy_authority():
		var player_spawner: OnlinePlayerSpawner = get_tree().current_scene.find_child(
			"OnlinePlayers"
		) as OnlinePlayerSpawner
		if is_instance_valid(player_spawner):
			var chase_targets: Array[Node2D] = player_spawner.get_chase_targets()
			if not chase_targets.is_empty():
				goal = chase_targets.pick_random()
	
	if !is_instance_valid(goal):
		if is_instance_valid(self):
			queue_free()
		return

	navigation_agent.target_position = goal.global_transform.origin
	remote_target_position = global_position
	remote_target_rotation = global_rotation
	
	for marker in shoot_markers_storer.get_children():
		shoot_markers.push_back(marker)

	shoot_delay_timer.wait_time = enemy_stats.shoot_delay
	check_move()
	pass

func _on_online_host_changed(_previous_host_id: int, _new_host_id: int) -> void:
	if not GameManager.is_online_session() or not GameManager.is_online_enemy_authority():
		return
	var player_spawner: OnlinePlayerSpawner = get_tree().current_scene.find_child(
		"OnlinePlayers"
	) as OnlinePlayerSpawner
	if is_instance_valid(player_spawner):
		var chase_targets: Array[Node2D] = player_spawner.get_chase_targets()
		if not chase_targets.is_empty():
			goal = chase_targets.pick_random()
			navigation_agent.target_position = goal.global_transform.origin

func check_move() -> void:
	if not is_moving:
		sprite.modulate = enemy_stats.enemy_color
		navigation_agent.process_mode = Node.PROCESS_MODE_DISABLED
	else:
		sprite.modulate = enemy_stats.enemy_color_moving
		navigation_agent.process_mode = Node.PROCESS_MODE_INHERIT

func take_damage(_damage: float) -> void:
	if is_dead:
		return
	if GameManager.is_online_session():
		if not GameManager.is_online_enemy_authority():
			_request_online_enemy_damage(_damage)
			return

	health = maxf(health - _damage, 0.0)
	health_bar_sub_viewport.change_health(health)
	if GameManager.is_online_session():
		_publish_online_enemy_health()
	GameManager.add_score(1)
	anim.play("hurt")
	hurt_audio.play()
	if health <= 0:
		is_dead = true
		_notify_online_enemy_killed()
		GameManager.add_score(20)
		
		EventBus.enemy_destroyed.emit(1)
		EventBus.enemy_destroyed_shoot.emit(1)
		
		dead_audio.play()
		spawn_killed_particles()
		throw_reward()
		var parent = get_tree().current_scene
		dead_audio.reparent(parent)
		queue_free()
		call_deferred("emit_dead_signal")

func _process(_delta: float) -> void:
	if is_instance_valid(goal) \
		and (not GameManager.is_online_session() or GameManager.is_online_enemy_authority()):
		look_at(goal.global_position)
	
	health_bar_sprite.rotation = -rotation

func _physics_process(_delta: float) -> void:
	if GameManager.is_online_session():
		if not GameManager.is_online_enemy_authority():
			var weight: float = 1.0 - exp(-REMOTE_INTERPOLATION_SPEED * _delta)
			global_position = global_position.lerp(remote_target_position, weight)
			global_rotation = lerp_angle(global_rotation, remote_target_rotation, weight)
			return
		if online_enemy_id >= 0:
			transform_sync_elapsed += _delta
			if transform_sync_elapsed >= ENEMY_TRANSFORM_SYNC_INTERVAL:
				transform_sync_elapsed = 0.0
				var error: Error = Server.rpc_id(
					1,
					"update_enemy_transform",
					GameManager.current_id_x,
					GameManager.current_id_y,
					online_enemy_id,
					global_position,
					global_rotation
				)
				if error != OK:
					push_error("Could not send enemy movement (error %d)" % error)

	var current_position: Vector2 = self.global_transform.origin
	var next_path_position: Vector2 = navigation_agent.get_next_path_position()
	var new_velocity: Vector2 = current_position.direction_to(next_path_position)
	navigation_agent.set_velocity(new_velocity)

func shoot_bullets() -> void:
	shoot_audio.play()
	for i in range(shoot_markers.size()):
		var bullet: BaseBullet = ObjectPoolManager.get_bullet_from_enemy_pool()
		if bullet == null or !is_instance_valid(bullet):
			return
		bullet.global_position = shoot_markers[i].global_position
		bullet.texture = enemy_stats.bullet_stats.texture
		bullet.speed = randf_range(
			enemy_stats.bullet_stats.min_speed,
			enemy_stats.bullet_stats.max_speed
			)
		bullet.angle = atan2(
			(shoot_markers[i].global_position.y - global_position.y),
			(shoot_markers[i].global_position.x - global_position.x)
			)
		bullet.damage = enemy_stats.bullet_stats.damage
		bullet.reenable_bullet()
		if is_moving:
			bullet.modulate = enemy_stats.bullet_stats.bullet_color_moving
		else:
			bullet.modulate = enemy_stats.bullet_stats.bullet_color
		
		var parent = get_tree().current_scene.find_child(ValueStorer.bullets_node)
		bullet.reparent(parent)
		if GameManager.is_online_session():
			var error: Error = Server.rpc_id(
				1,
				"request_enemy_bullet",
				GameManager.current_id_x,
				GameManager.current_id_y,
				bullet.global_position,
				bullet.speed,
				bullet.angle,
				bullet.damage,
				bullet.texture.resource_path,
				bullet.angular_velocity,
				bullet.modulate
			)
			if error != OK:
				push_error("Could not send enemy bullet (error %d)" % error)

func _on_shooting_delay_timer_timeout() -> void:
	if GameManager.is_online_session() and not GameManager.is_online_enemy_authority():
		return
	shoot_bullets()
	pass # Replace with function body.

func _on_navigation_timer_timeout() -> void:
	if goal != null:
		navigation_agent.target_position = goal.global_transform.origin
		navigation_timer.start()
	pass # Replace with function body.

func _on_navigation_agent_2d_velocity_computed(safe_velocity: Vector2) -> void:
	velocity = velocity.move_toward(safe_velocity * enemy_stats.movement_speed, 10.0)
	move_and_slide()
	pass # Replace with function body.

func spawn_killed_particles() -> void:
	var killed_particles = enemy_killed_particles.instantiate()
	killed_particles.color = sprite.modulate
	killed_particles.global_position = global_position
	
	var parent = get_tree().current_scene.find_child(ValueStorer.enemy_particles_node)
	if parent:
		parent.add_child(killed_particles)

func hurt(area: Area2D) -> void:
	if is_dead:
		return
		
	var temp = area
	while temp.get_parent() != null:
		temp = temp.get_parent()
		if temp is BaseCharacter:
			break
	if temp is Player:
		if GameManager.is_online_session() and not GameManager.is_online_enemy_authority():
			_request_online_enemy_damage(enemy_stats.health + 1.0)
			return
		is_dead = true
		_notify_online_enemy_killed()
		GameManager.add_score(100)
		
		EventBus.enemy_destroyed.emit(1)
		EventBus.enemy_destroyed_dash.emit(1)
		
		AchievementManager.enemies_destroyed_dash_same += 1
		dead_audio.play()
		var parent = get_tree().current_scene
		dead_audio.reparent(parent)
		spawn_killed_particles()
		throw_reward()
		queue_free()
		call_deferred("emit_dead_signal")
	else:
		take_damage(5.0)

func throw_reward() -> void:
	var total_value: int = 0
	for reward in reward_listener.rewards:
		total_value += reward.rate
	
	var random_value: int = randi_range(1, total_value + ValueStorer.reward_random_extra)
	var compare_value: int = 0
	for reward in reward_listener.rewards:
		compare_value += reward.rate
		if random_value <= compare_value:
			instantiate_reward(reward.collectible_id, reward.collectible)
			return
	pass

func instantiate_reward(id: String, reward: PackedScene) -> void:
	if id == "":
		return
	
	var num: int = 1
	if id == "coin":
		num = randi_range(1, 10)
	
	for i in range(num):
		if GameManager.is_online_session():
			GameManager.spawn_online_collectible(reward, global_position)
		else:
			var reward_scene = reward.instantiate()
			var parent = get_tree().current_scene.find_child(ValueStorer.rewards_node)
			if parent:
				parent.call_deferred("add_child", reward_scene)
				reward_scene.position = self.position

func emit_dead_signal() -> void:
	dead.emit()

func receive_network_transform(enemy_position: Vector2, enemy_rotation: float) -> void:
	remote_target_position = enemy_position
	remote_target_rotation = enemy_rotation

func receive_network_health(enemy_health: float) -> void:
	health = enemy_health
	health_bar_sub_viewport.change_health(health)

func _request_online_enemy_damage(_damage: float) -> void:
	if online_enemy_id < 0:
		return
	var error: Error = Server.rpc_id(
		1,
		"request_enemy_damaged",
		GameManager.current_id_x,
		GameManager.current_id_y,
		online_enemy_id,
		_damage
	)
	if error != OK:
		push_error("Could not send enemy damage (error %d)" % error)

func _publish_online_enemy_health() -> void:
	if online_enemy_id < 0:
		return
	var error: Error = Server.rpc_id(
		1,
		"request_enemy_health_update",
		GameManager.current_id_x,
		GameManager.current_id_y,
		online_enemy_id,
		health
	)
	if error != OK:
		push_error("Could not send enemy health (error %d)" % error)

func _notify_online_enemy_killed() -> void:
	if not GameManager.is_online_session() or online_enemy_id < 0:
		return

	GameManager.mark_online_enemy_killed(online_enemy_id)
	var error: Error = Server.rpc_id(
		1,
		"request_enemy_killed",
		GameManager.current_id_x,
		GameManager.current_id_y,
		online_enemy_id
	)
	if error != OK:
		push_error("Could not send enemy kill (error %d)" % error)

func _exit_tree() -> void:
	if GameManager.online_host_changed.is_connected(_on_online_host_changed):
		GameManager.online_host_changed.disconnect(_on_online_host_changed)
	GameManager.unregister_online_enemy(online_enemy_id, self)
