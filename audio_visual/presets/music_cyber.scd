(
// =============================================================================
// PRESET: CYBER (Cybernetic FM & Polyrhythmic Glitch)
// Instruments: Acid/Reese FM Bass (Ch 0), Metallic FM Matrix Pad (Ch 1),
//              Crystalline FM Arp Lead (Ch 2), Micro-Glitch Electro Perc (Ch 9)
// =============================================================================
s.waitForBoot({

	// 1. GLOBAL EEG STATE (OSC port 57120)
	~eeg = (
		quality: 1.0,
		delta: 0.2, theta: 0.25, alpha: 0.4, beta: 0.5, gamma: 0.4,
		faa: 0.0, tbr: 0.4,
		focus: 0.55, valence: 0.5, arousal: 0.6,
		label: "NEU"
	);

	~fxBus = Bus.audio(s, 2);
	~ctrlBus = (
		delta:   Bus.control(s, 1).set(0.2),
		theta:   Bus.control(s, 1).set(0.25),
		alpha:   Bus.control(s, 1).set(0.4),
		beta:    Bus.control(s, 1).set(0.5),
		gamma:   Bus.control(s, 1).set(0.4),
		faa:     Bus.control(s, 1).set(0.0),
		tbr:     Bus.control(s, 1).set(0.4),
		focus:   Bus.control(s, 1).set(0.55),
		valence: Bus.control(s, 1).set(0.5),
		arousal: Bus.control(s, 1).set(0.6)
	);

	// 2. SYNTHDEFS

	// Ch 0: Acid / Reese FM Bass (Arousal = resonance & drive, Beta = FM feedback bite)
	SynthDef(\cybBass, {
		|out=0, freq=55, amp=0.45, gate=1,
		arousalBus=0, betaBus=0, valenceBus=0|

		var arousal = In.kr(arousalBus, 1).lag(0.5);
		var beta    = In.kr(betaBus, 1).lag(0.5);
		var valence = In.kr(valenceBus, 1).lag(0.5);

		var env = EnvGen.kr(Env.adsr(0.01, 0.22, 0.72, 0.25), gate, doneAction: 2);
		var fb = LinLin.kr(beta, 0, 1, 0.2, 1.35);
		var osc = SinOscFB.ar(freq, fb) + (0.45 * Saw.ar(freq * 1.005));
		var cutoff = LinExp.kr(arousal, 0, 1, 140, 1200) * (0.75 + (0.45 * valence));
		var rq = LinLin.kr(arousal, 0, 1, 0.55, 0.18);
		var sig = RLPF.ar((osc * (1.2 + (arousal * 1.8))).tanh, cutoff.clip(90, 2600), rq);

		Out.ar(out, Pan2.ar(sig * env * amp * 0.55, 0));
	}).add;

	// Ch 1: Metallic FM Matrix Chord (Valence = harmonic vs inharmonic ratio, Beta = FM index, FAA = stereo cutoff)
	SynthDef(\cybMatrixPad, {
		|out=0, freq=220, amp=0.28, gate=1,
		valenceBus=0, betaBus=0, focusBus=0, faaBus=0, tbrBus=0|

		var valence = In.kr(valenceBus, 1).lag(0.6);
		var beta    = In.kr(betaBus, 1).lag(0.6);
		var focus   = In.kr(focusBus, 1).lag(0.6);
		var faa     = In.kr(faaBus, 1).lag(0.6);
		var tbr     = In.kr(tbrBus, 1).lag(0.6);

		var env = EnvGen.kr(Env.adsr(0.18, 0.4, 0.75, 0.9), gate, doneAction: 2);
		// Consonant 2.0 ratio when positive valence; slightly metallic 2.41 when negative
		var ratio = LinLin.kr(valence, 0, 1, 2.41, 2.0);
		var index = LinLin.kr(beta, 0, 1, 0.4, 4.2);
		var mod = SinOsc.ar(freq * ratio, 0, freq * index);
		var car = SinOsc.ar(freq + mod) + (0.25 * Pulse.ar(freq, LinLin.kr(tbr, 0, 1, 0.25, 0.5)));

		var pulseRate = LinLin.kr(focus, 0, 1, 2.0, 10.0);
		var pulseGate = 1.0 - (LinLin.kr(focus, 0, 1, 0.05, 0.45) * LFPulse.kr(pulseRate, 0, 0.5));
		var cutoff = LinExp.kr((faa * 0.5) + 0.5, 0, 1, 600, 5200);
		var sig = RLPF.ar(car, cutoff, 0.35);

		Out.ar(out, Pan2.ar(sig * env * pulseGate * amp * 0.38, faa.clip(-0.8, 0.8) * 0.6));
	}).add;

	// Ch 2: Crystalline FM Arp Lead (Focus = crisp envelope, Gamma = high harmonic shimmer)
	SynthDef(\cybArp, {
		|out=0, freq=440, amp=0.35, gate=1,
		focusBus=0, gammaBus=0, valenceBus=0, arousalBus=0|

		var focus   = In.kr(focusBus, 1);
		var gamma   = In.kr(gammaBus, 1);
		var valence = In.kr(valenceBus, 1);
		var arousal = In.kr(arousalBus, 1);

		var rel = LinLin.kr(focus, 0, 1, 0.45, 0.10);
		var env = EnvGen.kr(Env.adsr(0.004, 0.14, 0.35, rel), gate, doneAction: 2);
		var modEnv = EnvGen.kr(Env.perc(0.002, 0.12));
		var ratio = LinLin.kr(valence, 0, 1, 3.14, 3.0);
		var index = LinLin.kr(gamma, 0, 1, 0.8, 5.5) * (0.4 + (0.6 * modEnv));
		var sig = SinOsc.ar(freq + SinOsc.ar(freq * ratio, 0, freq * index));
		sig = RHPF.ar(sig, 180, 0.7);

		Out.ar(out, Pan2.ar(sig * env * amp * (0.65 + (0.35 * arousal)), Rand(-0.65, 0.65)));
	}).add;

	// Ch 9: Micro-Glitch Electro Perc (Gamma = digital crispness, Arousal = punch)
	SynthDef(\cybGlitchPerc, {
		|out=0, midiNote=60, amp=0.40,
		gammaBus=0, arousalBus=0, focusBus=0|

		var gamma   = In.kr(gammaBus, 1);
		var arousal = In.kr(arousalBus, 1);
		var focus   = In.kr(focusBus, 1);

		var isHat = (midiNote >= 42).asInteger;
		// Punchy FM electro kick
		var kickFreq = EnvGen.ar(Env.perc(0.001, 0.055), levelScale: 160, levelBias: 44);
		var kick = SinOsc.ar(kickFreq) * EnvGen.ar(Env.perc(0.001, 0.22));
		// Crisp micro-glitch hi-hat / click
		var hatDec = LinLin.kr(focus, 0, 1, 0.08, 0.022);
		var hatFreq = LinExp.kr(midiNote.clip(42, 84), 42, 84, 3200, 9500);
		var hat = HPF.ar(WhiteNoise.ar, hatFreq) * EnvGen.ar(Env.perc(0.0005, hatDec));
		var zap = SinOsc.ar(EnvGen.ar(Env.perc(0.001, 0.025), levelScale: 2400 * gamma, levelBias: 600))
		        * EnvGen.ar(Env.perc(0.001, 0.025)) * gamma * 0.4;

		var sig = Select.ar(isHat, [kick.tanh, hat + zap]);
		var env = EnvGen.ar(Env.perc(0.0005, 0.25), doneAction: 2);

		Out.ar(out, Pan2.ar(sig * env * amp * (0.7 + (0.3 * arousal)), Rand(-0.7, 0.7)));
	}).add;

	// Master FX: Ping-Pong Stereo Delay (Arousal/FAA) + Crisp Space (Valence)
	SynthDef(\cybMasterFX, {
		|inBus=0, out=0, valenceBus=0, arousalBus=0, faaBus=0|
		var dry     = In.ar(inBus, 2);
		var valence = In.kr(valenceBus, 1).lag(0.8);
		var arousal = In.kr(arousalBus, 1).lag(0.8);
		var faa     = In.kr(faaBus, 1).lag(0.8);

		var delL = CombC.ar(dry[0], 0.8, LinLin.kr(arousal, 0, 1, 0.32, 0.12), LinLin.kr(arousal, 0, 1, 0.8, 2.2));
		var delR = CombC.ar(dry[1], 0.8, LinLin.kr((faa * 0.5) + 0.5, 0, 1, 0.38, 0.18), LinLin.kr(arousal, 0, 1, 0.8, 2.2));
		var postDel = dry + ([delL, delR] * LinLin.kr(arousal, 0, 1, 0.10, 0.38));
		var wet = FreeVerb2.ar(postDel[0], postDel[1], LinLin.kr(valence, 0, 1, 0.12, 0.42), 0.55, 0.30);

		Out.ar(out, Limiter.ar(wet * 0.95, 0.92));
	}).add;

	s.sync;

	~masterFX = Synth(\cybMasterFX, [
		\inBus, ~fxBus,
		\valenceBus, ~ctrlBus[\valence],
		\arousalBus, ~ctrlBus[\arousal],
		\faaBus,     ~ctrlBus[\faa]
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
			if (~testBass.notNil) { ~testBass.set(\gate, 0); ~testBass = nil; };
			if (~testMat.notNil) { ~testMat.do(_.set(\gate, 0)); ~testMat = nil; };
			"[NeuroSoundscape SC | CYBER] Incoming MIDI detected: stopped built-in loop, switched to live MIDI!".postln;
		};
	};

	MIDIdef.noteOn(\cybNoteOn, { |vel, num, chan, src|
		var amp = (vel / 127.0).linlin(0, 1, 0.12, 0.85);
		var synth;
		if (~testLoop.notNil) { ~stopTestLoop.value; };
		if(~voices[chan][num].notNil) { ~voices[chan][num].set(\gate, 0) };
		case
		{ chan == 0 or: { (chan != 9) and: { num < 45 } } } {
			synth = Synth(\cybBass, [
				\out, ~fxBus, \freq, num.midicps, \amp, amp,
				\arousalBus, ~ctrlBus[\arousal], \betaBus, ~ctrlBus[\beta], \valenceBus, ~ctrlBus[\valence]
			]);
			~voices[chan][num] = synth;
		}
		{ chan == 1 } {
			synth = Synth(\cybMatrixPad, [
				\out, ~fxBus, \freq, num.midicps, \amp, amp,
				\valenceBus, ~ctrlBus[\valence], \betaBus, ~ctrlBus[\beta],
				\focusBus, ~ctrlBus[\focus], \faaBus, ~ctrlBus[\faa], \tbrBus, ~ctrlBus[\tbr]
			]);
			~voices[chan][num] = synth;
		}
		{ chan == 9 } {
			Synth(\cybGlitchPerc, [
				\out, ~fxBus, \midiNote, num, \amp, amp,
				\gammaBus, ~ctrlBus[\gamma], \arousalBus, ~ctrlBus[\arousal], \focusBus, ~ctrlBus[\focus]
			]);
		}
		{
			synth = Synth(\cybArp, [
				\out, ~fxBus, \freq, num.midicps, \amp, amp,
				\focusBus, ~ctrlBus[\focus], \gammaBus, ~ctrlBus[\gamma],
				\valenceBus, ~ctrlBus[\valence], \arousalBus, ~ctrlBus[\arousal]
			]);
			~voices[chan][num] = synth;
		};
	});

	MIDIdef.noteOff(\cybNoteOff, { |vel, num, chan, src|
		if(~voices[chan][num].notNil) {
			~voices[chan][num].set(\gate, 0);
			~voices[chan][num] = nil;
		};
	});

	// 5. BUILT-IN CYBERNETIC POLYRHYTHMIC SEQUENCER
	~testLoop = Routine({
		var chords = [
			[36, 48, 55, 58, 63], // Cm7
			[32, 44, 51, 55, 60], // Abmaj7
			[34, 46, 53, 56, 62], // Bb6
			[31, 43, 50, 55, 58]  // Gm7
		];
		var arpScale = [60, 63, 65, 67, 70, 72, 75, 79];
		var step = 0;

		inf.do {
			var focus   = ~eeg[\focus].clip(0, 1);
			var gamma   = ~eeg[\gamma].clip(0, 1);
			var arousal = ~eeg[\arousal].clip(0, 1);
			var stepDur = focus.linlin(0, 1, 0.28, 0.13);
			var chord = chords[(step div: 16) % chords.size];

			if (step % 16 == 0) {
				if (~testBass.notNil) { ~testBass.set(\gate, 0) };
				if (~testMat.notNil) { ~testMat.do(_.set(\gate, 0)) };

				~testBass = Synth(\cybBass, [
					\out, ~fxBus, \freq, chord[0].midicps, \amp, 0.42,
					\arousalBus, ~ctrlBus[\arousal], \betaBus, ~ctrlBus[\beta], \valenceBus, ~ctrlBus[\valence]
				]);
				~testMat = chord[1..].collect { |n|
					Synth(\cybMatrixPad, [
						\out, ~fxBus, \freq, n.midicps, \amp, 0.20,
						\valenceBus, ~ctrlBus[\valence], \betaBus, ~ctrlBus[\beta],
						\focusBus, ~ctrlBus[\focus], \faaBus, ~ctrlBus[\faa], \tbrBus, ~ctrlBus[\tbr]
					]);
				};
			};

			if ((step % 2 == 0) or: { (0.20 + (gamma * 0.65)).coin }) {
				var arp = Synth(\cybArp, [
					\out, ~fxBus, \freq, arpScale[(step * 3) % arpScale.size].midicps, \amp, 0.26,
					\focusBus, ~ctrlBus[\focus], \gammaBus, ~ctrlBus[\gamma],
					\valenceBus, ~ctrlBus[\valence], \arousalBus, ~ctrlBus[\arousal]
				]);
				SystemClock.sched(stepDur * 0.9, { arp.set(\gate, 0); nil });
			};

			if (step % 4 == 0) {
				Synth(\cybGlitchPerc, [
					\out, ~fxBus, \midiNote, 36, \amp, 0.42,
					\gammaBus, ~ctrlBus[\gamma], \arousalBus, ~ctrlBus[\arousal], \focusBus, ~ctrlBus[\focus]
				]);
			};
			if ((step % 2 == 1) and: { (0.35 + (arousal * 0.55)).coin }) {
				Synth(\cybGlitchPerc, [
					\out, ~fxBus, \midiNote, [46, 54, 68, 78].choose, \amp, 0.22,
					\gammaBus, ~ctrlBus[\gamma], \arousalBus, ~ctrlBus[\arousal], \focusBus, ~ctrlBus[\focus]
				]);
			};

			step = step + 1;
			stepDur.wait;
		};
	}).play;

	"[NeuroSoundscape SC | PRESET: CYBER] Cybernetic FM & Glitch ready on OSC 57120!".postln;
});
)
