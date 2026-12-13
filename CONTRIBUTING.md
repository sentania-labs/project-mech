# Contributing

Godot 4.7.2, GDScript only, 3D. Original content only.

## Layout

- `sim/` battle simulation: plain GDScript, no scene nodes, no rendering
- `data/` unit and weapon data, loader and checker
- `terrain/` terrain scenes, scripts, shaders
- `mechs/` mech models, part layouts, walk code
- `ui/` command screen
- `scenes/` scenes that assemble the pieces
- `tests/<area>/` tests, one folder per area
- `tools/` developer scripts
- `art/` references and art source records

The simulation never depends on rendering; display code reads simulation state.

## Tests

    tools/test.sh            # all tests, headless, nonzero exit on failure
    tools/test.sh sim        # only test files whose path contains "sim"

Add `tests/<area>/test_<thing>.gd` (`extends TestCase` for the check helpers; plain `RefCounted` also works and fails on engine errors or `assert()`), and write
`func test_...()` methods using `check(cond, msg)` and `check_eq(a, b, msg)`.

## Capture

Needs `godot`, `xvfb` (xvfb-run), Mesa software GL, and `ffmpeg` for video.
No display or GPU required (uses the compatibility renderer on llvmpipe).

    tools/capture.sh scenes/sandbox.tscn out.png [frames]
    tools/capture_video.sh scenes/sandbox.tscn out.mp4 <seconds>

Captures belong in `captures/` (git-ignored) or outside the repo.
