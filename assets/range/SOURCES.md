# Range landscape

The Terrain3D editor and native libraries are from the [1.1.0 stable release](https://github.com/TokisanGames/Terrain3D/releases/tag/v1.1.0-stable). The addon includes its MIT license. The desktop x86-64 binaries come from the release archive.

The terrain surfaces use CC0 scans from Poly Haven and ambientCG. The normal maps keep their green channel orientation for Godot. Each texture pair packs micro-height in the albedo alpha channel and roughness in the normal alpha channel.

- [Grass Ground](https://polyhaven.com/a/grass_ground) blended with [Grass001](https://ambientcg.com/view?id=Grass001)
- [Forest Ground 01](https://polyhaven.com/a/forrest_ground_01)
- [Aerial Rocks 02](https://polyhaven.com/a/aerial_rocks_02)
- [Snow 02](https://polyhaven.com/a/snow_02)

Toni Macaroni’s [Godot forest demo](https://www.reddit.com/r/godot/comments/1mgobda/a_midsized_forest_made_in_godot/) describes using terrain masks to place grass on the GPU. The Range uses that approach with original blade geometry. The Terrain3D particle example provided the terrain-array lookup and grid placement reference.

The blade material uses a straightened section of Poly Haven's CC0 [Grass Medium 02](https://polyhaven.com/a/grass_medium_02) scan for its surface grain.

The test pad combines Poly Haven CC0 [Damaged Concrete Floor](https://polyhaven.com/a/damaged_concrete_floor) and [Concrete Floor Worn 02](https://polyhaven.com/a/concrete_floor_worn_02) scans. The worn metre grid, wider 16 m markings, and expansion joints are baked into the 16 m material tile. The surface texture packs roughness in the normal map alpha channel.
