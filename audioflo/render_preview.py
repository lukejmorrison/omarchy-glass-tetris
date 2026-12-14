"""Render Glassline offline from the same score and tempo map as Audioflo.

Gains match engine.scd: lead 0.22, pad 0.08, bass 0.13, kick 0.2, snare 0.16, hat 0.05.
The preview starts at level 1 and steps through the level-5 B section to
the top of the drop curve, changing tempo on each loop downbeat.
"""

import math
import os
import subprocess
import sys
import wave

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import theme

SR = 44100
GAINS = {"lead": 0.22, "pad": 0.08, "bass": 0.13}
DRUM_GAINS = {0: 0.2, 1: 0.16, 2: 0.05}
PANS = {"lead": -0.12, "pad": 0.08, "bass": 0.0, "drum": 0.0}
PREVIEW_PLAN = (
    (1, 1, 1.2),
    (1, 5, 4.0),
    (1, 10, 8.0),
    (1, 15, 12.0),
)


def master_amp(drive):
    amp = 0.35 + (float(drive) - 0.4) / (12.0 - 0.4) * 0.65
    return min(1.0, max(0.28, amp))


def plan_duration(score, plan):
    total = 0.0
    for loops, level, drive in plan:
        interval = theme.drop_interval_ms(level)
        total += loops * score["loopSteps"] * theme.step_seconds(interval, drive, score)
    return total


def _pan(pan):
    angle = (pan + 1.0) * 0.25 * math.pi
    return math.cos(angle), math.sin(angle)


