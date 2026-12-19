#!/usr/bin/env python3
"""Generate Settled Shores' procedural ambience and placeholder sound effects.

Every file is synthesized from scratch, so the resulting audio is original and
carries no sample-library licensing. Third-party SFX are deliberately excluded
and protected from writes. The script is deterministic: the same version
produces byte-identical WAV files, which keeps regeneration reviewable.

Run from the repository root with the local tooling environment:

    .venv-tools/bin/python cli/generate_audio.py
    .venv-tools/bin/python cli/generate_audio.py --check

`--check` only reports what would be written. The music tracks are composed
elsewhere and are copied into the project by hand; this script only creates the
ambience loops and the original procedural gameplay effects. Manually selected
third-party effects are never generated or overwritten; see
`godot/assets/audio/CREDITS.md` for the authoritative per-file provenance.
"""

from __future__ import annotations

import argparse
import math
from pathlib import Path

import numpy as np

SAMPLE_RATE = 44100
REPO_ROOT = Path(__file__).resolve().parents[1]
ASSET_ROOT = REPO_ROOT / "godot" / "assets" / "audio"
PEAK = 0.89
PROTECTED_ASSETS = frozenset(
    (ASSET_ROOT / "sfx" / category / f"{stem}_{index}.wav").resolve()
    for category, stem, last_index in (
        ("interactions", "impact", 3),
        ("interactions", "swing", 2),
        ("consumption", "eat", 3),
        ("consumption", "drink", 2),
        ("environment", "block_place", 2),
        ("environment", "hoe_till", 2),
        ("environment", "seed_plant", 1),
    )
    for index in range(1, last_index + 1)
) | frozenset(
    (ASSET_ROOT / "sfx" / "footsteps" / f"{surface}_{index}.wav").resolve()
    for surface in ("grass", "sand", "stone", "wood")
    for index in range(1, 4)
) | frozenset({(ASSET_ROOT / "ambience" / "wind_loop.wav").resolve()})


# ---------------------------------------------------------------------------
# Signal helpers
# ---------------------------------------------------------------------------


def rng_for(seed: int) -> np.random.Generator:
    return np.random.default_rng(seed)


def periodic_noise(
    seconds: float,
    rng: np.random.Generator,
    low_hz: float | None = None,
    high_hz: float | None = None,
    tilt: float = 0.0,
) -> np.ndarray:
    """Band-limited noise that loops seamlessly.

    Random phases on FFT bins make the signal exactly periodic over the buffer,
    so a looped ambience bed has no seam. A gentle spectral tilt keeps the top
    end soft instead of hissy.
    """

    count = int(round(seconds * SAMPLE_RATE))
    bins = np.fft.rfftfreq(count, 1.0 / SAMPLE_RATE)
    magnitude = np.ones_like(bins)
    magnitude[0] = 0.0
    if low_hz:
        magnitude *= bins**2 / (bins**2 + low_hz**2)
    if high_hz:
        magnitude *= high_hz**2 / (bins**2 + high_hz**2)
    if tilt:
        magnitude *= (np.maximum(bins, 20.0) / 1000.0) ** tilt
    phase = rng.uniform(0.0, 2.0 * math.pi, size=bins.shape)
    spectrum = magnitude * np.exp(1j * phase)
    signal = np.fft.irfft(spectrum, n=count)
    return signal / (np.max(np.abs(signal)) + 1e-9)


def one_shot_noise(
    seconds: float,
    rng: np.random.Generator,
    low_hz: float,
    high_hz: float,
    decay: float,
) -> np.ndarray:
    """Filtered noise burst with an exponential decay, for impacts and steps."""

    count = int(round(seconds * SAMPLE_RATE))
    white = rng.standard_normal(count)
    bins = np.fft.rfftfreq(count, 1.0 / SAMPLE_RATE)
    magnitude = bins**2 / (bins**2 + low_hz**2)
    magnitude *= high_hz**2 / (bins**2 + high_hz**2)
    magnitude[0] = 0.0
    spectrum = np.fft.rfft(white) * magnitude
    burst = np.fft.irfft(spectrum, n=count)
    burst /= np.max(np.abs(burst)) + 1e-9
    envelope = np.exp(-np.linspace(0.0, 1.0, count) * decay)
    return burst * envelope


