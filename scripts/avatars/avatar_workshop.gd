extends Node

signal status_changed(message: String)

const Toolchain := preload("res://scripts/avatars/avatar_tools.gd")
const WORKSHOP := "user://model-tools/workshop"
const LIMIT := 1024 * 1024 * 1024
const API := "https://api.steampowered.com/ISteamRemoteStorage/"
const COMMUNITY := "https://steamcommunity.com/sharedfiles/filedetails/?id="
const APP := "4000"

var tools: Toolchain


func _ready() -> void:
	tools = Toolchain.new()
	tools.status_changed.connect(status_changed.emit)
	add_child(tools)


static func item_id(value: String) -> String:
	var text := value.strip_edges()
	var pattern := RegEx.create_from_string("^(?:https?://(?:www\\.)?steamcommunity\\.com/(?:sharedfiles|workshop)/filedetails/?\\?[^#]*?\\bid=|steam://url/CommunityFilePage/)?([0-9]{1,20})(?:[&#][^\\s]*)?$")
	var matched := pattern.search(text)
	if not matched:
		return ""
	var id := matched.get_string(1)
	if id == "0" or id.begins_with("0") or (id.length() == 20 and id > "18446744073709551615"):
		return ""
	return id


func fetch(value: String) -> Dictionary:
	var id := item_id(value)
	if id.is_empty():
		return {"error": "Paste a Garry’s Mod Workshop link or item ID."}
	status_changed.emit("Looking up Workshop item…")
	var metadata := await _details(PackedStringArray([id]))
	var info: Dictionary = metadata.get(id, {})
	if not info.is_empty() and int(info.get("consumer_app_id", 0)) != int(APP):
		return {"error": "Choose a Garry’s Mod Workshop item."}
	var target := String(info.get("file_url", ""))
	if not _cdn_asset(target):
		var children := await _collection(id)
		if not children.is_empty():
			var records := await _details(children)
			var entries: Array[Dictionary] = []
			for child: String in children:
				var record: Dictionary = records.get(child, {})
				if not record.is_empty() and int(record.get("consumer_app_id", 0)) == int(APP):
					entries.append({"id": child, "label": str(record.get("title", child))})
			return {"collection": entries, "title": str(info.get("title", "Workshop collection"))}
	var title := str(info.get("title", "Workshop " + id))
	var primary := await _fetch_addon(id, info, title)
	if primary.is_empty():
		return {"error": "Steam could not download this addon. If it requires account access, open it in Steam, install it there, then retry.", "id": id}
	var queue := PackedStringArray([id])
	var visited := {}
	visited[id] = true
	var dependencies := PackedStringArray()
	var unavailable := PackedStringArray()
	# Workshop's Required Items section includes the materials used by many player packs.
	while not queue.is_empty():
		var parent := queue[0]
		queue.remove_at(0)
		var required := await _requirements(parent)
		var pending := PackedStringArray()
		for dependency in required:
			if not visited.has(dependency):
				visited[dependency] = true
				pending.append(dependency)
		if pending.is_empty():
			continue
		var records := await _details(pending)
		for dependency in pending:
			var record: Dictionary = records.get(dependency, {})
			if not record.is_empty() and int(record.get("consumer_app_id", 0)) != int(APP):
				continue
			var name := str(record.get("title", dependency))
			var path := await _fetch_addon(dependency, record, name)
			if path.is_empty():
				unavailable.append(name)
			else:
				dependencies.append(path)
				queue.append(dependency)
	return {"id": id, "title": title, "primary": primary, "dependencies": dependencies,
		"mounts": installed_game_content(), "unavailable": unavailable}


func _details(ids: PackedStringArray) -> Dictionary:
	var details := {}
	for first in range(0, ids.size(), 75):
		var chunk := ids.slice(first, first + 75)
		var body := "itemcount=%d" % chunk.size()
		for index in chunk.size():
			body += "&publishedfileids[%d]=%s" % [index, chunk[index]]
		var raw := await _api("GetPublishedFileDetails", body)
		for record in raw.get("publishedfiledetails", []):
			if record is Dictionary and int(record.get("result", 0)) == 1:
				details[str(record.get("publishedfileid"))] = record
	return details


