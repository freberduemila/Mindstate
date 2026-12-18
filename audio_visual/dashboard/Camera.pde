// Dati della webcam che arrivano da Python (mood_midi/webcam_mood_local.py).
//
// La detection VERA gira in Python: OpenCV trova il volto, DeepFace stima le emozioni,
// circa una volta al secondo. Python manda qui (porta 12000):
//
//   /cam/frame     w h pixels       l'immagine in grigi, w*h byte (128x104), ~15 volte al secondo
//   /cam/face      x y w h conf     dove sta il volto, in frazioni 0..1 dell'immagine  (dopo ogni analisi)
//   /cam/noface    0                l'analisi appena fatta NON ha trovato un volto       (dopo ogni analisi)
//   /cam/emotions  7 numeri 0..1    ANGRY DISGUST FEAR HAPPY SAD SURPRISE NEUTRAL       (dopo ogni analisi)
//   /cam/window    n tot volti      a che punto e' la finestra di media (es. 3 analisi su 5, 3 con volto)
//   /cam/mood      "HAPPY"          il mood DECISO sulla media della finestra            (ogni ~5 analisi)
//
// Attenzione ai due flussi: oscEvent (che scrive qui) gira in un flusso diverso da draw (che legge).
// Per non leggere mai un dato scritto a meta', ogni dato composto viene sostituito tutto insieme
// (un oggetto o un array nuovo), mai modificato pezzo per pezzo.

final String[] EMOZIONI = {"ANGRY", "DISGUST", "FEAR", "HAPPY", "SAD", "SURPRISE", "NEUTRAL"};

// un'immagine della webcam: dimensioni + pixel, sempre insieme
class Fotogramma {
  int w, h;
  byte[] px;
  Fotogramma(int w, int h, byte[] px) {
    this.w = w;
    this.h = h;
    this.px = px;
  }
}

class Camera {
  // ---- ultimi dati ricevuti (scritti da oscEvent) ----
  volatile Fotogramma foto = null;
  volatile int fotoMs = -100000;
  volatile float[] box = null;                 // x, y, w, h, confidenza
  volatile int boxMs = -100000;
  volatile int nofaceMs = -100000;
  volatile float[] emozioni = new float[7];
  volatile int analisiMs = -100000;
  volatile int analisi = 0;                    // quante analisi sono arrivate in tutto
  volatile int[] media = {0, 5, 0};            // analisi fatte, totale finestra, analisi con volto
  volatile String mood = "--";
  volatile int moodMs = -100000;

  // ---- valori ammorbiditi (calcolati in draw, letti dalla grafica) ----
  float[] emoLiscie = new float[7];            // le emozioni scivolano verso l'ultimo valore
  float bx, by, bw, bh;                        // il riquadro del volto scivola verso l'ultima posizione
  boolean boxPronto = false;

  // ---- per scrivere gli eventi nel log una volta sola ----
  boolean videoPrima = false, agganciatoPrima = false;
  String moodScritto = "--";
  int ultimaSim = 0;

  // Chiamata da oscEvent per ogni messaggio. Restituisce true se il messaggio era della webcam.
  boolean ricevi(OscMessage m) {
    String a = m.addrPattern();
    if (!a.startsWith("/cam/")) return false;
    int ora = millis();

    if (a.equals("/cam/frame")) {
      if (m.checkTypetag("iib")) {                       // formato nuovo: larghezza, altezza, pixel
        int w = m.get(0).intValue(), h = m.get(1).intValue();
        byte[] b = m.get(2).blobValue();
        if (b != null && w > 0 && h > 0 && b.length == w * h) {
          foto = new Fotogramma(w, h, b);
          fotoMs = ora;
        }
      } else if (m.checkTypetag("b")) {                  // formato vecchio: 83x68 fisso
        byte[] b = m.get(0).blobValue();
        if (b != null && b.length == 83 * 68) {
          foto = new Fotogramma(83, 68, b);
          fotoMs = ora;
        }
      }
    } else if (a.equals("/cam/face") && m.checkTypetag("fffff")) {
      float[] b = new float[5];
      for (int i = 0; i < 5; i++) b[i] = m.get(i).floatValue();
      box = b;
      boxMs = ora;
    } else if (a.equals("/cam/noface")) {
      nofaceMs = ora;
      analisiMs = ora;
      analisi++;
    } else if (a.equals("/cam/emotions") && m.checkTypetag("fffffff")) {
      float[] e = new float[7];
      for (int i = 0; i < 7; i++) e[i] = m.get(i).floatValue();
      emozioni = e;
      analisiMs = ora;
      analisi++;
    } else if (a.equals("/cam/window") && m.checkTypetag("iii")) {
      media = new int[] {m.get(0).intValue(), m.get(1).intValue(), m.get(2).intValue()};
    } else if (a.equals("/cam/mood") && m.checkTypetag("s")) {
      mood = m.get(0).stringValue();
      moodMs = ora;
    }
    return true;
  }

