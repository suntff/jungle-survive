extends Node

## Centralized SQLite persistence for Jungle.
## Runtime data is stored in one database: user://jungle.db.
## The former ConfigFile save is read once and migrated without being deleted.

const DATABASE_PATH := "user://jungle.db"
const LEGACY_SAVE_PATH := "user://jungle_save.cfg"
const FALLBACK_SAVE_PATH := "user://jungle_survivor.cfg"
const LEGACY_MIGRATION_KEY := "legacy_config_migrated_v1"
const CURRENT_SCHEMA_VERSION := 1

var _database: Object = null
var _available := false
var _last_error := ""
var _fallback_available := false
var _fallback_config := ConfigFile.new()


func _ready() -> void:
	_open_database()


func _exit_tree() -> void:
	close_database()


func is_available() -> bool:
	return _available or _fallback_available


func get_last_error() -> String:
	return _last_error


func _open_database() -> void:
	if not ClassDB.class_exists("SQLite"):
		_enable_fallback("SQLite extension is not installed; using built-in save storage.")
		return

	_database = ClassDB.instantiate("SQLite")
	if _database == null:
		_enable_fallback("SQLite driver could not be created; using built-in save storage.")
		return

	_database.set("path", DATABASE_PATH)
	_database.set("verbosity_level", 0)
	_database.set("foreign_keys", true)

	if not bool(_database.call("open_db")):
		var open_error := str(_database.get("error_message"))
		_database = null
		_enable_fallback("SQLite database could not be opened (%s); using built-in save storage." % open_error)
		return

	if not _initialize_schema():
		var schema_error := _last_error
		close_database()
		_enable_fallback("SQLite initialization failed (%s); using built-in save storage." % schema_error)
		return

	if not _migrate_legacy_config():
		push_warning("[Database] Legacy save migration will be retried next launch.")

	_available = true
	_last_error = ""
	print("[Database] SQLite ready: ", DATABASE_PATH)


func _set_unavailable(message: String) -> void:
	_available = false
	_last_error = message
	push_error("[Database] " + message)


func _enable_fallback(message: String) -> void:
	_fallback_available = true
	_last_error = message
	var error := _fallback_config.load(FALLBACK_SAVE_PATH)
	if error == ERR_FILE_NOT_FOUND:
		var legacy := ConfigFile.new()
		if legacy.load(LEGACY_SAVE_PATH) == OK:
			_fallback_config.set_value("settings", "difficulty", clampi(int(legacy.get_value("settings", "difficulty", 3)), 1, 5))
			_fallback_config.set_value("settings", "master_db", clampf(float(legacy.get_value("settings", "master_db", -3.0)), -24.0, 0.0))
			_fallback_config.set_value("settings", "save_records", bool(legacy.get_value("settings", "save_records", true)))
			_fallback_config.set_value("session", "last_run", legacy.get_value("session", "last_run", {}))
			var old_records: Variant = legacy.get_value("leaderboard", "top5", [])
			if old_records is Array:
				_fallback_config.set_value("leaderboard", "records", old_records)
			_save_fallback()
	elif error != OK:
		push_warning("[Save] Could not read save file: %s" % error_string(error))
	print("[Save] " + message)


func _save_fallback() -> bool:
	var error := _fallback_config.save(FALLBACK_SAVE_PATH)
	if error != OK:
		push_warning("[Save] Could not write save file: %s" % error_string(error))
		return false
	return true


