"""Glassline stays on the game's clock. The hook is original and in D minor."""

import os
import subprocess
import sys
import unittest

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import bridge
import render_preview
import theme


# Interval fingerprints of tunes this score must not quote.
# Korobeiniki (Tetris A), from the repeated E: 0, -5, +1, +2, -2, -1, -2.
# Tanaka's Tetris B melody bar: +7, +7, -1, +1, -5.
FORBIDDEN = (
    (0, -5, 1, 2, -2, -1, -2),
    (7, 7, -1, 1, -5),
)


class ThemeScoreTest(unittest.TestCase):
    def setUp(self):
        self.theme = theme.load_theme()

    def test_four_voices_and_level_unlock(self):
        voices = self.theme["voices"]
        for name in ("lead", "pad", "bass", "drum", "leadB", "padB", "bassB", "drumB"):
            self.assertIn(name, voices)
            self.assertTrue(voices[name])
        self.assertEqual(self.theme["loopSteps"], 128)
        self.assertEqual(self.theme["levelB"], 5)

    def test_events_fit_the_loop_without_overlap(self):
        loop = self.theme["loopSteps"]
        for name, events in self.theme["voices"].items():
            spans = []
            for ev in events:
                start = int(ev[0])
                dur = int(ev[2])
                self.assertGreaterEqual(start, 0)
                self.assertGreaterEqual(dur, 1)
                self.assertLessEqual(start + dur, loop)
                if name.startswith("drum"):
                    self.assertIn(int(ev[1]), (0, 1, 2))
                else:
                    self.assertGreaterEqual(ev[1], 24)
                    self.assertLessEqual(ev[1], 108)
                spans.append((start, start + dur))
            if name.startswith("pad"):
                continue
            spans.sort()
            for left, right in zip(spans, spans[1:]):
                self.assertLessEqual(left[1], right[0], name)

    def test_hook_repeats_then_twists(self):
        lead = self.theme["voices"]["lead"]
        pitches = [int(ev[1]) for ev in lead]
        intervals = [b - a for a, b in zip(pitches, pitches[1:])]
        minor = {0, 2, 4, 5, 7, 9, 10}
        self.assertEqual(intervals[:6], [3, 2, 3, -1, -2, -5])
        self.assertEqual(pitches[:7], pitches[14:21])
        self.assertGreater(max(pitches[21:28]), max(pitches[:7]))
        self.assertEqual(pitches[-1], 62)
        for midi in pitches:
            self.assertIn(midi % 12, minor)
        for banned in FORBIDDEN:
            self.assertFalse(_contains(intervals, banned))

    def test_b_section_lifts_the_answer(self):
        plain = [ev for ev in self.theme["voices"]["lead"] if int(ev[0]) >= 64]
        lifted = self.theme["voices"]["leadB"]
        self.assertGreater(
            sum(ev[1] for ev in lifted) / len(lifted),
            sum(ev[1] for ev in plain) / len(plain),
        )
        low = list(theme.iter_notes(self.theme, 64, 1))
        high = list(theme.iter_notes(self.theme, 64, 5))
        self.assertEqual(low[0][0], "lead")
        self.assertEqual(int(low[0][1][1]), 77)
        self.assertEqual(int(high[0][1][1]), 81)

    def test_faster_play_shortens_the_step(self):
        slow = theme.step_seconds(780, 0, self.theme)
        fast_level = theme.step_seconds(95, 0, self.theme)
        fast_hands = theme.step_seconds(780, 12, self.theme)
        self.assertAlmostEqual(theme.bpm(780, 0, self.theme), 120.0)
        self.assertAlmostEqual(theme.bpm(95, 0, self.theme), 176.0)
        self.assertAlmostEqual(theme.bpm(780, 12, self.theme), 139.2)
        self.assertAlmostEqual(theme.bpm(95, 12, self.theme), 204.16)
        self.assertGreater(slow, fast_level)
        self.assertGreater(slow, fast_hands)
        self.assertAlmostEqual(slow * 128, 8 * 4 * 60 / 120.0)

    def test_drop_interval_matches_the_game(self):
        engine = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "TetrisEngine.js")
        script = r"""
const fs = require('fs');
const src = fs.readFileSync(process.env.ENGINE, 'utf8').replace(/^\uFEFF?\.pragma library\s*/, '');
const drop = new Function(src + '\nreturn dropIntervalMs;')();
console.log([1, 2, 5, 6, 11, 15, 20].map(drop).join(' '));
"""
        out = subprocess.check_output(["node", "-e", script], env={**os.environ, "ENGINE": engine}, text=True)
        got = [int(part) for part in out.split()]
        expect = [theme.drop_interval_ms(level) for level in (1, 2, 5, 6, 11, 15, 20)]
        self.assertEqual(got, expect)


