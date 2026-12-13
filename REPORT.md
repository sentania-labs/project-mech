# winbuild report

## Built
- `scenes/main_menu.tscn` + `game/main_menu.gd`: start screen (Play as side one / side two, Watch automatic battle, Quit). Play buttons build `battle.tscn` unstarted, set `player_side` / `both_auto`, swap it in as current scene, then call `start()`. Test: `tests/game/test_main_menu.gd`.
- `project.godot`: ONLY `run/main_scene` changed, sandbox.tscn -> main_menu.tscn.
- `export_presets.cfg`: "Windows Desktop" (x86_64, pck embedded, product name project-mech, no rcedit needed) and "Linux" (x86_64, embedded pck). Output paths under `builds/` (already gitignored). Excludes `tests/`, `art/`, `*.md`. Do NOT exclude `tools/`: `game/battle_runner.gd` preloads `tools/skirmish.gd` (I hit this: first export failed to parse battle_scene.gd).
- `.github/workflows/build.yml`: on push to pilot/main and manual dispatch. Godot 4.7.2 + templates (cached), import, Windows export, artifact `project-mech-windows-<8-char sha>` variants below.
- `.github/workflows/ci.yml`: push only on pilot/main (plus pull_request). Also quoted a shell var shellcheck flagged.

## Signing: the build I produced locally was UNSIGNED (signing only happens in CI)
- `signing-secrets-present` only checks the six MACOS secrets, so it cannot guard Windows. Instead the export job tests that the six Azure/Artifact Signing values (the ones windows-sign documents) are non-empty, without printing them.
- All present: a `windows-latest` job runs org `windows-sign` (pinned to .github SHA 899421db..., the one photoflow and vcf-cf-migrator use), which verifies the signature, then uploads `project-mech-windows-signed-<sha>`. The unsigned input artifact is kept 1 day.
- Absent: uploads `project-mech-windows-UNSIGNED-<sha>`, with a notice in the log. Build still succeeds.
- No attestation step, no release, no tags (attest-provenance would be an easy add; needs id-token/attestations perms).

## Verified
- `tools/test.sh`: 127 passed, 0 failed. `actionlint .github/workflows/*.yml`: clean.
- Installed 4.7.2 export templates locally (were missing; only 4.3/4.4.1) into `~/.local/share/godot/export_templates/4.7.2.stable` (linux + windows release only).
- `godot --headless --path . --export-release "Linux" builds/linux/project-mech.x86_64`, then ran under `xvfb-run` and captured the window: reaches the start screen (screenshot `/home/scott/.claude-tmp/claude-1004/s/431237110840/scratchpad/menu.png`).
- Temporarily set main scene to battle, exported Linux, ran with `BATTLE_AUTO=1` under xvfb: auto battle renders and plays, 20 s in (`.../scratchpad/battle.png`). Reverted the main scene afterwards.
- Windows export done locally: `file` -> PE32+ executable (GUI) x86-64, ~150 MB.

## Not exercised (only a real run proves)
- The workflow itself: template download URL/zip layout on the runner, cache keys, artifact upload, the sign job and org secret visibility/names.
- Windows exe actually launching on a real GPU / Windows (SmartScreen will warn if unsigned). Only Linux under software Vulkan was run.
- Clicking the menu buttons in the exported binary (no xdotool here); covered by the unit test of `start_battle` instead.
- Template tpz is ~1.2 GB; the job downloads it every cache miss, extracting only the three Windows files.

## Review fixes (REVIEW.md)
1. High, unverified engine and templates: `ci.yml` and `build.yml` now pin the SHA-512 of the Godot linux zip (and, in `build.yml`, the export templates tpz), taken from the SHA512-SUMS.txt published with 4.7.2-stable. The cache now holds only the downloaded archive, its key includes the digest, and the archive is verified with `sha512sum -c` on every run (cache hit or miss) before it is unpacked, so a stale or poisoned cache fails the job. Checked here: the engine zip I downloaded matches the pinned digest. The template digest was copied from the same sums file, not re-downloaded (1.2 GB).
2. Low, double run on pilot -> main PR: `ci.yml` test job skips `pull_request` events whose head branch is `pilot` in this repo (the push to pilot already tests it); fork PRs and other branches still run.
3. Low, exe metadata: `modify_resources=true`. Godot runs rcedit through wine, so `build.yml` installs `wine64` from apt, downloads rcedit v2.0.0 pinned by SHA-256, writes the editor settings, and fails the export step if "project-mech" is not found in the exe afterwards (rcedit errors are otherwise only warnings). NOT tested: no wine here, so only a real CI run proves this; locally the export still succeeds without it. If wine misbehaves on the runner, the step fails loudly rather than shipping wrong metadata.

Re-run: `actionlint .github/workflows/*.yml` clean, `tools/test.sh` 127 passed.
