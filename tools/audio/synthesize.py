#!/usr/bin/env python3
"""Generate original mono PCM audio using Python and NumPy."""
import argparse
import hashlib
import json
from pathlib import Path
import wave

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
RATE = 32000
TAU = 2 * np.pi

# Duration, fundamental, and pulse interval. The salvo size comes from game data.
BALLISTIC = {
    "tracer_autocannon": (0.28, 148, 0),
    "span_autocannon": (0.36, 111, 0),
    "farline_cannon": (0.64, 76, 0),
    "kiln_cannon": (0.85, 49, 0),
    "grain_rotary": (0.30, 133, 0.050),
}
MISSILES = {
    "flit_missile": (0.30, 770, 0.082, 0.7),
    "arch_missile": (0.53, 370, 0.097, 1.0),
    "bank_rocket": (0.37, 570, 0.065, 1.4),
}


def clock(seconds):
    return np.arange(round(seconds * RATE), dtype=float) / RATE


def chirp(t, start, end, phase=0.0):
    return np.sin(TAU * (start * t + (end - start) * t * t / (2 * len(t) / RATE)) + phase)


def damped(t, frequency, decay, phase=0.0):
    return np.sin(TAU * frequency * t + phase) * np.exp(-t / decay)


def band_noise(t, rng, low, high):
    frequencies = np.fft.rfftfreq(t.size, 1 / RATE)
    high_pass = -np.expm1(-(frequencies / low) ** 4)
    low_pass = np.exp(-(frequencies / high) ** 4)
    noise = np.fft.irfft(np.fft.rfft(rng.standard_normal(t.size)) * high_pass * low_pass, n=t.size)
    return noise / np.sqrt(np.mean(noise**2))


def put(signal, layer, offset):
    start = round(offset * RATE)
    signal[start:start + len(layer)] += layer


def fade(t, seconds):
    return np.sin(np.minimum(t / seconds, 1) * np.pi / 2) ** 2


def footstep(weight, wet, rng):
    mass = {"light": 0, "medium": 1, "heavy": 2}[weight]
    t = clock(0.35 + mass * 0.11 + 0.27 * wet)
    f = (97 - 20 * mass) * rng.uniform(0.94, 1.06)
    thump = 1.8 * chirp(t, f * 1.9, f * 0.72) * np.exp(-t / (0.035 + mass * 0.022))
    frame = 0.32 * damped(t, f * 3.71, 0.065) + 0.15 * damped(t, f * 6.25, 0.047)
    if not wet:
        grit = band_noise(t, rng, 730, 3150) * np.exp(-t / 0.027)
        drag = band_noise(t, rng, 155, 700) * fade(t, 0.026) * np.exp(-t / 0.069)
        return thump + frame + 0.34 * grit + 0.47 * drag
    foam = band_noise(t, rng, 670, 5900) * fade(t, 0.013) * np.exp(-t / (0.088 + mass * 0.027))
    bubbles = np.zeros_like(t)
    for _ in range(10 + mass * 4):
        onset = rng.uniform(0.035, 0.29 + mass * 0.035)
        p = clock(rng.uniform(0.045, 0.11))
        bubble = chirp(p, rng.uniform(320, 800), rng.uniform(880, 1510))
        put(bubbles, 0.23 * bubble * fade(p, 0.005) * np.exp(-p / 0.019), onset)
    return 0.74 * thump + 0.42 * frame + 0.84 * foam + bubbles


def cannon(weapon, shots, rng):
    length, frequency, spacing = BALLISTIC[weapon]
    t = clock(length)
    out = np.zeros(round((length + (shots - 1) * spacing) * RATE))
    for shot in range(shots):
        f = frequency * rng.uniform(0.95, 1.05)
        bore = 1.9 * chirp(t, f * 2.3, f * 0.50) * np.exp(-t / (0.035 + length * 0.085))
        shock = 0.68 * band_noise(t, rng, 1450, 6900) * np.exp(-t / 0.012)
        gas = 0.54 * band_noise(t, rng, 95, 530) * np.exp(-t / (length * 0.16))
        slide = np.zeros_like(t)
        p = clock(length * 0.35)
        latch = 0.4 * band_noise(p, rng, 990, 3800) + damped(p, f * 5.73, 0.032)
        put(slide, 0.31 * latch * fade(p, 0.002) * np.exp(-p / 0.024), length * 0.23)
        put(out, (bore + shock + gas + slide) * fade(t, 0.002), shot * spacing)
    if spacing:
        p = clock(len(out) / RATE)
        out += 0.37 * chirp(p, 94, 310) * fade(p, 0.035) * np.exp(-p / 0.37)
    return out


