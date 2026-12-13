# Audio

Run `python3 tools/audio/synthesize.py` from the repository root to regenerate the 55 effects and two placeholders as 32 kHz, 16-bit mono WAVs. The generator uses Python and NumPy without samples. Each clip seeds its own noise and variation from its filename. Before quantizing effects, it tapers both ends and removes DC under that taper. Weapon fire and impacts have 7 ms attacks. The periodic drones use untapered loops. All clips are peak normalized. Double underscores mark numbered variants of the same cue.

| Cue | Synthesis |
| --- | --- |
| Light, medium and heavy ground steps | A falling, damped thump, two frame resonances, short grit and a low drag tail. Larger units use a lower, longer thump. Assault units use the heavy set. |
| Light, medium and heavy water steps | A softened thump, slower broadband spray and seeded clusters of upward chirps for bubbles. |
| Tracer Autocannon | A high, short bore pulse with a sharp noise attack and a quick mechanical return. |
| Span Autocannon | A deeper bore pulse and a longer gas and latch tail. |
| Farline Cannon | A lower bore sweep with a longer gas tail and a delayed slide. |
| Kiln Cannon | The lowest, longest bore sweep with a broad noise attack and a heavy delayed latch. |
| Grain Rotary Cannon | Six closely spaced pulses layered with a rising motor tone. |
| Filament Beam | A bright, falling discharge with amplitude modulation and filtered arc noise. |
| Grid Energy Cannon | Layered low discharges, a sub-bass pulse and a longer electric decay. |
| Flit Missile Rack | Three light eject pulses, higher turbine chirps and narrow spray. |
| Arch Missile Rack | Four more widely spaced releases, lower chirps and a longer plume. |
| Bank Rocket Rack | Four close, harder launches with a stronger exhaust and slower turbine sweeps than Flit. |
| Armour impact | A damped strike, two inharmonic metal resonances and a high shard burst. |
| Ground impact | A deeper strike with low resonance and short band-limited dust noise. |
| Part destroyed | A downward scrape and modulated tearing noise followed by a secondary metal hit. |
| Mech destroyed | An electrical failure and falling chassis over three staggered, pitched impacts. |
| Overheat warning | Three rising, slightly dissonant tone pairs. |
| Overheat shutdown | Descending carrier tones, filtered vent noise and a low relay drop. |
| Selection | One short high tone with an inharmonic partial. |
| Order given / refused | Two short UI tones that rise for acceptance or fall for refusal. |
| Battle start / victory / defeat | Short sequences of struck resonators with a little filtered texture. The opening widens in pitch, victory ascends and defeat descends. |
| Menu / battle placeholders | Two four-second low oscillator drones with different pitches and modulation rates. Each oscillator completes whole cycles across the loop. |

The battle uses the walker's `step_landed` position to choose the surface. Weapon fire plays once per salvo, hits play at the damage location, misses use the visual ground impact point, and shutdown follows the simulation's overheated event. The warning plays above 75 percent heat with a per-unit cooldown. Effects use inverse-distance attenuation, per-cue voice caps and a 28-voice total cap. Command UI and battle stings use the Interface bus.

Music scans `audio/music/` for imported WAV, OGG or MP3 files whose names begin with the state plus an underscore, such as `battle_intense_01.ogg`. A file may also use the state alone as its name. States are `menu`, `battle`, `battle_intense`, `victory` and `defeat`. Tracks loop and fade across state changes over about 1.8 seconds. Sustained fire can trigger intense music at any roster size. Attrition triggers it with four or fewer units standing once at least half the starting roster is gone. Multiple eligible tracks rotate in filename order on state entry. Files with `_placeholder` in the name yield to real tracks for that state. A missing intense track keeps ordinary battle music. Missing tracks in other states fade to silence. A draw also fades to silence. Results are from the selected side's perspective, including when spectating.

The start screen's **Sound** panel adjusts Master, Music, Effects and Interface live and saves the levels to `user://audio.cfg` on close.

To make evidence, run `godot --headless --path . --script tools/audio/record_battle.gd -- /path/to/events.json 7` after importing. Then run `python3 tools/audio/evidence.py /path/to/events.json /path/to/output`. Headless runs resolve tracks and emit cue requests without opening playback voices. The evidence tool uses Pillow for the spectrogram sheet. It uses the real battle cue times and camera positions, with an approximation of Godot's spatial mix.
