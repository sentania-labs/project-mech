# Battlefield terrain

The saved heightmap covers 1,000 × 1,000 metres, centred at `(0, 0)` on
the XZ plane. Samples are 5 metres apart. The surface of the lake and
river is at `y = 0`.

Instance `terrain/battlefield.tscn` at the world origin and pass
`TerrainGround.new()` as the third argument to `Battle.new()` for matching
heights, slopes and water depths.

```gdscript
var data := preload("res://data/loader.gd").load_all()
var battle := Battle.new(seed_value, data.weapons, TerrainGround.new())
```

`TerrainGround` can also take the same `TerrainHeightmap` resource you
assign to the scene. Outside the grid, height and slope use the closest
point on the edge and water depth is zero.

Regenerate the tracked resource with Godot 4.7.2 using the default seed
of `65231`.

```sh
tools/import.sh
godot --headless --path . --script res://terrain/generate_heightmap.gd
```

Run `scenes/terrain_demo.tscn` and press **1**, **2**, or **3** for the
overview, hill, or shoreline. For scripted captures, set
`TERRAIN_DEMO_VIEW` to `overview`, `hill`, or `shoreline` when running
`tools/capture.sh`.
