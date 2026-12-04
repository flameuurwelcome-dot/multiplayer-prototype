extends RefCounted

const ADDON := "res://addons/terrain_3d/"
const SCENE := "res://assets/range/terrain.tscn"


static func instantiate() -> Node3D:
	if not ClassDB.class_exists("Terrain3D") and not _load_from_update():
		push_error("Terrain3D could not be loaded. The Range requires the Linux or Windows x86-64 game.")
		return null
	var scene := load(SCENE) as PackedScene
	return scene.instantiate() if scene else null


# Older full builds receive this library inside the verified update pack.
static func _load_from_update() -> bool:
	var platform := OS.get_name().to_lower()
	var library: String = {
		"linux": "libterrain.linux.release.x86_64.so",
		"windows": "libterrain.windows.release.x86_64.dll",
	}.get(platform, "")
	if library.is_empty() or not OS.has_feature("x86_64"):
		return false
	var source := ADDON.path_join("bin").path_join(library)
	var digest := FileAccess.get_sha256(source)
	if digest.is_empty():
		return false
	var folder := "user://terrain3d".path_join(digest)
	if DirAccess.make_dir_recursive_absolute(folder) != OK:
		return false
	var destination := folder.path_join(library)
	if FileAccess.get_sha256(destination) != digest:
		var temporary := destination + ".%d.part" % OS.get_process_id()
		var file := FileAccess.open(temporary, FileAccess.WRITE)
		if not file:
			return false
		file.store_buffer(FileAccess.get_file_as_bytes(source))
		file.close()
		if FileAccess.get_sha256(temporary) != digest:
			return false
		if DirAccess.rename_absolute(temporary, destination) != OK and FileAccess.get_sha256(destination) != digest:
			return false
	var descriptor := ConfigFile.new()
	descriptor.set_value("configuration", "entry_symbol", "terrain_3d_init")
	descriptor.set_value("configuration", "compatibility_minimum", "4.5")
	descriptor.set_value("libraries", platform, ProjectSettings.globalize_path(destination))
	var path := folder.path_join("terrain-%d.gdextension" % OS.get_process_id())
	if descriptor.save(path) != OK:
		return false
	var status := GDExtensionManager.load_extension(path)
	DirAccess.remove_absolute(path)
	return status == GDExtensionManager.LOAD_STATUS_OK and ClassDB.class_exists("Terrain3D")
