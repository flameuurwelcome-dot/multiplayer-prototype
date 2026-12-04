"""Scan and convert local or downloaded Source model data inside Blender."""
import hashlib
import importlib.util
import json
import lzma
import os
import re
import shutil
import struct
import sys
import tempfile
from contextlib import contextmanager
from pathlib import Path, PurePosixPath
from zipfile import ZipFile


MAX_ARCHIVE = 2 * 1024**3
MAX_FILE_COUNT = 50000
MODEL_SUFFIXES = (".mdl", ".vvd", ".vtx", ".phy", ".ani")
MATERIAL_SUFFIXES = (".vmt", ".vtf", ".png", ".jpg", ".tga", ".webp")
PLAYER_REGISTRATION = re.compile(
    r"""player_manager\s*\.\s*AddValidModel\s*\(\s*["']([^"'\r\n]+)["']\s*,\s*["'](models[/\\][^"'\r\n]+\.mdl)["']""",
    re.I,
)


def load_sourceio(archive):
    package = archive.parent / ("sourceio-" + archive.stem)
    if not (package / "__init__.py").is_file():
        with tempfile.TemporaryDirectory(dir=archive.parent) as staging:
            with ZipFile(archive) as release:
                name = release.namelist()[0].split("/")[0]
                release.extractall(staging)
            try:
                (Path(staging) / name).rename(package)
            except OSError:
                if not (package / "__init__.py").is_file():
                    raise
    spec = importlib.util.spec_from_file_location(
        "SourceIO", package / "__init__.py", submodule_search_locations=[str(package)]
    )
    addon = importlib.util.module_from_spec(spec)
    sys.modules["SourceIO"] = addon
    spec.loader.exec_module(addon)


def exact(stream, size):
    value = stream.read(size)
    if len(value) != size:
        raise ValueError("The Workshop archive is incomplete.")
    return value


def field(stream, limit):
    value = bytearray()
    while len(value) < limit:
        char = exact(stream, 1)
        if char == b"\0":
            return value.decode("utf-8", errors="replace")
        value.extend(char)
    raise ValueError("The Workshop archive has an invalid header.")


def addon_entry(name):
    clean = name.replace("\\", "/").lower()
    path = PurePosixPath(clean)
    if path.is_absolute() or not path.parts or ".." in path.parts or ":" in clean:
        return None
    if any(part.rstrip(". ") != part or re.match(r"^(con|aux|nul|prn|com[1-9]|lpt[1-9])(?:\.|$)", part) for part in path.parts):
        return None
    return path


@contextmanager
def gma_stream(source):
    with source.open("rb") as raw:
        marker = raw.read(4)
        raw.seek(0)
        if marker == b"GMAD":
            yield raw
        else:
            with lzma.LZMAFile(raw) as unpacked:
                yield unpacked


def player_names(text):
    return {path.replace("\\", "/").lower(): title.strip()[:90] for title, path in PLAYER_REGISTRATION.findall(text)}