class PreviewRenderTest(unittest.TestCase):
    def setUp(self):
        self.theme = theme.load_theme()

    def test_preview_steps_from_base_tempo_and_stays_under_a_minute(self):
        seconds = render_preview.plan_duration(self.theme, render_preview.PREVIEW_PLAN)
        self.assertGreater(seconds, 30.0)
        self.assertLess(seconds, 60.0)
        levels = [level for _loops, level, _drive in render_preview.PREVIEW_PLAN]
        self.assertEqual(levels[0], 1)
        self.assertLess(levels[0], levels[-1])

    def test_opening_lead_is_a4(self):
        sr = render_preview.SR
        pcm = render_preview.render_pcm(
            self.theme, ((1, 1, 0),), voices=("lead",), max_seconds=0.32,
        )
        seg = pcm[int(0.04 * sr):int(0.22 * sr), 0]
        window = np.hanning(len(seg))
        spec = np.abs(np.fft.rfft(seg * window))
        freqs = np.fft.rfftfreq(len(seg), 1.0 / sr)
        band = (freqs >= 390.0) & (freqs <= 510.0)
        peak = float(freqs[band][int(spec[band].argmax())])
        self.assertAlmostEqual(peak, 440.0, delta=12.0)
        self.assertGreater(float(np.sqrt(np.mean(pcm ** 2))), 0.01)


class EngineClockTest(unittest.TestCase):
    def test_engine_reads_the_score_and_the_same_step_formula(self):
        path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "engine.scd")
        with open(path, encoding="utf-8") as handle:
            text = handle.read()
        for token in (
            "theme.seq",
            "bpmSlow",
            "bpmFast",
            "intervalSlow",
            "driveBoost",
            "levelB",
            "af_lead",
            "af_pad",
            "af_bass",
            "af_kick",
            "af_snare",
            "Saw.ar",
            "/audioflo",
            "60 / rate / 4",
        ):
            self.assertIn(token, text)


class BridgeLineTest(unittest.TestCase):
    def test_parse_trigger_line(self):
        self.assertIsNone(bridge.parse_line("   "))
        self.assertEqual(bridge.parse_line("go"), ("go", 1.0, 780.0))
        self.assertEqual(bridge.parse_line("fall 6 367"), ("fall", 6.0, 367.0))
        self.assertEqual(bridge.parse_line("fall nope"), ("fall", 1.0, 780.0))
        self.assertEqual(bridge.parse_line("x" * 40 + " 2 100"), ("x" * 16, 2.0, 100.0))

    def test_osc_packet_carries_kind_level_interval(self):
        packet = bridge.osc_message("/audioflo", ["fall", 3, 671])
        self.assertTrue(packet.startswith(b"/audioflo\x00"))
        self.assertIn(b",sff", packet)


def _contains(seq, pattern):
    width = len(pattern)
    return any(tuple(seq[i:i + width]) == pattern for i in range(len(seq) - width + 1))


if __name__ == "__main__":
    unittest.main()