func _collection(id: String) -> PackedStringArray:
	var raw := await _api("GetCollectionDetails", "collectioncount=1&publishedfileids[0]=" + id)
	var result := PackedStringArray()
	for entry in raw.get("collectiondetails", []):
		if entry is Dictionary and int(entry.get("result", 0)) == 1:
			for child in entry.get("children", []):
				var key := item_id(str(child.get("publishedfileid", "")))
				if not key.is_empty():
					result.append(key)
	return result


func _api(endpoint: String, body: String) -> Dictionary:
	var response := await _fetch_text(API + endpoint + "/v1/", body)
	if response.is_empty():
		return {}
	var parsed = JSON.parse_string(response)
	if parsed is Dictionary and parsed.get("response") is Dictionary:
		return parsed.response
	return {}


func _fetch_text(url: String, body := "") -> String:
	var request := HTTPRequest.new()
	request.timeout = 12.0
	request.body_size_limit = 8 * 1024 * 1024
	add_child(request)
	var headers := PackedStringArray(["Content-Type: application/x-www-form-urlencoded"]) if not body.is_empty() else PackedStringArray()
	var method := HTTPClient.METHOD_POST if not body.is_empty() else HTTPClient.METHOD_GET
	if request.request(url, headers, method, body) != OK:
		request.queue_free()
		return ""
	var response: Array = await request.request_completed
	request.queue_free()
	return response[3].get_string_from_utf8() if response[0] == HTTPRequest.RESULT_SUCCESS and response[1] == 200 else ""


func _requirements(id: String) -> PackedStringArray:
	var page := await _community_page(id)
	var section := page.find('id="RequiredItems"')
	var result := PackedStringArray()
	if section < 0:
		return result
	var body := page.find(">", section)
	var end := page.find("<!-- created by -->", body)
	if body < 0 or end < 0:
		return result
	var link := RegEx.create_from_string('https://steamcommunity\\.com/(?:sharedfiles|workshop)/filedetails/?\\?id=([0-9]{1,20})')
	for match in link.search_all(page.substr(body, end - body)):
		var dependency := item_id(match.get_string(1))
		if not dependency.is_empty():
			result.append(dependency)
	return result


func _community_page(id: String) -> String:
	var url := COMMUNITY + id + "&l=english"
	var curl := "/usr/bin/curl"
	if OS.get_name() == "Windows":
		curl = OS.get_environment("SystemRoot").path_join("System32/curl.exe")
	if not FileAccess.file_exists(curl):
		return await _fetch_text(url)
	# Steam Community can reject the engine HTTP client while accepting the system curl client.
	var output := WORKSHOP.path_join("dependencies-%s.html" % OS.get_process_id())
	if DirAccess.make_dir_recursive_absolute(output.get_base_dir()) != OK:
		return ""
	var code := await tools.run(curl, ["--fail", "--silent", "--location", "--max-time", "12",
		"--max-filesize", "8388608", "--proto", "=https", "--proto-redir", "=https",
		"--output", ProjectSettings.globalize_path(output), url], 14.0)
	var page := FileAccess.get_file_as_string(output) if code == 0 and FileAccess.file_exists(output) else ""
	if FileAccess.file_exists(output):
		DirAccess.remove_absolute(output)
	return page