def extract_gma(source, target):
    # Archive layout comes from Facepunch gmad's AddonReader.
    names = {}
    with gma_stream(source) as file:
        if exact(file, 4) != b"GMAD":
            raise ValueError("Steam delivered a file this game cannot read as a Garry's Mod addon.")
        version = exact(file, 1)[0]
        if version not in (1, 2, 3):
            raise ValueError(f"Unsupported Garry's Mod archive version {version}.")
        exact(file, 16)
        if version > 1:
            while field(file, 65536):
                pass
        for _ in range(3):
            field(file, 4 * 1024 * 1024)
        exact(file, 4)
        entries = []
        total = 0
        while struct.unpack("<I", exact(file, 4))[0]:
            path = addon_entry(field(file, 4096))
            size, _crc = struct.unpack("<QI", exact(file, 12))
            total += size
            if total > MAX_ARCHIVE or len(entries) >= MAX_FILE_COUNT:
                raise ValueError("The unpacked Workshop addon exceeds the converter's storage limit.")
            entries.append((path, size))
        for path, size in entries:
            copy_data = path and (
                (path.parts[0] == "models" and path.suffix in MODEL_SUFFIXES)
                or (path.parts[0] == "materials" and path.suffix in MATERIAL_SUFFIXES)
            )
            if copy_data:
                output = target.joinpath(*path.parts)
                output.parent.mkdir(parents=True, exist_ok=True)
                with output.open("wb") as destination:
                    remaining = size
                    while remaining:
                        data = exact(file, min(remaining, 1024 * 1024))
                        destination.write(data)
                        remaining -= len(data)
            elif path and path.parts[0] == "lua" and path.suffix == ".lua" and size <= 512 * 1024:
                names.update(player_names(exact(file, size).decode("utf-8", errors="replace")))
            else:
                remaining = size
                while remaining:
                    remaining -= len(exact(file, min(remaining, 1024 * 1024)))
    (target / ".model-names.json").write_text(json.dumps(names), encoding="utf-8")


def asset_roots(source, cache):
    source = source.resolve()
    if source.is_dir():
        if (source / "models").is_dir() or (source / "materials").is_dir():
            return [source]
        archives = sorted(p for p in source.rglob("*") if p.is_file() and p.suffix.lower() in (".gma", ".bin"))
        result = []
        for archive in archives:
            try:
                result.extend(asset_roots(archive, cache))
            except (ValueError, OSError, lzma.LZMAError):
                if len(archives) == 1:
                    raise
        return result
    key = f"{source}:{source.stat().st_size}:{source.stat().st_mtime_ns}"
    folder = cache / hashlib.sha256(key.encode()).hexdigest()[:24]
    if not (folder / ".model-names.json").is_file():
        with tempfile.TemporaryDirectory(dir=cache) as temp:
            staging = Path(temp) / "addon"
            staging.mkdir()
            extract_gma(source, staging)
            try:
                staging.rename(folder)
            except OSError:
                if not (folder / ".model-names.json").is_file():
                    raise
    return [folder]


def model_header(buffer):
    from SourceIO.library.models.mdl.structs.header import MdlHeaderV44, MdlHeaderV49

    magic, version = buffer.read_fmt("4si")
    if magic != b"IDST" or not 44 <= version <= 49:
        raise ValueError("This Studio Model version is outside the player model import range.")
    buffer.seek(0)
    return (MdlHeaderV44 if version == 44 else MdlHeaderV49).from_buffer(buffer)


def model_details(path, registered, root):
    from SourceIO.library.models.mdl.structs.bone import Bone
    from SourceIO.library.models.mdl.structs.bodygroup import BodyPart
    from SourceIO.library.utils import FileBuffer

    if not path.with_suffix(".vvd").is_file() or not any(
        path.with_suffix(suffix).is_file() for suffix in (".dx90.vtx", ".vtx", ".dx80.vtx", ".sw.vtx")
    ):
        return None
    relative = path.relative_to(root).as_posix().lower()
    with FileBuffer(path) as buffer:
        header = model_header(buffer)
        if not 13 <= header.bone_count <= 512 or not 0 < header.body_part_count <= 128:
            return None
        if relative not in registered:
            buffer.seek(header.bone_offset)
            bones = [Bone.from_buffer(buffer, header.version).name.lower() for _ in range(header.bone_count)]
            if not all(any(part in name for name in bones) for part in ("head", "hand", "thigh", "foot")):
                return None
        buffer.seek(header.body_part_offset)
        groups = []
        for _ in range(header.body_part_count):
            group = BodyPart.from_buffer(buffer, header.version)
            if len(group.models) > 1:
                groups.append({"name": group.name, "choices": [
                    Path(model.name.replace("\\", "/")).stem if model.vertex_count else "Hidden"
                    for model in group.models
                ]})
    return {
        "path": str(path), "label": registered.get(relative, path.stem.replace("_", " ")),
        "file": relative, "skins": max(1, min(header.skin_family_count, 512)),
        "bodygroups": groups, "registered": relative in registered,
    }


