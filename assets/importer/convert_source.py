"""Run in Blender, with arguments after --. Inputs stay on the importing computer."""
import importlib.util
import sys
import tempfile
from pathlib import Path
from zipfile import ZipFile

import bpy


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
    from SourceIO.blender_bindings.bindings import register

    register()


def convert(source, archive, output):
    if source.suffix.lower() != ".mdl":
        raise ValueError("Choose a Source .mdl file.")
    if not source.with_suffix(".vvd").exists():
        raise ValueError("Keep the .vvd file beside the .mdl.")
    if not any(source.with_suffix(suffix).exists() for suffix in (".dx90.vtx", ".vtx", ".dx80.vtx", ".sw.vtx")):
        raise ValueError("Keep the model's .vtx file beside the .mdl.")
    load_sourceio(archive)
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete()
    result = bpy.ops.sourceio.mdl(
        filepath=str(source),
        directory=str(source.parent),
        files=[{"name": source.name}],
        import_textures=True,
        import_physics=False,
    )
    if "FINISHED" not in result or not bpy.data.armatures:
        raise ValueError("SourceIO could not import a rigged model from this .mdl.")
    result = bpy.ops.export_scene.gltf(
        filepath=str(output),
        export_format="GLB",
        export_animations=False,
        use_visible=True,
    )
    if "FINISHED" not in result or not output.is_file():
        raise ValueError("Blender did not write the converted model.")


if __name__ == "__main__":
    model_path, release_path, output_path, report_path = map(
        Path, sys.argv[sys.argv.index("--") + 1 :]
    )
    try:
        convert(model_path, release_path, output_path)
    except Exception as error:
        report_path.write_text(str(error), encoding="utf-8")
        raise
    report_path.write_text("OK", encoding="utf-8")
