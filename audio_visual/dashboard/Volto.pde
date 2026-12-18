// Volto 3D wireframe.
// La mesh e' il "canonical face model" di MediaPipe (Google, licenza Apache 2.0):
// i 468 punti di un volto reale, gli stessi che MediaPipe riconosce da una webcam.
// Quando collegheremo la webcam vera, questi punti si muoveranno con il volto vero.
//
// CHI comanda l'espressione (vedi calcolaEspressione):
//   - se la webcam sta analizzando un volto -> la DETECTION (le 7 emozioni di DeepFace)
//       HAPPY -> sorriso            SAD, ANGRY, DISGUST -> bocca all'ingiu'
//       SURPRISE, FEAR -> bocca aperta e sopracciglia alzate
//       ANGRY, DISGUST -> sopracciglia aggrottate      FEAR, ANGRY -> micro-tremolio
//   - altrimenti -> l'EEG, come prima
//       VALENCE -> sorriso o bocca all'ingiu'    AROUSAL -> bocca aperta, sopracciglia, tremolio
// Sempre: FOCUS ferma l'oscillazione della testa, QUALITY = 0 (artefatto) fa il glitch.

class Volto {
  PVector[] base;     // punti originali, letti dal file
  PVector[] punti;    // punti deformati in questo frame
  int[][] lati;       // coppie di punti da unire con una linea
  PGraphics foglio;   // "foglio" 3D su cui disegna
  float scala;        // da unita' del file a pixel
  float sorriso, apertura, tremolio;   // espressione attuale (la legge anche l'HUD)
  float alza, aggrotta;                // sopracciglia: alzate / aggrottate
  String fonte = "EEG";                // chi comanda l'espressione: "CAM" o "EEG"
  float minX, maxX, minY, maxY;        // ingombro della mesh (serve alla webcam per appoggiarla sul volto)

  // numeri ufficiali dei punti MediaPipe
  final int BOCCA_SX = 61, BOCCA_DX = 291, LABBRO_SU = 13, LABBRO_GIU = 14;
  final int SOPRACCIGLIO_SX = 105, SOPRACCIGLIO_DX = 334;
  // naso, angoli degli occhi, bocca, mento, fronte: disegnati come marcatori
  final int[] PUNTI_CHIAVE = {1, 33, 133, 362, 263, 61, 291, 13, 14, 152, 10};

  Volto(String file, int w, int h) {
    foglio = createGraphics(w, h, P3D);
    carica(file);
    scala = h / 24.0;   // il volto e' alto circa 17.7 unita': lascio un margine
  }

  // legge il file .obj: righe "v x y z" (punti) e "f a b c" (triangoli)
  void carica(String file) {
    ArrayList<PVector> vs = new ArrayList<PVector>();
    ArrayList<int[]> ls = new ArrayList<int[]>();
    HashSet<Long> giaVisti = new HashSet<Long>();

    for (String riga : loadStrings(file)) {
      String[] t = splitTokens(riga);
      if (t.length == 0) continue;
      if (t[0].equals("v")) {
        // nel file la y va verso l'alto, in Processing verso il basso: la giro
        vs.add(new PVector(float(t[1]), -float(t[2]), float(t[3])));
      } else if (t[0].equals("f")) {
        // "f 174/43 156/119 134/220": tengo il numero prima della barra (che parte da 1)
        int[] id = new int[t.length - 1];
        for (int i = 1; i < t.length; i++) id[i - 1] = int(split(t[i], '/')[0]) - 1;
        // ogni triangolo ha 3 lati; tengo ogni lato una volta sola
        for (int i = 0; i < id.length; i++) {
          int a = min(id[i], id[(i + 1) % id.length]);
          int b = max(id[i], id[(i + 1) % id.length]);
          if (giaVisti.add((long) a * 100000 + b)) ls.add(new int[] {a, b});
        }
      }
    }
    base = vs.toArray(new PVector[0]);
    lati = ls.toArray(new int[0][]);

    // sposto la mesh in modo che il suo centro sia l'origine: cosi' ruota su se stessa
    PVector centro = new PVector();
    for (PVector p : base) centro.add(p);
    centro.div(base.length);
    for (PVector p : base) p.sub(centro);

    // ingombro: il rettangolo che contiene tutta la mesh
    minX = maxX = base[0].x;
    minY = maxY = base[0].y;
    for (PVector p : base) {
      minX = min(minX, p.x); maxX = max(maxX, p.x);
      minY = min(minY, p.y); maxY = max(maxY, p.y);
    }

    punti = new PVector[base.length];
    for (int i = 0; i < base.length; i++) punti[i] = base[i].copy();
  }

