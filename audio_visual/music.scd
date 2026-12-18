(
// Buffer audio e memoria real-time maggiorati per evitare click/dropout su Windows
s.options.memSize = 65536;
s.options.hardwareBufferSize = 1024;
s.options.numWireBufs = 128;

s.waitForBoot({

	// =========================================================================
	// 1. STATO GLOBALE EEG (aggiornato via OSC da main_realtime.py su porta 57120)
	// =========================================================================
	~eeg = (
		quality: 1.0,
		delta: 0.2, theta: 0.3, alpha: 0.5, beta: 0.3, gamma: 0.2,
		faa: 0.0, tbr: 0.5,
		focus: 0.3, valence: 0.5, arousal: 0.5,
		label: "NEU"
	);

	// Bus audio e bus di controllo per modulazione continua senza click
	~fxBus = Bus.audio(s, 2);
	~ctrlBus = (
		valence: Bus.control(s, 1).set(0.5),
		arousal: Bus.control(s, 1).set(0.5),
		focus:   Bus.control(s, 1).set(0.3),
		tbr:     Bus.control(s, 1).set(0.5),
		faa:     Bus.control(s, 1).set(0.0),
		theta:   Bus.control(s, 1).set(0.3),
		alpha:   Bus.control(s, 1).set(0.5),
		beta:    Bus.control(s, 1).set(0.3),
		gamma:   Bus.control(s, 1).set(0.2)
	);

	// =========================================================================
	// 2. SYNTHDEF DEI 4 STRUMENTI + CATENA EFFETTI MASTER
	// =========================================================================

	// --- STRUMENTO 1: SUB BASS (Canale MIDI 0) ---
	SynthDef(\neuroSub, {
		|out=0, freq=55, amp=0.5, gate=1,
		atk=0.02, dec=0.35, sus=0.75, rel=0.45,
		arousalBus=0, thetaBus=0, valenceBus=0|

		var arousal = In.kr(arousalBus, 1).lag(0.6);
		var theta   = In.kr(thetaBus, 1).lag(0.6);
		var valence = In.kr(valenceBus, 1).lag(0.6);

		var env = EnvGen.kr(Env.adsr(atk, dec, sus, rel), gate, doneAction: 2);
		var sub = SinOsc.ar(freq) + (0.25 * LFTri.ar(freq * 2));
		// Distorsione armonica calda legata a Theta e bassa Valence
		var drive = 1.0 + (theta * 2.5) + ((1.0 - valence) * 1.5);
		var sig = (sub * drive).tanh;
		sig = LPF.ar(sig, LinExp.kr(arousal, 0, 1, 90, 260));

		Out.ar(out, Pan2.ar(sig * env * amp * (0.6 + (0.4 * arousal)), 0));
	}).add;

	// --- STRUMENTO 2: PAD ACCORDI (Canale MIDI 1) ---
	SynthDef(\neuroPad, {
		|out=0, freq=220, amp=0.35, gate=1,
		arousalBus=0, valenceBus=0, focusBus=0, tbrBus=0, faaBus=0, alphaBus=0, gammaBus=0|

		var arousal = In.kr(arousalBus, 1).lag(0.6);
		var valence = In.kr(valenceBus, 1).lag(0.6);
		var focus   = In.kr(focusBus, 1).lag(0.6);
		var tbr     = In.kr(tbrBus, 1).lag(0.6); // Alto = Theta (caldo), Basso = Beta (brillante)
		var faa     = In.kr(faaBus, 1).lag(0.6);
		var alpha   = In.kr(alphaBus, 1).lag(0.6);
		var gamma   = In.kr(gammaBus, 1).lag(0.6);

		// ADSR dinamico: Attack più lento se calmo, Release controllato per evitare accumulo voci
		var atk = LinLin.kr(arousal, 0, 1, 0.9, 0.18);
		var rel = LinLin.kr(valence, 0, 1, 0.8, 1.8);
		var env = EnvGen.kr(Env.adsr(atk, 0.6, 0.75, rel), gate, doneAction: 2);

		// Texture musicale controllata da TBR (morphing tra triangolare morbida e saw ricca)
		var detune = [0.996, 1.0, 1.004];
		var warmOsc   = Mix(LFTri.ar(freq * detune));
		var brightOsc = Mix(Saw.ar(freq * detune));
		var osc = XFade2.ar(brightOsc, warmOsc, LinLin.kr(tbr, 0, 1, -0.8, 0.8));

		// Filtro passa-basso modulato da FAA (emisfero sx attivo = più aperto) e Alpha
		var cutoff = LinExp.kr((faa * 0.5) + 0.5, 0, 1, 450, 3800) * (0.7 + (0.5 * alpha));
		var sig = RLPF.ar(osc, cutoff.clip(200, 6000), 0.35);

		// Gate ritmico sottile attivato ad alto Focus / Gamma
		var pulseRate = LinLin.kr(focus, 0, 1, 2.0, 8.0);
		var gateDepth = LinLin.kr(focus * gamma, 0, 0.5, 0.0, 0.65).clip(0, 0.65);
		var gateLFO = 1.0 - (gateDepth * LFPulse.kr(pulseRate, 0, 0.5));

		Out.ar(out, Splay.ar(sig * env * gateLFO * amp * 0.45));
	}).add;

	// --- STRUMENTO 3: LEAD MELODIA (Canale MIDI 2) ---
	SynthDef(\neuroLead, {
		|out=0, freq=440, amp=0.4, gate=1,
		focusBus=0, valenceBus=0, arousalBus=0, thetaBus=0, betaBus=0|

		var focus   = In.kr(focusBus, 1).lag(0.5);
		var valence = In.kr(valenceBus, 1).lag(0.5);
		var arousal = In.kr(arousalBus, 1).lag(0.5);
		var theta   = In.kr(thetaBus, 1).lag(0.5);
		var beta    = In.kr(betaBus, 1).lag(0.5);

		// ADSR: alto Focus rende l'articolazione più definita e asciutta
		var atk = LinLin.kr(focus, 0, 1, 0.04, 0.008);
		var rel = LinLin.kr(focus, 0, 1, 0.65, 0.18);
		var env = EnvGen.kr(Env.adsr(atk, 0.25, 0.6, rel), gate, doneAction: 2);

		var vibrato = SinOsc.kr(5.2, 0, LinLin.kr(valence, 0, 1, 0.002, 0.012) * freq);
		var modIndex = LinLin.kr(arousal + beta, 0, 2, 0.5, 3.5);
		var mod = SinOsc.ar(freq * 2.0, 0, freq * modIndex);
		var car = SinOsc.ar(freq + vibrato + mod) + (0.3 * Pulse.ar(freq, 0.4));

		// Leggera distorsione espressiva legata a Theta ed emozioni negative
		var dist = 1.0 + (theta * 1.8) + ((1.0 - valence) * 2.0);
		var sig = (car * dist).tanh;
		sig = RLPF.ar(sig, LinExp.kr(valence, 0, 1, 900, 4800), 0.4);

		Out.ar(out, Pan2.ar(sig * env * amp * 0.5, SinOsc.kr(0.3, 0, 0.3)));
	}).add;

	// --- STRUMENTO 4: PERCUSSIONI CINESI / LEGNETTI (Canale MIDI 9) ---
	SynthDef(\neuroChinesePerc, {
		|out=0, midiNote=60, amp=0.5,
		valenceBus=0, arousalBus=0, focusBus=0|

		var valence = In.kr(valenceBus, 1).lag(0.2);
		var arousal = In.kr(arousalBus, 1).lag(0.2);
		var focus   = In.kr(focusBus, 1).lag(0.2);

		// Mappa la nota MIDI su registro grave (gong/tom) o acuto (legnetti/woodblock)
		var isWood = (midiNote >= 40).asInteger;
		var baseFreq = Select.kr(isWood, [
			midiNote.midicps * 1.5,          // Gong / Tamburo cinese grave
			LinExp.kr(midiNote, 40, 84, 520, 1450) // Legnetti / Temple Block acuti
		]);

		// Decay secco per legnetti, più risonante con alta Valence
		var decTime = Select.kr(isWood, [
			LinLin.kr(valence, 0, 1, 0.35, 1.1),
			LinLin.kr(focus,   0, 1, 0.14, 0.045)
		]);

		var exciter = Impulse.ar(0) + (WhiteNoise.ar * EnvGen.ar(Env.perc(0.001, 0.008)));
		// Modi risonanti inarmonici tipici di legno duro e bronzo
		var freqs = baseFreq * [1.0, 1.58, 2.24, 2.91];
		var amps  = [1.0, 0.6, 0.35, 0.2];
		var rings = decTime * [1.0, 0.7, 0.45, 0.3];

		var sig = DynKlank.ar(`[freqs, amps, rings], exciter * 0.25);
		var env = EnvGen.ar(Env.perc(0.001, decTime * 1.3), doneAction: 2);
		sig = HPF.ar(sig, 140).tanh;

		Out.ar(out, Pan2.ar(sig * env * amp * (0.6 + (0.4 * arousal)), Rand(-0.45, 0.45)));
	}).add;

	// --- EFFETTI MASTER: DELAY (Arousal) + RIVERBERO (Valence) + GAIN (Arousal) ---
	SynthDef(\neuroMasterFX, {
		|inBus=0, out=0, valenceBus=0, arousalBus=0, betaBus=0|
		var dry     = In.ar(inBus, 2);
		var valence = In.kr(valenceBus, 1).lag(0.9);
		var arousal = In.kr(arousalBus, 1).lag(0.9);
		var beta    = In.kr(betaBus, 1).lag(0.9);

		// Delay stereo pulito: tempi fissi (niente pitch-warble/glitch) con feedback e mix guidati da Arousal
		var delayFb   = LinLin.kr(arousal, 0, 1, 0.15, 0.50);
		var delayWet  = LinLin.kr(arousal, 0, 1, 0.05, 0.34);
		var delayed   = [
			CombC.ar(dry[0], 0.6, 0.28, delayFb * 2.2),
			CombC.ar(dry[1], 0.6, 0.42, delayFb * 2.2)
		];
		var postDelay = dry + (delayed * delayWet);

		// Riverbero aumenta con l'aumentare della Valence
		var revMix  = LinLin.kr(valence, 0, 1, 0.12, 0.62);
		var revRoom = LinLin.kr(valence, 0, 1, 0.35, 0.90);
		var revDamp = LinLin.kr(valence, 0, 1, 0.75, 0.20);
		var wet     = FreeVerb2.ar(postDelay[0], postDelay[1], revMix, revRoom, revDamp);

		// Gain modulato da Arousal e Beta con limiter di sicurezza
		var masterGain = LinLin.kr((arousal * 0.7) + (beta * 0.3), 0, 1, 0.65, 1.15);
		Out.ar(out, Limiter.ar(wet * masterGain, 0.92));
	}).add;

	s.sync;

	// Avvia il bus effetti master
	~masterFX = Synth(\neuroMasterFX, [
		\inBus, ~fxBus,
		\valenceBus, ~ctrlBus[\valence],
		\arousalBus, ~ctrlBus[\arousal],
		\betaBus,    ~ctrlBus[\beta]
	]);

	// =========================================================================
	// 3. RICEZIONE OSC DA PYTHON EEG (main_realtime.py -> porta 57120)
	// =========================================================================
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

	OSCdef(\eeg_label, { |msg|
		~eeg[\label] = msg[1].asString;
	}, '/eeg/label', recvPort: 57120);

	// =========================================================================
	// 4. RICEZIONE MIDI DAL CODICE PYTHON MMT (Accordi, Melodie, Sub, Percussioni)
	// =========================================================================
	MIDIClient.init;
	MIDIIn.connectAll;

	// Tabelle voci polifoniche con limite massimo per canale (evita sovraccarico CPU/clipping su MIDI densi)
	~voices = Array.fill(16, { IdentityDictionary.new });
	~voiceOrder = Array.fill(16, { List.new });
	~voiceLimits = IdentityDictionary[0 -> 2, 1 -> 8, 2 -> 6];
	~lastPercTime = 0.0;

	~registerVoice = { |chan, num, synth|
		var limit = ~voiceLimits[chan] ? 6;
		var order = ~voiceOrder[chan];
		order.remove(num);
		order.add(num);
		~voices[chan][num] = synth;
		while { order.size > limit } {
			var oldest = order.removeAt(0);
			if (~voices[chan][oldest].notNil) {
				~voices[chan][oldest].set(\gate, 0);
				~voices[chan][oldest] = nil;
			};
		};
	};

	// Helper: ferma il sequencer di test appena arriva una nota MIDI per evitare sovrapposizioni
	~stopTestLoop = {
		if (~testLoop.notNil) {
			~testLoop.stop;
			~testLoop = nil;
			if (~testSub.notNil) { ~testSub.set(\gate, 0); ~testSub = nil; };
			if (~testPad.notNil) { ~testPad.do(_.set(\gate, 0)); ~testPad = nil; };
			"[NeuroSoundscape SC] MIDI rilevato: loop interno fermato, controllo passato al MIDI live!".postln;
		};
	};

	MIDIdef.noteOn(\mmtNoteOn, { |vel, num, chan, src|
		var amp = (vel / 127.0).linlin(0, 1, 0.08, 0.55);
		var synth;
		if (~testLoop.notNil) { ~stopTestLoop.value; };

		// Se esisteva già una nota uguale attiva su quel canale, chiudila
		if(~voices[chan][num].notNil) {
			~voices[chan][num].set(\gate, 0);
		};

		case
		// Canale 0 (o note gravi < 45): Sub Bass
		{ chan == 0 or: { (chan != 9) and: { num < 45 } } } {
			synth = Synth(\neuroSub, [
				\out, ~fxBus, \freq, num.midicps, \amp, amp,
				\arousalBus, ~ctrlBus[\arousal],
				\thetaBus,   ~ctrlBus[\theta],
				\valenceBus, ~ctrlBus[\valence]
			]);
			~registerVoice.value(0, num, synth);
		}
		// Canale 1: Pad Accordi
		{ chan == 1 } {
			synth = Synth(\neuroPad, [
				\out, ~fxBus, \freq, num.midicps, \amp, amp * 0.75,
				\arousalBus, ~ctrlBus[\arousal],
				\valenceBus, ~ctrlBus[\valence],
				\focusBus,   ~ctrlBus[\focus],
				\tbrBus,     ~ctrlBus[\tbr],
				\faaBus,     ~ctrlBus[\faa],
				\alphaBus,   ~ctrlBus[\alpha],
				\gammaBus,   ~ctrlBus[\gamma]
			]);
			~registerVoice.value(1, num, synth);
		}
		// Canale 9: Percussioni cinesi e legnetti (throttle 45ms per evitare raffiche CPU)
		{ chan == 9 } {
			var now = Main.elapsedTime;
			if ((now - ~lastPercTime) >= 0.045) {
				~lastPercTime = now;
				Synth(\neuroChinesePerc, [
					\out, ~fxBus, \midiNote, num, \amp, amp * 0.85,
					\valenceBus, ~ctrlBus[\valence],
					\arousalBus, ~ctrlBus[\arousal],
					\focusBus,   ~ctrlBus[\focus]
				]);
			};
		}
		// Canale 2 (e altri canali melodici): Lead Melodia
		{
			synth = Synth(\neuroLead, [
				\out, ~fxBus, \freq, num.midicps, \amp, amp * 0.85,
				\focusBus,   ~ctrlBus[\focus],
				\valenceBus, ~ctrlBus[\valence],
				\arousalBus, ~ctrlBus[\arousal],
				\thetaBus,   ~ctrlBus[\theta],
				\betaBus,    ~ctrlBus[\beta]
			]);
			~registerVoice.value(chan, num, synth);
		};
	});

	MIDIdef.noteOff(\mmtNoteOff, { |vel, num, chan, src|
		var targetChan = if ((chan != 9) and: { num < 45 }) { 0 } { chan };
		if(~voices[targetChan][num].notNil) {
			~voices[targetChan][num].set(\gate, 0);
			~voices[targetChan][num] = nil;
			~voiceOrder[targetChan].remove(num);
		};
		if((targetChan != chan) and: { ~voices[chan][num].notNil }) {
			~voices[chan][num].set(\gate, 0);
			~voices[chan][num] = nil;
			~voiceOrder[chan].remove(num);
		};
	});

	"[NeuroSoundscape SC] 4 Strumenti + OSC (57120) + MIDI MMT pronti!".postln;

	// =========================================================================
	// 5. SEQUENCER INTERNO DI TEST (suona subito con EEG, senza bisogno del MIDI)
	// =========================================================================
	~testLoop = Routine({
		var chords = [
			[45, 57, 60, 64, 67], // Am7
			[41, 53, 57, 60, 64], // Fmaj7
			[48, 55, 60, 64, 67], // C
			[43, 55, 59, 62, 67]  // G
		];
		var melodyNotes = [69, 72, 74, 76, 79, 81];
		var step = 0;

		inf.do {
			var focus = ~eeg[\focus].clip(0, 1);
			var arousal = ~eeg[\arousal].clip(0, 1);
			var beatDur = focus.linlin(0, 1, 0.55, 0.30); // Tempo guidato da Focus
			var chord = chords[(step div: 8) % chords.size];

			// Ogni 8 step: cambia accordo sul Pad e nota sul Sub
			if (step % 8 == 0) {
				if (~testSub.notNil) { ~testSub.set(\gate, 0) };
				if (~testPad.notNil) { ~testPad.do(_.set(\gate, 0)) };

				~testSub = Synth(\neuroSub, [
					\out, ~fxBus, \freq, (chord[0] - 12).midicps, \amp, 0.45,
					\arousalBus, ~ctrlBus[\arousal],
					\thetaBus,   ~ctrlBus[\theta],
					\valenceBus, ~ctrlBus[\valence]
				]);

				~testPad = chord[1..].collect { |n|
					Synth(\neuroPad, [
						\out, ~fxBus, \freq, n.midicps, \amp, 0.25,
						\arousalBus, ~ctrlBus[\arousal],
						\valenceBus, ~ctrlBus[\valence],
						\focusBus,   ~ctrlBus[\focus],
						\tbrBus,     ~ctrlBus[\tbr],
						\faaBus,     ~ctrlBus[\faa],
						\alphaBus,   ~ctrlBus[\alpha],
						\gammaBus,   ~ctrlBus[\gamma]
					]);
				};
			};

			// Melodia sul Lead (più densa quando Arousal è alta)
			if ( (step % 2 == 0) and: { (0.35 + (arousal * 0.55)).coin } ) {
				var mNote = melodyNotes.choose;
				var lead = Synth(\neuroLead, [
					\out, ~fxBus, \freq, mNote.midicps, \amp, 0.28,
					\focusBus,   ~ctrlBus[\focus],
					\valenceBus, ~ctrlBus[\valence],
					\arousalBus, ~ctrlBus[\arousal],
					\thetaBus,   ~ctrlBus[\theta],
					\betaBus,    ~ctrlBus[\beta]
				]);
				SystemClock.sched(beatDur * 1.4, { lead.set(\gate, 0); nil });
			};

			// Percussioni cinesi / legnetti
			if (step % 4 == 0) {
				Synth(\neuroChinesePerc, [
					\out, ~fxBus, \midiNote, 36, \amp, 0.35, // Gong / Tom grave
					\valenceBus, ~ctrlBus[\valence],
					\arousalBus, ~ctrlBus[\arousal],
					\focusBus,   ~ctrlBus[\focus]
				]);
			};
			if (step % 2 == 1) {
				Synth(\neuroChinesePerc, [
					\out, ~fxBus, \midiNote, [62, 67, 72].choose, \amp, 0.22, // Legnetti
					\valenceBus, ~ctrlBus[\valence],
					\arousalBus, ~ctrlBus[\arousal],
					\focusBus,   ~ctrlBus[\focus]
				]);
			};

			step = step + 1;
			beatDur.wait;
		};
	}).play;

	"[NeuroSoundscape SC] 4 Strumenti + OSC (57120) + Loop di Test AVVIATI!".postln;
});
)