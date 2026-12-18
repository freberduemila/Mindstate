// Cornici delle finestre, intestazione ed effetti "monitor CRT".

// area interna di una finestra (sotto la barra del titolo)
float ix(float[] r) { return r[0] + 4; }
float iy(float[] r) { return r[1] + 24; }
float iw(float[] r) { return r[2] - 8; }
float ih(float[] r) { return r[3] - 28; }

// una finestra stile sistema operativo anni 90, ma scura
void finestra(String titolo, float[] r) {
  float x = r[0], y = r[1], w = r[2], h = r[3];
  color acc = stato.colore;

  noStroke();
  fill(0, 150);
  rect(x + 6, y + 6, w, h);            // ombra netta, tipica delle UI anni 90

  fill(7, 10, 16);
  stroke(acc, 150);
  strokeWeight(1);
  rect(x, y, w, h);                    // corpo
  stroke(acc, 50);
  noFill();
  rect(x + 2, y + 2, w - 4, h - 4);    // doppio bordo

  noStroke();
  fill(acc);
  rect(x + 3, y + 3, w - 6, 17);       // barra del titolo

  textSize(13);
  float tw = textWidth(titolo);
  stroke(0, 90);                       // righine nella barra (stile Mac classico)
  for (float yy = y + 6; yy < y + 19; yy += 3) line(x + tw + 20, yy, x + w - 62, yy);

  fill(0);
  textAlign(LEFT, CENTER);
  text(titolo, x + 9, y + 10);

  // pulsanti finti  _  ^  x
  String[] simboli = {"_", "^", "x"};
  for (int i = 0; i < 3; i++) {
    float bx = x + w - 54 + i * 17;
    noStroke();
    fill(0);
    rect(bx, y + 5, 13, 13);
    fill(acc);
    textAlign(CENTER, CENTER);
    text(simboli[i], bx + 6.5, y + 10);
  }
}

// barra in alto: titolo, timestamp VHS, stato del collegamento
void intestazione() {
  color acc = stato.colore;
  noStroke();
  fill(7, 10, 16);
  rect(0, 0, DW, 40);
  stroke(acc, 120);
  line(0, 40, DW, 40);

  textAlign(LEFT, CENTER);
  textSize(22);
  fill(acc);
  text("MINDSTATE//NEURO_DASH", 16, 19);
  textSize(12);
  fill(acc, 150);
  text("v0.98  BUILD 1999.12.31", 300, 21);

  // timestamp da videocassetta, con pallino REC che lampeggia
  boolean lampo = (millis() / 500) % 2 == 0;
  noStroke();
  fill(255, 40, 60, lampo ? 255 : 50);
  ellipse(DW / 2 - 150, 20, 10, 10);
  fill(235);
  textSize(16);
  textAlign(CENTER, CENTER);
  text("REC  " + stato.timestamp(), DW / 2, 19);

  // a destra: collegamento, qualita', fps
  boolean ok = stato.quality > 0.5;
  boolean nessunDato = valori.isEmpty();
  String linea = nessunDato ? "NO SIGNAL // PRESS D" : (ok ? "LINK:OK" : "LINK:ARTIFACT");
  if (demo) linea = "DEMO MODE";
  fill(ok && !nessunDato ? acc : color(255, 40, 60));
  textSize(13);
  textAlign(RIGHT, CENTER);
  text(linea + "   Q " + nf(stato.quality, 1, 2) + "   " + nf(frameRate, 2, 0) + " FPS", DW - 16, 20);
}

// mirino a parentesi angolari, tipo inquadratura di una telecamera
void angoli(float x, float y, float w, float h, float l, color c) {
  stroke(c);
  strokeWeight(2);
  noFill();
  line(x, y, x + l, y);              line(x, y, x, y + l);
  line(x + w, y, x + w - l, y);      line(x + w, y, x + w, y + l);
  line(x, y + h, x + l, y + h);      line(x, y + h, x, y + h - l);
  line(x + w, y + h, x + w - l, y + h); line(x + w, y + h, x + w, y + h - l);
  strokeWeight(1);
}

// sfondo: griglia di puntini (disegnata una volta, poi solo incollata)
PGraphics creaSfondo() {
  PGraphics g = createGraphics(width, height, P2D);
  g.beginDraw();
  g.background(3, 5, 9);
  g.stroke(40, 60, 80, 90);
  g.strokeWeight(1.5);
  for (int x = 0; x < width; x += 24) {
    for (int y = 0; y < height; y += 24) g.point(x, y);
  }
  g.endDraw();
  return g;
}

// effetto monitor CRT: righe scure ogni 3 pixel + bordi che si scuriscono
PGraphics creaEffettoCRT() {
  PGraphics g = createGraphics(width, height, P2D);
  g.beginDraw();
  g.clear();                     // trasparente: si appoggia sopra a tutto
  g.stroke(0, 70);
  g.strokeWeight(1);
  for (int y = 0; y < height; y += 3) g.line(0, y, width, y);
  g.noFill();
  g.strokeWeight(4);
  for (int i = 0; i < 40; i++) {
    g.stroke(0, 140 * sq(1 - i / 40.0));
    g.rect(i * 4, i * 4, width - i * 8, height - i * 8);
  }
  g.endDraw();
  return g;
}

// durante un artefatto: fette dello schermo che scivolano di lato
void glitchSchermo() {
  for (int i = 0; i < 3; i++) {
    int gy = (int) random(height);
    int gh = (int) random(2, 14);
    int dx = (int) random(-30, 30);
    copy(0, gy, width, gh, dx, gy, width, gh);
  }
  noStroke();
  fill(255, 0, 60, 25);
  rect(0, random(height), width, random(4, 20));
}

// riquadro scuro semitrasparente: fa leggere il testo sopra la grafica
void riquadroHUD(float x, float y, float w, float h, color c) {
  fill(7, 10, 16, 200);
  stroke(c, 60);
  strokeWeight(1);
  rect(x, y, w, h);
  noStroke();
}

// barretta orizzontale sottile riempita in proporzione al valore (0..1)
void barraSottile(float x, float y, float w, float v, color c) {
  noStroke();
  fill(c, 35);
  rect(x, y, w, 8);
  fill(c, 220);
  rect(x, y, w * constrain(v, 0, 1), 8);
}
