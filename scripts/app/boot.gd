extends Control

## The first thing that runs. It checks GitHub for a newer version of the game,
## downloads it if there is one, without downloading the whole engine,
## loads it on top of the original files, then starts the real game (main.tscn).
##
## Updates are zip files of the game's scripts/scenes. Godot loads them as a
## "resource pack": any file inside replaces the file with the same name.
##
## Limits: this file itself, project settings, and the Godot engine version can't
## be updated this way (they're already loaded by the time an update arrives).
## Changes to those need a fresh full download.
##
## Skipped when running inside the Godot editor, so development isn't affected.

const RELEASES_URL := "https://github.com/flameuurwelcome-dot/multiplayer-prototype/releases/"

const UPDATES_DIR := "user://updates/"
const INSTALLED_FILE := "user://updates/installed.json"
const MAIN_SCENE := "res://main.tscn"

@onready var loading := $LoadingScreen
var downloading: HTTPRequest


func _ready() -> void:
	loading.begin("Multiplayer Prototype")
	if OS.has_feature("editor"):
		_start_game()
		return
	_update_then_start()


func _process(_delta: float) -> void:
	if downloading:
		var total := downloading.get_body_size()
		var done := downloading.get_downloaded_bytes()
		if total > 0:
			loading.progress(float(done) / total, "%s / %s" % [String.humanize_size(done), String.humanize_size(total)])


func _update_then_start() -> void:
	var built_in_version := _read_built_in_version()
	var installed := _read_installed()
	var installed_version := int(installed.get("version", 0))

	loading.stage("Checking for updates…")
	var manifest: Dictionary = await _fetch_json(RELEASES_URL + "latest/download/version.json", 10.0)
	var latest := int(manifest.get("version", 0))
	if latest > maxi(built_in_version, installed_version):
		var downloaded: bool = await _download_update(manifest)
		if downloaded:
			installed = _read_installed()
			installed_version = int(installed.get("version", 0))
		else:
			loading.stage("Starting the current version…", -1.0, "The update download failed.")
			await get_tree().create_timer(1.5).timeout

	# Use the downloaded files if they're newer than what came with the game.
	if installed_version > built_in_version:
		var pack := UPDATES_DIR + str(installed.get("file", ""))
		if not FileAccess.file_exists(pack) or not ProjectSettings.load_resource_pack(pack, true):
			push_warning("Couldn't load update %s, using the built-in version." % pack)
	_start_game()


func _start_game() -> void:
	loading.stage("Loading the title screen…", 0.0)
	await get_tree().process_frame
	if ResourceLoader.load_threaded_request(MAIN_SCENE, "PackedScene") == OK:
		var progress := []
		while ResourceLoader.load_threaded_get_status(MAIN_SCENE, progress) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			loading.progress(progress[0], "%d%%" % floori(progress[0] * 100.0))
			await get_tree().process_frame
		if ResourceLoader.load_threaded_get_status(MAIN_SCENE) == ResourceLoader.THREAD_LOAD_LOADED:
			loading.stage("Opening the title screen…", 1.0)
			await get_tree().process_frame
			get_tree().change_scene_to_packed.call_deferred(ResourceLoader.load_threaded_get(MAIN_SCENE))
			return
	loading.stage("Couldn’t load the game.", 0.0, "Restart to try again.")


# ---------------------------------------------------------------------------
# Downloading
# ---------------------------------------------------------------------------

func _fetch_json(url: String, timeout: float) -> Dictionary:
	var http := HTTPRequest.new()
	http.timeout = timeout
	add_child(http)
	# The ?t= part asks for a fresh copy instead of a cached one.
	if http.request(url + "?t=%d" % int(Time.get_unix_time_from_system())) != OK:
		http.queue_free()
		return {}
	var response: Array = await http.request_completed # [result, code, headers, body]
	http.queue_free()
	if response[0] != HTTPRequest.RESULT_SUCCESS or response[1] != 200:
		return {}
	var data = JSON.parse_string(response[3].get_string_from_utf8())
	return data if typeof(data) == TYPE_DICTIONARY else {}


func _download_update(manifest: Dictionary) -> bool:
	var version := int(manifest.get("version", 0))
	var file_name := "update-%d.zip" % version
	var expected_sha256 := str(manifest.get("sha256", "")).to_lower()
	if version <= 0 or manifest.get("file") != file_name or expected_sha256.length() != 64 \
			or not expected_sha256.is_valid_hex_number():
		return false

	DirAccess.make_dir_recursive_absolute(UPDATES_DIR)
	var part_path := UPDATES_DIR + file_name + ".part"
	var final_path := UPDATES_DIR + file_name

	var http := HTTPRequest.new()
	http.download_file = part_path
	http.timeout = 120.0
	add_child(http)
	# Pin the download to the manifest's tag so publishing a new release cannot change it.
	if http.request(RELEASES_URL + "download/v%d/%s" % [version, file_name]) != OK:
		http.queue_free()
		return false
	loading.stage("Downloading update…")
	downloading = http
	var response: Array = await http.request_completed
	downloading = null
	http.queue_free()
	if response[0] != HTTPRequest.RESULT_SUCCESS or response[1] != 200:
		DirAccess.remove_absolute(part_path)
		return false

	# Make sure the file arrived complete and is exactly the one that was published.
	loading.stage("Verifying the update…")
	await get_tree().process_frame
	if FileAccess.get_sha256(part_path) != expected_sha256:
		DirAccess.remove_absolute(part_path)
		return false

	if FileAccess.file_exists(final_path):
		DirAccess.remove_absolute(final_path)
	if DirAccess.rename_absolute(part_path, final_path) != OK:
		return false
	_write_installed({"version": version, "file": file_name})
	_delete_old_updates(file_name)
	return true


func _delete_old_updates(keep_file: String) -> void:
	for file in DirAccess.get_files_at(UPDATES_DIR):
		if file != keep_file and file != INSTALLED_FILE.get_file():
			DirAccess.remove_absolute(UPDATES_DIR + file)


# ---------------------------------------------------------------------------
# Version bookkeeping
# ---------------------------------------------------------------------------

func _read_built_in_version() -> int:
	var file := FileAccess.open("res://version.txt", FileAccess.READ)
	return int(file.get_as_text().strip_edges()) if file else 0


func _read_installed() -> Dictionary:
	var file := FileAccess.open(INSTALLED_FILE, FileAccess.READ)
	if file == null:
		return {}
	var data = JSON.parse_string(file.get_as_text())
	return data if typeof(data) == TYPE_DICTIONARY else {}


func _write_installed(info: Dictionary) -> void:
	var file := FileAccess.open(INSTALLED_FILE, FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(info))
