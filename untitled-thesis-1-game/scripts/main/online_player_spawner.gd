extends Node2D
class_name OnlinePlayerSpawner

const spawn_radius: float = 180.0
const transform_sync_interval: float = 0.05
const remote_interpolation_speed: float = 12.0
const player_sprite_rotation_offset: float = PI / 2.0
const remote_name_label_offset: Vector2 = Vector2(-130.0, -95.0)

@onready var player_listener: PlayerListener = preload("res://resources/player/player_listener.tres")

var remote_avatars: Dictionary = {}
var remote_name_labels: Dictionary = {}
var remote_positions: Dictionary = {}
var remote_rotations: Dictionary = {}
var is_online_game: bool = false
var transform_sync_elapsed: float = 0.0

func _ready() -> void:
	is_online_game = Server.is_authenticated and not Server.current_room.is_empty()
	Server.remote_player_transform_received.connect(_on_remote_player_transform_received)
	Server.remote_player_bullet_received.connect(_on_remote_player_bullet_received)
	Server.enemy_bullet_received.connect(_on_enemy_bullet_received)
	Server.room_details_changed.connect(_on_room_details_changed)
	Server.online_player_death_state_changed.connect(_on_online_player_death_state_changed)
	call_deferred("_spawn_players")

func _exit_tree() -> void:
	if Server.remote_player_transform_received.is_connected(_on_remote_player_transform_received):
		Server.remote_player_transform_received.disconnect(_on_remote_player_transform_received)
	if Server.remote_player_bullet_received.is_connected(_on_remote_player_bullet_received):
		Server.remote_player_bullet_received.disconnect(_on_remote_player_bullet_received)
	if Server.enemy_bullet_received.is_connected(_on_enemy_bullet_received):
		Server.enemy_bullet_received.disconnect(_on_enemy_bullet_received)
	if Server.room_details_changed.is_connected(_on_room_details_changed):
		Server.room_details_changed.disconnect(_on_room_details_changed)
	if Server.online_player_death_state_changed.is_connected(
		_on_online_player_death_state_changed
	):
		Server.online_player_death_state_changed.disconnect(
			_on_online_player_death_state_changed
		)

func _process(delta: float) -> void:
	_update_remote_avatars(delta)
	_send_local_transform(delta)

func _spawn_players() -> void:
	if not is_online_game:
		return

	var players: Array[Dictionary] = Server.starting_players.duplicate(true)
	if players.size() <= 1:
		return
	if GameManager.player == null or not is_instance_valid(GameManager.player):
		push_error("Cannot spawn online players because the local player is missing")
		return

	players.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return a["player_id"] < b["player_id"]
	)

	var local_player_index: int = -1
	var local_peer_id: int = multiplayer.get_unique_id()
	for index in players.size():
		if players[index]["player_id"] == local_peer_id:
			local_player_index = index
			break
	if local_player_index == -1:
		push_error("The online player list does not contain this client")
		return

	var spawn_positions: Array[Vector2] = []
	for index in players.size():
		var angle: float = -PI / 2.0 + TAU * float(index) / float(players.size())
		spawn_positions.append(Vector2.from_angle(angle) * spawn_radius)

	GameManager.player.position = spawn_positions[local_player_index]
	for index in players.size():
		if index == local_player_index:
			continue

		var player_info: Dictionary = players[index]
		var peer_id: int = player_info["player_id"]
		var player_code: String = player_info["player_code"]
		var player_name: String = player_info["player_name"]
		var stats: PlayerStats = _get_player_stats(player_code, peer_id)
		if stats == null:
			continue

		var avatar := Sprite2D.new()
		avatar.name = "RemotePlayer_%d" % peer_id
		avatar.texture = stats.sprite
		avatar.position = spawn_positions[index]
		avatar.rotation = player_sprite_rotation_offset
		avatar.z_index = 1
		add_child(avatar)
		remote_avatars[peer_id] = avatar
		remote_positions[peer_id] = avatar.global_position
		remote_rotations[peer_id] = 0.0

		var name_label := Label.new()
		name_label.text = player_name
		name_label.theme = preload("res://themes/text_theme.tres")
		name_label.position = avatar.position + remote_name_label_offset
		name_label.size = Vector2(260.0, 40.0)
		name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		name_label.add_theme_font_size_override("font_size", 32)
		name_label.z_index = avatar.z_index + 1
		add_child(name_label)
		remote_name_labels[peer_id] = name_label

func _send_local_transform(delta: float) -> void:
	if not is_online_game or remote_avatars.is_empty() or GameManager.player == null:
		return

	transform_sync_elapsed += delta
	if transform_sync_elapsed < transform_sync_interval:
		return
	transform_sync_elapsed = 0.0

	var error: Error = Server.rpc_id(
		1,
		"update_player_transform",
		GameManager.player.global_position,
		GameManager.player.global_rotation
	)
	if error != OK:
		is_online_game = false
		push_error("Could not send player movement (error %d)" % error)

func _on_remote_player_transform_received(
	player_id: int, position: Vector2, rotation: float) -> void:
	if remote_avatars.has(player_id):
		remote_positions[player_id] = position
		remote_rotations[player_id] = rotation