  // calcola la posizione di ogni punto in base ai dati
  void deforma(Stato s) {
    calcolaEspressione(s);

    PVector bsx = base[BOCCA_SX], bdx = base[BOCCA_DX], lsu = base[LABBRO_SU];
    PVector ssx = base[SOPRACCIGLIO_SX], sdx = base[SOPRACCIGLIO_DX];
    boolean glitch = s.quality < 0.5;
    float glitchY = random(-9, 9), glitchDx = random(-2.5, 2.5);
    float t = frameCount * 0.04;

    for (int i = 0; i < base.length; i++) {
      PVector p = base[i];
      float x = p.x, y = p.y, z = p.z;

      // angoli della bocca: su e in fuori se valence alta, giu' se bassa
      float wsx = campana(p, bsx, 1.4), wdx = campana(p, bdx, 1.4);
      y -= sorriso * 0.9 * (wsx + wdx);
      x += sorriso * 0.3 * (wdx - wsx);

      // mascella: cio' che sta sotto il labbro superiore scende (bocca che si apre)
      float sotto = constrain((p.y - lsu.y) / 1.2, 0, 1);
      y += apertura * 0.9 * sotto * exp(-p.x * p.x / 18.0);

      // sopracciglia: si alzano (sorpresa, paura, arousal) o scendono e si avvicinano (rabbia)
      float wBrow = campana(p, ssx, 1.6) + campana(p, sdx, 1.6);
      y -= alza * 0.7 * wBrow;
      y += aggrotta * 0.6 * wBrow;
      x -= Math.signum(p.x) * aggrotta * 0.35 * wBrow;

      // micro-tremolio: ogni punto si sposta un poco, in modo morbido (noise)
      x += (noise(i * 0.1, t) - 0.5) * tremolio * 4;
      y += (noise(i * 0.1 + 50, t) - 0.5) * tremolio * 4;

      // glitch: una fetta orizzontale del volto scivola di lato
      if (glitch && abs(y - glitchY) < 1.0) x += glitchDx;

      punti[i].set(x, y, z);
    }
  }

  // Decide l'espressione. Calcola un "obiettivo" e ci si avvicina un po' a ogni frame (lerp):
  // cosi' quando arriva una nuova analisi, o si passa da webcam a EEG, il volto cambia morbido.
  void calcolaEspressione(Stato s) {
    float tSorriso, tApertura, tAlza, tAggrotta, tTremolio;
    if (cam.voltoAgganciato() && cam.detectionLive()) {
      fonte = "CAM";
      float[] e = cam.emoLiscie;   // 0 ANGRY 1 DISGUST 2 FEAR 3 HAPPY 4 SAD 5 SURPRISE 6 NEUTRAL
      tSorriso  = constrain(e[3] - 0.8 * e[4] - 0.4 * e[0] - 0.6 * e[1] - 0.3 * e[2], -1, 1);
      tApertura = constrain(e[5] + 0.6 * e[2] + 0.2 * e[3], 0, 1);
      tAlza     = constrain(e[5] + 0.7 * e[2] + 0.3 * e[4], 0, 1);
      tAggrotta = constrain(e[0] + 0.6 * e[1], 0, 1);
      tTremolio = 0.02 + 0.25 * e[2] + 0.15 * e[0];
    } else {
      fonte = "EEG";
      tSorriso  = (s.valence - 0.5) * 2;                       // da -1 a +1
      tApertura = constrain((s.arousal - 0.35) * 1.6, 0, 1);   // da 0 a 1
      tAlza     = s.arousal;
      tAggrotta = 0;
      tTremolio = s.arousal * s.arousal * 0.18;
    }
    sorriso  = lerp(sorriso, tSorriso, 0.12);
    apertura = lerp(apertura, tApertura, 0.12);
    alza     = lerp(alza, tAlza, 0.12);
    aggrotta = lerp(aggrotta, tAggrotta, 0.12);
    tremolio = lerp(tremolio, tTremolio, 0.12);
  }

