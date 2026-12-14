"""Glassline score and the tempo map Audioflo shares with the game.

engine.scd reads theme.seq and uses the same step length as step_seconds().
The widget already sends the drop interval; this module does not invent a
second clock.
"""

import math
import os

HERE = os.path.dirname(os.path.abspath(__file__))
SEQ_PATH = os.path.join(HERE, "theme.seq")

VOICES = ("lead", "pad", "bass", "drum")
_INT_KEYS = ("loopSteps", "levelB")


def load_theme(path=None):
    theme = {
        "voices": {},
        "loopSteps": 128,
        "bpmSlow": 120.0,
        "bpmFast": 176.0,
        "intervalSlow": 780.0,
        "intervalFast": 95.0,
        "driveBoost": 0.16,
        "levelB": 5,
    }
    voice = None
    with open(path or SEQ_PATH, encoding="utf-8") as handle:
        for raw in handle:
            line = raw.split("#", 1)[0].strip()
            if not line or line.startswith("//"):
                continue
            parts = line.split()
            key = parts[0]
            if key == "voice":
                voice = parts[1]
                theme["voices"][voice] = []
            elif key == "end":
                voice = None
            elif voice is not None:
                theme["voices"][voice].append(tuple(float(p) for p in parts))
            else:
                theme[key] = float(parts[1])
    for key in _INT_KEYS:
        theme[key] = int(theme[key])
    return theme


def drop_interval_ms(level):
    """Mirror TetrisEngine.dropIntervalMs for the offline preview.

    The live synth does not call this. The widget sends that interval.
    """
    lvl = max(1, int(level))
    raw = 780.0 * (0.86 ** (lvl - 1))
    return max(95, int(math.floor(raw + 0.5)))


def bpm(interval_ms, drive, theme):
    slow = float(theme["intervalSlow"])
    fast = float(theme["intervalFast"])
    interval = min(slow, max(fast, float(interval_ms)))
    span = slow - fast
    t = 0.0 if span <= 0 else (slow - interval) / span
    rate = float(theme["bpmSlow"]) + t * (float(theme["bpmFast"]) - float(theme["bpmSlow"]))
    drive = min(12.0, max(0.0, float(drive)))
    rate *= 1.0 + (drive / 12.0) * float(theme["driveBoost"])
    return min(210.0, max(96.0, rate))


def step_seconds(interval_ms, drive, theme):
    """Length of one 16th note. Same formula as ~stepDur in engine.scd."""
    return 60.0 / bpm(interval_ms, drive, theme) / 4.0


def iter_notes(theme, step, level):
    step = int(step)
    for voice in VOICES:
        bank = voice
        alt = voice + "B"
        if step >= 64 and level >= theme["levelB"] and alt in theme["voices"]:
            bank = alt
        for ev in theme["voices"].get(bank, ()):
            if int(ev[0]) == step:
                yield voice, ev