  // ---- domande che la grafica fa ----
  boolean videoLive()       { return foto != null && millis() - fotoMs < 3000; }
  boolean detectionLive()   { return millis() - analisiMs < 5000; }
  // agganciato = l'ultima analisi ha trovato il volto, ed e' recente
  boolean voltoAgganciato() { return box != null && boxMs >= nofaceMs && millis() - boxMs < 5000; }
  float secondiDaAnalisi()  { return (millis() - analisiMs) / 1000.0; }
  float secondiDaMood()     { return (millis() - moodMs) / 1000.0; }
  float confidenza()        { float[] b = box; return b == null ? 0 : b[4]; }

  int dominante() {
    float[] e = emozioni;
    int best = 0;
    for (int i = 1; i < 7; i++) if (e[i] > e[best]) best = i;
    return best;
  }

  // Una volta per frame, in draw: ammorbidisce i valori e scrive gli eventi nel log.
  void aggiorna() {
    // emozioni: inseguono l'ultima analisi; se la detection si ferma, scendono a zero
    float[] e = emozioni;
    boolean fresca = detectionLive();
    for (int i = 0; i < 7; i++) emoLiscie[i] = lerp(emoLiscie[i], fresca ? e[i] : 0, 0.08);

    // riquadro: l'analisi arriva ~1 volta al secondo; facendolo scivolare il riquadro
    // segue il volto in modo fluido invece di saltare
    float[] b = box;
    if (b != null && voltoAgganciato()) {
      if (!boxPronto) {
        bx = b[0]; by = b[1]; bw = b[2]; bh = b[3];
        boxPronto = true;
      }
      bx = lerp(bx, b[0], 0.12);
      by = lerp(by, b[1], 0.12);
      bw = lerp(bw, b[2], 0.12);
      bh = lerp(bh, b[3], 0.12);
    } else {
      boxPronto = false;
    }

    // eventi nel log (qui e non in oscEvent: il log lo legge draw, deve scriverlo lo stesso flusso)
    boolean v = videoLive();
    if (v && !videoPrima) stato.aggiungiLog("CAM: VIDEO STREAM ONLINE " + foto.w + "x" + foto.h);
    if (!v && videoPrima) stato.aggiungiLog("CAM: VIDEO STREAM LOST");
    videoPrima = v;

    boolean agg = voltoAgganciato();
    if (agg && !agganciatoPrima) stato.aggiungiLog("CAM: FACE LOCKED // DEEPFACE ANALYSIS RUNNING");
    if (!agg && agganciatoPrima) stato.aggiungiLog("CAM: FACE LOST // SEARCHING");
    agganciatoPrima = agg;

    String md = mood;
    if (!md.equals(moodScritto)) {
      stato.aggiungiLog("CAM: MOOD DECIDED -> " + md);
      moodScritto = md;
    }
  }

  // Modalita' demo (tasto D): finge una detection, per lavorare alla grafica senza Python.
  // Non c'e' immagine: si vede il feed simulato, ma riquadro ed emozioni si muovono.
  void simula() {
    int ora = millis();
    if (ora - ultimaSim < 1000) return;              // una "analisi" al secondo, come Python
    ultimaSim = ora;
    float t = ora * 0.0002;
    float[] e = new float[7];
    float somma = 0;
    for (int i = 0; i < 7; i++) {
      e[i] = pow(noise(t, i * 10), 3);
      somma += e[i];
    }
    for (int i = 0; i < 7; i++) e[i] /= somma;        // come DeepFace: le 7 emozioni sommano a 1
    emozioni = e;
    box = new float[] {0.3 + 0.1 * sin(t * 20), 0.22 + 0.05 * cos(t * 17), 0.38, 0.5, 0.9};
    boxMs = ora;
    analisiMs = ora;
    analisi++;
    int n = media[0] % media[1] + 1;
    media = new int[] {n, 5, n};
    if (n == 5) {
      mood = EMOZIONI[dominante()];
      moodMs = ora;
    }
  }
}