func _initialize_schema() -> bool:
	var version_rows := _fetch_rows("PRAGMA user_version;")
	if version_rows.is_empty() and not _last_error.is_empty():
		return false
	var current_version := 0
	if not version_rows.is_empty():
		current_version = int(version_rows[0].get("user_version", 0))
	if current_version > CURRENT_SCHEMA_VERSION:
		_last_error = "Database schema version %d is newer than this game supports (%d)." % [current_version, CURRENT_SCHEMA_VERSION]
		return false

	var statements: Array[String] = [
		"""
		CREATE TABLE IF NOT EXISTS game_state (
			id INTEGER PRIMARY KEY CHECK (id = 1),
			difficulty INTEGER NOT NULL DEFAULT 3 CHECK (difficulty BETWEEN 1 AND 5),
			master_volume_db REAL NOT NULL DEFAULT -3.0 CHECK (master_volume_db BETWEEN -24.0 AND 0.0),
			save_records_enabled INTEGER NOT NULL DEFAULT 1 CHECK (save_records_enabled IN (0, 1)),
			last_run_score INTEGER NOT NULL DEFAULT 0 CHECK (last_run_score >= 0),
			last_run_difficulty INTEGER NOT NULL DEFAULT 3 CHECK (last_run_difficulty BETWEEN 1 AND 5),
			last_run_at TEXT NOT NULL DEFAULT ''
		);
		""",
		"""
		CREATE TABLE IF NOT EXISTS run_history (
			id INTEGER PRIMARY KEY AUTOINCREMENT,
			score INTEGER NOT NULL CHECK (score >= 0),
			difficulty INTEGER NOT NULL CHECK (difficulty BETWEEN 1 AND 5),
			played_at TEXT NOT NULL
		);
		""",
		"""
		CREATE INDEX IF NOT EXISTS idx_run_history_leaderboard
		ON run_history (score DESC, difficulty DESC, played_at ASC, id ASC);
		""",
		"""
		CREATE TABLE IF NOT EXISTS app_meta (
			meta_key TEXT PRIMARY KEY,
			meta_value TEXT NOT NULL
		);
		""",
		"INSERT OR IGNORE INTO game_state (id) VALUES (1);"
	]

	for statement in statements:
		if not _execute(statement):
			return false
	if current_version < CURRENT_SCHEMA_VERSION:
		if not _execute("PRAGMA user_version = %d;" % CURRENT_SCHEMA_VERSION):
			return false
	return true


func _execute(sql: String, bindings: Dictionary = {}) -> bool:
	if _database == null:
		_last_error = "SQLite connection is not initialized."
		return false

	var succeeded := false
	if bindings.is_empty():
		succeeded = bool(_database.call("query", sql))
	else:
		succeeded = bool(_database.call("query_with_named_bindings", sql, bindings))

	if not succeeded:
		_last_error = str(_database.get("error_message"))
		push_error("[Database] SQL query failed: %s\n%s" % [sql, _last_error])
	else:
		_last_error = ""
	return succeeded


func _fetch_rows(sql: String, bindings: Dictionary = {}) -> Array:
	if not _execute(sql, bindings):
		return []
	var result: Variant = _database.get("query_result")
	if result is Array:
		return result.duplicate(true)
	return []


