// Cervello 3D a griglia che ruota. Ogni punto della superficie prende colore dagli
// elettrodi vicini (sistema 10-20: Fp1 Fp2 F3 F4 C3 C4 O1 O2, gli 8 del montaggio 8ch).
//
// ATTENZIONE: oggi il motore spedisce valori GLOBALI (una sola "alpha" per tutta la testa),
// non uno per elettrodo. Quindi l'attivita' di ogni area qui e' una STIMA coerente:
//   frontale   (Fp1 Fp2 F3 F4) <- beta + theta + focus, sbilanciata sx/dx dalla FAA
//   centrale   (C3 C4)         <- beta   (attivita' motoria e attenzione)
//   occipitale (O1 O2)         <- alpha  (l'alpha e' piu' forte dietro, a riposo)
// Per aree VERE il motore dovra' spedire la potenza di ogni singolo canale.

class Cervello {
  final int U = 56, V = 30;                          // risoluzione della griglia, per emisfero
  PVector[][][] p = new PVector[2][V + 1][U + 1];    // [emisfero][riga][colonna]
  float[][][][] pesi = new float[2][V + 1][U + 1][]; // quanto ogni elettrodo influenza ogni punto
  float[] attivita = new float[8];
  PGraphics foglio;
  float raggio;

  String[] nomi = {"Fp1", "Fp2", "F3", "F4", "C3", "C4", "O1", "O2"};
  // posizioni approssimative sulla testa: x = destra, y = su, z = avanti (naso)
  PVector[] elettrodi = {
    new PVector(-0.31, 0.10, 0.95), new PVector(0.31, 0.10, 0.95),
    new PVector(-0.55, 0.55, 0.62), new PVector(0.55, 0.55, 0.62),
    new PVector(-0.72, 0.69, 0.00), new PVector(0.72, 0.69, 0.00),
    new PVector(-0.31, 0.10, -0.95), new PVector(0.31, 0.10, -0.95)
  };

  Cervello(int w, int h) {
    foglio = createGraphics(w, h, P3D);
    raggio = h * 0.42;
    costruisci();
  }

  // crea la forma una volta sola: due mezze sfere deformate
  void costruisci() {
    for (int e = 0; e < 2; e++) {
      float lato = (e == 0) ? -1 : 1;                // 0 = emisfero sinistro, 1 = destro
      for (int r = 0; r <= V; r++) {
        float phi = map(r, 0, V, -0.95, HALF_PI);    // da sotto a sopra
        for (int c = 0; c <= U; c++) {
          float lam = map(c, 0, U, 0, PI);           // da davanti a dietro, girando sul lato
          float x = lato * sin(lam) * cos(phi);
          float y = sin(phi);
          float z = cos(lam) * cos(phi);

          // forma da cervello: lungo avanti-dietro, stretto, appiattito sotto
          x *= 0.62;
          y *= (y < 0) ? 0.55 : 0.78;

          // lobo temporale: rigonfiamento in basso sui lati
          float temporale = exp(-sq(lam - 1.25) / 0.12 - sq(phi + 0.35) / 0.06);
          x *= 1 + 0.18 * temporale;
          y -= 0.08 * temporale;

          // circonvoluzioni: creste ottenute dal rumore di Perlin
          float n = noise(x * 3.5 + 10, y * 3.5, z * 3.5);
          float cresta = 1 - abs(n * 2 - 1);
          float k = 1 + 0.07 * (cresta - 0.5);
          x *= k;
          y *= k;
          z *= k;

          x += lato * 0.035;                          // fessura tra i due emisferi
          p[e][r][c] = new PVector(x, y, z);

          // pesi: piu' un elettrodo e' vicino, piu' conta per questo punto
          PVector dir = new PVector(x, y, z);
          dir.normalize();
          float[] w8 = new float[8];
          float somma = 0;
          for (int j = 0; j < 8; j++) {
            PVector el = elettrodi[j].copy();
            el.normalize();
            float d = PVector.dist(dir, el);
            w8[j] = exp(-d * d / (2 * 0.38 * 0.38));
            somma += w8[j];
          }
          // +0.25: le zone lontane da tutti gli elettrodi restano piu' spente
          for (int j = 0; j < 8; j++) w8[j] /= (somma + 0.25);
          pesi[e][r][c] = w8;
        }
      }
    }
  }

