extends Node

const ACCOUNT_DATABASE_PATH: String = "user://accounts.json"

var player_ids: Dictionary = {}
var account_database_ready: bool = false

func _ready() -> void:
	_load_account_database()

func _load_account_database() -> void:
	if not FileAccess.file_exists(ACCOUNT_DATABASE_PATH):
		account_database_ready = true
		return
	
	var file := FileAccess.open(ACCOUNT_DATABASE_PATH, FileAccess.READ)
	if file == null:
		push_error("Could not open account database (error %d)" % FileAccess.get_open_error())
		return
	
	var parsed_data = JSON.parse_string(file.get_as_text())
	file.close()
	if typeof(parsed_data) != TYPE_DICTIONARY:
		push_error("Account database is not a valid JSON object")
		return
	
	for username in parsed_data:
		if typeof(username) != TYPE_STRING or username.is_empty() \
		or typeof(parsed_data[username]) != TYPE_DICTIONARY:
			push_error("Account database contains an invalid account record")
			return
		
		var account: Dictionary = parsed_data[username]
		if typeof(account.get("password", null)) != TYPE_STRING \
		or account["password"].is_empty() \
		or typeof(account.get("salt", null)) != TYPE_STRING \
		or account["salt"].is_empty():
			push_error("Account database contains invalid credentials for account " + username)
			return

	player_ids = parsed_data
	account_database_ready = true

func save_account_database() -> Error:
	var file := FileAccess.open(ACCOUNT_DATABASE_PATH, FileAccess.WRITE)
	if file == null:
		var open_error: Error = FileAccess.get_open_error()
		push_error("Could not open account database for writing (error %d)" % open_error)
		return open_error
	
	file.store_string(JSON.stringify(player_ids))
	file.flush()
	var write_error: Error = file.get_error()
	file.close()
	if write_error != OK:
		push_error("Could not write account database (error %d)" % write_error)
	return write_error