func _migrate_legacy_config() -> bool:
	var migration_rows := _fetch_rows(
		"SELECT meta_value FROM app_meta WHERE meta_key = :key;",
		{"key": LEGACY_MIGRATION_KEY}
	)
	if not migration_rows.is_empty():
		return true

	var legacy := ConfigFile.new()
	var load_error := legacy.load(LEGACY_SAVE_PATH)
	if load_error != OK and load_error != ERR_FILE_NOT_FOUND:
		push_warning("[Database] Could not read the old save file: %s" % error_string(load_error))
		return false

	if not _execute("BEGIN IMMEDIATE TRANSACTION;"):
		return false

	var migration_ok := true
	if load_error == OK:
		var difficulty := clampi(int(legacy.get_value("settings", "difficulty", 3)), 1, 5)
		var legacy_music_db := float(legacy.get_value("settings", "music_db", -5.0))
		var legacy_sfx_db := float(legacy.get_value("settings", "sfx_db", -1.0))
		var legacy_master_db := ((legacy_music_db + 5.0) + (legacy_sfx_db + 1.0)) * 0.5
		var master_db := clampf(
			float(legacy.get_value("settings", "master_db", legacy_master_db)),
			-24.0,
			0.0
		)
		var save_records := bool(legacy.get_value("settings", "save_records", true))

		migration_ok = _execute(
			"""
			UPDATE game_state
			SET difficulty = :difficulty,
				master_volume_db = :master_db,
				save_records_enabled = :save_records
			WHERE id = 1;
			""",
			{
				"difficulty": difficulty,
				"master_db": master_db,
				"save_records": 1 if save_records else 0
			}
		)

		var legacy_records: Variant = legacy.get_value("leaderboard", "top5", [])
		if migration_ok and legacy_records is Array:
			for entry in legacy_records:
				if not (entry is Dictionary):
					continue
				var old_entry: Dictionary = entry
				if not old_entry.has("score"):
					continue
				var old_score := maxi(0, int(old_entry.get("score", 0)))
				var old_level := clampi(int(old_entry.get("difficulty", 3)), 1, 5)
				var old_date := str(old_entry.get("date", ""))
				if old_score <= 0:
					continue
				migration_ok = _execute(
					"""
					INSERT INTO run_history (score, difficulty, played_at)
					VALUES (:score, :difficulty, :played_at);
					""",
					{"score": old_score, "difficulty": old_level, "played_at": old_date}
				)
				if not migration_ok:
					break

		var old_last_run: Variant = legacy.get_value("session", "last_run", {})
		if migration_ok and old_last_run is Dictionary:
			var old_last_run_data: Dictionary = old_last_run
			if not old_last_run_data.is_empty():
				migration_ok = _execute(
					"""
					UPDATE game_state
					SET last_run_score = :score,
						last_run_difficulty = :difficulty,
						last_run_at = :played_at
					WHERE id = 1;
					""",
					{
						"score": maxi(0, int(old_last_run_data.get("score", 0))),
						"difficulty": clampi(int(old_last_run_data.get("difficulty", 3)), 1, 5),
						"played_at": str(old_last_run_data.get("date", ""))
					}
				)

	if migration_ok:
		migration_ok = _execute(
			"INSERT INTO app_meta (meta_key, meta_value) VALUES (:key, '1');",
			{"key": LEGACY_MIGRATION_KEY}
		)

	if not migration_ok:
		_execute("ROLLBACK;")
		return false

	return _execute("COMMIT;")


func load_state() -> Dictionary:
	if _fallback_available:
		return {
			"difficulty": int(_fallback_config.get_value("settings", "difficulty", 3)),
			"master_db": float(_fallback_config.get_value("settings", "master_db", -3.0)),
			"save_records": bool(_fallback_config.get_value("settings", "save_records", true)),
			"last_run": _fallback_config.get_value("session", "last_run", {})
		}
	if not _available:
		return {}

	var rows := _fetch_rows(
		"""
		SELECT difficulty, master_volume_db, save_records_enabled,
			last_run_score, last_run_difficulty, last_run_at
		FROM game_state
		WHERE id = 1;
		"""
	)
	if rows.is_empty():
		return {}

	var row: Dictionary = rows[0]
	var last_run: Dictionary = {}
	var last_run_at := str(row.get("last_run_at", ""))
	if not last_run_at.is_empty():
		last_run = {
			"score": int(row.get("last_run_score", 0)),
			"difficulty": int(row.get("last_run_difficulty", 3)),
			"date": last_run_at
		}

	return {
		"difficulty": int(row.get("difficulty", 3)),
		"master_db": float(row.get("master_volume_db", -3.0)),
		"save_records": int(row.get("save_records_enabled", 1)) == 1,
		"last_run": last_run
	}


func save_settings(difficulty: int, master_volume_db: float, save_records_enabled: bool) -> bool:
	if _fallback_available:
		_fallback_config.set_value("settings", "difficulty", clampi(difficulty, 1, 5))
		_fallback_config.set_value("settings", "master_db", clampf(master_volume_db, -24.0, 0.0))
		_fallback_config.set_value("settings", "save_records", save_records_enabled)
		return _save_fallback()
	if not _available:
		return false
	return _execute(
		"""
		UPDATE game_state
		SET difficulty = :difficulty,
			master_volume_db = :master_db,
			save_records_enabled = :save_records
		WHERE id = 1;
		""",
		{
			"difficulty": clampi(difficulty, 1, 5),
			"master_db": clampf(master_volume_db, -24.0, 0.0),
			"save_records": 1 if save_records_enabled else 0
		}
	)


