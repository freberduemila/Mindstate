(
// =============================================================================
// PRESET: STRINGS (Organic Acoustic & Chamber Strings)
// Instruments: Bowed Cello (Ch 0), Chamber String Ensemble (Ch 1),
//              Plucked Harp/Koto (Ch 2), Frame Drum / Bodhran (Ch 9)
// =============================================================================
s.waitForBoot({

	// 1. GLOBAL EEG STATE (OSC port 57120)
	~eeg = (
		quality: 1.0,
		delta: 0.2, theta: 0.3, alpha: 0.5, beta: 0.3, gamma: 0.2,
		faa: 0.0, tbr: 0.5,
		focus: 0.4, valence: 0.5, arousal: 0.45,
		label: "NEU"
	);

	~fxBus = Bus.audio(s, 2);
	~ctrlBus = (
		delta:   Bus.control(s, 1).set(0.2),
		theta:   Bus.control(s, 1).set(0.3),
		alpha:   Bus.control(s, 1).set(0.5),
		beta:    Bus.control(s, 1).set(0.3),
		gamma:   Bus.control(s, 1).set(0.2),
		faa:     Bus.control(s, 1).set(0.0),
		tbr:     Bus.control(s, 1).set(0.5),
		focus:   Bus.control(s, 1).set(0.4),
		valence: Bus.control(s, 1).set(0.5),
		arousal: Bus.control(s, 1).set(0.45)
	);

	// 2. SYNTHDEFS

	// Ch 0: Bowed Cello (Arousal = bow pressure/bite, Theta = warm body resonance, TBR = bow attack speed)
	SynthDef(\strCello, {
		|out=0, freq=65.4, amp=0.45, gate=1,
		arousalBus=0, thetaBus=0, tbrBus=0, valenceBus=0|

		var arousal = In.kr(arousalBus, 1).lag(0.6);
		var theta   = In.kr(thetaBus, 1).lag(0.6);
		var tbr     = In.kr(tbrBus, 1).lag(0.6);
		var valence = In.kr(valenceBus, 1).lag(0.6);

		var atk = LinLin.kr(tbr, 0, 1, 0.08, 0.65);
		var rel = LinLin.kr(theta, 0, 1, 0.35, 1.1);
		var env = EnvGen.kr(Env.adsr(atk, 0.4, 0.82, rel), gate, doneAction: 2);

		var vib = SinOsc.kr(4.8, 0, freq * LinLin.kr(valence, 0, 1, 0.002, 0.009));
		var saw = Saw.ar(freq + vib) + (0.35 * LFTri.ar((freq + vib) * 0.5));
		var rosin = BPF.ar(PinkNoise.ar, (freq * 3.0).clip(150, 2400), 0.35) * LinLin.kr(arousal, 0, 1, 0.04, 0.25);
		// Cello wooden body resonances
		var body = RLPF.ar(saw + rosin, LinExp.kr(arousal, 0, 1, 280, 1400), 0.55)
		         + (0.35 * BPF.ar(saw, 210, 0.35))
		         + (0.25 * BPF.ar(saw, 480, 0.40));

		Out.ar(out, Pan2.ar(body.tanh * env * amp * 0.55, -0.25));
	}).add;

	// Ch 1: Chamber String Ensemble (Valence = warm vibrato/openness, Beta = sheen, FAA = stage spread)
	SynthDef(\strEnsemble, {
		|out=0, freq=220, amp=0.30, gate=1,
		valenceBus=0, arousalBus=0, betaBus=0, faaBus=0, tbrBus=0|

		var valence = In.kr(valenceBus, 1).lag(0.6);
		var arousal = In.kr(arousalBus, 1).lag(0.6);
		var beta    = In.kr(betaBus, 1).lag(0.6);
		var faa     = In.kr(faaBus, 1).lag(0.6);
		var tbr     = In.kr(tbrBus, 1).lag(0.6);

		var atk = LinLin.kr(tbr, 0, 1, 0.18, 1.35);
		var rel = LinLin.kr(valence, 0, 1, 0.65, 2.1);
		var env = EnvGen.kr(Env.adsr(atk, 0.5, 0.80, rel), gate, doneAction: 2);

		var vibAmt = LinLin.kr(valence, 0, 1, 0.003, 0.011);
		var voices = Mix.fill(4, { |i|
			var det = [0.994, 0.9985, 1.0015, 1.006][i];
			var vib = SinOsc.kr(4.4 + (i * 0.35), i * 1.2, freq * vibAmt);
			Saw.ar((freq * det) + vib) * 0.25
		});
		var cutoff = LinExp.kr((valence * 0.65) + (beta * 0.35), 0, 1, 520, 4200);
		var sig = RLPF.ar(voices, cutoff, 0.5) + (0.20 * BPF.ar(voices, 1200, 0.5));
		var pan = faa.clip(-0.85, 0.85) * 0.5;

		Out.ar(out, Pan2.ar(sig * env * amp * (0.65 + (0.35 * arousal)), pan));
	}).add;

	// Ch 2: Plucked Harp / Koto (Karplus-Strong physical modeling: Focus = damping precision, Gamma = sparkle)
	SynthDef(\strHarp, {
		|out=0, freq=440, amp=0.40,
		focusBus=0, valenceBus=0, gammaBus=0|

		var focus   = In.kr(focusBus, 1);
		var valence = In.kr(valenceBus, 1);
		var gamma   = In.kr(gammaBus, 1);

		var dec = LinLin.kr(focus, 0, 1, 3.2, 1.1);
		var coef = LinLin.kr((valence * 0.6) + (gamma * 0.4), 0, 1, 0.68, 0.22);
		var exc = PinkNoise.ar * EnvGen.ar(Env.perc(0.001, 0.015));
		var maxDel = 0.05;
		var delTime = freq.clip(60, 4000).reciprocal;
		var sig = Pluck.ar(exc, Impulse.ar(0), maxDel, delTime, dec, coef);
		var env = EnvGen.ar(Env.perc(0.002, dec + 0.1), doneAction: 2);

		Out.ar(out, Pan2.ar(HPF.ar(sig, 90) * env * amp * 0.9, Rand(-0.45, 0.45)));
	}).add;

	// Ch 9: Frame Drum / Bodhran (Arousal = strike energy, Focus = skin tightness)
	SynthDef(\strFrameDrum, {
		|out=0, midiNote=48, amp=0.40,
		arousalBus=0, focusBus=0, valenceBus=0|

		var arousal = In.kr(arousalBus, 1);
		var focus   = In.kr(focusBus, 1);
		var valence = In.kr(valenceBus, 1);

		var baseFreq = LinExp.kr(midiNote.clip(32, 80), 32, 80, 68, 220);
		var pitchEnv = EnvGen.ar(Env.perc(0.002, 0.065), levelScale: baseFreq * 0.85, levelBias: baseFreq);
		var dec = LinLin.kr(focus, 0, 1, 0.42, 0.14);
		var body = SinOsc.ar(pitchEnv) * EnvGen.ar(Env.perc(0.003, dec), doneAction: 2);
		var skin = BPF.ar(WhiteNoise.ar, LinExp.kr(valence, 0, 1, 450, 1800), 0.45)
		         * EnvGen.ar(Env.perc(0.001, 0.035)) * (0.25 + (0.45 * arousal));
		var sig = (body + skin).tanh;

		Out.ar(out, Pan2.ar(sig * amp * (0.65 + (0.35 * arousal)), Rand(-0.3, 0.3)));
	}).add;

	// Master FX: Concert Hall Acoustic Space (Valence = hall brightness, Arousal = room warmth)
	SynthDef(\strMasterFX, {
		|inBus=0, out=0, valenceBus=0, arousalBus=0, alphaBus=0|
		var dry     = In.ar(inBus, 2);
		var valence = In.kr(valenceBus, 1).lag(0.9);
		var arousal = In.kr(arousalBus, 1).lag(0.9);
		var alpha   = In.kr(alphaBus, 1).lag(0.9);

		var revMix  = LinLin.kr(alpha, 0, 1, 0.20, 0.55);
		var revRoom = LinLin.kr(valence, 0, 1, 0.45, 0.85);
		var revDamp = LinLin.kr(valence, 0, 1, 0.65, 0.25);
		var hall    = FreeVerb2.ar(dry[0], dry[1], revMix, revRoom, revDamp);
		var gain    = LinLin.kr(arousal, 0, 1, 0.78, 1.08);

		Out.ar(out, Limiter.ar(hall * gain, 0.92));
	}).add;

	s.sync;

	~masterFX = Synth(\strMasterFX, [
		\inBus, ~fxBus,
		\valenceBus, ~ctrlBus[\valence],
		\arousalBus, ~ctrlBus[\arousal],
		\alphaBus,   ~ctrlBus[\alpha]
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

	// 4. MIDI RECEIVER
	MIDIClient.init;
	MIDIIn.connectAll;
	~voices = Array.fill(16, { IdentityDictionary.new });

	~stopTestLoop = {
		if (~testLoop.notNil) {
			~testLoop.stop;
			~testLoop = nil;
			if (~testCello.notNil) { ~testCello.set(\gate, 0); ~testCello = nil; };
			if (~testEns.notNil) { ~testEns.do(_.set(\gate, 0)); ~testEns = nil; };
			"[NeuroSoundscape SC | STRINGS] Incoming MIDI detected: stopped built-in loop, switched to live MIDI!".postln;
		};
	};

	MIDIdef.noteOn(\strNoteOn, { |vel, num, chan, src|
		var amp = (vel / 127.0).linlin(0, 1, 0.12, 0.85);
		var synth;
		if (~testLoop.notNil) { ~stopTestLoop.value; };
		if(~voices[chan][num].notNil) { ~voices[chan][num].set(\gate, 0) };
		case
		{ chan == 0 or: { (chan != 9) and: { num < 45 } } } {
			synth = Synth(\strCello, [
				\out, ~fxBus, \freq, num.midicps, \amp, amp,
				\arousalBus, ~ctrlBus[\arousal], \thetaBus, ~ctrlBus[\theta],
				\tbrBus, ~ctrlBus[\tbr], \valenceBus, ~ctrlBus[\valence]
			]);
			~voices[chan][num] = synth;
		}
		{ chan == 1 } {
			synth = Synth(\strEnsemble, [
				\out, ~fxBus, \freq, num.midicps, \amp, amp,
				\valenceBus, ~ctrlBus[\valence], \arousalBus, ~ctrlBus[\arousal],
				\betaBus, ~ctrlBus[\beta], \faaBus, ~ctrlBus[\faa], \tbrBus, ~ctrlBus[\tbr]
			]);
			~voices[chan][num] = synth;
		}
		{ chan == 9 } {
			Synth(\strFrameDrum, [
				\out, ~fxBus, \midiNote, num, \amp, amp,
				\arousalBus, ~ctrlBus[\arousal], \focusBus, ~ctrlBus[\focus], \valenceBus, ~ctrlBus[\valence]
			]);
		}
		{
			Synth(\strHarp, [
				\out, ~fxBus, \freq, num.midicps, \amp, amp,
				\focusBus, ~ctrlBus[\focus], \valenceBus, ~ctrlBus[\valence], \gammaBus, ~ctrlBus[\gamma]
			]);
		};
	});

	MIDIdef.noteOff(\strNoteOff, { |vel, num, chan, src|
		if(~voices[chan][num].notNil) {
			~voices[chan][num].set(\gate, 0);
			~voices[chan][num] = nil;
		};
	});

	// 5. BUILT-IN CHAMBER STRINGS SEQUENCER
	~testLoop = Routine({
		var chords = [
			[40, 52, 59, 64, 67], // Em
			[36, 48, 55, 60, 64], // C
			[43, 55, 59, 62, 67], // G
			[38, 50, 57, 62, 66]  // D
		];
		var harpNotes = [64, 67, 71, 74, 76, 79, 83];
		var step = 0;

		inf.do {
			var focus   = ~eeg[\focus].clip(0, 1);
			var arousal = ~eeg[\arousal].clip(0, 1);
			var beatDur = focus.linlin(0, 1, 0.58, 0.30);
			var chord = chords[(step div: 8) % chords.size];

			if (step % 8 == 0) {
				if (~testCello.notNil) { ~testCello.set(\gate, 0) };
				if (~testEns.notNil) { ~testEns.do(_.set(\gate, 0)) };

				~testCello = Synth(\strCello, [
					\out, ~fxBus, \freq, chord[0].midicps, \amp, 0.44,
					\arousalBus, ~ctrlBus[\arousal], \thetaBus, ~ctrlBus[\theta],
					\tbrBus, ~ctrlBus[\tbr], \valenceBus, ~ctrlBus[\valence]
				]);
				~testEns = chord[1..].collect { |n|
					Synth(\strEnsemble, [
						\out, ~fxBus, \freq, n.midicps, \amp, 0.22,
						\valenceBus, ~ctrlBus[\valence], \arousalBus, ~ctrlBus[\arousal],
						\betaBus, ~ctrlBus[\beta], \faaBus, ~ctrlBus[\faa], \tbrBus, ~ctrlBus[\tbr]
					]);
				};
			};

			if ((step % 2 == 0) or: { (arousal * 0.65).coin }) {
				Synth(\strHarp, [
					\out, ~fxBus, \freq, harpNotes.choose.midicps, \amp, 0.34,
					\focusBus, ~ctrlBus[\focus], \valenceBus, ~ctrlBus[\valence], \gammaBus, ~ctrlBus[\gamma]
				]);
			};

			if (step % 4 == 0) {
				Synth(\strFrameDrum, [
					\out, ~fxBus, \midiNote, 38, \amp, 0.38,
					\arousalBus, ~ctrlBus[\arousal], \focusBus, ~ctrlBus[\focus], \valenceBus, ~ctrlBus[\valence]
				]);
			};
			if ((step % 4 == 2) and: { (0.3 + (arousal * 0.5)).coin }) {
				Synth(\strFrameDrum, [
					\out, ~fxBus, \midiNote, 58, \amp, 0.24,
					\arousalBus, ~ctrlBus[\arousal], \focusBus, ~ctrlBus[\focus], \valenceBus, ~ctrlBus[\valence]
				]);
			};

			step = step + 1;
			beatDur.wait;
		};
	}).play;

	"[NeuroSoundscape SC | PRESET: STRINGS] Organic Chamber Strings ready on OSC 57120!".postln;
});
)