def inspect(job):
    cache = Path(job["cache"]).resolve()
    cache.mkdir(parents=True, exist_ok=True)
    primary = asset_roots(Path(job["primary"]), cache)
    if not primary:
        raise ValueError("There are no supported Source assets in this Workshop item.")
    dependencies = []
    warnings = []
    for value in job.get("dependencies", []):
        try:
            dependencies.extend(asset_roots(Path(value), cache))
        except (ValueError, OSError, lzma.LZMAError):
            warnings.append(Path(value).parent.name)
    models = []
    for root in primary:
        manifest = root / ".model-names.json"
        registered = json.loads(manifest.read_text(encoding="utf-8")) if manifest.is_file() else {}
        autorun = root / "lua" / "autorun"
        if autorun.is_dir():
            for script in autorun.rglob("*.lua"):
                if script.stat().st_size <= 512 * 1024:
                    registered.update(player_names(script.read_text(encoding="utf-8", errors="replace")))
        for path in sorted(root.glob("models/**/*.mdl")):
            try:
                detail = model_details(path, registered, root)
                if detail:
                    models.append(detail)
            except (ValueError, AssertionError, OSError, IndexError, struct.error):
                continue
    player_names_by_file = {
        Path(row["file"]).stem.removeprefix("pm_") for row in models if row["registered"]
    }
    models = [
        row for row in models
        if row["registered"] or Path(row["file"]).stem not in player_names_by_file
    ]
    models.sort(key=lambda row: (not row["registered"], row["label"].casefold(), row["file"]))
    return {"models": models, "roots": [str(p) for p in primary + dependencies], "warnings": warnings}


def mount_content(source, roots, installed):
    from SourceIO.library.shared.content_manager import ContentManager
    from SourceIO.library.shared.content_manager.providers.loose_files import LooseFilesContentProvider
    from SourceIO.library.shared.content_manager.providers.vpk_provider import VPKContentProvider
    from SourceIO.library.utils.tiny_path import TinyPath

    manager = ContentManager()
    if not roots:
        roots = [str(next((p.parent for p in source.parents if p.name.lower() == "models"), source.parent))]
    paths = list(dict.fromkeys(Path(value).resolve() for value in roots + installed))
    paths.sort(key=lambda root: not source.is_relative_to(root))
    providers = []
    for root in paths:
        if root.is_dir():
            providers.append(LooseFilesContentProvider(TinyPath(root)))
            if str(root) not in roots:
                for vpk in sorted(root.glob("*_dir.vpk")):
                    providers.append(VPKContentProvider(TinyPath(vpk)))
    for provider in providers:
        manager.add_child(provider)
    manager.priority_list = providers

    def guarded(method):
        def resolve(path, *args, **kwargs):
            candidate = Path(path.as_posix())
            if candidate.is_absolute():
                if not any(candidate.resolve().is_relative_to(root) for root in paths):
                    return None
            elif ".." in candidate.parts or ":" in candidate.as_posix():
                return None
            return method(path, *args, **kwargs)
        return resolve

    manager.find_file = guarded(manager.find_file)
    manager.check = guarded(manager.check)
    return manager