func get_top_records(limit: int = 5) -> Array:
	if _fallback_available:
		var fallback_records: Array = _fallback_config.get_value("leaderboard", "records", [])
		fallback_records.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			if int(a.get("score", 0)) == int(b.get("score", 0)):
				return int(a.get("difficulty", 3)) > int(b.get("difficulty", 3))
			return int(a.get("score", 0)) > int(b.get("score", 0))
		)
		return fallback_records.slice(0, mini(limit, fallback_records.size()))
	if not _available:
		return []

	var safe_limit := clampi(limit, 1, 100)
	var rows := _fetch_rows(
		"""
		SELECT score, difficulty, played_at AS date
		FROM run_history
		ORDER BY score DESC, difficulty DESC, played_at ASC, id ASC
		LIMIT %d;
		""" % safe_limit
	)

	var records: Array = []
	for row in rows:
		records.append({
			"score": int(row.get("score", 0)),
			"difficulty": clampi(int(row.get("difficulty", 3)), 1, 5),
			"date": str(row.get("date", ""))
		})
	return records


func get_best_score() -> int:
	if _fallback_available:
		var records: Array = _fallback_config.get_value("leaderboard", "records", [])
		var best := 0
		for record in records:
			if record is Dictionary:
				best = maxi(best, int(record.get("score", 0)))
		return best
	if not _available:
		return 0
	var rows := _fetch_rows("SELECT COALESCE(MAX(score), 0) AS best_score FROM run_history;")
	if rows.is_empty():
		return 0
	return int(rows[0].get("best_score", 0))


func record_run(score: int, difficulty: int, played_at: String, save_to_leaderboard: bool) -> bool:
	if _fallback_available:
		var safe_score := maxi(score, 0)
		var safe_difficulty := clampi(difficulty, 1, 5)
		_fallback_config.set_value("session", "last_run", {"score": safe_score, "difficulty": safe_difficulty, "date": played_at})
		if save_to_leaderboard and safe_score > 0:
			var records: Array = _fallback_config.get_value("leaderboard", "records", [])
			records.append({"score": safe_score, "difficulty": safe_difficulty, "date": played_at})
			records.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
				if int(a.get("score", 0)) == int(b.get("score", 0)):
					return int(a.get("difficulty", 3)) > int(b.get("difficulty", 3))
				return int(a.get("score", 0)) > int(b.get("score", 0))
			)
			_fallback_config.set_value("leaderboard", "records", records.slice(0, 100))
		return _save_fallback()
	if not _available:
		return false
	if not _execute("BEGIN IMMEDIATE TRANSACTION;"):
		return false

	var safe_score := maxi(score, 0)
	var safe_difficulty := clampi(difficulty, 1, 5)
	var succeeded := _execute(
		"""
		UPDATE game_state
		SET last_run_score = :score,
			last_run_difficulty = :difficulty,
			last_run_at = :played_at
		WHERE id = 1;
		""",
		{"score": safe_score, "difficulty": safe_difficulty, "played_at": played_at}
	)

	if succeeded and save_to_leaderboard and safe_score > 0:
		succeeded = _execute(
			"""
			INSERT INTO run_history (score, difficulty, played_at)
			VALUES (:score, :difficulty, :played_at);
			""",
			{"score": safe_score, "difficulty": safe_difficulty, "played_at": played_at}
		)

	if not succeeded:
		_execute("ROLLBACK;")
		return false

	return _execute("COMMIT;")


func close_database() -> void:
	if _database != null:
		_database.call("close_db")
		_database = null
	_available = false
