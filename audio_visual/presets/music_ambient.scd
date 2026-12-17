(
// =============================================================================
// PRESET: AMBIENT (Deep Meditative Ambient)
// Instruments: Subharmonic Drone (Ch 0), Glass Singing Bowl Pad (Ch 1),
//              Breathy Flute (Ch 2), Tibetan Bell / Chime (Ch 9)
// =============================================================================
s.waitForBoot({

	// 1. GLOBAL EEG STATE (OSC port 57120)
	~eeg = (
		quality: 1.0,
		delta: 0.25, theta: 0.35, alpha: 0.55, beta: 0.25, gamma: 0.15,
		faa: 0.0, tbr: 0.55,
		focus: 0.30, valence: 0.55, arousal: 0.35,
		label: "NEU"
	);

	~fxBus = Bus.audio(s, 2);
	~ctrlBus = (
		delta:   Bus.control(s, 1).set(0.25),
		theta:   Bus.control(s, 1).set(0.35),
		alpha:   Bus.control(s, 1).set(0.55),
		beta:    Bus.control(s, 1).set(0.25),
		gamma:   Bus.control(s, 1).set(0.15),
		faa:     Bus.control(s, 1).set(0.0),
		tbr:     Bus.control(s, 1).set(0.55),
		focus:   Bus.control(s, 1).set(0.30),
		valence: Bus.control(s, 1).set(0.55),
		arousal: Bus.control(s, 1).set(0.35)
	);

	// 2. SYNTHDEFS

	// Ch 0: Subharmonic Drone (Delta = grounding depth, Theta = slow beating drift)
	SynthDef(\ambDrone, {
		|out=0, freq=55, amp=0.45, gate=1,
		deltaBus=0, thetaBus=0, valenceBus=0|

		var delta   = In.kr(deltaBus, 1).lag(0.8);
		var theta   = In.kr(thetaBus, 1).lag(0.8);
		var valence = In.kr(valenceBus, 1).lag(0.8);

		var env = EnvGen.kr(Env.adsr(1.8, 1.0, 0.85, 2.5), gate, doneAction: 2);
		var drift = LFNoise1.kr(0.15 + (theta * 0.4)).range(0.996, 1.004);
		var beatHz = LinLin.kr(theta, 0, 1, 0.12, 0.65);
		var fund = SinOsc.ar(freq * drift) + (0.45 * SinOsc.ar((freq * drift) + beatHz));
		var subOct = SinOsc.ar(freq * 0.5) * LinLin.kr(delta, 0, 1, 0.15, 0.70);
		var fifth = LFTri.ar(freq * 1.5) * LinLin.kr(valence, 0, 1, 0.04, 0.22);
		var sig = LPF.ar((fund + subOct + fifth).tanh, LinExp.kr(valence, 0, 1, 120, 340));

		Out.ar(out, Pan2.ar(sig * env * amp * (0.55 + (0.45 * delta)), 0));
	}).add;

	// Ch 1: Glass Singing Bowl / Shimmer Pad (Alpha = harmonic bloom, TBR = slow swell, FAA = stereo tilt)
	SynthDef(\ambGlassBowl, {
		|out=0, freq=220, amp=0.28, gate=1,
		alphaBus=0, tbrBus=0, valenceBus=0, faaBus=0, arousalBus=0|

		var alpha   = In.kr(alphaBus, 1).lag(0.8);
		var tbr     = In.kr(tbrBus, 1).lag(0.8);
		var valence = In.kr(valenceBus, 1).lag(0.8);
		var faa     = In.kr(faaBus, 1).lag(0.8);
		var arousal = In.kr(arousalBus, 1).lag(0.8);

		var atk = LinLin.kr(tbr, 0, 1, 0.6, 2.8);
		var rel = LinLin.kr(alpha, 0, 1, 1.8, 4.5);
		var env = EnvGen.kr(Env.adsr(atk, 1.2, 0.75, rel), gate, doneAction: 2);

		var breathe = SinOsc.kr(LinLin.kr(arousal, 0, 1, 0.12, 0.85)).range(0.75, 1.0);
		var partials = [1.0, 2.0, 2.756, 3.98];
		var amps = [1.0, 0.35 + (0.35 * alpha), 0.12 + (0.28 * valence), 0.08 + (0.20 * alpha)];
		var exc = Mix.fill(4, { |i|
			SinOsc.ar(freq * partials[i] * LFNoise2.kr(0.2).range(0.998, 1.002), 0, amps[i])
		});
		var sig = LPF.ar(exc, LinExp.kr(valence, 0, 1, 700, 4600));
		var pan = faa.clip(-0.8, 0.8) * 0.55;

		Out.ar(out, Pan2.ar(sig * env * breathe * amp * 0.35, pan));
	}).add;

	// Ch 2: Breathy Flute / Airy Voice (Theta = airiness, Focus = tone purity, Valence = brightness)
	SynthDef(\ambFlute, {
		|out=0, freq=440, amp=0.35, gate=1,
		thetaBus=0, focusBus=0, valenceBus=0, arousalBus=0|

		var theta   = In.kr(thetaBus, 1).lag(0.25);
		var focus   = In.kr(focusBus, 1).lag(0.25);
		var valence = In.kr(valenceBus, 1).lag(0.25);
		var arousal = In.kr(arousalBus, 1).lag(0.25);

		var atk = LinLin.kr(focus, 0, 1, 0.35, 0.06);
		var rel = LinLin.kr(focus, 0, 1, 1.4, 0.45);
		var env = EnvGen.kr(Env.adsr(atk, 0.3, 0.7, rel), gate, doneAction: 2);

		var vibRate = LinLin.kr(arousal, 0, 1, 3.2, 5.8);
		var vibDepth = LinLin.kr(theta, 0, 1, 0.002, 0.012);
		var vib = SinOsc.kr(vibRate, 0, freq * vibDepth);

		var tone = SinOsc.ar(freq + vib) + (0.22 * LFTri.ar((freq + vib) * 2.0));
		var breathQ = LinExp.kr(focus, 0, 1, 0.45, 0.08);
		var breath = BPF.ar(PinkNoise.ar, (freq + vib).clip(120, 5000), breathQ) * LinLin.kr(theta, 0, 1, 0.12, 0.65);
		var sig = LPF.ar(tone + breath, LinExp.kr(valence, 0, 1, 1100, 5200));

		Out.ar(out, Pan2.ar(sig * env * amp * 0.45, SinOsc.kr(0.18, 0, 0.35)));
	}).add;

	// Ch 9: Tibetan Bell / Soft Chime (Alpha = sustain ring, Valence = harmonic shimmer)
	SynthDef(\ambBell, {
		|out=0, midiNote=60, amp=0.35,
		alphaBus=0, valenceBus=0, arousalBus=0|

		var alpha   = In.kr(alphaBus, 1);
		var valence = In.kr(valenceBus, 1);
		var arousal = In.kr(arousalBus, 1);

		var baseFreq = LinExp.kr(midiNote.clip(36, 84), 36, 84, 240, 1320);
		var dec = LinLin.kr(alpha, 0, 1, 1.2, 3.8);
		var exc = Impulse.ar(0) + (PinkNoise.ar * EnvGen.ar(Env.perc(0.002, 0.012)));
		var freqs = baseFreq * [1.0, 2.01, 2.98, 4.16];
		var amps  = [1.0, 0.45, 0.25 + (0.25 * valence), 0.15 + (0.20 * arousal)];
		var rings = dec * [1.0, 0.72, 0.52, 0.35];
		var sig = DynKlank.ar(`[freqs, amps, rings], exc * 0.18);
		var env = EnvGen.ar(Env.perc(0.004, dec * 1.1), doneAction: 2);

		Out.ar(out, Pan2.ar(HPF.ar(sig, 180) * env * amp, Rand(-0.6, 0.6)));
	}).add;

	// Master FX: Lush Cathedral Reverb (Valence/Alpha) + Gentle Shimmer Delay (Theta/Arousal)
	SynthDef(\ambMasterFX, {
		|inBus=0, out=0, valenceBus=0, arousalBus=0, alphaBus=0, thetaBus=0|
		var dry     = In.ar(inBus, 2);
		var valence = In.kr(valenceBus, 1).lag(1.0);
		var arousal = In.kr(arousalBus, 1).lag(1.0);
		var alpha   = In.kr(alphaBus, 1).lag(1.0);
		var theta   = In.kr(thetaBus, 1).lag(1.0);

		var delTime = LinLin.kr(arousal, 0, 1, 0.65, 0.28);
		var delFb   = LinLin.kr(theta, 0, 1, 0.25, 0.62);
		var delayed = CombC.ar(dry, 1.2, delTime, delFb * 3.0);
		var mixed   = dry + (delayed * LinLin.kr(theta, 0, 1, 0.12, 0.35));

		var revMix  = LinLin.kr((alpha * 0.5) + (valence * 0.5), 0, 1, 0.30, 0.78);
		var revRoom = LinLin.kr(valence, 0, 1, 0.55, 0.96);
		var revDamp = LinLin.kr(valence, 0, 1, 0.72, 0.18);
		var wet = FreeVerb2.ar(mixed[0], mixed[1], revMix, revRoom, revDamp);

		Out.ar(out, Limiter.ar(wet * 0.90, 0.92));
	}).add;

	s.sync;

	~masterFX = Synth(\ambMasterFX, [
		\inBus, ~fxBus,
		\valenceBus, ~ctrlBus[\valence],
		\arousalBus, ~ctrlBus[\arousal],
		\alphaBus,   ~ctrlBus[\alpha],
		\thetaBus,   ~ctrlBus[\theta]
	]);

	// 3. OSC RECEIVER (UDP 57120)
	~bindEEG = { |key, oscPath|
		OSCdef(("eeg_" ++ key).asSymbol, { |msg|
			var val = msg[1].asFloat;
			~eeg[key] = val;
			if(~ctrlBus[key].notNil) { ~ctrlBus[key].set(val) };
		}, oscPath, recvPort: 57120);
	};

	~bindEEG.(\quality, '/eeg/status/quality');
	~bindEEG.(\delta,   '/eeg/bands/delta');
	~bindEEG.(\theta,   '/eeg/bands/theta');
	~bindEEG.(\alpha,   '/eeg/bands/alpha');
	~bindEEG.(\beta,    '/eeg/bands/beta');
	~bindEEG.(\gamma,   '/eeg/bands/gamma');
	~bindEEG.(\faa,     '/eeg/indices/faa');
	~bindEEG.(\tbr,     '/eeg/indices/tbr');
	~bindEEG.(\focus,   '/eeg/states/focus');
	~bindEEG.(\valence, '/eeg/states/valence');
	~bindEEG.(\arousal, '/eeg/states/arousal');
	OSCdef(\eeg_label, { |msg| ~eeg[\label] = msg[1].asString; }, '/eeg/label', recvPort: 57120);

	// 4. MIDI RECEIVER (compatible with mood_selector_gui.py)
	MIDIClient.init;
	MIDIIn.connectAll;
	~voices = Array.fill(16, { IdentityDictionary.new });

	~stopTestLoop = {
		if (~testLoop.notNil) {
			~testLoop.stop;
			~testLoop = nil;
			if (~testDrone.notNil) { ~testDrone.set(\gate, 0); ~testDrone = nil; };
			if (~testBowls.notNil) { ~testBowls.do(_.set(\gate, 0)); ~testBowls = nil; };
			"[NeuroSoundscape SC | AMBIENT] Incoming MIDI detected: stopped built-in loop, switched to live MIDI!".postln;
		};
	};

	MIDIdef.noteOn(\ambNoteOn, { |vel, num, chan, src|
		var amp = (vel / 127.0).linlin(0, 1, 0.12, 0.80);
		var synth;
		if (~testLoop.notNil) { ~stopTestLoop.value; };
		if(~voices[chan][num].notNil) { ~voices[chan][num].set(\gate, 0) };
		case
		{ chan == 0 or: { (chan != 9) and: { num < 45 } } } {
			synth = Synth(\ambDrone, [
				\out, ~fxBus, \freq, num.midicps, \amp, amp,
				\deltaBus, ~ctrlBus[\delta], \thetaBus, ~ctrlBus[\theta], \valenceBus, ~ctrlBus[\valence]
			]);
			~voices[chan][num] = synth;
		}
		{ chan == 1 } {
			synth = Synth(\ambGlassBowl, [
				\out, ~fxBus, \freq, num.midicps, \amp, amp,
				\alphaBus, ~ctrlBus[\alpha], \tbrBus, ~ctrlBus[\tbr],
				\valenceBus, ~ctrlBus[\valence], \faaBus, ~ctrlBus[\faa], \arousalBus, ~ctrlBus[\arousal]
			]);
			~voices[chan][num] = synth;
		}
		{ chan == 9 } {
			Synth(\ambBell, [
				\out, ~fxBus, \midiNote, num, \amp, amp,
				\alphaBus, ~ctrlBus[\alpha], \valenceBus, ~ctrlBus[\valence], \arousalBus, ~ctrlBus[\arousal]
			]);
		}
		{
			synth = Synth(\ambFlute, [
				\out, ~fxBus, \freq, num.midicps, \amp, amp,
				\thetaBus, ~ctrlBus[\theta], \focusBus, ~ctrlBus[\focus],
				\valenceBus, ~ctrlBus[\valence], \arousalBus, ~ctrlBus[\arousal]
			]);
			~voices[chan][num] = synth;
		};
	});

	MIDIdef.noteOff(\ambNoteOff, { |vel, num, chan, src|
		if(~voices[chan][num].notNil) {
			~voices[chan][num].set(\gate, 0);
			~voices[chan][num] = nil;
		};
	});

	// 5. BUILT-IN MEDITATIVE AMBIENT SEQUENCER
	~testLoop = Routine({
		var chords = [
			[38, 50, 57, 62, 69], // Dsus2 (open meditative)
			[36, 48, 55, 62, 67], // Csus2
			[33, 45, 52, 59, 64], // Asus2
			[41, 53, 60, 67, 72]  // Fmaj9
		];
		var pentatonic = [62, 64, 67, 69, 74, 76, 79];
		var step = 0;

		inf.do {
			var arousal = ~eeg[\arousal].clip(0, 1);
			var alpha   = ~eeg[\alpha].clip(0, 1);
			var beatDur = arousal.linlin(0, 1, 1.25, 0.55);
			var chord = chords[(step div: 8) % chords.size];

			if (step % 8 == 0) {
				if (~testDrone.notNil) { ~testDrone.set(\gate, 0) };
				if (~testBowls.notNil) { ~testBowls.do(_.set(\gate, 0)) };

				~testDrone = Synth(\ambDrone, [
					\out, ~fxBus, \freq, chord[0].midicps, \amp, 0.42,
					\deltaBus, ~ctrlBus[\delta], \thetaBus, ~ctrlBus[\theta], \valenceBus, ~ctrlBus[\valence]
				]);
				~testBowls = chord[1..].collect { |n|
					Synth(\ambGlassBowl, [
						\out, ~fxBus, \freq, n.midicps, \amp, 0.24,
						\alphaBus, ~ctrlBus[\alpha], \tbrBus, ~ctrlBus[\tbr],
						\valenceBus, ~ctrlBus[\valence], \faaBus, ~ctrlBus[\faa], \arousalBus, ~ctrlBus[\arousal]
					]);
				};
			};

			if ((step % 3 == 0) and: { (0.30 + (alpha * 0.45)).coin }) {
				var fNote = pentatonic.choose;
				var flute = Synth(\ambFlute, [
					\out, ~fxBus, \freq, fNote.midicps, \amp, 0.26,
					\thetaBus, ~ctrlBus[\theta], \focusBus, ~ctrlBus[\focus],
					\valenceBus, ~ctrlBus[\valence], \arousalBus, ~ctrlBus[\arousal]
				]);
				SystemClock.sched(beatDur * 2.2, { flute.set(\gate, 0); nil });
			};

			if ((step % 4 == 2) and: { (0.25 + (arousal * 0.50)).coin }) {
				Synth(\ambBell, [
					\out, ~fxBus, \midiNote, [62, 69, 74, 81].choose, \amp, 0.24,
					\alphaBus, ~ctrlBus[\alpha], \valenceBus, ~ctrlBus[\valence], \arousalBus, ~ctrlBus[\arousal]
				]);
			};

			step = step + 1;
			beatDur.wait;
		};
	}).play;

	"[NeuroSoundscape SC | PRESET: AMBIENT] Deep Meditative Ambient ready on OSC 57120!".postln;
});
)
