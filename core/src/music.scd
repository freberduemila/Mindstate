(
s.waitForBoot({
    // Pulisce eventuali istanze precedenti se rilanci il blocco
    if(~pad.notNil) { ~pad.free };
    if(~melody.notNil) { ~melody.stop };
    if(~songClock.notNil) { ~songClock.stop };

    // 1. PAD CONTINUO MULTI-STRATO
    SynthDef(\eegPad, { |pos = 0.3, neg = 0.3, neu = 0.4, masterAmp = 0.35, keyRoot = 130.81|
        var p = pos.lag(0.4);
        var n = neg.lag(0.4);
        var u = neu.lag(0.4);

        var root = keyRoot.lag(0.2); // Do3 di default (udibile bene anche su casse laptop); si sposta con la tonalita'
        var detune = n.linlin(0, 1, 0.003, 0.035);
        var sub, neuLayer, posLayer, negLayer, sig;
        var cutoff, rq, pulse, drive, wet, delMix;

        // Fondamenta: sub-basso costante
        sub = SinOsc.ar(root * 0.5) * 0.30;

        // Strato NEUTRO: quinte aperte e ottave morbide
        neuLayer = Splay.ar(
            SinOsc.ar(root * [1, 1.5, 2.0]) * 0.30
        ) * (u + 0.2);

        // Strato POSITIVO: accordo maggiore con leggero chorus stereo
        posLayer = Splay.ar(
            Saw.ar(root * [1, 1.25, 1.5, 2.0] * LFNoise1.kr(0.3!4).range(0.997, 1.003))
        ) * (p * 0.35);

        // Strato NEGATIVO: tensioni (2a minore, tritono) con pitch instabile
        negLayer = Splay.ar(
            VarSaw.ar(
                root * [0.5, 1, 1.06, 1.414] * LFNoise2.kr(2.5!4).range(1 - detune, 1 + detune),
                0, 0.3
            )
        ) * (n * 0.40);

        sig = (sub ! 2) + neuLayer + posLayer + negLayer;

        // Filtro dinamico: POS apre la luminosità, NEG stringe la risonanza
        cutoff = (p.linexp(0, 1, 450, 4800) + (n * 550)).clip(120, 8000);
        rq = n.linlin(0, 1, 0.55, 0.18);
        sig = RLPF.ar(sig, cutoff, rq);

        // Pulsazione ritmica guidata da NEG
        pulse = SinOsc.kr(n.linlin(0, 1, 0.2, 5.5)).range(1 - (n * 0.45), 1);
        sig = sig * pulse;

        // Saturazione calda guidata da NEG
        drive = n.linlin(0, 1, 1.0, 3.8);
        sig = (sig * drive).tanh / drive.sqrt;

        // Delay stereo guidato da NEU e POS
        delMix = (u * 0.5) + (p * 0.25);
        wet = CombC.ar(sig, 1.0, [0.32, 0.47], u.linlin(0, 1, 0.4, 3.5));
        sig = sig + (wet * delMix * 0.45);

        // Riverbero stereo guidato da NEU
        sig = FreeVerb2.ar(
            sig[0], sig[1],
            mix: u.linlin(0, 1, 0.2, 0.78),
            room: u.linlin(0, 1, 0.45, 0.92),
            damp: 0.4
        );

        // Limiter finale di sicurezza anti-clipping
        Out.ar(0, Limiter.ar(sig * masterAmp, 0.85));
    }).add;

    // 2. VOCE MELODICA GENERATIVA (note singole auto-terminanti)
    SynthDef(\eegVoice, { |freq = 261.63, amp = 0.12, dur = 0.8, bright = 0.5, pan = 0|
        var env = EnvGen.kr(Env.perc(0.02, dur, 1, -4), doneAction: 2);
        var sig = (SinOsc.ar(freq) * 0.6) + (Saw.ar(freq * 1.003) * 0.4 * bright);
        sig = RLPF.ar(sig, (freq * bright.linexp(0, 1, 1.5, 7.5)).clip(150, 9000), 0.4);
        sig = Pan2.ar(sig * env * amp, pan);
        Out.ar(0, sig);
    }).add;

    // 2b. SONG INSTRUMENTS (new): play the looped song that arrives over OSC.
    // One SynthDef per timbre family; the General MIDI program in the data picks which.
    SynthDef(\songKeys, { |freq = 440, amp = 0.1, dur = 0.5, pan = 0|
        var env = EnvGen.kr(Env.perc(0.005, (dur * 1.5).max(0.3), 1, -4), doneAction: 2);
        var mod = SinOsc.ar(freq * 2) * freq * 1.2 * env;      // bright attack that mellows out
        var sig = SinOsc.ar(freq + mod) * env;
        Out.ar(0, Pan2.ar(sig * amp, pan));
    }).add;

    SynthDef(\songBass, { |freq = 110, amp = 0.1, dur = 0.5, pan = 0|
        var env = EnvGen.kr(Env.linen(0.01, (dur * 0.9).max(0.05), 0.12), doneAction: 2);
        var sig = (Saw.ar(freq) * 0.6) + (SinOsc.ar(freq) * 0.6);
        sig = LPF.ar(sig, (freq * 5).clip(80, 3000)) * env;
        Out.ar(0, Pan2.ar(sig * amp, pan));
    }).add;

    SynthDef(\songPad, { |freq = 220, amp = 0.1, dur = 0.5, pan = 0|
        var env = EnvGen.kr(Env.linen(0.12, dur.max(0.1), 0.5), doneAction: 2);
        var sig = Mix(Saw.ar(freq * [0.995, 1, 1.005])) * 0.35;
        sig = LPF.ar(sig, (freq * 3).clip(300, 5000)) * env;
        Out.ar(0, Pan2.ar(sig * amp, pan));
    }).add;

    s.sync;

    // Stato globale iniziale
    ~pos = 0.3;
    ~neg = 0.3;
    ~neu = 0.4;

    // Key handling: the EEG pad and melody follow the song's key.
    // Stored as a shift of -5..+6 semitones from C so they keep their register.
    ~keyShift = 0;
    ~noteNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"];
    ~setKey = { |pc|
        pc = pc.asInteger.mod(12);
        ~keyShift = if(pc > 6) { pc - 12 } { pc };
        if(~pad.notNil) { ~pad.set(\keyRoot, 130.81 * (2 ** (~keyShift / 12))) };
        ("KEY: " ++ ~noteNames[pc]).postln;
    };

    // Song layer settings
    ~songAmp = 0.12;       // overall level of the song instrument (the EEG pad is 0.35)
    ~songClock = nil;
    ~incoming = nil;
    ~songTimbre = { |inst|
        case
        { inst.inclusivelyBetween(32, 39) or: { inst == 43 } } { \songBass }          // bass, contrabass
        { inst.inclusivelyBetween(16, 23) or: { inst.inclusivelyBetween(40, 63) }
            or: { inst.inclusivelyBetween(88, 95) } }          { \songPad }           // organ, strings, brass, pads
        { \songKeys };                                                                // everything else
    };

    // Avvio del Pad
    ~pad = Synth(\eegPad, [\pos, ~pos, \neg, ~neg, \neu, ~neu]);

    // 3. ROUTINE MELODICA REATTIVA
    ~melody = Routine({
        var note, waitTime, scale;
        loop {
            // Sceglie la scala in base allo stato dominante
            if ((~pos >= ~neg) && (~pos >= ~neu)) {
                scale = [60, 62, 64, 66, 67, 71, 72, 76]; // Do Lidio (luminoso)
            } {
                if ((~neg >= ~pos) && (~neg >= ~neu)) {
                    scale = [48, 49, 51, 54, 55, 56, 60]; // Do Frigio/Teso (scuro)
                } {
                    scale = [60, 62, 67, 72, 74, 79];     // Do Sus2 (sospeso/neutro)
                };
            };

            note = (scale.choose + ~keyShift).midicps;   // transposed to the current key

            Synth(\eegVoice, [
                \freq,   note,
                \amp,    0.11,
                \dur,    ~neu.linlin(0, 1, 0.35, 1.8),
                \bright, ~pos.clip(0.1, 1.0),
                \pan,    rrand(-0.65, 0.65)
            ]);

            // Ritmo più denso con NEG/POS, più lento e arioso con NEU
            waitTime = ~neu.linlin(0, 1, 0.38, 0.99) * [0.5, 1.0, 1.5].choose;
            waitTime.wait;
        };
    }).play;

    "Listening for /eeg/state and /song/* on port %".format(NetAddr.langPort).postln;

    // 4. LISTENER OSC
    OSCdef(\eegReceiver, { |msg|
        ~pos = msg[1].clip(0, 1);
        ~neg = msg[2].clip(0, 1);
        ~neu = msg[3].clip(0, 1);

        ~pad.set(\pos, ~pos, \neg, ~neg, \neu, ~neu);

        ("POS: % | NEG: % | NEU: %".format(
            ~pos.round(0.01), ~neg.round(0.01), ~neu.round(0.01)
        )).postln;
    }, '/eeg/state');

    // Manual key override (the song's own key arrives with /song/begin)
    OSCdef(\keyReceiver, { |msg| ~setKey.(msg[1]) }, '/eeg/key');

    // 5. SONG RECEIVER: /song/begin, /song/notes (several), /song/end
    ~startSong = { |song|
        var clock, notes;
        notes = song[\notes].asArray
            .select { |n| n[0] != 128 }                       // drums (128) are ignored
            .sort { |a, b| a[2] <= b[2] };                    // by start beat
        if(notes.isEmpty or: { song[\tempo] <= 0 }) {
            "Song has nothing to play, ignored".warn;
        } {
            if(~songClock.notNil) { ~songClock.stop };        // a new song replaces the old one
            clock = TempoClock(song[\tempo] / 60);
            ~songClock = clock;
            ~setKey.(song[\pc]);                              // EEG layers move to the song's key
            ("SONG %: % in % % | % BPM | % notes | loop % beats").format(
                song[\sid], song[\mood], ~noteNames[song[\pc]], song[\mode],
                song[\tempo].round(0.1), notes.size, song[\loop]).postln;

            Routine({
                var t;
                loop {
                    t = 0;
                    notes.do { |n|
                        var inst = n[0], pitch = n[1], start = n[2], dur = n[3], vel = n[4];
                        (start - t).max(0).wait;
                        t = start;
                        s.bind {
                            Synth(~songTimbre.(inst), [
                                \freq, pitch.midicps,
                                \amp,  (vel / 127) * ~songAmp,
                                \dur,  dur * clock.beatDur,
                                \pan,  pitch.linlin(36, 96, -0.4, 0.4)
                            ]);
                        };
                    };
                    (song[\loop] - t).max(0.25).wait;          // rest of the loop, then start again
                }
            }).play(clock);
        };
    };

    OSCdef(\songBegin, { |msg|
        // [addr, song_id, mood, key_pc, mode, tempo_bpm, loop_beats, n_notes]
        ~incoming = (sid: msg[1], mood: msg[2], pc: msg[3].asInteger, mode: msg[4],
                     tempo: msg[5], loop: msg[6], count: msg[7].asInteger, notes: List[]);
    }, '/song/begin');

    OSCdef(\songNotes, { |msg|
        // [addr, song_id, chunk, then 5 numbers per note: inst pitch start dur vel]
        if(~incoming.notNil and: { ~incoming[\sid] == msg[1] }) {
            msg.drop(3).clump(5).do { |n| ~incoming[\notes].add(n) };
        };
    }, '/song/notes');

    OSCdef(\songEnd, { |msg|
        var song = ~incoming;
        if(song.notNil and: { song[\sid] == msg[1] }) {
            ~incoming = nil;
            if(song[\notes].size == song[\count]) {
                ~startSong.(song);
            } {
                ("Song % incomplete (% of % notes), keeping the current one").format(
                    song[\sid], song[\notes].size, song[\count]).warn;
            };
        };
    }, '/song/end');
});
)