def sine_sweep(
    start_hz: float,
    end_hz: float,
    seconds: float,
    envelope: np.ndarray | None = None,
) -> np.ndarray:
    count = int(round(seconds * SAMPLE_RATE))
    t = np.linspace(0.0, seconds, count, endpoint=False)
    frequency = np.linspace(start_hz, end_hz, count)
    phase = 2.0 * math.pi * np.cumsum(frequency) / SAMPLE_RATE
    signal = np.sin(phase)
    if envelope is None:
        envelope = np.hanning(count)
    return signal * envelope


def place(buffer: np.ndarray, sample: np.ndarray, offset: float) -> None:
    """Mix `sample` into `buffer` starting at `offset` seconds, clipped to fit."""

    start = int(round(offset * SAMPLE_RATE))
    if start >= buffer.size:
        return
    end = min(buffer.size, start + sample.size)
    buffer[start:end] += sample[: end - start]


def lfo(seconds: float, cycles: float, rng: np.random.Generator | None = None) -> np.ndarray:
    """Low-frequency modulation with whole cycles, so loops stay periodic."""

    count = int(round(seconds * SAMPLE_RATE))
    t = np.arange(count) / SAMPLE_RATE
    phase = rng.uniform(0.0, 2.0 * math.pi) if rng is not None else 0.0
    return 0.5 + 0.5 * np.sin(2.0 * math.pi * cycles * t / seconds + phase)


def level(signal: np.ndarray, target_rms: float) -> np.ndarray:
    """Match perceived loudness across assets, then respect the peak ceiling.

    Peak-only normalization made a resonant wood knock far louder than a soft
    grass step, so each category is balanced by RMS and then limited.
    """

    rms = float(np.sqrt(np.mean(signal**2)))
    gain = target_rms / rms if rms > 1e-9 else 1.0
    highest = float(np.max(np.abs(signal))) * gain
    if highest > PEAK:
        gain *= PEAK / highest
    return signal * gain


def soft_clip(signal: np.ndarray) -> np.ndarray:
    return np.tanh(signal * 0.9) * 0.94


def write_wav(path: Path, signal: np.ndarray, target_rms: float) -> None:
    import struct

    if path.resolve() in PROTECTED_ASSETS:
        raise ValueError(f"refusing to overwrite manually selected asset: {path}")
    path.parent.mkdir(parents=True, exist_ok=True)
    pcm = np.clip(level(signal, target_rms), -1.0, 1.0)
    data = (pcm * 32767.0).astype("<i2").tobytes()
    header = b"RIFF" + struct.pack("<I", 36 + len(data)) + b"WAVE"
    header += b"fmt " + struct.pack("<IHHIIHH", 16, 1, 1, SAMPLE_RATE, SAMPLE_RATE * 2, 2, 16)
    header += b"data" + struct.pack("<I", len(data))
    path.write_bytes(header + data)


# ---------------------------------------------------------------------------
# Ambience
# ---------------------------------------------------------------------------


def wind_loop() -> np.ndarray:
    seconds = 10.0
    rng = rng_for(101)
    body = periodic_noise(seconds, rng, 60.0, 900.0, tilt=-0.35)
    air = periodic_noise(seconds, rng, 700.0, 3200.0, tilt=-0.6)
    gusts = lfo(seconds, 3.0, rng) ** 1.8
    held = lfo(seconds, 1.0, rng)
    signal = body * (0.35 + 0.65 * gusts) + air * (0.06 + 0.16 * held)
    return signal * 0.9


def ocean_loop() -> np.ndarray:
    seconds = 12.0
    rng = rng_for(202)
    wash = periodic_noise(seconds, rng, 90.0, 1500.0, tilt=-0.3)
    foam = periodic_noise(seconds, rng, 1200.0, 5200.0, tilt=-0.7)
    # Two surge cycles with different periods avoid an obvious repeating wave.
    surge = 0.45 + 0.55 * lfo(seconds, 4.0, rng) ** 2.2
    swell = 0.70 + 0.30 * lfo(seconds, 1.0, rng)
    signal = wash * surge * swell + foam * (0.05 + 0.22 * surge**3)
    # A very soft low rumble keeps the bed grounded on small speakers.
    t = np.arange(signal.size) / SAMPLE_RATE
    signal += 0.05 * np.sin(2.0 * math.pi * 55.0 * t) * swell
    return signal


