(
s.waitForBoot({
    // Pulisce eventuali istanze precedenti se rilanci il blocco
    if(~pad.notNil) { ~pad.free };
    if(~melody.notNil) { ~melody.stop };

    // 1. PAD CONTINUO MULTI-STRATO
    SynthDef(\eegPad, { |pos = 0.3, neg = 0.3, neu = 0.4, masterAmp = 0.35|
        var p = pos.lag(0.4);
        var n = neg.lag(0.4);
        var u = neu.lag(0.4);

        var root = 130.81; // Do3 (udibile bene anche su casse laptop)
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

    s.sync;

    // Stato globale iniziale
    ~pos = 0.3;
    ~neg = 0.3;
    ~neu = 0.4;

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

            note = scale.choose.midicps;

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

    "Listening for /eeg/state on port %".format(NetAddr.langPort).postln;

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
});
)