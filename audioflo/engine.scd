// Audioflo: a live pulse driven by how fast Tetris sends triggers.
// Each line from the bridge is an OSC message /audioflo kind level intervalMs.
// Drive is the faster of "triggers in the last second" and "how fast pieces fall".

// Glassline: original D-minor synthwave, the fourth Music option.
// It reads theme.seq; intervalMs is its 16th-note clock. A missing score only disables Glassline.
~scriptDir = thisProcess.nowExecutingPath.dirname;

~loadTheme = { |path|
	var theme, voice, text;
	theme = (
		voices: Dictionary.new,
		loopSteps: 128,
		bpmSlow: 120,
		bpmFast: 176,
		intervalSlow: 780,
		intervalFast: 95,
		driveBoost: 0.16,
		levelB: 5
	);
	voice = nil;
	if (File.exists(path).not) {
		Error("missing " ++ path).throw;
	};
	text = File.readAllString(path);
	text.split($\n).do { |raw|
		var line, parts, key, nums;
		line = raw.stripWhiteSpace;
		if (line.size > 0 and: { line.beginsWith("#").not } and: { line.beginsWith("//").not }) {
			parts = line.split($ );
			key = parts[0];
			if (key == "voice") {
				voice = parts[1].asSymbol;
				theme.voices[voice] = Array.new;
			} {
				if (key == "end") {
					voice = nil;
				} {
					if (voice.notNil) {
						nums = parts.collect { |part| part.asFloat };
						theme.voices[voice] = theme.voices[voice].add(nums);
					} {
						theme[key.asSymbol] = parts[1].asFloat;
					};
				};
			};
		};
	};
	theme.loopSteps = theme.loopSteps.asInteger;
	theme.levelB = theme.levelB.asInteger;
	theme;
};

~themePath = ~scriptDir +/+ "theme.seq";
~theme = try { ~loadTheme.(~themePath) } { |err| ("glassline off: " ++ err.errorString).postln; nil };
~loopSteps = if (~theme.notNil) { ~theme.loopSteps } { 128 };
~fallInterval = 780;
~glStep = 0;

// Same map as theme.py step_seconds: 16th = 60/bpm/4.
// bpm moves from bpmSlow at intervalSlow to bpmFast at intervalFast,
// then *= 1 + drive/12*driveBoost, clipped to 96..210.
~stepDur = {
	var interval, span, t, rate, drive;
	interval = ~fallInterval.clip(~theme.intervalFast, ~theme.intervalSlow);
	span = ~theme.intervalSlow - ~theme.intervalFast;
	t = if (span <= 0, { 0 }, { (~theme.intervalSlow - interval) / span });
	rate = ~theme.bpmSlow + (t * (~theme.bpmFast - ~theme.bpmSlow));
	drive = ~smooth.clip(0, 12);
	rate = rate * (1 + ((drive / 12) * ~theme.driveBoost));
	rate = rate.clip(96, 210);
	60 / rate / 4;
};

~notesAt = { |voice, step|
	var bank, alt, events;
	bank = voice;
	if ((step >= 64) and: { ~level >= ~theme.levelB }) {
		alt = (voice.asString ++ "B").asSymbol;
		if (~theme.voices[alt].notNil) { bank = alt };
	};
	events = ~theme.voices[bank];
	if (events.isNil) {
		[]
	} {
		events.select { |ev| ev[0].asInteger == step }
	};
};

s = Server(\audioflo, NetAddr("127.0.0.1", ("AUDIOFLO_SERVER_PORT".getenv ? "57141").asInteger));
Server.default = s;
s.options.numInputBusChannels = 0;
s.options.numOutputBusChannels = 2;
s.options.memSize = 65536;
s.options.hardwareBufferSize = 256;
s.options.maxNodes = 1024;