def lake_loop() -> np.ndarray:
    seconds = 10.0
    rng = rng_for(505)
    # Gentle freshwater lapping: soft mid-band ripples instead of a heavy surf.
    lapping = periodic_noise(seconds, rng, 140.0, 1100.0, tilt=-0.35)
    ripples = periodic_noise(seconds, rng, 700.0, 2600.0, tilt=-0.85)
    lap = 0.40 + 0.60 * lfo(seconds, 5.0, rng) ** 1.8
    drift = 0.72 + 0.28 * lfo(seconds, 2.0, rng)
    signal = lapping * lap * drift + ripples * (0.04 + 0.12 * lap**2)
    return signal


def rain_loop() -> np.ndarray:
    seconds = 8.0
    rng = rng_for(606)
    # Steady shower bed with a light patter texture on top.
    bed = periodic_noise(seconds, rng, 220.0, 4200.0, tilt=-0.55)
    patter = periodic_noise(seconds, rng, 1100.0, 6500.0, tilt=-0.75)
    gust = 0.78 + 0.22 * lfo(seconds, 3.0, rng)
    chatter = 0.85 + 0.15 * lfo(seconds, 7.0, rng)
    signal = bed * gust * chatter + patter * (0.18 + 0.14 * gust)
    return signal


def night_loop() -> np.ndarray:
    seconds = 12.0
    rng = rng_for(303)
    bed = periodic_noise(seconds, rng, 80.0, 700.0, tilt=-0.5) * 0.18
    signal = bed.copy()
    # Crickets: short bright chirp trains, staggered so they never lock in step.
    for index in range(14):
        offset = (index / 14.0) * seconds + float(rng.uniform(-0.15, 0.15))
        # Keep each train inside the buffer so no chirp is truncated at the loop.
        offset = float(np.clip(offset, 0.0, seconds - 0.25))
        chirp = one_shot_noise(0.045, rng, 3600.0, 6200.0, 9.0) * 0.10
        train = np.zeros(int(0.20 * SAMPLE_RATE))
        for pulse in range(3):
            start = int(pulse * 0.055 * SAMPLE_RATE)
            end = min(train.size, start + chirp.size)
            train[start:end] += chirp[: end - start]
        place(signal, train, offset)
    t = np.arange(signal.size) / SAMPLE_RATE
    signal += 0.035 * np.sin(2.0 * math.pi * 82.0 * t) * lfo(seconds, 1.0, rng)
    return signal


def birdsong(seed: int) -> np.ndarray:
    rng = rng_for(seed)
    seconds = 2.6
    signal = np.zeros(int(seconds * SAMPLE_RATE))
    chirps = int(rng.integers(3, 6))
    for index in range(chirps):
        offset = float(rng.uniform(0.05, seconds - 0.45))
        length = float(rng.uniform(0.08, 0.16))
        start_hz = float(rng.uniform(2200.0, 3600.0))
        end_hz = start_hz * float(rng.uniform(1.05, 1.45))
        count = int(round(length * SAMPLE_RATE))
        envelope = np.hanning(count) ** 1.4 * float(rng.uniform(0.45, 0.8))
        chirp = sine_sweep(start_hz, end_hz, length, envelope)
        vibrato = 0.14 * np.sin(2.0 * math.pi * 38.0 * np.arange(count) / SAMPLE_RATE)
        chirp *= 1.0 + vibrato
        place(signal, chirp, offset)
    signal += one_shot_noise(seconds, rng, 900.0, 2600.0, 18.0) * 0.015
    return soft_clip(signal)


# ---------------------------------------------------------------------------
# Procedural effects
# ---------------------------------------------------------------------------


