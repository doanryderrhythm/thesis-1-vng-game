extends Node

signal profile_loaded(success: bool)

func load_game() -> void:
	if Server.is_authenticated:
		var request_id: int = Server.fetch_profile()
		var response = await Server.profile_received
		while response[0] != request_id:
			response = await Server.profile_received
		if not response[1]:
			push_error("Could not load the account profile from the dedicated server")
			profile_loaded.emit(false)
			return
		var profile: Dictionary = response[2]
		if profile.is_empty():
			profile_loaded.emit(true)
			return
		_apply_profile(profile)
		profile_loaded.emit(true)
		return

	var loaded: bool = _load_local_game()
	profile_loaded.emit(loaded)

func _load_local_game() -> bool:
	if not FileAccess.file_exists("user://save_profile.tsis"):
		return false

	var save_file = FileAccess.open("user://save_profile.tsis", FileAccess.READ)
	if save_file == null:
		push_error("Could not open local save file (error %d)" % FileAccess.get_open_error())
		return false

	var loaded: bool = false
	while save_file.get_position() < save_file.get_length():
		var json_string = save_file.get_line()

		var json = JSON.new()
		var parse_result = json.parse(json_string)
		if not parse_result == OK:
			print("JSON Parse Error: ", json.get_error_message(), " in ", json_string, " at line ", json.get_error_line())
			continue
		if typeof(json.data) != TYPE_DICTIONARY:
			push_error("Local save data must be a JSON object")
			continue

		_apply_profile(json.data)
		loaded = true
	save_file.close()
	return loaded

func _apply_profile(node_data: Dictionary) -> void:
	GameManager.font_index = node_data["font_index"]
	ProfileManager.is_tutorial_finished = node_data["is_tutorial_finished"]

	ProfileManager.total_coins = node_data["total_coins"]
	ProfileManager.unlocked_codes.assign(node_data.get("unlocked_players", []))
	ProfileManager.unlocked_achs.assign(node_data.get("unlocked_achs", []))

	ProfileManager.player_code = node_data["equipped_player"]

	ProfileManager.normal_result_data.best_score = node_data["normal_result"]["best_score"]
	ProfileManager.normal_result_data.best_successful_phases = node_data["normal_result"]["best_phase"]
	ProfileManager.normal_result_data.best_level_reached = node_data["normal_result"]["best_level"]
	ProfileManager.normal_result_data.best_enemies_destroyed = node_data["normal_result"]["best_enemies_destroyed"]

	ProfileManager.terrain_result_data.best_score = node_data["terrain_result"]["best_score"]
	ProfileManager.terrain_result_data.best_successful_phases = node_data["terrain_result"]["best_phase"]
	ProfileManager.terrain_result_data.best_level_reached = node_data["terrain_result"]["best_level"]
	ProfileManager.terrain_result_data.best_enemies_destroyed = node_data["terrain_result"]["best_enemies_destroyed"]

	ProfileManager.icy_result_data.best_score = node_data["icy_result"]["best_score"]
	ProfileManager.icy_result_data.best_successful_phases = node_data["icy_result"]["best_phase"]
	ProfileManager.icy_result_data.best_level_reached = node_data["icy_result"]["best_level"]
	ProfileManager.icy_result_data.best_enemies_destroyed = node_data["icy_result"]["best_enemies_destroyed"]
