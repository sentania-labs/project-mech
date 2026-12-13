#!/usr/bin/env python3
"""Mix a recorded battle and produce a spectrogram sheet and PCM measurements."""
import argparse
from collections import Counter
from functools import lru_cache
import json
from pathlib import Path
import wave

import numpy as np
from PIL import Image, ImageDraw

from synthesize import RATE, ROOT, fade


@lru_cache(maxsize=None)
def read_pcm(path):
    with wave.open(str(path), "rb") as source:
        assert (source.getframerate(), source.getnchannels(), source.getsampwidth()) == (RATE, 1, 2), path
        return np.frombuffer(source.readframes(source.getnframes()), dtype="<i2").astype(float) / 32768


def resource(path):
    return read_pcm(ROOT / path.removeprefix("res://"))


def amplitude(db):
    return 10 ** (db / 20)


def dbfs(value):
    return 20 * np.log10(max(value, 1e-9))


def metrics(samples):
    edge = RATE // 1000
    return {
        "peak": dbfs(np.max(np.abs(samples))),
        "rms": dbfs(np.sqrt(np.mean(samples**2))),
        "dc": float(np.mean(samples)),
        "edge_step": max(np.max(np.abs(np.diff(samples[:edge + 1], axis=0))),
                         np.max(np.abs(np.diff(samples[-(edge + 1):], axis=0)))),
    }


def mix_music(output, trace):
    gain_step = 1 / (RATE * trace["fade_seconds"])
    volume = trace["levels"]["Music"] * amplitude(trace["music_db"])
    decks = {}
    transitions = [change for change in trace["music"] if change["time"] < len(output) / RATE]
    for i, change in enumerate(transitions):
        start = round(change["time"] * RATE)
        end = round(transitions[i + 1]["time"] * RATE) if i + 1 < len(transitions) else len(output)
        active = change["path"]
        if active and active not in decks:
            decks[active] = (0.0, start)
        frames = np.arange(end - start)
        for path, (gain, origin) in list(decks.items()):
            step = gain_step if path == active else -gain_step
            envelope = np.clip(gain + step * frames, 0.0, 1.0)
            source = resource(path)
            audio = source[(frames + start - origin) % len(source)] * envelope * volume
            output[start:end] += audio[:, None]
            next_gain = np.clip(gain + step * len(frames), 0.0, 1.0)
            if path != active and next_gain == 0.0:
                del decks[path]
            else:
                decks[path] = (next_gain, origin)


