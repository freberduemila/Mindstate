// Grafici 2D: mappa del mood, spettro, log eventi, oscilloscopio.

// Piano valence (orizzontale) x arousal (verticale), con la scia degli ultimi secondi.
void mappaMood(float x, float y, float w, float h, Stato s) {
  color acc = s.colore;
  strokeWeight(1);
  stroke(acc, 25);
  for (int i = 1; i < 10; i++) {
    line(x + w * i / 10, y, x + w * i / 10, y + h);
    line(x, y + h * i / 10, x + w, y + h * i / 10);
  }
  stroke(acc, 90);
  line(x + w / 2, y, x + w / 2, y + h);   // assi
  line(x, y + h / 2, x + w, y + h / 2);

  // nomi dei quattro quadranti (gli stessi usati in Stato per decidere il mood)
  textSize(11);
  fill(acc, 120);
  textAlign(RIGHT, TOP);    text("EUPHORIC", x + w - 6, y + 6);
  textAlign(LEFT, TOP);     text("DISTRESSED", x + 6, y + 6);
  textAlign(LEFT, BOTTOM);  text("MELANCHOLIC", x + 6, y + h - 6);
  textAlign(RIGHT, BOTTOM); text("SERENE", x + w - 6, y + h - 6);

  fill(acc, 200);
  textAlign(LEFT, BOTTOM);
  text("VALENCE ->", x + w / 2 + 6, y + h / 2 - 3);
  pushMatrix();
  translate(x + w / 2 - 4, y + h / 2 - 6);
  rotate(-HALF_PI);
  text("AROUSAL ->", 0, 0);
  popMatrix();

  // scia: i punti vecchi sono piu' trasparenti
  noFill();
  for (int i = 1; i < s.scia.size(); i++) {
    PVector a = s.scia.get(i - 1), b = s.scia.get(i);
    stroke(acc, map(i, 0, s.scia.size(), 0, 220));
    line(x + a.x * w, y + (1 - a.y) * h, x + b.x * w, y + (1 - b.y) * h);
  }

  // punto attuale con mirino
  float px = x + s.valence * w, py = y + (1 - s.arousal) * h;
  stroke(255, 110);
  line(px, y, px, y + h);
  line(x, py, x + w, py);
  noStroke();
  fill(255);
  float d = 8 + 3 * sin(frameCount * 0.2);
  rect(px - d / 2, py - d / 2, d, d);
}

// Bande come VU-meter a segmenti + indici a destra.
void spettro(float x, float y, float w, float h, Stato s) {
  color acc = s.colore;
  String[] sigle = {"DELTA", "THETA", "ALPHA", "BETA", "GAMMA"};
  int segmenti = 16;
  float colW = 54, gap = 14, baseY = y + h - 40, altSeg = (h - 70) / segmenti;

  for (int b = 0; b < 5; b++) {
    float bx = x + 18 + b * (colW + gap);
    int accesi = round(constrain(s.bande[b], 0, 1) * segmenti);
    for (int k = 0; k < segmenti; k++) {
      float sy = baseY - (k + 1) * altSeg;
      // come un mixer: colore del mood in basso, giallo a meta', rosso in cima
      color c = k > segmenti * 0.8 ? color(255, 40, 60) : (k > segmenti * 0.55 ? color(255, 220, 80) : acc);
      noStroke();
      fill(c, k < accesi ? 230 : 25);
      rect(bx, sy + 1, colW, altSeg - 2);
    }
    fill(acc);
    textSize(12);
    textAlign(CENTER, TOP);
    text(sigle[b], bx + colW / 2, baseY + 6);
    text(nf(s.bande[b], 1, 2), bx + colW / 2, baseY + 20);
  }

  // colonna destra
  float rx = x + 390, rw = w - 410;
  fill(acc);
  textSize(12);
  textAlign(LEFT, TOP);
  text("FAA  FRONTAL ALPHA ASYMMETRY", rx, y + 14);
  stroke(acc, 120);
  line(rx, y + 50, rx + rw, y + 50);
  for (int i = 0; i <= 10; i++) {
    float tx = rx + rw * i / 10;
    line(tx, y + 45, tx, y + 55);
  }
  float ago = rx + map(constrain(s.faa, -1, 1), -1, 1, 0, rw);
  stroke(255);
  strokeWeight(3);
  line(ago, y + 38, ago, y + 62);
  strokeWeight(1);
  fill(acc, 160);
  textSize(11);
  textAlign(LEFT, TOP);  text("WITHDRAW", rx, y + 64);
  textAlign(RIGHT, TOP); text("APPROACH", rx + rw, y + 64);

  fill(acc);
  textSize(12);
  textAlign(LEFT, TOP);
  text("TBR  THETA/BETA   " + nf(s.tbr, 1, 2), rx, y + 96);
  barraBlocchi(rx, y + 116, rw, s.tbr, acc);
  fill(acc);
  text("FOCUS             " + nf(s.focus, 1, 2), rx, y + 146);
  barraBlocchi(rx, y + 166, rw, s.focus, acc);
  fill(acc);
  text("SIGNAL QUALITY", rx, y + 196);
  barraBlocchi(rx, y + 216, rw, s.quality, s.quality > 0.5 ? acc : color(255, 40, 60));
}

