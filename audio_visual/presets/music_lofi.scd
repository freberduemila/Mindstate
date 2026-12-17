(
// =============================================================================
// PRESET: LOFI (Warm Lo-Fi Rhodes & Tape Study)
// Instruments: Warm Upright/Electric Bass (Ch 0), Rhodes Electric Piano (Ch 1),
//              Muted Jazz Bell/Brass Lead (Ch 2), Dusty Brush Kit (Ch 9)
// =============================================================================
s.waitForBoot({

	// 1. GLOBAL EEG STATE (OSC port 57120)
	~eeg = (
		quality: 1.0,
		delta: 0.2, theta: 0.35, alpha: 0.55, beta: 0.3, gamma: 0.15,
		faa: 0.0, tbr: 0.5,
		focus: 0.45, valence: 0.55, arousal: 0.4,
		label: "NEU"
	);

	~fxBus = Bus.audio(s, 2);
	~ctrlBus = (
		delta:   Bus.control(s, 1).set(0.2),
		theta:   Bus.control(s, 1).set(0.35),
		alpha:   Bus.control(s, 1).set(0.55),
		beta:    Bus.control(s, 1).set(0.3),
		gamma:   Bus.control(s, 1).set(0.15),
		faa:     Bus.control(s, 1).set(0.0),
		tbr:     Bus.control(s, 1).set(0.5),
		focus:   Bus.control(s, 1).set(0.45),
		valence: Bus.control(s, 1).set(0.55),
		arousal: Bus.control(s, 1).set(0.4)
	);

	// 2. SYNTHDEFS

	// Ch 0: Warm Upright / Electric Bass (Arousal = tape saturation warmth, TBR = mellow rolloff)
	SynthDef(\lofiBass, {
		|out=0, freq=55, amp=0.48, gate=1,
		arousalBus=0, tbrBus=0|

		var arousal = In.kr(arousalBus, 1).lag(0.6);
		var tbr     = In.kr(tbrBus, 1).lag(0.6);

		var env = EnvGen.kr(Env.adsr(0.015, 0.35, 0.65, 0.35), gate, doneAction: 2);
		var osc = SinOsc.ar(freq) + (0.35 * SinOsc.ar(freq * 2.0)) + (0.12 * LFTri.ar(freq * 3.0));
		var sat = (osc * LinLin.kr(arousal, 0, 1, 1.0, 2.2)).tanh;
		var sig = LPF.ar(sat, LinExp.kr(tbr, 0, 1, 520, 190));

		Out.ar(out, Pan2.ar(sig * env * amp * 0.60, 0));
	}).add;

	// Ch 1: Rhodes Electric Piano (Alpha = stereo tremolo warmth, Theta = tape wobble, Focus = pitch steadiness, Valence = tine bell)
	SynthDef(\lofiRhodes, {
		|out=0, freq=220, amp=0.32, gate=1,
		alphaBus=0, thetaBus=0, focusBus=0, valenceBus=0, faaBus=0, tbrBus=0|

		var alpha   = In.kr(alphaBus, 1).lag(0.6);
		var theta   = In.kr(thetaBus, 1).lag(0.6);
		var focus   = In.kr(focusBus, 1).lag(0.6);
		var valence = In.kr(valenceBus, 1).lag(0.6);
		var faa     = In.kr(faaBus, 1).lag(0.6);
		var tbr     = In.kr(tbrBus, 1).lag(0.6);

		var dec = LinLin.kr(tbr, 0, 1, 1.2, 2.8);
		var env = EnvGen.kr(Env.adsr(0.008, dec, 0.45, 0.85), gate, doneAction: 2);

		// Tape wow/flutter increases with Theta daydreaming, steadies with Focus
		var wobbleAmt = (theta * (1.0 - (0.75 * focus))).clip(0, 1) * 0.012;
		var wow = SinOsc.kr(0.85, 0, freq * wobbleAmt) + LFNoise2.kr(3.5, freq * wobbleAmt * 0.35);
		var f = (freq + wow).clip(40, 4500);

		// Classic Rhodes tine (FM bell transient) + warm sine body
		var tineEnv = EnvGen.kr(Env.perc(0.002, 0.22));
		var tine = SinOsc.ar(f * 3.0) * tineEnv * LinLin.kr(valence, 0, 1, 0.10, 0.48);
		var body = SinOsc.ar(f) + (0.20 * SinOsc.ar(f * 2.0));
		var sig = LPF.ar((body + tine).tanh, LinExp.kr(valence, 0, 1, 1100, 3800));

		// Stereo Rhodes autopan / tremolo guided by Alpha flow
		var tremDepth = LinLin.kr(alpha, 0, 1, 0.15, 0.65);
		var pan = (faa.clip(-0.6, 0.6) * 0.4) + (SinOsc.kr(2.8) * tremDepth * 0.5);

		Out.ar(out, Pan2.ar(sig * env * amp * 0.42, pan.clip(-0.9, 0.9)));
	}).add;

	// Ch 2: Muted Jazz Synth / Warm Brass Lead (Valence = filter warmth, Theta = gentle tape drift, Focus = clean attack)
	SynthDef(\lofiLead, {
		|out=0, freq=440, amp=0.32, gate=1,
		valenceBus=0, thetaBus=0, focusBus=0, arousalBus=0|

		var valence = In.kr(valenceBus, 1).lag(0.2);
		var theta   = In.kr(thetaBus, 1).lag(0.2);
		var focus   = In.kr(focusBus, 1).lag(0.2);
		var arousal = In.kr(arousalBus, 1).lag(0.2);

		var atk = LinLin.kr(focus, 0, 1, 0.08, 0.018);
		var env = EnvGen.kr(Env.adsr(atk, 0.25, 0.65, 0.45), gate, doneAction: 2);
		var wobble = LFNoise2.kr(2.2, freq * theta * 0.008 * (1.0 - (0.65 * focus)));
		var osc = LFTri.ar(freq + wobble) + (0.35 * Pulse.ar(freq + wobble, 0.45));
		var sig = RLPF.ar(osc, LinExp.kr(valence, 0, 1, 680, 2600), 0.55);

		Out.ar(out, Pan2.ar(sig * env * amp * (0.65 + (0.35 * arousal)), 0.2));
	}).add;

	// Ch 9: Dusty Lo-Fi Brush Kit (Arousal = snare/brush energy, Focus = groove tightness)
	SynthDef(\lofiPerc, {
		|out=0, midiNote=60, amp=0.38,
		arousalBus=0, focusBus=0|

		var arousal = In.kr(arousalBus, 1);
		var focus   = In.kr(focusBus, 1);

		var isBrush = (midiNote >= 40).asInteger;
		// Muffled boom-bap kick
		var kFreq = EnvGen.ar(Env.perc(0.003, 0.07), levelScale: 85, levelBias: 48);
		var kick = LPF.ar(SinOsc.ar(kFreq).tanh, 260) * EnvGen.ar(Env.perc(0.004, 0.26));
		// Soft brushed snare / shaker
		var bDec = LinLin.kr(focus, 0, 1, 0.16, 0.065);
		var brush = BPF.ar(PinkNoise.ar, LinExp.kr(midiNote.clip(40, 80), 40, 80, 1400, 4800), 0.6)
		          * EnvGen.ar(Env.perc(0.004, bDec));

		var sig = Select.ar(isBrush, [kick, brush]);
		var env = EnvGen.ar(Env.perc(0.002, 0.30), doneAction: 2);

		Out.ar(out, Pan2.ar(sig * env * amp * (0.65 + (0.35 * arousal)), Rand(-0.35, 0.35)));
	}).add;

	// Master FX: Warm Tape Saturation + Subtle Vinyl Crackle (Theta) + Cozy Room Reverb
	SynthDef(\lofiMasterFX, {
		|inBus=0, out=0, valenceBus=0, arousalBus=0, thetaBus=0, alphaBus=0|
		var dry     = In.ar(inBus, 2);
		var valence = In.kr(valenceBus, 1).lag(0.9);
		var arousal = In.kr(arousalBus, 1).lag(0.9);
		var theta   = In.kr(thetaBus, 1).lag(0.9);
		var alpha   = In.kr(alphaBus, 1).lag(0.9);

		var crackle = HPF.ar(Dust2.ar(14) * 0.12 + (PinkNoise.ar * 0.006), 2200)
		            * LinLin.kr(theta, 0, 1, 0.05, 0.45);
		var warm = LPF.ar((dry * LinLin.kr(arousal, 0, 1, 1.0, 1.45)).tanh, LinExp.kr(valence, 0, 1, 3200, 8500));
		var del  = CombC.ar(warm, 0.6, 0.33, 1.2) * LinLin.kr(alpha, 0, 1, 0.08, 0.24);
		var wet  = FreeVerb2.ar(warm[0] + del[0], warm[1] + del[1], 0.24, 0.48, 0.55);

		Out.ar(out, Limiter.ar(wet + [crackle, crackle], 0.92));
	}).add;

	s.sync;

	~masterFX = Synth(\lofiMasterFX, [
		\inBus, ~fxBus,
		\valenceBus, ~ctrlBus[\valence],
		\arousalBus, ~ctrlBus[\arousal],
		\thetaBus,   ~ctrlBus[\theta],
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
			if (~testBass.notNil) { ~testBass.set(\gate, 0); ~testBass = nil; };
			if (~testEp.notNil) { ~testEp.do(_.set(\gate, 0)); ~testEp = nil; };
			"[NeuroSoundscape SC | LOFI] Incoming MIDI detected: stopped built-in loop, switched to live MIDI!".postln;
		};
	};

	MIDIdef.noteOn(\lofiNoteOn, { |vel, num, chan, src|
		var amp = (vel / 127.0).linlin(0, 1, 0.12, 0.85);
		var synth;
		if (~testLoop.notNil) { ~stopTestLoop.value; };
		if(~voices[chan][num].notNil) { ~voices[chan][num].set(\gate, 0) };
		case
		{ chan == 0 or: { (chan != 9) and: { num < 45 } } } {
			synth = Synth(\lofiBass, [
				\out, ~fxBus, \freq, num.midicps, \amp, amp,
				\arousalBus, ~ctrlBus[\arousal], \tbrBus, ~ctrlBus[\tbr]
			]);
			~voices[chan][num] = synth;
		}
		{ chan == 1 } {
			synth = Synth(\lofiRhodes, [
				\out, ~fxBus, \freq, num.midicps, \amp, amp,
				\alphaBus, ~ctrlBus[\alpha], \thetaBus, ~ctrlBus[\theta],
				\focusBus, ~ctrlBus[\focus], \valenceBus, ~ctrlBus[\valence],
				\faaBus, ~ctrlBus[\faa], \tbrBus, ~ctrlBus[\tbr]
			]);
			~voices[chan][num] = synth;
		}
		{ chan == 9 } {
			Synth(\lofiPerc, [
				\out, ~fxBus, \midiNote, num, \amp, amp,
				\arousalBus, ~ctrlBus[\arousal], \focusBus, ~ctrlBus[\focus]
			]);
		}
		{
			synth = Synth(\lofiLead, [
				\out, ~fxBus, \freq, num.midicps, \amp, amp,
				\valenceBus, ~ctrlBus[\valence], \thetaBus, ~ctrlBus[\theta],
				\focusBus, ~ctrlBus[\focus], \arousalBus, ~ctrlBus[\arousal]
			]);
			~voices[chan][num] = synth;
		};
	});

	MIDIdef.noteOff(\lofiNoteOff, { |vel, num, chan, src|
		if(~voices[chan][num].notNil) {
			~voices[chan][num].set(\gate, 0);
			~voices[chan][num] = nil;
		};
	});

	// 5. BUILT-IN LO-FI JAZZ STUDY SEQUENCER
	~testLoop = Routine({
		var chords = [
			[38, 53, 57, 60, 64], // Dm9
			[43, 53, 59, 62, 64], // G13
			[36, 52, 55, 59, 62], // Cmaj9
			[33, 52, 55, 60, 64]  // Am7
		];
		var jazzScale = [62, 64, 67, 69, 71, 74, 76];
		var step = 0;

		inf.do {
			var focus   = ~eeg[\focus].clip(0, 1);
			var arousal = ~eeg[\arousal].clip(0, 1);
			var beatDur = focus.linlin(0, 1, 0.44, 0.28);
			var chord = chords[(step div: 8) % chords.size];

			if (step % 8 == 0) {
				if (~testBass.notNil) { ~testBass.set(\gate, 0) };
				if (~testEp.notNil) { ~testEp.do(_.set(\gate, 0)) };

				~testBass = Synth(\lofiBass, [
					\out, ~fxBus, \freq, chord[0].midicps, \amp, 0.44,
					\arousalBus, ~ctrlBus[\arousal], \tbrBus, ~ctrlBus[\tbr]
				]);
				~testEp = chord[1..].collect { |n|
					Synth(\lofiRhodes, [
						\out, ~fxBus, \freq, n.midicps, \amp, 0.25,
						\alphaBus, ~ctrlBus[\alpha], \thetaBus, ~ctrlBus[\theta],
						\focusBus, ~ctrlBus[\focus], \valenceBus, ~ctrlBus[\valence],
						\faaBus, ~ctrlBus[\faa], \tbrBus, ~ctrlBus[\tbr]
					]);
				};
			};

			if ((step % 3 == 0) and: { (0.30 + (arousal * 0.45)).coin }) {
				var lead = Synth(\lofiLead, [
					\out, ~fxBus, \freq, jazzScale.choose.midicps, \amp, 0.24,
					\valenceBus, ~ctrlBus[\valence], \thetaBus, ~ctrlBus[\theta],
					\focusBus, ~ctrlBus[\focus], \arousalBus, ~ctrlBus[\arousal]
				]);
				SystemClock.sched(beatDur * 1.6, { lead.set(\gate, 0); nil });
			};

			if ((step % 8 == 0) or: { step % 8 == 5 }) {
				Synth(\lofiPerc, [
					\out, ~fxBus, \midiNote, 36, \amp, 0.40,
					\arousalBus, ~ctrlBus[\arousal], \focusBus, ~ctrlBus[\focus]
				]);
			};
			if ((step % 8 == 2) or: { step % 8 == 6 }) {
				Synth(\lofiPerc, [
					\out, ~fxBus, \midiNote, 48, \amp, 0.26,
					\arousalBus, ~ctrlBus[\arousal], \focusBus, ~ctrlBus[\focus]
				]);
			};
			if ((step % 2 == 1) and: { (0.40 + (arousal * 0.45)).coin }) {
				Synth(\lofiPerc, [
					\out, ~fxBus, \midiNote, 68, \amp, 0.16,
					\arousalBus, ~ctrlBus[\arousal], \focusBus, ~ctrlBus[\focus]
				]);
			};

			step = step + 1;
			beatDur.wait;
		};
	}).play;

	"[NeuroSoundscape SC | PRESET: LOFI] Warm Lo-Fi Rhodes & Tape Study ready on OSC 57120!".postln;
});
)