def _envelope(n, sr, attack, release):
    env = np.ones(n, dtype=np.float64)
    if n < 2:
        return env
    a = min(n // 2, max(1, int(attack * sr)))
    r = min(n - a, max(1, int(release * sr)))
    env[:a] = np.linspace(0.0, 1.0, a, endpoint=False)
    env[-r:] = np.linspace(env[-r], 0.0, r, endpoint=True)
    return env


def _saw(freq, n, sr):
    return (2.0 * ((np.arange(n) * (freq / sr)) % 1.0)) - 1.0


def _add(mix, start, wave, left, right):
    if start >= len(mix) or len(wave) == 0:
        return
    n = min(len(wave), len(mix) - start)
    mix[start:start + n, 0] += wave[:n] * left
    mix[start:start + n, 1] += wave[:n] * right


def _lead(freq, note_n, sr):
    tail = int(0.55 * sr)
    total = note_n + tail
    dry = _saw(freq, note_n, sr) + (_saw(freq * 1.007, note_n, sr) * 0.75)
    dry *= _envelope(note_n, sr, 0.012, 0.06) / 1.75
    src = np.zeros(total)
    src[:note_n] = dry
    chorus = int(0.012 * sr)
    chor = np.zeros(total)
    if chorus < total:
        chor[chorus:] = src[:-chorus]
    sig = (src * 0.72) + (chor * 0.28)
    delay = int(0.18 * sr)
    if 0 < delay < total:
        sig[delay:] += src[:-delay] * 0.45
        twice = delay * 2
        if twice < total:
            sig[twice:] += src[:-twice] * 0.22
    return sig


def _pad(freq, n, sr):
    detunes = (0.992, 0.997, 1.0, 1.004, 1.009)
    saws = np.zeros(n)
    for ratio in detunes:
        saws += _saw(freq * ratio, n, sr)
    saws *= _envelope(n, sr, 0.16, 0.32) / len(detunes)
    y = np.empty(n)
    acc = 0.0
    rate = 0.15
    for i in range(n):
        cutoff = 190.0 + (730.0 * (0.5 + (0.5 * math.sin(2.0 * math.pi * rate * i / sr))))
        coef = math.exp(-2.0 * math.pi * cutoff / sr)
        acc = ((1.0 - coef) * saws[i]) + (coef * acc)
        y[i] = acc
    return y


def _bass(freq, n, sr):
    t = np.arange(n)
    saw = _saw(freq, n, sr)
    amp = np.exp(-t / max(1.0, 0.09 * sr))
    # A short decay closes the note the way the live filter envelope does.
    return saw * amp * _envelope(n, sr, 0.003, 0.02)


def _kick(sr):
    n = int(0.26 * sr)
    t = np.arange(n) / sr
    f0 = (110.0 * np.exp(-t / 0.05)) + 46.0
    phase = np.cumsum(f0) * (2.0 * math.pi / sr)
    body = np.sin(phase) * np.exp(-t / 0.16)
    click_n = int(0.012 * sr)
    click = np.zeros(n)
    click[:click_n] = np.hanning(click_n)
    return (body * 0.92) + (click * 0.2)


def _snare(sr, rng):
    n = int(0.22 * sr)
    noise = rng.uniform(-1.0, 1.0, n)
    noise = np.diff(noise, prepend=0.0)
    t = np.arange(n)
    burst = noise * np.exp(-t / (0.08 * sr))
    body = np.sin(2.0 * math.pi * 188.0 * t / sr) * np.exp(-t / (0.05 * sr))
    dry = (burst * 0.8) + (body * 0.35)
    room = dry.copy()
    for delay_s, gain in ((0.029, 0.48), (0.037, 0.36), (0.044, 0.28)):
        delay = int(delay_s * sr)
        if delay < n:
            room[delay:] += dry[:-delay] * gain
    gate = np.ones(n)
    open_n = int(0.16 * sr)
    cut = max(1, int(0.018 * sr))
    if open_n < n:
        stop = min(n, open_n + cut)
        gate[open_n:stop] = np.linspace(1.0, 0.0, stop - open_n, endpoint=False)
        gate[stop:] = 0.0
    return (dry * 0.62) + (room * gate)


def _hat(sr, rng):
    n = int(0.035 * sr)
    noise = np.diff(rng.uniform(-1.0, 1.0, n), prepend=0.0)
    return noise * np.exp(-np.arange(n) / (0.01 * sr))


def render_pcm(score, plan, sr=SR, voices=None, max_seconds=None):
    musical = plan_duration(score, plan)
    if max_seconds is not None:
        musical = min(musical, max_seconds)
    mix = np.zeros((int((musical + 0.7) * sr), 2), dtype=np.float64)
    rng = np.random.default_rng(7)
    t = 0.0
    step = 0
    loop_steps = score["loopSteps"]
    for loops, level, drive in plan:
        interval = theme.drop_interval_ms(level)
        dt = theme.step_seconds(interval, drive, score)
        master = master_amp(drive)
        for _ in range(loops * loop_steps):
            if t >= musical:
                return mix[: int(musical * sr)]
            for voice, ev in theme.iter_notes(score, step, level):
                if voices is not None and voice not in voices:
                    continue
                start = int(round(t * sr))
                left, right = _pan(PANS[voice])
                if voice == "drum":
                    kind = int(ev[1])
                    gain = master * DRUM_GAINS[kind]
                    if kind == 0:
                        wave = _kick(sr)
                    elif kind == 1:
                        wave = _snare(sr, rng)
                    else:
                        wave = _hat(sr, rng)
                    wave = wave * gain
                else:
                    freq = 440.0 * (2.0 ** ((ev[1] - 69.0) / 12.0))
                    n = max(2, int(dt * ev[2] * sr))
                    gain = master * GAINS[voice]
                    if voice == "lead":
                        wave = _lead(freq, n, sr) * gain
                    elif voice == "pad":
                        wave = _pad(freq, n, sr) * gain
                    else:
                        wave = _bass(freq, n, sr) * gain
                _add(mix, start, wave, left, right)
            t += dt
            step = (step + 1) % loop_steps
    end = int(musical * sr)
    if max_seconds is None:
        end = min(len(mix), end + int(0.35 * sr))
    return mix[:end]


def finish(pcm, sr):
    shaped = pcm - pcm.mean(axis=0, keepdims=True)
    peak = float(np.max(np.abs(shaped))) if shaped.size else 0.0
    if peak > 0.0:
        shaped *= 0.89 / peak
    fade_in = min(len(shaped), int(0.02 * sr))
    fade_out = min(len(shaped) // 2, int(0.08 * sr))
    if fade_in:
        shaped[:fade_in] *= np.linspace(0.0, 1.0, fade_in)[:, None]
    if fade_out:
        shaped[-fade_out:] *= np.linspace(1.0, 0.0, fade_out)[:, None]
    return shaped


def write_wav(path, pcm, sr):
    ints = np.clip(pcm, -1.0, 1.0)
    ints = (ints * 32767.0).astype(np.int16)
    with wave.open(path, "w") as handle:
        handle.setnchannels(2)
        handle.setsampwidth(2)
        handle.setframerate(sr)
        handle.writeframes(ints.tobytes())


def main():
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    out = os.path.join(root, "previews", "glass-theme.ogg")
    os.makedirs(os.path.dirname(out), exist_ok=True)
    score = theme.load_theme()
    print("musical_seconds", round(plan_duration(score, PREVIEW_PLAN), 3))
    for loops, level, drive in PREVIEW_PLAN:
        interval = theme.drop_interval_ms(level)
        print(
            "level", level,
            "loops", loops,
            "interval", interval,
            "bpm", round(theme.bpm(interval, drive, score), 2),
        )
    pcm = finish(render_pcm(score, PREVIEW_PLAN), SR)
    wav = "/tmp/glass-theme.wav"
    write_wav(wav, pcm, SR)
    subprocess.check_call([
        "ffmpeg", "-y", "-loglevel", "error",
        "-i", wav,
        "-c:a", "libvorbis", "-q:a", "5",
        out,
    ])
    os.remove(wav)
    probe = subprocess.check_output([
        "ffprobe", "-v", "error",
        "-show_entries", "format=duration",
        "-of", "default=nw=1:nk=1",
        out,
    ], text=True).strip()
    print("wrote", out)
    print("ogg_seconds", probe)


if __name__ == "__main__":
    main()
