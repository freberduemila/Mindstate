(
// =============================================================================
// PRESET: CHOIR (Ethereal Vocal Formant & Cathedral Organ)
// Instruments: Cathedral Pedal Organ (Ch 0), Formant Choir Pad (Ch 1),
//              Solo Soprano / Theremin Voice (Ch 2), Tubular Bells & Timpani (Ch 9)
// =============================================================================
s.waitForBoot({

	// 1. GLOBAL EEG STATE (OSC port 57120)
	~eeg = (
		quality: 1.0,
		delta: 0.3, theta: 0.3, alpha: 0.5, beta: 0.25, gamma: 0.2,
		faa: 0.0, tbr: 0.5,
		focus: 0.4, valence: 0.55, arousal: 0.4,
		label: "NEU"
	);

	~fxBus = Bus.audio(s, 2);
	~ctrlBus = (
		delta:   Bus.control(s, 1).set(0.3),
		theta:   Bus.control(s, 1).set(0.3),
		alpha:   Bus.control(s, 1).set(0.5),
		beta:    Bus.control(s, 1).set(0.25),
		gamma:   Bus.control(s, 1).set(0.2),
		faa:     Bus.control(s, 1).set(0.0),
		tbr:     Bus.control(s, 1).set(0.5),
		focus:   Bus.control(s, 1).set(0.4),
		valence: Bus.control(s, 1).set(0.55),
		arousal: Bus.control(s, 1).set(0.4)
	);

	// 2. SYNTHDEFS

	// Ch 0: Cathedral Pedal Organ (Delta = 16' sub-pipe weight, Arousal = upper-pipe registration)
	SynthDef(\chrOrgan, {
		|out=0, freq=65.4, amp=0.42, gate=1,
		deltaBus=0, arousalBus=0, valenceBus=0|

		var delta   = In.kr(deltaBus, 1).lag(0.8);
		var arousal = In.kr(arousalBus, 1).lag(0.8);
		var valence = In.kr(valenceBus, 1).lag(0.8);

		var env = EnvGen.kr(Env.adsr(0.25, 0.4, 0.9, 1.2), gate, doneAction: 2);
		var p16 = SinOsc.ar(freq * 0.5) * LinLin.kr(delta, 0, 1, 0.25, 0.85);
		var p8  = LFTri.ar(freq) * 0.75;
		var p4  = SinOsc.ar(freq * 2.0) * LinLin.kr(arousal, 0, 1, 0.12, 0.50);
		var p2  = SinOsc.ar(freq * 3.0) * LinLin.kr(valence, 0, 1, 0.05, 0.28);
		var sig = LPF.ar((p16 + p8 + p4 + p2).tanh, LinExp.kr(arousal, 0, 1, 240, 1400));

		Out.ar(out, Pan2.ar(sig * env * amp * 0.52, 0));
	}).add;

	// Ch 1: Formant Choir Pad (Valence = vowel morph Ooh->Aah->Eeh, Alpha = airy breath, TBR = bloom, FAA = gallery pan)
	SynthDef(\chrChoir, {
		|out=0, freq=220, amp=0.35, gate=1,
		valenceBus=0, alphaBus=0, tbrBus=0, faaBus=0, arousalBus=0|

		var valence = In.kr(valenceBus, 1).lag(0.8);
		var alpha   = In.kr(alphaBus, 1).lag(0.8);
		var tbr     = In.kr(tbrBus, 1).lag(0.8);
		var faa     = In.kr(faaBus, 1).lag(0.8);
		var arousal = In.kr(arousalBus, 1).lag(0.8);

		var atk = LinLin.kr(tbr, 0, 1, 0.25, 1.8);
		var rel = LinLin.kr(alpha, 0, 1, 1.0, 2.8);
		var env = EnvGen.kr(Env.adsr(atk, 0.5, 0.82, rel), gate, doneAction: 2);

		var vib = SinOsc.kr(LinLin.kr(arousal, 0, 1, 4.2, 6.2), 0, freq * 0.006);
		var src = Saw.ar(freq + vib) + (0.4 * Saw.ar((freq * 1.004) + vib))
		        + (PinkNoise.ar * LinLin.kr(alpha, 0, 1, 0.04, 0.22));

		// Vowel formants morphing smoothly with Valence: Ooh (low) -> Aah (mid) -> Eeh (high)
		var f1 = LinExp.kr(valence, 0, 1, 320, 720);
		var f2 = LinExp.kr(valence, 0, 1, 780, 2150);
		var f3 = LinExp.kr(valence, 0, 1, 2250, 2950);
		var vox = (BPF.ar(src, f1, 0.14) * 1.1)
		        + (BPF.ar(src, f2, 0.16) * 0.85)
		        + (BPF.ar(src, f3, 0.18) * 0.45);
		var pan = faa.clip(-0.85, 0.85) * 0.55;

		Out.ar(out, Pan2.ar(vox * env * amp * 1.35, pan));
	}).add;

	// Ch 2: Solo Soprano / Theremin Voice (Focus = pitch precision, Arousal = vibrato intensity, Valence = vocal brightness)
	SynthDef(\chrSoprano, {
		|out=0, freq=523.25, amp=0.35, gate=1,
		focusBus=0, arousalBus=0, valenceBus=0|

		var focus   = In.kr(focusBus, 1).lag(0.2);
		var arousal = In.kr(arousalBus, 1).lag(0.2);
		var valence = In.kr(valenceBus, 1).lag(0.2);

		var env = EnvGen.kr(Env.adsr(0.14, 0.3, 0.78, 0.85), gate, doneAction: 2);
		var wander = LFNoise2.kr(1.4).range(-1, 1) * freq * LinLin.kr(focus, 0, 1, 0.014, 0.001);
		var vib = SinOsc.kr(LinLin.kr(arousal, 0, 1, 4.6, 6.8), 0, freq * LinLin.kr(arousal, 0, 1, 0.004, 0.015));
		var f = (freq + wander + vib).clip(80, 4000);
		var src = SinOsc.ar(f) + (0.35 * LFTri.ar(f * 2.0));
		var formant = BPF.ar(src, LinExp.kr(valence, 0, 1, 650, 1850), 0.35) + (0.65 * src);

		Out.ar(out, Pan2.ar(formant * env * amp * 0.42, SinOsc.kr(0.22, 0, 0.3)));
	}).add;

	// Ch 9: Tubular Bells & Warm Timpani (Valence = bright chimes, Delta = deep timpani)
	SynthDef(\chrBellTimp, {
		|out=0, midiNote=60, amp=0.38,
		valenceBus=0, deltaBus=0, arousalBus=0|

		var valence = In.kr(valenceBus, 1);
		var delta   = In.kr(deltaBus, 1);
		var arousal = In.kr(arousalBus, 1);

		var isBell = (midiNote >= 48).asInteger;
		// Deep Timpani roll hit
		var tFreq = LinExp.kr(midiNote.clip(32, 48), 32, 48, 62, 130);
		var timp = SinOsc.ar(EnvGen.ar(Env.perc(0.004, 0.08), levelScale: tFreq * 0.3, levelBias: tFreq))
		         * EnvGen.ar(Env.perc(0.006, 0.8 + (0.6 * delta)));
		// Cathedral Tubular Bell
		var bFreq = midiNote.clip(48, 84).midicps;
		var exc = Impulse.ar(0) + (WhiteNoise.ar * EnvGen.ar(Env.perc(0.001, 0.008)));
		var bell = DynKlank.ar(
			`[bFreq * [1.0, 2.0, 2.76, 4.07], [1.0, 0.5, 0.35, 0.2], [2.4, 1.8, 1.2, 0.8]],
			exc * 0.16
		);
		var sig = Select.ar(isBell, [timp.tanh, LPF.ar(bell, LinExp.kr(valence, 0, 1, 1400, 6500))]);
		var env = EnvGen.ar(Env.perc(0.004, 2.6), doneAction: 2);

		Out.ar(out, Pan2.ar(sig * env * amp * (0.65 + (0.35 * arousal)), Rand(-0.5, 0.5)));
	}).add;

	// Master FX: Grand Cathedral Reverb (Valence = radiant air, Arousal = dynamic swell)
	SynthDef(\chrMasterFX, {
		|inBus=0, out=0, valenceBus=0, arousalBus=0|
		var dry     = In.ar(inBus, 2);
		var valence = In.kr(valenceBus, 1).lag(1.0);
		var arousal = In.kr(arousalBus, 1).lag(1.0);

		var revMix  = LinLin.kr(valence, 0, 1, 0.35, 0.72);
		var revRoom = LinLin.kr(valence, 0, 1, 0.65, 0.95);
		var revDamp = LinLin.kr(valence, 0, 1, 0.68, 0.18);
		var wet = FreeVerb2.ar(dry[0], dry[1], revMix, revRoom, revDamp);
		var gain = LinLin.kr(arousal, 0, 1, 0.75, 1.12);

		Out.ar(out, Limiter.ar(wet * gain, 0.92));
	}).add;

	s.sync;

	~masterFX = Synth(\chrMasterFX, [
		\inBus, ~fxBus,
		\valenceBus, ~ctrlBus[\valence],
		\arousalBus, ~ctrlBus[\arousal]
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
			if (~testOrg.notNil) { ~testOrg.set(\gate, 0); ~testOrg = nil; };
			if (~testChr.notNil) { ~testChr.do(_.set(\gate, 0)); ~testChr = nil; };
			"[NeuroSoundscape SC | CHOIR] Incoming MIDI detected: stopped built-in loop, switched to live MIDI!".postln;
		};
	};

	MIDIdef.noteOn(\chrNoteOn, { |vel, num, chan, src|
		var amp = (vel / 127.0).linlin(0, 1, 0.12, 0.85);
		var synth;
		if (~testLoop.notNil) { ~stopTestLoop.value; };
		if(~voices[chan][num].notNil) { ~voices[chan][num].set(\gate, 0) };
		case
		{ chan == 0 or: { (chan != 9) and: { num < 45 } } } {
			synth = Synth(\chrOrgan, [
				\out, ~fxBus, \freq, num.midicps, \amp, amp,
				\deltaBus, ~ctrlBus[\delta], \arousalBus, ~ctrlBus[\arousal], \valenceBus, ~ctrlBus[\valence]
			]);
			~voices[chan][num] = synth;
		}
		{ chan == 1 } {
			synth = Synth(\chrChoir, [
				\out, ~fxBus, \freq, num.midicps, \amp, amp,
				\valenceBus, ~ctrlBus[\valence], \alphaBus, ~ctrlBus[\alpha],
				\tbrBus, ~ctrlBus[\tbr], \faaBus, ~ctrlBus[\faa], \arousalBus, ~ctrlBus[\arousal]
			]);
			~voices[chan][num] = synth;
		}
		{ chan == 9 } {
			Synth(\chrBellTimp, [
				\out, ~fxBus, \midiNote, num, \amp, amp,
				\valenceBus, ~ctrlBus[\valence], \deltaBus, ~ctrlBus[\delta], \arousalBus, ~ctrlBus[\arousal]
			]);
		}
		{
			synth = Synth(\chrSoprano, [
				\out, ~fxBus, \freq, num.midicps, \amp, amp,
				\focusBus, ~ctrlBus[\focus], \arousalBus, ~ctrlBus[\arousal], \valenceBus, ~ctrlBus[\valence]
			]);
			~voices[chan][num] = synth;
		};
	});

	MIDIdef.noteOff(\chrNoteOff, { |vel, num, chan, src|
		if(~voices[chan][num].notNil) {
			~voices[chan][num].set(\gate, 0);
			~voices[chan][num] = nil;
		};
	});

	// 5. BUILT-IN CATHEDRAL CHOIR SEQUENCER
	~testLoop = Routine({
		var chords = [
			[36, 48, 55, 60, 64], // C
			[33, 45, 52, 57, 60], // Am
			[41, 53, 57, 60, 64], // Fmaj7
			[43, 55, 59, 62, 67]  // G
		];
		var sopranoNotes = [64, 67, 69, 71, 72, 76];
		var step = 0;

		inf.do {
			var arousal = ~eeg[\arousal].clip(0, 1);
			var valence = ~eeg[\valence].clip(0, 1);
			var beatDur = arousal.linlin(0, 1, 0.95, 0.45);
			var chord = chords[(step div: 8) % chords.size];

			if (step % 8 == 0) {
				if (~testOrg.notNil) { ~testOrg.set(\gate, 0) };
				if (~testChr.notNil) { ~testChr.do(_.set(\gate, 0)) };

				~testOrg = Synth(\chrOrgan, [
					\out, ~fxBus, \freq, chord[0].midicps, \amp, 0.40,
					\deltaBus, ~ctrlBus[\delta], \arousalBus, ~ctrlBus[\arousal], \valenceBus, ~ctrlBus[\valence]
				]);
				~testChr = chord[1..].collect { |n|
					Synth(\chrChoir, [
						\out, ~fxBus, \freq, n.midicps, \amp, 0.25,
						\valenceBus, ~ctrlBus[\valence], \alphaBus, ~ctrlBus[\alpha],
						\tbrBus, ~ctrlBus[\tbr], \faaBus, ~ctrlBus[\faa], \arousalBus, ~ctrlBus[\arousal]
					]);
				};
				Synth(\chrBellTimp, [
					\out, ~fxBus, \midiNote, 36, \amp, 0.34,
					\valenceBus, ~ctrlBus[\valence], \deltaBus, ~ctrlBus[\delta], \arousalBus, ~ctrlBus[\arousal]
				]);
			};

			if ((step % 4 == 2) and: { (0.35 + (valence * 0.45)).coin }) {
				var vox = Synth(\chrSoprano, [
					\out, ~fxBus, \freq, sopranoNotes.choose.midicps, \amp, 0.26,
					\focusBus, ~ctrlBus[\focus], \arousalBus, ~ctrlBus[\arousal], \valenceBus, ~ctrlBus[\valence]
				]);
				SystemClock.sched(beatDur * 1.8, { vox.set(\gate, 0); nil });
			};

			if ((step % 8 == 4) and: { (0.30 + (arousal * 0.45)).coin }) {
				Synth(\chrBellTimp, [
					\out, ~fxBus, \midiNote, [60, 67, 72].choose, \amp, 0.24,
					\valenceBus, ~ctrlBus[\valence], \deltaBus, ~ctrlBus[\delta], \arousalBus, ~ctrlBus[\arousal]
				]);
			};

			step = step + 1;
			beatDur.wait;
		};
	}).play;

	"[NeuroSoundscape SC | PRESET: CHOIR] Ethereal Vocal Formant & Organ ready on OSC 57120!".postln;
});
)
