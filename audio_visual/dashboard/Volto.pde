// Volto 3D wireframe.
// La mesh e' il "canonical face model" di MediaPipe (Google, licenza Apache 2.0):
// i 468 punti di un volto reale, gli stessi che MediaPipe riconosce da una webcam.
// Quando collegheremo la webcam vera, questi punti si muoveranno con il volto vero.
//
// Come i dati muovono il volto:
//   VALENCE -> angoli della bocca su (sorriso) o giu'
//   AROUSAL -> bocca che si apre, sopracciglia che si alzano, micro-tremolio, colore
//   FOCUS   -> piu' sei concentrato, meno la testa oscilla
//   QUALITY -> durante un artefatto una fetta del volto scivola di lato (glitch)

class Volto {
  PVector[] base;     // punti originali, letti dal file
  PVector[] punti;    // punti deformati in questo frame
  int[][] lati;       // coppie di punti da unire con una linea
  PGraphics foglio;   // "foglio" 3D su cui disegna
  float scala;        // da unita' del file a pixel
  float sorriso, apertura, tremolio;   // espressione attuale (la legge anche l'HUD)

  // numeri ufficiali dei punti MediaPipe
  final int BOCCA_SX = 61, BOCCA_DX = 291, LABBRO_SU = 13, LABBRO_GIU = 14;
  final int SOPRACCIGLIO_SX = 105, SOPRACCIGLIO_DX = 334;
  // naso, angoli degli occhi, bocca, mento, fronte: disegnati come marcatori
  final int[] PUNTI_CHIAVE = {1, 33, 133, 362, 263, 61, 291, 13, 14, 152, 10};

  Volto(String file, int w, int h) {
    foglio = createGraphics(w, h, P3D);
    carica(file);
    scala = h / 21.0;   // il volto e' alto circa 17.7 unita': lascio un margine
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

    punti = new PVector[base.length];
    for (int i = 0; i < base.length; i++) punti[i] = base[i].copy();
  }

  // calcola la posizione di ogni punto in base ai dati
  void deforma(Stato s) {
    sorriso  = (s.valence - 0.5) * 2;                        // da -1 a +1
    apertura = constrain((s.arousal - 0.35) * 1.6, 0, 1);    // da 0 a 1
    tremolio = s.arousal * s.arousal * 0.18;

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

      // sopracciglia: si alzano con l'arousal
      y -= s.arousal * 0.7 * (campana(p, ssx, 1.6) + campana(p, sdx, 1.6));

      // micro-tremolio: ogni punto si sposta un poco, in modo morbido (noise)
      x += (noise(i * 0.1, t) - 0.5) * tremolio * 4;
      y += (noise(i * 0.1 + 50, t) - 0.5) * tremolio * 4;

      // glitch: una fetta orizzontale del volto scivola di lato
      if (glitch && abs(y - glitchY) < 1.0) x += glitchDx;

      punti[i].set(x, y, z);
    }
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

  // testi sopra al volto (disegnati sulla finestra principale)
  void disegnaHUD(float x, float y, float w, float h, Stato s) {
    color acc = s.colore;
    angoli(x + 20, y + 50, w - 40, h - 110, 24, acc);

    textSize(12);
    fill(acc, 200);
    textAlign(LEFT, TOP);
    text("MESH   " + base.length + " VTX / " + lati.length + " EDGES", x + 14, y + 10);
    text("SRC    MEDIAPIPE CANONICAL", x + 14, y + 26);
    textAlign(RIGHT, TOP);
    text("EXPR.SMILE   " + nfs(sorriso, 1, 2), x + w - 14, y + 10);
    text("JAW.OPEN      " + nf(apertura, 1, 2), x + w - 14, y + 26);
    text("MICRO.TREMOR  " + nf(tremolio, 1, 2), x + w - 14, y + 42);

    // il mood, grande, in basso
    textAlign(LEFT, BOTTOM);
    textSize(34);
    fill(acc);
    text(">> " + s.mood, x + 14, y + h - 10);
  }
}