def launcher(weapon, shots, rng):
    length, turbine, spacing, blast = MISSILES[weapon]
    t = clock(length)
    out = np.zeros(round((length + (shots - 1) * spacing) * RATE))
    for shot in range(shots):
        f = turbine * rng.uniform(0.89, 1.11)
        eject = 1.1 * damped(t, 94 + 24 * blast, 0.027) + 0.44 * damped(t, 620, 0.016)
        exhaust = band_noise(t, rng, turbine * 0.46, turbine * 4.8) * np.exp(-t / (length * 0.21))
        turbine_sweep = chirp(t, f, f * 1.9, rng.uniform(0, TAU))
        spin = fade(t, 0.014) * np.exp(-t / (length * 0.32))
        plume = exhaust * (0.66 + 0.34 * turbine_sweep)
        put(out, (eject + blast * plume + 0.48 * turbine_sweep * spin) * fade(t, 0.003), shot * spacing)
    return out


def energy(weapon, rng):
    grid = weapon == "grid_energy_cannon"
    t = clock(0.92 if grid else 0.57)
    f = (265 if grid else 1230) * rng.uniform(0.96, 1.04)
    discharge = chirp(t, f * 1.6, f * 0.25) + 0.24 * chirp(t, f * 2.12, f * 0.64)
    carrier = chirp(t, f * 0.78, f * 0.47, phase=0.6)
    modulation = 1 + 0.45 * np.sin(TAU * (112 if grid else 81) * t)
    arc = band_noise(t, rng, 1650, 6800) * np.exp(-t / 0.125)
    body = 1.55 * damped(t, 54, 0.15) if grid else 0.31 * damped(t, 164, 0.073)
    return body + 0.47 * arc + modulation * (discharge * np.exp(-t / 0.14) +
        0.39 * carrier * fade(t, 0.016) * np.exp(-t / 0.24))


def impact(armour, rng):
    t = clock(0.39 if armour else 0.47)
    f = rng.uniform(147, 193) if armour else rng.uniform(65, 91)
    slam = 1.2 * damped(t, f, 0.035)
    if armour:
        shards = band_noise(t, rng, 2000, 6700) * np.exp(-t / 0.021)
        return slam + 0.58 * damped(t, f * 5.38, 0.078) + 0.3 * damped(t, f * 8.22, 0.043) + 0.5 * shards
    dust = band_noise(t, rng, 180, 1530) * np.exp(-t / 0.078)
    return slam + 0.72 * dust + 0.35 * damped(t, f * 0.61, 0.061)


def damaged_part(rng):
    t = clock(0.88)
    buckling = band_noise(t, rng, 310, 3500) * np.exp(-t / 0.11)
    spatters = (0.4 + 0.6 * np.sin(TAU * 41 * t) ** 2) * buckling
    rip = chirp(t, 760, 182) * np.exp(-t / 0.10)
    put(spatters, 0.45 * impact(True, rng) * fade(clock(0.39), 0.003), 0.37)
    return spatters + 0.65 * rip + 0.89 * damped(t, 132, 0.07)


def collapse(rng):
    t = clock(2.35)
    failure = 0.71 * band_noise(t, rng, 480, 5500) * np.exp(-t / 0.15)
    out = failure + 1.2 * chirp(t, 144, 35) * np.exp(-t / 0.34)
    out += 0.28 * band_noise(t, rng, 90, 590) * fade(t, 0.13) * np.exp(-t / 0.58)
    for delay, gain, length in [(0.49, 0.37, 0.31), (0.94, 1.0, 1.22), (1.19, 0.43, 0.67)]:
        p = clock(length)
        slam = 1.42 * chirp(p, 86, 28) * np.exp(-p / 0.16)
        rubble = band_noise(p, rng, 75, 1550) * np.exp(-p / 0.17)
        put(out, gain * (slam + 0.78 * rubble) * fade(p, 0.007), delay)
    return out


def heat(shutdown, rng):
    if not shutdown:
        out = np.zeros_like(clock(0.8))
        t = clock(0.23)
        alarm = chirp(t, 780, 920) + 0.53 * chirp(t, 518, 613)
        for delay in (0.0, 0.28, 0.52):
            put(out, alarm * fade(t, 0.014) * fade(t[::-1], 0.015) * np.exp(-t / 0.073), delay)
        return out
    t = clock(1.04)
    sag = chirp(t, 584, 65) + 0.45 * chirp(t, 820, 114)
    hiss = band_noise(t, rng, 350, 2930) * np.exp(-t / 0.19)
    relay = np.zeros_like(t)
    p = clock(0.34)
    put(relay, 0.72 * damped(p, 87, 0.064) * fade(p, 0.004), 0.31)
    return sag * np.exp(-t / 0.19) + 0.55 * hiss + relay


def interface(name):
    notes = {
        "select": [(0, 980)],
        "order_given": [(0, 670), (0.075, 1010)],
        "order_refused": [(0, 365), (0.075, 267)],
    }[name]
    out = np.zeros_like(clock(notes[-1][0] + 0.153))
    t = clock(0.15)
    for delay, f in notes:
        tone = damped(t, f, 0.032) + 0.19 * damped(t, f * 2.43, 0.018)
        put(out, tone * fade(t, 0.006), delay)
    return out