  // 1 vicino al centro, scende morbida fino a 0 allontanandosi: dice "quanto" spostare
  float campana(PVector p, PVector centro, float larghezza) {
    float dx = p.x - centro.x, dy = p.y - centro.y;
    return exp(-(dx * dx + dy * dy) / (2 * larghezza * larghezza));
  }

  PGraphics render(Stato s) {
    deforma(s);
    PGraphics g = foglio;
    g.beginDraw();
    g.background(7, 10, 16);
    g.hint(DISABLE_DEPTH_TEST);   // wireframe "trasparente": si vedono anche le linee dietro
    g.blendMode(ADD);             // le linee sovrapposte si sommano = effetto bagliore
    g.pushMatrix();
    g.translate(g.width / 2, g.height / 2, 0);
    g.rotateY(sin(frameCount * 0.008) * 0.6 * (1.15 - s.focus));  // piu' focus = piu' fermo
    g.rotateX(sin(frameCount * 0.005) * 0.08);

    // linee: piu' luminose davanti, piu' spente dietro (senso di profondita')
    g.strokeWeight(1);
    g.beginShape(LINES);
    for (int[] l : lati) {
      PVector a = punti[l[0]], b = punti[l[1]];
      g.stroke(s.colore, profondita(a));
      g.vertex(a.x * scala, a.y * scala, a.z * scala);
      g.stroke(s.colore, profondita(b));
      g.vertex(b.x * scala, b.y * scala, b.z * scala);
    }
    g.endShape();

    // scanner: i punti vicini a una riga orizzontale che scorre diventano bianchi
    float scanY = ((frameCount * (0.06 + s.focus * 0.12)) % 22) - 11;
    g.strokeWeight(3);
    g.beginShape(POINTS);
    for (PVector p : punti) {
      float d = abs(p.y - scanY);
      if (d < 0.6) {
        g.stroke(255, 255 * (1 - d / 0.6));
        g.vertex(p.x * scala, p.y * scala, p.z * scala);
      }
    }
    g.endShape();

    // marcatori sui punti chiave
    g.strokeWeight(5);
    g.stroke(255, 230, 120);
    for (int k : PUNTI_CHIAVE) {
      PVector p = punti[k];
      g.point(p.x * scala, p.y * scala, p.z * scala);
    }

    g.popMatrix();
    g.blendMode(BLEND);
    g.endDraw();
    return g;
  }

  float profondita(PVector p) {
    return constrain(map(p.z, -5, 5, 25, 255), 25, 255);
  }