def pickup(seed: int) -> np.ndarray:
    rng = rng_for(seed)
    seconds = 0.16
    lift = sine_sweep(720.0, 1080.0, seconds, np.hanning(int(seconds * SAMPLE_RATE)) ** 2)
    tick = one_shot_noise(0.05, rng, 1200.0, 4200.0, 16.0) * 0.25
    signal = lift * 0.22
    place(signal, tick, 0.0)
    return signal


def placeholder_sound(seed: int, kind: str) -> np.ndarray:
    """Make a soft, filtered one-shot for an easily replaced SFX placeholder."""

    rng = rng_for(seed)
    if kind == "water_enter":
        seconds, low_hz, high_hz, decay = 0.52, 250.0, 1850.0, 4.8
    elif kind == "water_exit":
        seconds, low_hz, high_hz, decay = 0.58, 190.0, 1350.0, 5.4
    elif kind == "swimming":
        seconds, low_hz, high_hz, decay = 0.48, 260.0, 1550.0, 4.2
    elif kind in ("hoe_till", "seed_plant"):
        seconds, low_hz, high_hz, decay = 0.24, 240.0, 1250.0, 10.0
    else:
        seconds, low_hz, high_hz, decay = 0.22, 180.0, 1100.0, 11.0
    count = int(round(seconds * SAMPLE_RATE))
    envelope = np.sin(np.linspace(0.0, math.pi, count)) ** 1.6
    if kind == "swimming":
        signal = np.zeros(count)
        puff_seconds = 0.20
        puff_count = int(round(puff_seconds * SAMPLE_RATE))
        puff_envelope = np.sin(np.linspace(0.0, math.pi, puff_count)) ** 1.5
        for offset in (0.0, 0.15):
            puff = one_shot_noise(puff_seconds, rng, low_hz, high_hz, decay) * puff_envelope
            place(signal, puff, offset)
        return signal
    body = one_shot_noise(seconds, rng, low_hz, high_hz, decay)
    airy = one_shot_noise(seconds, rng, high_hz * 0.7, high_hz * 1.8, decay + 2.0)
    return (body * 0.72 + airy * 0.18) * envelope


# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------


def build() -> dict[Path, tuple[np.ndarray, float]]:
    """Return procedural and placeholder files, never third-party effects."""

    files: dict[Path, tuple[np.ndarray, float]] = {}
    ambience = ASSET_ROOT / "ambience"
    interactions = ASSET_ROOT / "sfx" / "interactions"
    environment = ASSET_ROOT / "sfx" / "environment"

    files[ambience / "ocean_loop.wav"] = (ocean_loop(), 0.10)
    files[ambience / "lake_loop.wav"] = (lake_loop(), 0.075)
    files[ambience / "rain_loop.wav"] = (rain_loop(), 0.085)
    files[ambience / "night_loop.wav"] = (night_loop(), 0.09)
    for index in range(1, 4):
        files[ambience / f"birds_day_{index}.wav"] = (birdsong(400 + index), 0.06)

    for index in range(1, 3):
        files[interactions / f"pickup_{index}.wav"] = (pickup(720 + index), 0.09)

    kind_specs = (
        ("water_enter", 0.028, 1700, 2),
        ("water_exit", 0.025, 1800, 2),
        ("swimming", 0.022, 1900, 2),
    )
    for kind, target_rms, seed_base, variation_count in kind_specs:
        for index in range(1, variation_count + 1):
            seed = seed_base + index
            files[environment / f"{kind}_{index}.wav"] = (
                placeholder_sound(seed, kind),
                target_rms,
            )
    return files


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="report files without writing")
    arguments = parser.parse_args()

    files = build()
    protected = sorted(path for path in files if path.resolve() in PROTECTED_ASSETS)
    if protected:
        parser.error("build includes protected third-party assets: " + ", ".join(map(str, protected)))
    for path, (signal, target_rms) in sorted(files.items()):
        seconds = signal.size / SAMPLE_RATE
        if arguments.check:
            print(f"would write {path} ({seconds:.2f}s)")
            continue
        write_wav(path, signal, target_rms)
        print(f"wrote {path} ({seconds:.2f}s)")
    print(f"{len(files)} files, {SAMPLE_RATE} Hz mono 16-bit")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