def sting(name, rng):
    notes = {
        "start": [(0, 77), (0.15, 116), (0.38, 173)],
        "victory": [(0, 96), (0.19, 143), (0.38, 191), (0.55, 238)],
        "defeat": [(0, 145), (0.22, 114), (0.45, 72), (0.62, 57)],
    }[name]
    out = np.zeros_like(clock(notes[-1][0] + 1.01))
    t = clock(1)
    for delay, f in notes:
        body = damped(t, f, 0.24) + 0.3 * damped(t, f * 2.005, 0.18)
        steel = 0.22 * damped(t, f * 3.89, 0.11) + 0.10 * damped(t, f * 6.27, 0.10)
        swell = body + steel + 0.1 * band_noise(t, rng, 270, 1750) * np.exp(-t / 0.06)
        put(out, swell * fade(t, 0.033), delay)
    return out


def drone(battle):
    # Carrier and modulation frequencies all complete whole cycles in four seconds.
    t = clock(4)
    frequencies = (44, 65, 93, 143) if battle else (46, 69, 103, 155)
    bed = sum(amplitude * np.sin(TAU * f * t + 0.17 * np.sin(TAU * 0.25 * t))
              for amplitude, f in zip((1, 0.52, 0.46, 0.19), frequencies))
    rhythm = 0.72 + 0.28 * np.sin(TAU * (1.25 if battle else 0.5) * t)
    return bed * rhythm


def wav(path, samples, peak_db, fade_in=0.003, loop=False):
    if loop:
        signal = samples - np.mean(samples)
    else:
        t = clock(len(samples) / RATE)
        window = fade(t, fade_in) * fade(t[::-1], 0.024)
        # Remove DC under the same taper that forces both endpoints to zero.
        signal = (samples - np.average(samples, weights=window)) * window
    normalized = signal * (10 ** (peak_db / 20) / np.max(np.abs(signal)))
    pcm = np.rint(normalized * 32767).astype("<i2")
    with wave.open(str(path), "wb") as output:
        output.setparams((1, 2, RATE, 0, "NONE", "not compressed"))
        output.writeframes(pcm.tobytes())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=ROOT / "audio")
    directory = parser.parse_args().output
    sfx = directory / "sfx"
    music = directory / "music"
    sfx.mkdir(parents=True, exist_ok=True)
    music.mkdir(parents=True, exist_ok=True)

    def effect(name, variants, synth, peak_db=-4, fade_in=0.003):
        for i in range(1, variants + 1):
            stem = f"{name}__{i:02}" if variants > 1 else name
            seed = int.from_bytes(hashlib.sha256(stem.encode()).digest()[:8], "little")
            wav(sfx / f"{stem}.wav", synth(np.random.default_rng(seed)), peak_db, fade_in=fade_in)

    for weight in ("light", "medium", "heavy"):
        for wet in (False, True):
            surface = "water" if wet else "ground"
            effect(f"step_{weight}_{surface}", 3, lambda rng: footstep(weight, wet, rng), -6)
    for path in sorted((ROOT / "data/weapons").glob("*.json")):
        w = json.loads(path.read_text())
        weapon, shots = w["id"], w["shots_per_salvo"]
        if w["kind"] == "energy":
            effect(f"fire_{weapon}", 2, lambda rng: energy(weapon, rng), fade_in=0.007)
        elif weapon in BALLISTIC:
            effect(f"fire_{weapon}", 2, lambda rng: cannon(weapon, shots, rng), fade_in=0.007)
        elif weapon in MISSILES:
            effect(f"fire_{weapon}", 2, lambda rng: launcher(weapon, shots, rng), fade_in=0.007)
        else:
            raise ValueError(f"No synthesis parameters for {weapon}")
    effect("impact_armour", 3, lambda rng: impact(True, rng), -6, fade_in=0.007)
    effect("impact_ground", 3, lambda rng: impact(False, rng), -7, fade_in=0.007)
    effect("part_destroyed", 2, damaged_part)
    effect("mech_destroyed", 1, collapse, -3)
    effect("overheat_warning", 1, lambda rng: heat(False, rng), -8)
    effect("overheat_shutdown", 1, lambda rng: heat(True, rng), -6)
    for cue in ("select", "order_given", "order_refused"):
        effect(f"ui_{cue}", 1, lambda _rng: interface(cue), -11)
    for cue in ("start", "victory", "defeat"):
        effect(f"battle_{cue}", 1, lambda rng: sting(cue, rng), -6)
    wav(music / "menu_placeholder.wav", drone(False), -11, loop=True)
    wav(music / "battle_placeholder.wav", drone(True), -11, loop=True)


if __name__ == "__main__":
    main()
