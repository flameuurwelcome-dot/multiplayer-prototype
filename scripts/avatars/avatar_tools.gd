extends Node

signal status_changed(message: String)

const CACHE := "user://model-tools"
const BLENDER_VERSION := "4.5.4"
const BLENDER_BUILDS := {
	"Windows": ["windows-x64.zip", "0de55df1d99e4e7152605022cb648e795d5d49209c5c5c4889e1a19fb401a054", "blender.exe"],
	"Linux": ["linux-x64.tar.xz", "2e6ef8e99fc36327270429ddc8e7bad2859dd878a5a137d2e0bf0f02f6792505", "blender"],
}
const STEAMCMD_BUILDS := {
	"Windows": ["steamcmd.zip", "7669b170dee42db8ee2273775ed7dfb2d173bdba1b849f70d2c7b379290bce13", "steamcmd.exe"],
	"Linux": ["steamcmd_linux.tar.gz", "cebf0046bfd08cf45da6bc094ae47aa39ebf4155e5ede41373b579b8f1071e7c", "steamcmd.sh"],
}

var _request: HTTPRequest
var _caption := ""
var _percent := -1
var _pid := -1


func _ready() -> void:
	set_process(false)


func _process(_delta: float) -> void:
	if not is_instance_valid(_request):
		return
	var total := _request.get_body_size()
	var received := _request.get_downloaded_bytes()
	if total > 0:
		var percent := clampi(int(received * 100.0 / total), 0, 100)
		if percent != _percent:
			_percent = percent
			status_changed.emit("%s · %d%%" % [_caption, percent])


func download(url: String, target: String, maximum: int, caption: String, sha256 := "") -> bool:
	if not sha256.is_empty() and FileAccess.file_exists(target) and FileAccess.get_sha256(target) == sha256:
		return true
	if DirAccess.make_dir_recursive_absolute(target.get_base_dir()) != OK:
		return false
	var partial := target + ".%s.part" % OS.get_process_id()
	var request := HTTPRequest.new()
	request.timeout = 300.0
	request.body_size_limit = maximum
	request.download_file = partial
	add_child(request)
	var err := request.request(url)
	if err != OK:
		request.queue_free()
		return false
	_request = request
	_caption = caption
	_percent = -1
	status_changed.emit(caption + "…")
	set_process(true)
	var reply: Array = await request.request_completed
	_request = null
	set_process(false)
	request.queue_free()
	var success: bool = reply[0] == HTTPRequest.RESULT_SUCCESS and reply[1] == 200 and FileAccess.file_exists(partial)
	if success and not sha256.is_empty():
		success = FileAccess.get_sha256(partial) == sha256
	if success and DirAccess.rename_absolute(partial, target) == OK:
		return true
	if FileAccess.file_exists(partial):
		DirAccess.remove_absolute(partial)
	return false


func run(binary: String, args: PackedStringArray, limit: float) -> int:
	_pid = OS.create_process(binary, args, false)
	if _pid < 0:
		return -1
	var deadline := Time.get_ticks_msec() + int(limit * 1000)
	while OS.is_process_running(_pid) and Time.get_ticks_msec() < deadline:
		await get_tree().create_timer(0.15).timeout
	var result := -1
	if OS.is_process_running(_pid):
		OS.kill(_pid)
	else:
		result = OS.get_process_exit_code(_pid)
	_pid = -1
	return result


func ensure_blender() -> String:
	var build: Array = BLENDER_BUILDS.get(OS.get_name(), [])
	if build.is_empty() or not OS.has_feature("x86_64"):
		return ""
	var basename := "blender-" + BLENDER_VERSION + "-"
	var package := basename + str(build[0])
	var folder := package.trim_suffix(".tar.xz").trim_suffix(".zip")
	var source := "https://download.blender.org/release/Blender4.5/" + package
	return await _install(source, package, build[1], CACHE.path_join("blender"),
			folder.path_join(build[2]), 480 * 1024 * 1024, "Downloading portable Blender (first use)")


func ensure_steamcmd() -> String:
	var build: Array = STEAMCMD_BUILDS.get(OS.get_name(), [])
	if build.is_empty() or not OS.has_feature("x86_64"):
		return ""
	var source := "https://steamcdn-a.akamaihd.net/client/installer/" + str(build[0])
	return await _install(source, build[0], build[1], CACHE.path_join("steamcmd"),
			build[2], 8 * 1024 * 1024, "Downloading Valve SteamCMD")


func _install(url: String, package: String, sha256: String, into: String, entry: String, maximum: int, caption: String) -> String:
	var binary := into.path_join(entry)
	if FileAccess.file_exists(binary):
		return ProjectSettings.globalize_path(binary)
	var archive := CACHE.path_join(package)
	if not await download(url, archive, maximum, caption, sha256):
		return ""
	var staging := into + ".%d.install" % OS.get_process_id()
	if DirAccess.make_dir_recursive_absolute(staging) != OK:
		return ""
	status_changed.emit("Unpacking " + ("Blender…" if package.begins_with("blender") else "SteamCMD…"))
	var staged := ProjectSettings.globalize_path(staging)
	var packed := ProjectSettings.globalize_path(archive)
	var tar := "/usr/bin/tar"
	if OS.get_name() == "Windows":
		tar = OS.get_environment("SystemRoot").path_join("System32/tar.exe")
	var extracted := false
	if FileAccess.file_exists(tar):
		extracted = await run(tar, ["-xf", packed, "-C", staged], 100.0) == 0
	if not extracted and package.ends_with(".zip"):
		var worker := Thread.new()
		if worker.start(_extract_zip.bind(packed, staged)) == OK:
			while worker.is_alive():
				await get_tree().create_timer(0.12).timeout
			extracted = worker.wait_to_finish()
	if extracted and FileAccess.file_exists(staging.path_join(entry)):
		var moved := DirAccess.rename_absolute(staging, into)
		if moved == OK or FileAccess.file_exists(binary):
			DirAccess.remove_absolute(archive)
			if moved != OK:
				_delete_staging(staging)
			return ProjectSettings.globalize_path(binary)
	_delete_staging(staging)
	return ""


static func _extract_zip(archive: String, destination: String) -> bool:
	var zip := ZIPReader.new()
	if zip.open(archive) != OK:
		return false
	for entry in zip.get_files():
		var clean := entry.replace("\\", "/")
		if clean.begins_with("/") or ":" in clean or ".." in clean.split("/"):
			return false
		var path := destination.path_join(clean)
		if clean.ends_with("/"):
			if DirAccess.make_dir_recursive_absolute(path) != OK:
				return false
			continue
		if DirAccess.make_dir_recursive_absolute(path.get_base_dir()) != OK:
			return false
		var output := FileAccess.open(path, FileAccess.WRITE)
		if not output or not output.store_buffer(zip.read_file(entry)):
			return false
	return true


static func _delete_staging(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for name in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(name))
	for name in DirAccess.get_directories_at(path):
		_delete_staging(path.path_join(name))
	DirAccess.remove_absolute(path)


func _exit_tree() -> void:
	if _pid > 0 and OS.is_process_running(_pid):
		OS.kill(_pid)