def variant_data(source, skin):
    from SourceIO.library.models.mdl.structs.bodygroup import BodyPart
    from SourceIO.library.models.mdl.structs.material import MaterialV49
    from SourceIO.library.utils import FileBuffer

    with FileBuffer(source) as buffer:
        header = model_header(buffer)
        buffer.seek(header.body_part_offset)
        groups = [BodyPart.from_buffer(buffer, header.version) for _ in range(header.body_part_count)]
        if skin == 0:
            return groups, {}
        if not 0 < skin < header.skin_family_count:
            raise ValueError("This model does not have the selected skin.")
        buffer.seek(header.texture_offset)
        materials = [MaterialV49.from_buffer(buffer, header.version).name for _ in range(header.texture_count)]
        buffer.seek(header.skin_family_offset)
        base_row = [buffer.read_uint16() for _ in range(header.skin_reference_count)]
        buffer.seek(header.skin_family_offset + skin * header.skin_reference_count * 2)
        chosen = [buffer.read_uint16() for _ in range(header.skin_reference_count)]
        return groups, {materials[old].casefold(): materials[new] for old, new in zip(base_row, chosen) if old != new}


def convert(job, output):
    import bpy

    from SourceIO.blender_bindings.bindings import register
    from SourceIO.blender_bindings.models import import_model
    from SourceIO.blender_bindings.models.common import put_into_collections
    from SourceIO.blender_bindings.operators.import_settings_base import ModelOptions
    from SourceIO.library.utils import FileBuffer
    from SourceIO.library.utils.tiny_path import TinyPath

    source = Path(job["source"]).resolve()
    if not source.is_file() or source.suffix.lower() != ".mdl":
        raise ValueError("Choose an available Source .mdl file.")
    if not source.with_suffix(".vvd").exists():
        raise ValueError("The .vvd file must be beside the .mdl.")
    if not any(source.with_suffix(suffix).exists() for suffix in (".dx90.vtx", ".vtx", ".dx80.vtx", ".sw.vtx")):
        raise ValueError("The model's .vtx file must be beside the .mdl.")
    register()
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete()
    manager = mount_content(source, job.get("roots", []), job.get("mounts", []))
    options = ModelOptions.default()
    options.import_physics = False
    options.import_animations = False
    options.use_bvlg = False
    groups, replacements = variant_data(source, int(job.get("skin", 0)))
    with FileBuffer(TinyPath(source)) as buffer:
        container = import_model(TinyPath(source), buffer, manager, options, None)
    if not container or not container.armature:
        raise ValueError("The Source model has no usable player rig.")
    if container.bodygroups:
        requested = job.get("bodygroups", {})
        for group in groups:
            mesh_variants = container.bodygroups.get(group.name, [])
            if not mesh_variants:
                continue
            selected = int(requested.get(group.name, 0))
            if not 0 <= selected < len(group.models):
                raise ValueError("A selected bodygroup is unavailable.")
            position = sum(variant.vertex_count > 0 for variant in group.models[:selected])
            chosen = [mesh_variants[position]] if group.models[selected].vertex_count and position < len(mesh_variants) else []
            container.bodygroups[group.name] = chosen
    put_into_collections(container, source.stem)
    if replacements:
        for obj in container.master_collection.all_objects:
            if obj.type == "MESH":
                for slot in obj.material_slots:
                    if slot.material:
                        candidate = replacements.get(slot.material.name.casefold())
                        replacement = bpy.data.materials.get(candidate) if candidate else None
                        if replacement:
                            slot.material = replacement
    result = bpy.ops.export_scene.gltf(filepath=str(output), export_format="GLB", export_animations=False, use_visible=True)
    if "FINISHED" not in result or not output.is_file():
        raise ValueError("Blender did not write a playable GLB.")
    return {}


def run():
    job_path, archive, output, report = map(Path, sys.argv[sys.argv.index("--") + 1 :])
    try:
        job = json.loads(job_path.read_text(encoding="utf-8"))
        # Headless conversion uses SourceIO's console logger so Blender can cleanly release its texts.
        os.environ["NO_BPY"] = "1"
        load_sourceio(archive)
        if job["mode"] == "inspect":
            result = inspect(job)
        else:
            result = convert(job, output)
    except Exception as error:
        report.write_text(json.dumps({"error": str(error) or type(error).__name__}), encoding="utf-8")
        raise
    report.write_text(json.dumps(result), encoding="utf-8")


if __name__ == "__main__":
    run()
