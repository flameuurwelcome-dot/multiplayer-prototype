extends Node

signal status_changed(message: String)

const SOURCE_IO_COMMIT := "25b3978e366aeed1b4bdcf078394751b2d376c7a"
const SOURCE_IO_URL := "https://codeload.github.com/REDxEYE/SourceIO/zip/" + SOURCE_IO_COMMIT
const SOURCE_IO_SHA256 := "4f14fe6623ad24da3d8d8126b779d6f159aac3cbc67e0342fd67f29fa938b225"
const TOOLS := "user://model-tools"
const SCRIPT := "res://assets/importer/convert_source.py"
const AVATAR := preload("res://avatar_model.gd")

var _process_id := -1


static func find_blender() -> String:
	var windows := OS.get_name() == "Windows"
	var binary := "blender.exe" if windows else "blender"
	for dir: String in OS.get_environment("PATH").split(";" if windows else ":", false):
		var candidate := dir.trim_prefix('"').trim_suffix('"').path_join(binary)
		if FileAccess.file_exists(candidate):
			return candidate
	if windows:
		for key in ["ProgramW6432", "ProgramFiles", "LOCALAPPDATA"]:
			var path := OS.get_environment(key)
			if path.is_empty():
				continue
			var folder := path.path_join("Blender Foundation")
			if not DirAccess.dir_exists_absolute(folder):
				continue
			var installs := DirAccess.get_directories_at(folder)
			installs.sort()
			installs.reverse()
			for install: String in installs:
				var candidate := folder.path_join(install).path_join(binary)
				if FileAccess.file_exists(candidate):
					return candidate
	elif OS.get_name() == "macOS":
		var candidate := "/Applications/Blender.app/Contents/MacOS/Blender"
		if FileAccess.file_exists(candidate):
			return candidate
	return ""


func convert(source: String, blender: String) -> Dictionary:
	if blender.is_empty() or not FileAccess.file_exists(blender):
		return {"error": "Choose the Blender executable to convert a Source model."}
	if DirAccess.make_dir_recursive_absolute(TOOLS) != OK:
		return {"error": "The game could not create its conversion folder."}
	var suffix := "%s-%s" % [OS.get_process_id(), Time.get_ticks_usec()]
	var archive := TOOLS.path_join(SOURCE_IO_COMMIT + ".zip")
	var issue := await _ensure_sourceio(archive, suffix)
	if not issue.is_empty():
		return {"error": issue}
	var job := TOOLS.path_join(suffix)
	var script := job + ".py"
	var target := job + ".glb"
	var report := job + ".txt"
	var runner := FileAccess.open(script, FileAccess.WRITE)
	if not runner or not runner.store_string(FileAccess.get_file_as_string(SCRIPT)):
		return {"error": "The game could not write the Blender conversion script."}
	runner.close()
	status_changed.emit("Converting the Source model in Blender…")
	var args := PackedStringArray(["--background", "--factory-startup", "--disable-autoexec", "--python-exit-code", "2",
			"--python", ProjectSettings.globalize_path(script), "--", source, ProjectSettings.globalize_path(archive),
			ProjectSettings.globalize_path(target), ProjectSettings.globalize_path(report)])
	_process_id = OS.create_process(blender, args, false)
	if _process_id < 0:
		DirAccess.remove_absolute(script)
		return {"error": "Blender could not be started. Check the selected executable."}
	var deadline := Time.get_ticks_msec() + 180000
	while OS.is_process_running(_process_id) and Time.get_ticks_msec() < deadline:
		await get_tree().create_timer(0.13).timeout
	if OS.is_process_running(_process_id):
		OS.kill(_process_id)
	_process_id = -1
	var message := FileAccess.get_file_as_string(report) if FileAccess.file_exists(report) else ""
	var data := PackedByteArray()
	if message == "OK" and FileAccess.file_exists(target):
		var file := FileAccess.open(target, FileAccess.READ)
		if file and file.get_length() <= AVATAR.MAX_BYTES:
			data = file.get_buffer(file.get_length())
		message = AVATAR.FILE_ERROR if data.is_empty() else ""
	for path in [script, target, report]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
	if data.is_empty():
		return {"error": message.left(250) if not message.is_empty() else "Blender stopped before converting the model."}
	return {"data": data}


func _ensure_sourceio(archive: String, suffix: String) -> String:
	if FileAccess.file_exists(archive) and FileAccess.get_sha256(archive) == SOURCE_IO_SHA256:
		return ""
	status_changed.emit("Downloading SourceIO for Blender…")
	var request := HTTPRequest.new()
	request.timeout = 60.0
	request.body_size_limit = 8 * 1024 * 1024
	var partial := TOOLS.path_join(suffix + ".download")
	request.download_file = partial
	add_child(request)
	if request.request(SOURCE_IO_URL) != OK:
		request.queue_free()
		return "Could not start the SourceIO download."
	var result: Array = await request.request_completed
	request.queue_free()
	if result[0] != HTTPRequest.RESULT_SUCCESS or result[1] != 200 \
			or not FileAccess.file_exists(partial) or FileAccess.get_sha256(partial) != SOURCE_IO_SHA256:
		if FileAccess.file_exists(partial):
			DirAccess.remove_absolute(partial)
		return "Could not verify the SourceIO download. Try the import again."
	if DirAccess.rename_absolute(partial, archive) != OK:
		DirAccess.remove_absolute(partial)
		if not FileAccess.file_exists(archive) or FileAccess.get_sha256(archive) != SOURCE_IO_SHA256:
			return "Could not save the SourceIO download."
	return ""


func _exit_tree() -> void:
	if _process_id > 0 and OS.is_process_running(_process_id):
		OS.kill(_process_id)
