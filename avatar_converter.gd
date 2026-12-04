extends Node

signal status_changed(message: String)

const SOURCE_IO_COMMIT := "25b3978e366aeed1b4bdcf078394751b2d376c7a"
const SOURCE_IO_URL := "https://codeload.github.com/REDxEYE/SourceIO/zip/" + SOURCE_IO_COMMIT
const SOURCE_IO_SHA256 := "4f14fe6623ad24da3d8d8126b779d6f159aac3cbc67e0342fd67f29fa938b225"
const TOOLS := "user://model-tools"
const SCRIPT := "res://assets/importer/convert_source.py"
const AVATAR := preload("res://avatar_model.gd")

const Toolchain := preload("res://avatar_tools.gd")

var _tools: Toolchain


func _ready() -> void:
	_tools = Toolchain.new()
	_tools.status_changed.connect(status_changed.emit)
	add_child(_tools)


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


func inspect_workshop(workshop: Dictionary, blender: String) -> Dictionary:
	return await _run_job({
		"mode": "inspect", "primary": workshop.primary,
		"dependencies": Array(workshop.get("dependencies", [])),
		"cache": ProjectSettings.globalize_path(TOOLS.path_join("workshop/prepared"))
	}, blender, "Reading player models…")


func convert(source: String, blender: String, roots := PackedStringArray(), mounts := PackedStringArray(),
		skin := 0, bodygroups := {}) -> Dictionary:
	return await _run_job({
		"mode": "convert", "source": source, "roots": Array(roots), "mounts": Array(mounts),
		"skin": skin, "bodygroups": bodygroups
	}, blender, "Converting the model and materials…")


func _run_job(job: Dictionary, blender: String, message: String) -> Dictionary:
	if blender.is_empty() or not FileAccess.file_exists(blender):
		blender = await _tools.ensure_blender()
	if blender.is_empty():
		return {"error": "Could not install portable Blender. Retry or set a Blender location."}
	var archive := TOOLS.path_join(SOURCE_IO_COMMIT + ".zip")
	if not await _tools.download(SOURCE_IO_URL, archive, 8 * 1024 * 1024,
			"Downloading SourceIO for Blender", SOURCE_IO_SHA256):
		return {"error": "Could not verify the SourceIO download. Try the import again."}
	var directory := TOOLS.path_join("job-%s-%s" % [OS.get_process_id(), Time.get_ticks_usec()])
	if DirAccess.make_dir_recursive_absolute(directory) != OK:
		return {"error": "Could not create the model conversion folder."}
	var script := directory.path_join("convert.py")
	var input := directory.path_join("job.json")
	var output := directory.path_join("model.glb")
	var report := directory.path_join("result.json")
	var result := {"error": "Blender stopped before finishing the model."}
	if _write(script, FileAccess.get_file_as_string(SCRIPT)) and _write(input, JSON.stringify(job)):
		status_changed.emit(message)
		await _tools.run(blender, ["--background", "--factory-startup", "--disable-autoexec",
			"--python-exit-code", "2", "--python", ProjectSettings.globalize_path(script), "--",
			ProjectSettings.globalize_path(input), ProjectSettings.globalize_path(archive),
			ProjectSettings.globalize_path(output), ProjectSettings.globalize_path(report)], 240.0)
		if FileAccess.file_exists(report):
			var parsed = JSON.parse_string(FileAccess.get_file_as_string(report))
			if parsed is Dictionary:
				result = parsed
				if result.has("error"):
					result.error = str(result.error).left(285)
				elif job.mode == "convert":
					var file := FileAccess.open(output, FileAccess.READ)
					if not file or file.get_length() == 0 or file.get_length() > AVATAR.MAX_BYTES:
						result = {"error": AVATAR.FILE_ERROR}
					else:
						result.data = file.get_buffer(file.get_length())
						file.close()
	else:
		result.error = "Could not write the Source conversion job."
	for path in [script, input, output, report]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
	DirAccess.remove_absolute(directory)
	return result


static func _write(path: String, content: String) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if not file:
		return false
	var success := file.store_string(content)
	file.close()
	return success
