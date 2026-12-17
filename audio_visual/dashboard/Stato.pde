// Lo "stato" della dashboard. A ogni frame:
//   1. legge la rubrica OSC e fa avvicinare piano i valori (animazioni fluide)
//   2. decide il mood (quadranti valence/arousal)
//   3. scrive nel log gli eventi (cambio di mood, artefatti)
//   4. salva lo storico per la scia del mood e per l'oscilloscopio

class Stato {
  float focus = 0.5, valence = 0.5, arousal = 0.5;
  float quality = 1, faa = 0, tbr = 0.5;
  float[] bande = new float[5];
  String[] nomiBande = {"delta", "theta", "alpha", "beta", "gamma"};

  color colore;                    // colore del mood: ciano (calmo) -> magenta (agitato)
  String mood = "NEUTRAL";
  String candidato = "NEUTRAL";    // mood nuovo, in attesa di conferma
  int frameCandidato = 0;
  boolean artefattoPrima = false;

  ArrayList<String> log = new ArrayList<String>();
  ArrayList<PVector> scia = new ArrayList<PVector>();   // ultimi (valence, arousal)
  float[][] storico = new float[3][400];                // focus, valence, arousal
  int testa = 0;                                        // dove scrivere il prossimo campione

  void aggiorna() {
    // 1. ogni frame il valore locale fa un pezzo di strada verso quello vero
    focus   = lerp(focus,   leggi("/eeg/states/focus", 0.5), 0.08);
    valence = lerp(valence, leggi("/eeg/states/valence", 0.5), 0.08);
    arousal = lerp(arousal, leggi("/eeg/states/arousal", 0.5), 0.08);
    faa     = lerp(faa,     leggi("/eeg/indices/faa", 0), 0.15);
    tbr     = lerp(tbr,     leggi("/eeg/indices/tbr", 0.5), 0.15);
    quality = leggi("/eeg/status/quality", 1);
    for (int i = 0; i < 5; i++) {
      bande[i] = lerp(bande[i], leggi("/eeg/bands/" + nomiBande[i], 0), 0.2);
    }

    colore = lerpColor(color(0, 255, 220), color(255, 40, 200), arousal);

    // 2. mood dai quadranti; cambia solo se il nuovo dura almeno 1 secondo (60 frame),
    //    cosi' non "sfarfalla" quando un valore sta proprio sul confine
    String m = "NEUTRAL";
    if (valence > 0.58) m = arousal > 0.5 ? "EUPHORIC" : "SERENE";
    if (valence < 0.42) m = arousal > 0.5 ? "DISTRESSED" : "MELANCHOLIC";
    if (!m.equals(candidato)) {
      candidato = m;
      frameCandidato = 0;
    }
    frameCandidato++;
    if (frameCandidato == 60 && !candidato.equals(mood)) {
      aggiungiLog("MOOD SHIFT  " + mood + " -> " + candidato);
      mood = candidato;
    }

    // 3. eventi del segnale (quality = 0 vuol dire palpebra / artefatto)
    boolean artefatto = quality < 0.5;
    if (artefatto && !artefattoPrima) aggiungiLog("ARTIFACT DETECTED // SAMPLE-AND-HOLD");
    if (!artefatto && artefattoPrima) aggiungiLog("SIGNAL RESTORED");
    artefattoPrima = artefatto;

    // 4. storico
    if (frameCount % 5 == 0) {
      scia.add(new PVector(valence, arousal));
      if (scia.size() > 160) scia.remove(0);
    }
    if (frameCount % 2 == 0) {
      storico[0][testa] = focus;
      storico[1][testa] = valence;
      storico[2][testa] = arousal;
      testa = (testa + 1) % storico[0].length;   // buffer circolare, come quello del motore
    }
  }

  void aggiungiLog(String s) {
    log.add(orario() + "  > " + s);
    if (log.size() > 40) log.remove(0);
  }

  String orario() {
    return nf(hour(), 2) + ":" + nf(minute(), 2) + ":" + nf(second(), 2);
  }

  String timestamp() {
    return year() + "." + nf(month(), 2) + "." + nf(day(), 2) + "  " + orario();
  }
}

// legge l'ultimo valore arrivato per un indirizzo; se non e' mai arrivato, usa la riserva
float leggi(String indirizzo, float riserva) {
  Float v = valori.get(indirizzo);
  return v == null ? riserva : v;
}