// barra fatta di 20 blocchetti, accesi in proporzione al valore (0..1)
void barraBlocchi(float x, float y, float w, float v, color c) {
  int n = 20;
  float bw = w / n;
  int accesi = round(constrain(v, 0, 1) * n);
  noStroke();
  for (int i = 0; i < n; i++) {
    fill(c, i < accesi ? 230 : 25);
    rect(x + i * bw, y, bw - 2, 12);
  }
}

// Log eventi stile terminale, con cursore che lampeggia.
void pannelloLog(float x, float y, float w, float h, Stato s) {
  textSize(12);
  textAlign(LEFT, TOP);
  int righe = (int) ((h - 10) / 16) - 1;
  int inizio = max(0, s.log.size() - righe);
  for (int i = inizio; i < s.log.size(); i++) {
    fill(s.colore, i == s.log.size() - 1 ? 255 : 130);   // l'ultima riga piu' luminosa
    text(s.log.get(i), x + 8, y + 6 + (i - inizio) * 16);
  }
  if ((millis() / 400) % 2 == 0) {
    noStroke();
    fill(s.colore);
    rect(x + 8, y + 8 + (s.log.size() - inizio) * 16, 8, 12);
  }
}

// Oscilloscopio: focus, valence, arousal negli ultimi ~13 secondi.
void oscilloscopio(float x, float y, float w, float h, Stato s) {
  String[] nomi = {"FOCUS", "VALENCE", "AROUSAL"};
  color[] colori = {color(255, 220, 80), color(0, 255, 220), color(255, 40, 200)};

  strokeWeight(1);
  stroke(s.colore, 25);
  for (int i = 1; i < 4; i++) line(x, y + h * i / 4, x + w, y + h * i / 4);
  for (int i = 1; i < 16; i++) line(x + w * i / 16, y, x + w * i / 16, y + h);

  int n = s.storico[0].length;
  for (int k = 0; k < 3; k++) {
    noFill();
    stroke(colori[k]);
    strokeWeight(1.5);
    beginShape();
    for (int i = 0; i < n; i++) {
      int idx = (s.testa + i) % n;   // dal campione piu' vecchio al piu' recente
      vertex(x + w * i / (n - 1), y + h - 4 - s.storico[k][idx] * (h - 8));
    }
    endShape();
    strokeWeight(1);
    fill(colori[k]);
    textSize(11);
    textAlign(LEFT, TOP);
    text(nomi[k] + " " + nf(s.storico[k][(s.testa - 1 + n) % n], 1, 2), x + 8 + k * 120, y + 6);
  }
}
