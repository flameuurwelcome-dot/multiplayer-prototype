"""Install the pinned Terrain3D libraries for editor runs and exports."""

from hashlib import sha256
from io import BytesIO
from pathlib import Path
from urllib.request import urlopen
from zipfile import ZipFile


PROJECT = Path(__file__).resolve().parents[1]
LIB_DIR = Path("addons/terrain_3d/bin")
URL = (
    "https://github.com/TokisanGames/Terrain3D/releases/download/"
    "v1.1.0-stable/Terrain3D_v1.1.0-stable.zip"
)
CHECKSUMS = {
    "libterrain.linux.release.x86_64.so": "cfa04d936965e8874f4487129416e806090f98e2bb9bb49d13b20942545a5fe7",
    "libterrain.windows.release.x86_64.dll": "7ada91d28444a6cdb23f79b70f0461a9ffb62f345af79a1df7b9a4d47be8ef92",
}


def main():
    folder = PROJECT / LIB_DIR
    if all(
        (folder / name).is_file() and sha256((folder / name).read_bytes()).hexdigest() == checksum
        for name, checksum in CHECKSUMS.items()
    ):
        return
    with urlopen(URL, timeout=60) as response, ZipFile(BytesIO(response.read())) as archive:
        libraries = {name: archive.read((LIB_DIR / name).as_posix()) for name in CHECKSUMS}
    for name, data in libraries.items():
        if sha256(data).hexdigest() != CHECKSUMS[name]:
            raise SystemExit(f"Terrain3D checksum mismatch for {name}")
    folder.mkdir(parents=True, exist_ok=True)
    for name, data in libraries.items():
        path = folder / name
        pending = path.with_suffix(path.suffix + ".part")
        pending.write_bytes(data)
        pending.replace(path)
    print("Installed Terrain3D 1.1.0 for Linux and Windows.")


if __name__ == "__main__":
    main()