  // stima l'attivita' di ogni elettrodo dai valori globali (vedi nota in cima)
  void calcolaAttivita(Stato s) {
    float frontale   = constrain(0.45 * s.bande[3] + 0.25 * s.bande[1] + 0.4 * s.focus, 0, 1);
    float asimmetria = constrain(s.faa, -1, 1) * 0.5;   // FAA > 0: sinistra piu' attiva
    float centrale   = s.bande[3];
    float occipitale = s.bande[2];
    float[] obiettivo = {
      frontale * (1 + asimmetria), frontale * (1 - asimmetria),
      frontale * (1 + asimmetria), frontale * (1 - asimmetria),
      centrale, centrale,
      occipitale, occipitale
    };
    for (int j = 0; j < 8; j++) attivita[j] = lerp(attivita[j], constrain(obiettivo[j], 0, 1), 0.1);
  }

  PGraphics render(Stato s) {
    calcolaAttivita(s);
    PGraphics g = foglio;
    g.beginDraw();
    g.background(7, 10, 16);
    g.textFont(fontUI);
    g.hint(DISABLE_DEPTH_TEST);
    g.blendMode(ADD);
    g.pushMatrix();
    g.translate(g.width * 0.5, g.height * 0.5, 0);
    g.rotateX(-0.45);                   // lo guardo un po' dall'alto
    g.rotateY(frameCount * 0.006);      // gira su se stesso
    g.noFill();
    g.strokeWeight(1);
    float pulsa = 0.85 + 0.15 * sin(frameCount * 0.12);   // le aree accese "respirano"

    for (int e = 0; e < 2; e++) {
      for (int r = 0; r <= V; r++) {                // linee lungo le righe
        g.beginShape();
        for (int c = 0; c <= U; c++) vertice(g, e, r, c, s, pulsa);
        g.endShape();
      }
      for (int c = 0; c <= U; c += 2) {             // linee lungo le colonne (una su due)
        g.beginShape();
        for (int r = 0; r <= V; r++) vertice(g, e, r, c, s, pulsa);
        g.endShape();
      }
    }

    // dove finiscono gli elettrodi sullo schermo, per scriverci accanto il nome
    float[] lx = new float[8], ly = new float[8], lz = new float[8];
    for (int j = 0; j < 8; j++) {
      PVector q = elettrodi[j];
      float x = q.x * 0.62 * 1.1 * raggio, y = -q.y * 0.78 * 1.1 * raggio, z = q.z * 1.1 * raggio;
      lx[j] = g.screenX(x, y, z);
      ly[j] = g.screenY(x, y, z);
      lz[j] = g.modelZ(x, y, z);   // positivo = verso di noi
    }
    g.popMatrix();

    g.blendMode(BLEND);
    g.textSize(11 * S);          // il foglio e' alla risoluzione vera: scalo il testo
    g.textAlign(LEFT, CENTER);
    g.noStroke();
    for (int j = 0; j < 8; j++) {
      boolean davanti = lz[j] > -raggio * 0.2;
      g.fill(255, davanti ? 230 : 60);
      g.rect(lx[j] - 3 * S, ly[j] - 3 * S, 6 * S, 6 * S);
      g.text(nomi[j] + " " + nf(attivita[j], 1, 2), lx[j] + 7 * S, ly[j]);
    }
    g.endDraw();
    return g;
  }

  // un vertice della griglia, colorato secondo l'attivita' stimata in quel punto
  void vertice(PGraphics g, int e, int r, int c, Stato s, float pulsa) {
    float[] w = pesi[e][r][c];
    float v = 0;
    for (int j = 0; j < 8; j++) v += w[j] * attivita[j];
    v = constrain(map(v, 0.1, 0.7, 0, 1), 0, 1);       // aumento il contrasto
    // spento = blu scuro, medio = colore del mood, acceso = quasi bianco
    color col = v < 0.5 ? lerpColor(color(20, 50, 70), s.colore, v * 2)
                        : lerpColor(s.colore, color(255, 250, 220), (v - 0.5) * 2);
    g.stroke(col, 70 + 185 * v * pulsa);
    PVector q = p[e][r][c];
    g.vertex(q.x * raggio, -q.y * raggio, q.z * raggio);   // y girata: in Processing va giu'
  }

  // legenda in basso nella finestra
  void disegnaLegenda(float x, float y, float w, float h, Stato s) {
    textSize(11);
    textAlign(LEFT, BOTTOM);
    fill(s.colore, 170);
    text("FRONTAL   <- BETA + THETA + FOCUS  (L/R SPLIT BY FAA)", x + 10, y + h - 36);
    text("CENTRAL   <- BETA      OCCIPITAL <- ALPHA", x + 10, y + h - 22);
    text("[EST.] AREAS ESTIMATED FROM GLOBAL BAND POWER", x + 10, y + h - 8);
  }
}