def mix_battle(trace, path):
    output = np.zeros((RATE * 30, 2))
    mix_music(output, trace)
    rng = np.random.default_rng(trace["seed"])
    admitted = Counter()
    voices = []
    for event in trace["cues"]:
        start = round(event["time"] * RATE)
        if start >= len(output):
            break
        cue = event["cue"]
        entry = trace["catalog"][cue]
        voices = [(end, name) for end, name in voices if end > start]
        if len(voices) >= trace["max_voices"] or sum(name == cue for _, name in voices) >= entry["limit"]:
            continue

        distance = event.get("distance", 0.0)
        if distance >= entry["range"]:
            continue
        bus = "Effects" if event["positional"] else "Interface"
        pitch = 1 + rng.uniform(-trace["pitch_jitter"], trace["pitch_jitter"])
        source = resource(rng.choice(entry["files"]))
        frames = np.arange(0, len(source), pitch)
        wave_data = np.interp(frames, np.arange(len(source)), source, right=0)
        level = trace["levels"][bus] * amplitude(entry["gain_db"] + rng.uniform(
            -trace["gain_jitter_db"], trace["gain_jitter_db"]))
        pan = event.get("pan", 0.0)
        if event["positional"]:
            # Approximate the game's inverse distance and distance fade in stereo.
            level *= min(1.0, trace["unit_distance"] / max(distance, 1.0)) * (1 - distance / entry["range"])
        stereo = np.sqrt([1 - pan, 1 + pan])
        stop = min(start + len(wave_data), len(output))
        output[start:stop] += wave_data[:stop - start, None] * (level * stereo)
        voices.append((start + len(wave_data), cue))
        admitted[cue] += 1
    output *= trace["levels"]["Master"]
    output[-RATE // 20:] *= fade(np.arange(RATE // 20)[::-1] / RATE, 0.05)[:, None]
    assert np.max(np.abs(output)) < 1.0, "Battle mix clips before export"
    with wave.open(str(path), "wb") as file:
        file.setparams((2, 2, RATE, 0, "NONE", "not compressed"))
        file.writeframes(np.rint(output * 32767).astype("<i2").tobytes())
    print(f"30.00 s stereo, {sum(admitted.values())} events across {len(admitted)} cues, "
          f"{metrics(output)['peak']:.2f} dBFS peak, {metrics(output)['rms']:.2f} dBFS RMS")


def spectrogram(samples, width, height, loop):
    frame = 1024
    window = np.hanning(frame)
    padded = np.pad(samples, frame // 2, mode="wrap" if loop else "constant")
    centers = np.linspace(0, len(samples) - 1, width).astype(int)
    windows = np.lib.stride_tricks.sliding_window_view(padded, frame)[centers]
    spectrum = np.abs(np.fft.rfft(windows * window, axis=1)) * (2 / window.sum())
    frequencies = np.fft.rfftfreq(frame, 1 / RATE)
    axis = np.geomspace(15000, 45, height)
    bins = np.stack([np.interp(axis, frequencies, column) for column in spectrum], axis=1)
    strength = np.clip((20 * np.log10(np.maximum(bins, 1e-9)) + 74) / 58, 0, 1)
    colors = [(14, 16, 30), (55, 39, 106), (147, 54, 122), (224, 102, 74), (255, 229, 147)]
    stops = np.linspace(0.0, 1.0, len(colors))
    pixels = np.stack([np.interp(strength, stops, band) for band in zip(*colors)], axis=2)
    return Image.fromarray(pixels.astype("uint8"))


def sheet_and_metrics(output):
    paths = sorted((ROOT / "audio/sfx").glob("*.wav")) + sorted((ROOT / "audio/music").glob("*_placeholder.wav"))
    columns, cell_width, cell_height = 4, 268, 124
    margin, header = 16, 58
    rows = (len(paths) + columns - 1) // columns
    sheet = Image.new("RGB", (columns * cell_width + 2 * margin, rows * cell_height + header), "#141a24")
    draw = ImageDraw.Draw(sheet)
    draw.text((margin, 10), "Project Mech audio spectrograms", fill="white", font_size=20)
    draw.text((margin, 37), "Each panel runs 0 to the stated duration. Frequency is log-scaled from 45 Hz to 15 kHz. Color spans -74 to -16 dBFS.", fill="#bfc8d8", font_size=12)
    print("| File | Seconds | Peak dBFS | RMS dBFS | DC × 10⁶ FS | Max edge step dBFS |")
    print("| --- | ---: | ---: | ---: | ---: | ---: |")
    for i, path in enumerate(paths):
        samples = read_pcm(path)
        length = len(samples) / RATE
        values = metrics(samples)
        loop = path.parent.name == "music"
        if loop:
            values["edge_step"] = max(values["edge_step"], abs(samples[0] - samples[-1]))
        else:
            assert samples[0] == samples[-1] == 0.0, path
        assert values["peak"] < -1 and abs(values["dc"]) < 1e-5 and values["edge_step"] < 0.056, path
        x = margin + i % columns * cell_width
        y = header + i // columns * cell_height
        draw.text((x, y), path.stem, fill="white", font_size=13)
        draw.text((x + 206, y), f"{length:.2f} s", fill="#bfc8d8", font_size=12)
        sheet.paste(spectrogram(samples, cell_width - 11, cell_height - 23, loop), (x, y + 18))
        print(f"| {path.stem} | {length:.2f} | {values['peak']:.2f} | {values['rms']:.2f} | "
              f"{values['dc'] * 1e6:.2f} | {dbfs(values['edge_step']):.1f} |")
    sheet.save(output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("trace", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    trace = json.loads(args.trace.read_text())
    mix_battle(trace, args.output / "battle-30s.wav")
    sheet_and_metrics(args.output / "spectrograms.png")


if __name__ == "__main__":
    main()