func _fetch_addon(id: String, info: Dictionary, title: String) -> String:
	var folder := WORKSHOP.path_join(id)
	var direct := str(info.get("file_url", ""))
	var revision := item_id(str(info.get("hcontent_file", "")))
	if _cdn_asset(direct):
		var path := folder.path_join(revision + ".bin")
		if FileAccess.file_exists(path) or await tools.download(direct, path, LIMIT, "Downloading " + title.left(60)):
			return ProjectSettings.globalize_path(path)
	var saved := _steamcmd_directory(id)
	if _has_content(saved):
		return ProjectSettings.globalize_path(saved)
	var installed := _find_installed(id)
	if not installed.is_empty():
		return installed
	var steamcmd := await tools.ensure_steamcmd()
	if steamcmd.is_empty():
		return ""
	var install := WORKSHOP.path_join("steam-data")
	if DirAccess.make_dir_recursive_absolute(install) != OK:
		return ""
	status_changed.emit("Downloading %s through SteamCMD…" % title.left(60))
	await tools.run(steamcmd, ["+force_install_dir", ProjectSettings.globalize_path(install), "+login", "anonymous",
		"+workshop_download_item", APP, id, "+quit"], 235.0)
	return ProjectSettings.globalize_path(saved) if _has_content(saved) else _find_installed(id)


static func _cdn_asset(url: String) -> bool:
	return url.begins_with("https://cdn.steamusercontent.com/ugc/") \
		or url.begins_with("https://steamusercontent-a.akamaihd.net/ugc/") \
		or url.begins_with("https://steamuserimages-a.akamaihd.net/ugc/")


static func _steamcmd_directory(id: String) -> String:
	return WORKSHOP.path_join("steam-data/steamapps/workshop/content/" + APP).path_join(id)


static func _has_content(path: String) -> bool:
	return DirAccess.dir_exists_absolute(path) and not (DirAccess.get_files_at(path).is_empty() and DirAccess.get_directories_at(path).is_empty())


static func _find_installed(id: String) -> String:
	for root in _steam_libraries():
		var workshop := root.path_join("steamapps/workshop/content/" + APP).path_join(id)
		if _has_content(workshop):
			return workshop
		var cache := root.path_join("steamapps/common/GarrysMod/garrysmod/cache/workshop").path_join(id + ".gma")
		if FileAccess.file_exists(cache):
			return cache
	return ""


static func installed_game_content() -> PackedStringArray:
	var mounts := PackedStringArray()
	for library in _steam_libraries():
		var common := library.path_join("steamapps/common")
		for location in ["GarrysMod/garrysmod", "GarrysMod/hl2", "Counter-Strike Source/cstrike",
				"Half-Life 2/hl2", "Half-Life 2/episodic", "Half-Life 2/ep2", "Team Fortress 2/tf"]:
			var content := common.path_join(location)
			if DirAccess.dir_exists_absolute(content):
				mounts.append(content)
	return mounts


static func _steam_libraries() -> PackedStringArray:
	var bases := PackedStringArray()
	if OS.get_name() == "Windows":
		for key in ["ProgramFiles(x86)", "ProgramFiles", "LOCALAPPDATA"]:
			var folder := OS.get_environment(key)
			if not folder.is_empty():
				bases.append(folder.path_join("Steam"))
	elif OS.get_name() == "macOS":
		bases.append(OS.get_environment("HOME").path_join("Library/Application Support/Steam"))
	else:
		var home := OS.get_environment("HOME")
		for suffix in [".local/share/Steam", ".steam/steam", ".var/app/com.valvesoftware.Steam/.local/share/Steam"]:
			bases.append(home.path_join(suffix))
	var installed := PackedStringArray()
	var entry := RegEx.create_from_string('"path"\\s+"([^"]+)"')
	for path in bases:
		if DirAccess.dir_exists_absolute(path) and path not in installed:
			installed.append(path)
		var config := path.path_join("steamapps/libraryfolders.vdf")
		if not FileAccess.file_exists(config):
			continue
		for match in entry.search_all(FileAccess.get_file_as_string(config)):
			var library := match.get_string(1).replace("\\\\", "/")
			if library not in installed and DirAccess.dir_exists_absolute(library):
				installed.append(library)
	return installed


static func open_in_steam(id: String) -> void:
	if not item_id(id).is_empty():
		OS.shell_open("steam://url/CommunityFilePage/" + id)