  // Testi sopra al volto (disegnati sulla finestra principale).
  // Tutto quello che e' scritto qui viene dai dati veri, aggiornati a ogni frame.
  void disegnaHUD(float x, float y, float w, float h, Stato s) {
    color acc = s.colore;
    color giallo = color(255, 230, 120);
    boolean daCam = fonte.equals("CAM");
    angoli(x + 20, y + 50, w - 40, h - 110, 24, acc);

    // --- in alto: cosa sto mostrando e chi comanda l'espressione ---
    textSize(12);
    fill(acc, 200);
    textAlign(LEFT, TOP);
    text("MESH   " + base.length + " VTX / " + lati.length + " EDGES", x + 14, y + 10);
    text("SRC    " + (daCam ? "CAM // DEEPFACE EMOTION" : "EEG // VALENCE x AROUSAL"), x + 14, y + 26);
    textAlign(RIGHT, TOP);
    text("EXPR.SMILE    " + nfs(sorriso, 1, 2), x + w - 14, y + 10);
    text("JAW.OPEN       " + nf(apertura, 1, 2), x + w - 14, y + 26);
    text("BROW.RAISE     " + nf(alza, 1, 2), x + w - 14, y + 42);
    text("BROW.FURROW    " + nf(aggrotta, 1, 2), x + w - 14, y + 58);
    text("MICRO.TREMOR   " + nf(tremolio, 1, 2), x + w - 14, y + 74);

    // --- in basso a sinistra: le 7 emozioni dell'ultima analisi (scivolano verso il valore nuovo) ---
    float bx = x + 14, by = y + h - 250;
    riquadroHUD(bx - 6, by - 6, 262, 168, acc);
    textSize(11);
    textAlign(LEFT, TOP);
    fill(giallo);
    text("EMOTION.VEC // DEEPFACE", bx, by);
    int dom = cam.dominante();
    for (int i = 0; i < 7; i++) {
      float v = cam.emoLiscie[i];
      float ry = by + 20 + i * 19;
      boolean principale = i == dom && cam.detectionLive();
      color c = principale ? color(255) : acc;
      fill(c, principale ? 255 : 170);
      textAlign(LEFT, TOP);
      text((principale ? ">" : " ") + EMOZIONI[i], bx, ry);
      barraSottile(bx + 82, ry + 3, 120, v, c);
      textAlign(RIGHT, TOP);
      text(nf(v * 100, 0, 0) + "%", bx + 250, ry);
    }

    // --- in basso a destra: stato della detection ---
    float dx = x + w - 264;
    riquadroHUD(dx - 6, by - 6, 262, 168, acc);
    textAlign(LEFT, TOP);
    fill(giallo);
    text("FACE.TRACK // OPENCV", dx, by);
    boolean agg = cam.voltoAgganciato();
    String statoVolto = agg ? "LOCKED" : (cam.videoLive() ? "SEARCHING..." : "NO VIDEO");
    int[] m = cam.media;
    String barra = "[";
    for (int i = 0; i < m[1]; i++) barra += i < m[0] ? "#" : ".";
    barra += "]";
    fill(acc, 220);
    text("FACE       " + statoVolto, dx, by + 20);
    text("CONFIDENCE " + (agg && cam.confidenza() > 0 ? nf(cam.confidenza() * 100, 0, 0) + "%" : "--"), dx, by + 39);
    text("SCANS      #" + cam.analisi, dx, by + 58);
    text("LAST SCAN  " + (cam.analisi > 0 ? nf(cam.secondiDaAnalisi(), 1, 1) + " s ago" : "--"), dx, by + 77);
    text("WINDOW     " + barra + " " + m[0] + "/" + m[1], dx, by + 96);
    text("WITH FACE  " + m[2] + "/" + m[1], dx, by + 115);
    text("DECIDED    " + cam.mood + (cam.mood.equals("--") ? "" : "  " + nf(cam.secondiDaMood(), 0, 0) + "s ago"), dx, by + 134);

    // --- il mood, grande, in basso: quello della webcam se c'e', altrimenti quello EEG ---
    boolean moodCam = daCam && !cam.mood.equals("--");
    textAlign(LEFT, BOTTOM);
    textSize(12);
    fill(acc, 160);
    text(moodCam ? "FACE MOOD // AVERAGE OF " + m[1] + " SCANS" : "EEG MOOD // VALENCE x AROUSAL", x + 14, y + h - 50);
    textSize(34);
    fill(acc);
    text(">> " + (moodCam ? cam.mood : s.mood), x + 14, y + h - 10);
  }
}