s.waitForBoot({
	var scale;

	SynthDef(\af_tick, {
		arg out = 0, freq = 440, amp = 0.1, decay = 0.12, pan = 0.15;
		var env = EnvGen.kr(Env.perc(0.004, decay), doneAction: 2);
		var tone = Pulse.ar(freq, 0.28, 0.62) + SinOsc.ar(freq * 2, 0, 0.3);
		Out.ar(out, Pan2.ar(tone * env * amp, pan));
	}).add;

	SynthDef(\af_bass, {
		arg out = 0, freq = 55, amp = 0.12;
		var env = EnvGen.kr(Env.perc(0.006, 0.18), doneAction: 2);
		var tone = SinOsc.ar(freq, 0, 0.8) + Pulse.ar(freq * 0.5, 0.4, 0.2);
		Out.ar(out, (tone * env * amp) ! 2);
	}).add;

	// Steady layer. Its level follows how fast triggers are arriving.
	SynthDef(\af_bed, {
		arg out = 0, amp = 0, freq = 110;
		var tone = SinOsc.ar(freq, 0, 0.4) + SinOsc.ar(freq * 1.498, 0, 0.18);
		var air = LPF.ar(PinkNoise.ar(0.15), 900);
		var sig = (tone + air) * Lag.kr(amp, 0.05);
		Out.ar(out, sig ! 2);
	}).add;

	// Rubber toy squeak: a quick downward slide.
	SynthDef(\af_squeak, {
		arg out = 0, freq = 1500, amp = 0.16, decay = 0.08, pan = 0;
		var env = EnvGen.kr(Env.perc(0.003, decay, 1, -8), doneAction: 2);
		var slide = EnvGen.kr(Env([4, -6, -16], [decay * 0.28, decay * 0.72]));
		var f = freq * slide.midiratio;
		var tone = SinOsc.ar(f, 0, 0.72) + HPF.ar(WhiteNoise.ar(0.22), 900);
		Out.ar(out, Pan2.ar(tone * env * amp, pan));
	}).add;

	// Two-syllable frog. The second croak sits lower.
	SynthDef(\af_ribbit, {
		arg out = 0, freq = 540, amp = 0.2, pan = 0;
		var env = EnvGen.kr(Env([0, 1, 0.1, 0.9, 0], [0.015, 0.04, 0.035, 0.14], -4), doneAction: 2);
		var bend = EnvGen.kr(Env([2, 0, -7], [0.05, 0.16]));
		var f = freq * bend.midiratio;
		var buzz = Pulse.ar(f, 0.32);
		var body = BPF.ar(buzz, f * 2.4, 0.16) + SinOsc.ar(f, 0, 0.4);
		Out.ar(out, Pan2.ar(body * env * amp, pan));
	}).add;

	// Soft brass swell for a Tetris announcement.
	SynthDef(\af_horn, {
		arg out = 0, freq = 196, amp = 0.2, decay = 0.5, pan = 0;
		var env = EnvGen.kr(Env.perc(0.07, decay, 1, -2), doneAction: 2);
		var tone = LPF.ar(
			Saw.ar(freq, 0.22) + Saw.ar(freq * 1.004, 0.16) + SinOsc.ar(freq, 0, 0.4),
			1600
		);
		Out.ar(out, Pan2.ar(tone * env * amp, pan));
	}).add;

	// Short comic chord. scoop is a starting bend in semitones.
	SynthDef(\af_riff, {
		arg out = 0, freq = 440, amp = 0.16, decay = 0.16, pan = 0, scoop = 0;
		var env = EnvGen.kr(Env.perc(0.005, decay, 1, -4), doneAction: 2);
		var bend = EnvGen.kr(Env([scoop, 0], [0.08], \sine));
		var f = freq * bend.midiratio;
		var tone = SinOsc.ar(f, 0, 0.55) + SinOsc.ar(f * 2, 0, 0.14) + SinOsc.ar(f * 1.498, 0, 0.12);
		Out.ar(out, Pan2.ar(tone * env * amp, pan));
	}).add;

	SynthDef(\af_lead, {
		arg out = 0, freq = 440, amp = 0.12, dur = 0.4, pan = -0.12;
		var hold = (dur - 0.04).max(0.03);
		var body = EnvGen.kr(Env.linen(0.012, hold, 0.06));
		var life = EnvGen.kr(Env.linen(0.001, hold + 0.62, 0.05), doneAction: 2);
		var saw = Saw.ar(freq) + (Saw.ar(freq * 1.007) * 0.75);
		var filtered = RLPF.ar(saw, (freq * 5).clip(900, 4200), 0.32);
		var chorus = DelayC.ar(filtered, 0.03, LFTri.kr(0.28).range(0.007, 0.016));
		var dry = (filtered + chorus) * 0.5 * body;
		var echo = CombC.ar(dry, 0.5, 0.18, 0.55);
		var sig = (dry * 0.82) + (echo * 0.48);
		Out.ar(out, Pan2.ar(sig * life * amp, pan));
	}).add;

	SynthDef(\af_pad, {
		arg out = 0, freq = 146, amp = 0.06, dur = 1.2;
		var hold = (dur - 0.28).max(0.12);
		var env = EnvGen.kr(Env.linen(0.16, hold, 0.32), doneAction: 2);
		var saws = Mix(Saw.ar(freq * [0.992, 0.997, 1, 1.004, 1.009])) * 0.22;
		var cutoff = SinOsc.kr(0.15).range(190, 920);
		var tone = RLPF.ar(saws, cutoff, 0.42);
		Out.ar(out, (tone * env * amp) ! 2);
	}).add;

	SynthDef(\af_glbass, {
		arg out = 0, freq = 73, amp = 0.16, dur = 0.12;
		var decay = (dur * 0.92).max(0.03);
		var env = EnvGen.kr(Env.perc(0.003, decay), doneAction: 2);
		var eg = EnvGen.kr(Env.perc(0.002, decay * 0.65));
		var tone = RLPF.ar(Saw.ar(freq), (eg * 1500) + 110, 0.26);
		Out.ar(out, (tone * env * amp) ! 2);
	}).add;

	SynthDef(\af_kick, {
		arg out = 0, amp = 0.4;
		var env = EnvGen.kr(Env.perc(0.001, 0.24), doneAction: 2);
		var pitch = (EnvGen.kr(Env.perc(0.001, 0.09)) * 110) + 46;
		var body = SinOsc.ar(pitch);
		var click = HPF.ar(WhiteNoise.ar, 1800) * EnvGen.kr(Env.perc(0.001, 0.012));
		Out.ar(out, (((body * 0.92) + (click * 0.22)) * env * amp) ! 2);
	}).add;

	SynthDef(\af_snare, {
		arg out = 0, amp = 0.26;
		var nEnv = EnvGen.kr(Env.perc(0.001, 0.1));
		var noise = BPF.ar(WhiteNoise.ar, 1680, 0.55) + (HPF.ar(WhiteNoise.ar, 4200) * 0.35);
		var body = SinOsc.ar(188) * EnvGen.kr(Env.perc(0.001, 0.07));
		var dry = (noise * nEnv) + (body * 0.35);
		var room = Mix(CombC.ar(dry, 0.06, [0.029, 0.037, 0.044], 0.35));
		var gate = EnvGen.kr(Env([0, 1, 1, 0], [0.004, 0.16, 0.018]), doneAction: 2);
		Out.ar(out, (((dry * 0.62) + (room * gate)) * amp) ! 2);
	}).add;

	SynthDef(\af_hat, {
		arg out = 0, amp = 0.05;
		var env = EnvGen.kr(Env.perc(0.001, 0.028), doneAction: 2);
		var tone = HPF.ar(WhiteNoise.ar, 7200);
		Out.ar(out, (tone * env * amp) ! 2);
	}).add;

	SynthDef(\af_limit, {
		arg bus = 0;
		ReplaceOut.ar(bus, Limiter.ar(In.ar(bus, 2), 0.55, 0.01));
	}).add;

	s.sync;

	Synth(\af_limit, [\bus, 0], s, \addToTail);
	~bed = Synth(\af_bed, [\amp, 0, \freq, 98]);

	scale = [0, 3, 7, 10, 12, 7, 3, 10];
	~events = Array.new;
	~lastTrig = 0;
	~fallHz = 0;
	~level = 1;
	~holding = 1;
	~smooth = 0;
	~nextBass = 0;
	~idx = 0;
	~profile = "pulse";
	~flo = "calm";
	~gaps = Array.new;

	// Guess the next play state from speed and whether the gaps are shrinking.
	~predictFlo = {
		var drive, flo, recent, older;
		drive = max(~events.size, ~fallHz);
		flo = if (drive >= 8) { "rush" } { if (drive >= 3) { "rolling" } { "calm" } };
		if (~gaps.size >= 4) {
			recent = (~gaps[0] + ~gaps[1]) * 0.5;
			older = (~gaps[2] + ~gaps[3]) * 0.5;
			if (recent < (older * 0.72)) {
				flo = if (flo == "calm") { "rolling" } { "rush" };
			};
		};
		~flo = flo;
		flo;
	};

	~riffHit = { |midi, amp, decay, scoop, pan|
		Synth(\af_riff, [
			\freq, midi.midicps,
			\amp, amp,
			\decay, decay,
			\scoop, scoop,
			\pan, pan
		]);
	};

	~riffChord = { |root, offs, amp, decay, scoop|
		offs.do { |off, i|
			~riffHit.(root + off, amp * (if (i == 0) { 1 } { 0.7 }), decay, scoop, (i - 1) * 0.3);
		};
	};

	~riffLater = { |dt, action|
		if (dt <= 0) { action.value } { SystemClock.sched(dt, { action.value; nil }) };
	};

	~playRiff = { |kind, drive|
		var flo, root, amp, wait, scoop;
		flo = ~predictFlo.value;
		root = 60 + (~level.clip(1, 18) * 0.5);
		if (flo == "rolling") { root = root + 2 };
		if (flo == "rush") { root = root + 5 };
		amp = drive.linlin(1, 12, 0.1, 0.26).clip(0.08, 0.3);
		wait = if (flo == "rush") { 0.042 } { if (flo == "rolling") { 0.068 } { 0.1 } };
		scoop = if (flo == "calm") { 2 } { if (flo == "rolling") { 5 } { 8 } };
		case
		{ kind == "key" } {
			~riffChord.(root, [0, 4, 7], amp, 0.15, scoop);
			~riffLater.(wait, { ~riffHit.(root + 14, amp * 0.85, 0.11, scoop.neg, 0.45) });
			if (flo != "calm") {
				~riffLater.(wait * 2, {
					~riffHit.(root + if (flo == "rush") { 15 } { 11 }, amp * 0.75, 0.1, 1, -0.25);
				});
			};
		}
		{ kind == "fall" } {
			~riffHit.(root + [0, 4, 7, 12].wrapAt(~idx), amp * 0.5, 0.06, 1, 0);
		}
		{ kind == "lock" } {
			~riffChord.(root, [0, 1, 6], amp * 0.85, 0.07, 4);
			~riffLater.(0.09, { ~riffChord.(root, [0, 4, 7], amp, 0.14, 0) });
		}
		{ kind == "drop" } {
			~riffHit.(root - 12, amp * 1.25, 0.18, 8, 0);
			~riffLater.(0.08, { ~riffChord.(root, [0, 4, 7, 10], amp * 1.1, 0.2, -3) });
		}
		{ kind == "clear" } {
			~riffChord.(root, [0, 4, 7], amp * 1.15, 0.11, 3);
			~riffLater.(wait, { ~riffChord.(root + 7, [0, 4, 7], amp, 0.11, 2) });
			~riffLater.(wait * 2, { ~riffChord.(root + 12, [0, 4, 7, 11], amp * 1.1, 0.26, 0) });
		}
		{ kind == "tetris" } {
			~riffChord.(root, [0, 4, 7], amp * 1.25, 0.12, 4);
			~riffLater.(wait, { ~riffChord.(root + 7, [0, 4, 7], amp * 1.1, 0.12, 2) });
			~riffLater.(wait * 2, { ~riffChord.(root + 12, [0, 4, 7, 11, 14], amp * 1.2, 0.32, 0) });
		};
	};

	~squeak = { |freq, amp, decay, pan|
		Synth(\af_squeak, [\freq, freq, \amp, amp, \decay, decay, \pan, pan]);
	};

	~ribbit = { |freq, amp, pan|
		Synth(\af_ribbit, [\freq, freq, \amp, amp, \pan, pan]);
	};

	~horn = { |midi, amp, decay, pan|
		Synth(\af_horn, [\freq, midi.midicps, \amp, amp, \decay, decay, \pan, pan]);
	};

	~playRubber = { |kind, drive|
		var flo, amp, squeakHz;
		flo = ~predictFlo.value;
		amp = drive.linlin(1, 12, 0.1, 0.28).clip(0.08, 0.32);
		squeakHz = 980 + (~idx * 70 % 900) + if (flo == "rush") { 500 } { if (flo == "rolling") { 220 } { 0 } };
		case
		{ kind == "key" } {
			~squeak.(squeakHz, amp, if (flo == "rush") { 0.045 } { 0.09 }, if (~idx.even) { -0.35 } { 0.35 });
		}
		{ kind == "fall" } {
			~squeak.(squeakHz * 0.72, amp * 0.45, 0.04, 0);
		}
		{ kind == "lock" } {
			~ribbit.(480 + if (flo == "rush") { 80 } { 0 }, amp * 0.95, -0.15);
		}
		{ kind == "drop" } {
			~squeak.(1700, amp * 1.1, 0.07, 0.2);
			~riffLater.(0.07, { ~ribbit.(420, amp * 1.15, -0.1) });
		}
		{ kind == "clear" } {
			~ribbit.(560, amp, 0.2);
			~riffLater.(0.16, { ~ribbit.(430, amp * 0.9, -0.15) });
		}
		{ kind == "tetris" } {
			// A short horn call: fifth, then the major chord.
			~horn.(58, amp * 1.15, 0.42, -0.15);
			~riffLater.(0.18, { ~horn.(65, amp * 1.05, 0.38, 0.15) });
			~riffLater.(0.4, {
				~horn.(70, amp * 1.2, 0.7, -0.2);
				~horn.(74, amp * 0.85, 0.7, 0);
				~horn.(77, amp * 0.95, 0.75, 0.2);
			});
		};
	};

	~playGlassStep = { |step, dur|
		var master;
		master = ~smooth.linlin(0.4, 12, 0.35, 1).clip(0.28, 1);
		~notesAt.(\lead, step).do { |ev|
			Synth(\af_lead, [
				\freq, ev[1].midicps,
				\amp, master * 0.22,
				\dur, dur * ev[2],
				\pan, -0.12
			]);
		};
		~notesAt.(\pad, step).do { |ev|
			Synth(\af_pad, [
				\freq, ev[1].midicps,
				\amp, master * 0.08,
				\dur, dur * ev[2]
			]);
		};
		~notesAt.(\bass, step).do { |ev|
			Synth(\af_glbass, [
				\freq, ev[1].midicps,
				\amp, master * 0.13,
				\dur, dur * ev[2]
			]);
		};
		~notesAt.(\drum, step).do { |ev|
			var kind = ev[1].round.asInteger;
			if (kind == 0) {
				Synth(\af_kick, [\amp, master * 0.2]);
			} {
				if (kind == 1) {
					Synth(\af_snare, [\amp, master * 0.16]);
				} {
					Synth(\af_hat, [\amp, master * 0.05]);
				};
			};
		};
	};

	OSCFunc({ |msg|
		var kind, interval, now, rootNote, drive, amp, decay, count, picked;
		kind = msg[1].asString;
		~level = msg[2].asFloat.max(1);
		interval = msg[3].asFloat.max(40);
		~fallInterval = interval.min(4000);
		if (msg.size > 4) {
			picked = msg[4].asString;
			if ((picked == "pulse") || (picked == "riff") || (picked == "rubber") || (picked == "glassline")) {
				if (picked != ~profile) {
					~profile = picked;
					~glStep = 0;
					("profile " ++ picked).postln;
					if ((picked != "pulse") && ~bed.notNil) { ~bed.set(\amp, 0) };
				};
			};
		};
		now = Main.elapsedTime;
		if (kind == "stop") {
			~holding = 0;
			~events = Array.new;
			~gaps = Array.new;
			~flo = "calm";
			~fallHz = 0;
			~smooth = 0;
			if (~bed.notNil) { ~bed.set(\amp, 0) };
		} {
			if (kind == "go") {
				~holding = 1;
				if (~profile == "glassline") {
					~lastTrig = now;
					~glStep = 0;
					if (~smooth < 1) { ~smooth = 1 };
				};
			} {
				~holding = 1;
				if (~lastTrig > 0) {
					~gaps = [((now - ~lastTrig).clip(0.02, 1.2))] ++ ~gaps.keep(5);
				};
				~lastTrig = now;
				~fallHz = (1000 / interval).min(18);
				~events = ~events.add(now);
				~events = ~events.select({ |t| (now - t) < 1.0 });
				~idx = ~idx + 1;
				count = ~events.size;
				rootNote = 57 + (~level.clip(1, 20) * 0.35);
				// Typing rate and drop rate both push the same control.
				drive = max(count, ~fallHz);
				if (~profile == "glassline") { nil } {
				if (~profile == "riff") {
					~playRiff.(kind, drive);
				} {
				if (~profile == "rubber") {
					~playRubber.(kind, drive);
				} {
					amp = drive.linlin(1, 12, 0.2, 0.5).clip(0.16, 0.55);
					if (kind == "drop") { amp = (amp * 1.6).clip(0.06, 0.5) };
					if ((kind == "clear") || (kind == "tetris")) { amp = (amp * if (kind == "tetris") { 1.7 } { 1.45 }).clip(0.06, 0.5) };
					if (kind == "lock") { amp = (amp * 1.15).clip(0.05, 0.42) };
					decay = drive.linlin(1, 14, 0.18, 0.035).clip(0.03, 0.2);
					Synth(\af_tick, [
						\freq, (rootNote + scale.wrapAt(~idx)).midicps,
						\amp, amp,
						\decay, decay,
						\pan, if (~idx.even, { -0.4 }, { 0.4 })
					]);
				};
				};
				};
			};
		};
	}, '/audioflo').fix;

	Routine({
		loop {
			var now, count, target, rootNote, amp, gap, bed;
			now = Main.elapsedTime;
			~events = ~events.select({ |t| (now - t) < 1.0 });
			count = ~events.size;
			if ((~holding > 0) and: { (now - ~lastTrig) < 0.8 }) {
				target = max(count, ~fallHz);
			} {
				target = count * 0.2;
			};
			~smooth = ~smooth + ((target - ~smooth) * 0.35);
			rootNote = 45 + (~level.clip(1, 20) * 0.3);
			amp = ~smooth.linlin(0.8, 12, 0.06, 0.4).clip(0, 0.4);
			bed = ~smooth.linlin(0.6, 11, 0.045, 0.38).clip(0, 0.38);
			if ((~profile == "riff") || (~profile == "rubber") || (~profile == "glassline")) {
				if (~bed.notNil) { ~bed.set(\amp, 0) };
			} {
			if (~bed.notNil) {
				~bed.set(\amp, bed, \freq, (rootNote - 12).midicps);
			};
			if ((~smooth > 1.2) and: { now >= ~nextBass }) {
				Synth(\af_bass, [\freq, rootNote.midicps, \amp, amp.max(0.05)]);
				// Faster play shortens the clock. Slow play stays sparse.
				gap = (1.3 / ~smooth.max(1.2)).clip(0.07, 0.7);
				~nextBass = now + gap;
			};
			};
			0.05.wait;
		};
	}).play;

	// Glassline sequencer: runs only while Glassline is picked and play is live.
	Routine({
		loop {
			var dur;
			if ((~profile == "glassline") and: { ~holding > 0 } and: { ~theme.notNil }) {
				dur = ~stepDur.value;
				~playGlassStep.(~glStep, dur);
				~glStep = (~glStep + 1).mod(~loopSteps);
				dur.wait;
			} {
				0.05.wait;
			};
		};
	}).play;

	// If the bridge dies (even by SIGKILL when the shell exits), stop the server and quit,
	// so no sclang/scsynth is left holding the ports.
	"AUDIOFLO_BRIDGE_PID".getenv !? { |pid|
		Routine({
			loop {
				1.wait;
				if (File.exists("/proc/" ++ pid).not) {
					s.quit; // before any post: stdout is a dead pipe now
					0.5.wait;
					0.exit;
				};
			};
		}).play(AppClock);
	};

	("port " ++ NetAddr.langPort).postln;
	File.use(("AUDIOFLO_READY_PATH".getenv ? "~/.local/state/omarchy/audioflo.ready").standardizePath, "w", { |f|
		f.write(NetAddr.langPort.asString ++ "\n");
	});
	"Audioflo ready".postln;
});