func _on_online_player_death_state_changed(
	player_id: int, _all_players_dead: bool) -> void:
	if not remote_avatars.has(player_id):
		return

	var avatar: Sprite2D = remote_avatars[player_id]
	if is_instance_valid(avatar):
		avatar.visible = false
		var name_label: Label = remote_name_labels[player_id]
		if is_instance_valid(name_label):
			name_label.visible = false

func _on_room_details_changed(room_info: Dictionary) -> void:
	if not is_online_game:
		return

	var player_ids: Variant = room_info.get("player_ids")
	if typeof(player_ids) != TYPE_ARRAY:
		push_error("Received invalid player list from the game server")
		return

	var active_player_ids: Dictionary = {}
	for player_id in player_ids:
		if typeof(player_id) != TYPE_INT:
			push_error("Received invalid player ID from the game server")
			return
		active_player_ids[player_id] = true

	var remaining_players: Array[Dictionary] = []
	for player_info in Server.starting_players:
		if active_player_ids.has(player_info.get("player_id")):
			remaining_players.append(player_info)
	Server.starting_players = remaining_players

	for player_id in remote_avatars.keys():
		if active_player_ids.has(player_id):
			continue

		var avatar: Sprite2D = remote_avatars[player_id]
		if is_instance_valid(avatar):
			avatar.visible = false
			avatar.queue_free()
		var name_label: Label = remote_name_labels[player_id]
		if is_instance_valid(name_label):
			name_label.queue_free()
		remote_avatars.erase(player_id)
		remote_name_labels.erase(player_id)
		remote_positions.erase(player_id)
		remote_rotations.erase(player_id)

func _on_remote_player_bullet_received(
	_position: Vector2, _speed: float, _angle: float, _damage: float, _texture_path: String, _angular_velocity: float) -> void:
	if not is_online_game:
		return

	var bullet_texture: Texture2D = load(_texture_path) as Texture2D
	if bullet_texture == null:
		push_error("Received invalid player bullet texture: " + _texture_path)
		return

	var parent = get_tree().current_scene.find_child(ValueStorer.bullets_node)
	if parent == null:
		push_error("Bullets node not found!")
		return

	var bullet: PlayerBullet = ObjectPoolManager.get_bullet_from_player_pool()
	if bullet == null or not is_instance_valid(bullet):
		push_error("Could not allocate a remote player bullet")
		return
	bullet.global_position = _position
	bullet.texture = bullet_texture
	bullet.speed = _speed
	bullet.angle = _angle
	bullet.damage = _damage
	bullet.reenable_bullet()
	bullet.angular_velocity = _angular_velocity
	bullet.reparent(parent)

func _on_enemy_bullet_received(
	room_x: int, room_y: int,
	position: Vector2, speed: float, angle: float, damage: float,
	texture_path: String, angular_velocity: float, bullet_color: Color) -> void:
	if not is_online_game or GameManager.current_id_x != room_x or GameManager.current_id_y != room_y:
		return

	var bullet_texture: Texture2D = load(texture_path) as Texture2D
	if bullet_texture == null:
		push_error("Received invalid enemy bullet texture: " + texture_path)
		return

	var parent = get_tree().current_scene.find_child(ValueStorer.bullets_node)
	if parent == null:
		push_error("Bullets node not found!")
		return

	var bullet: BaseBullet = ObjectPoolManager.get_bullet_from_enemy_pool()
	if bullet == null or not is_instance_valid(bullet):
		push_error("Could not allocate a remote enemy bullet")
		return
	bullet.global_position = position
	bullet.texture = bullet_texture
	bullet.speed = speed
	bullet.angle = angle
	bullet.damage = damage
	bullet.reenable_bullet()
	bullet.angular_velocity = angular_velocity
	bullet.modulate = bullet_color
	bullet.reparent(parent)

func _update_remote_avatars(delta: float) -> void:
	var weight: float = 1.0 - exp(-remote_interpolation_speed * delta)
	for peer_id in remote_avatars:
		var avatar: Sprite2D = remote_avatars[peer_id]
		var target_position: Vector2 = remote_positions[peer_id]
		var target_rotation: float = remote_rotations[peer_id] + player_sprite_rotation_offset
		avatar.global_position = avatar.global_position.lerp(target_position, weight)
		avatar.global_rotation = lerp_angle(avatar.global_rotation, target_rotation, weight)
		var name_label: Label = remote_name_labels[peer_id]
		name_label.position = avatar.position + remote_name_label_offset

func _get_player_stats(player_code: String, peer_id: int) -> PlayerStats:
	for stats in player_listener.players:
		if stats.code == player_code:
			return stats

	if player_listener.players.is_empty():
		push_error("No player characters are available for online avatars")
		return null
	if not player_code.is_empty():
		push_warning("Unknown online player character '%s'; using a placeholder" % player_code)
	return player_listener.players[posmod(peer_id, player_listener.players.size())]

func get_chase_targets() -> Array[Node2D]:
	var targets: Array[Node2D] = []
	if is_instance_valid(GameManager.player):
		targets.append(GameManager.player)
	for avatar in remote_avatars.values():
		if is_instance_valid(avatar):
			targets.append(avatar)
	return targets

func get_surviving_player_positions() -> Array[Vector2]:
	var positions: Array[Vector2] = []
	if is_instance_valid(GameManager.player) and not GameManager.player.is_dead:
		positions.append(GameManager.player.global_position)
	for avatar in remote_avatars.values():
		if is_instance_valid(avatar) and avatar.visible:
			positions.append(avatar.global_position)
	return positions
