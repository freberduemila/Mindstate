// Finestra CAM: immagine vera filtrata + grafica della detection del volto.
//
// Qui non si decide niente: si DISEGNA quello che la detection di Python ha trovato
// (i dati arrivano in Camera.pde). Livelli, dal basso verso l'alto:
//   1. IMMAGINE filtrata: pixel grossi, grigi, contrasto, livelli, grana, scanline, fosfori, glitch
//   2. se il volto e' agganciato: punti della mesh appoggiati sul riquadro del volto, riga di
//      scansione, riquadro con angoli, confidenza, emozione dominante, lampo a ogni nuova analisi
//   3. se il video c'e' ma il volto no: un mirino che "cerca"
//   4. LETTURE in basso: numero di analisi, finestra di media, mood deciso

class Webcam {
  PGraphics schermo;                          // immagine finale, grande quanto la finestra
  int ultimoFrameMs = -1;                     // evita di ridisegnare i 102k pixel se il frame non è cambiato
  PGraphics rumore = createGraphics(110, 90); // per il feed simulato
  boolean mostraMesh = true;                  // tasto M: punti della mesh sul volto
  int analisiViste = 0;                       // per accorgersi che e' arrivata una nuova analisi
  int lampoMs = -100000;                      // quando e' arrivata (fa partire il lampo)
  final color GIALLO = color(255, 230, 120);
  final color FOSFORO = color(160, 255, 190);

  void disegna(float x, float y, float w, float h, Stato s, Volto v) {
    Fotogramma f = cam.foto;
    boolean live = cam.videoLive();

    // 1. immagine
    if (live) disegnaImmagine(x, y, w, h, s, f);
    else disegnaSimulato(x, y, w, h);

    // e' arrivata un'analisi nuova? -> lampo
    if (cam.analisi != analisiViste) {
      analisiViste = cam.analisi;
      lampoMs = millis();
    }

    // 2-3. detection
    if (cam.voltoAgganciato() && cam.boxPronto) disegnaVolto(x, y, w, h, v);
    else if (live) disegnaRicerca(x, y, w, h);

    // letture
    textSize(11);
    textAlign(LEFT, TOP);
    fill(200, 255, 210);
    text(camOk ? "CAM_01  LIVE  // FILTER: PHOSPHOR" : "CAM_01  WAIT OSC // SIM FEED", x + 8, y + 6);
    text("CAM.MOOD  " + (camOk ? camMood : "SIMULATED"), x + 8, y + h - 46);
    String expr = v.sorriso > 0.15 ? "SMILE" : (v.sorriso < -0.15 ? "FROWN" : "NEUTRAL");
    text("EEG.EXPR  " + expr + "  " + nfs(v.sorriso, 1, 2), x + 8, y + h - 32);
    text("BLINK     " + (s.quality < 0.5 ? "DETECTED" : "--"), x + 8, y + h - 18);

    if ((millis() / 600) % 2 == 0) {
      fill(255, 40, 60);
      ellipse(x + w - 46, y + 12, 8, 8);
      text(camOk ? "REC" : "SIM", x + w - 38, y + 6);
    }
  }

  void disegnaCamera(float x, float y, float w, float h, Stato s, byte[] frame) {
    int W = (int) w, H = (int) h;
    if (schermo == null || schermo.width != W || schermo.height != H) schermo = createGraphics(W, H);
    if (!needRedraw) {
      image(schermo, x, y);
      return;
    }
    ultimoFrameMs = camLastMs;

    // colore dei fosfori: verde, con un po' del colore del mood
    color fosforo = lerpColor(color(90, 255, 140), s.colore, 0.3);
    float fr = red(fosforo) / 255.0, fg = green(fosforo) / 255.0, fb = blue(fosforo) / 255.0;

    // glitch: durante un artefatto EEG alcune righe si spostano di lato
    boolean glitch = s.quality < 0.5;
    int rigaGlitch = (int) random(PH), spostamento = (int) random(-10, 10);

    schermo.beginDraw();
    schermo.loadPixels();
    float bx = (float) W / PW, by = (float) H / PH;     // grandezza di un "pixel grosso"
    for (int py = 0; py < PH; py++) {
      int offset = (glitch && abs(py - rigaGlitch) < 4) ? spostamento : 0;
      for (int pxx = 0; pxx < PW; pxx++) {
        int sx = constrain(pxx + offset, 0, PW - 1);   // (lo specchio lo fa gia' Python)
        float lum = px[py * PW + sx] & 0xFF;            // byte -> 0..255

        lum = constrain((lum - 128) * 1.5 + 128, 0, 255);   // contrasto
        lum = round(lum / 255 * 7) / 7.0 * 255;              // 8 livelli di luce
        lum += random(-20, 20);                              // grana
        if (py % 2 == 0) lum *= 0.78;                        // scanline
        lum = constrain(lum, 0, 255);
        color c = color(lum * fr, lum * fg, lum * fb);

        // riempio il blocco di pixel veri che corrisponde a questo pixel grosso
        int x0 = (int) (pxx * bx), x1 = (int) ((pxx + 1) * bx);
        int y0 = (int) (py * by), y1 = (int) ((py + 1) * by);
        for (int yy = y0; yy < y1 && yy < H; yy++) {
          for (int xx = x0; xx < x1 && xx < W; xx++) schermo.pixels[yy * W + xx] = c;
        }
      }
    }
    schermo.updatePixels();
    schermo.endDraw();
    image(schermo, x, y);
  }

  // ---------- 2. volto agganciato ----------
  void disegnaVolto(float x, float y, float w, float h, Volto v) {
    // riquadro del volto: da frazioni 0..1 dell'immagine a pixel della finestra
    float fx = x + cam.bx * w, fy = y + cam.by * h, fw = cam.bw * w, fh = cam.bh * h;
    int dom = cam.dominante();
    // lampo: vale 1 appena arriva un'analisi, poi scende a 0 in mezzo secondo
    float lampo = constrain(1 - (millis() - lampoMs) / 500.0, 0, 1);

    // a) i punti della mesh 3D appoggiati sul riquadro. NON sono landmark misurati sul tuo viso:
    //    e' la mesh del volto centrale (con la sua espressione) stirata dentro il riquadro trovato.
    if (mostraMesh) {
      noStroke();
      fill(FOSFORO, 110);
      for (PVector p : v.punti) {
        float mx = fx + (p.x - v.minX) / (v.maxX - v.minX) * fw;
        float my = fy - fh * 0.12 + (p.y - v.minY) / (v.maxY - v.minY) * fh * 1.12;
        if (mx > x && mx < x + w && my > y && my < y + h) rect(mx, my, 1.5, 1.5);
      }
    }

    // b) riga di scansione che scorre dentro il riquadro
    float sy = fy + (millis() * 0.06) % fh;
    stroke(FOSFORO, 150);
    line(fx, sy, fx + fw, sy);

    // c) riquadro: bordo sottile + angoli; a ogni analisi un'onda bianca che si allarga
    noFill();
    stroke(GIALLO, 70);
    rect(fx, fy, fw, fh);
    angoli(fx, fy, fw, fh, 12, lerpColor(GIALLO, color(255), lampo));
    if (lampo > 0) {
      float g = (1 - lampo) * 14;
      stroke(255, 255 * lampo);
      rect(fx - g, fy - g, fw + 2 * g, fh + 2 * g);
    }

    // d) etichette: sopra la confidenza del rilevatore, sotto l'emozione dominante
    textSize(10);
    fill(GIALLO);
    textAlign(LEFT, BOTTOM);
    float conf = cam.confidenza();
    text("FACE_01  " + (conf > 0 ? nf(conf * 100, 0, 0) + "%" : "LOCK"), fx, max(fy - 3, y + 24));
    textAlign(LEFT, TOP);
    text(EMOZIONI[dom] + "  " + nf(cam.emoLiscie[dom] * 100, 0, 0) + "%", fx, min(fy + fh + 3, y + h - 64));
    if (lampo > 0.2) {
      fill(255);
      textAlign(RIGHT, TOP);
      text("ANALYZING", fx + fw, min(fy + fh + 3, y + h - 64));
    }
  }

  // ---------- 3. video senza volto: mirino che cerca ----------
  void disegnaRicerca(float x, float y, float w, float h) {
    float t = millis() * 0.0006;
    float cx = x + w * (0.15 + 0.7 * noise(t, 1)), cy = y + h * (0.15 + 0.6 * noise(t, 2));
    stroke(GIALLO, 180);
    noFill();
    line(cx - 16, cy, cx + 16, cy);
    line(cx, cy - 16, cx, cy + 16);
    ellipse(cx, cy, 34, 34);
    if ((millis() / 400) % 2 == 0) {
      fill(GIALLO);
      textSize(12);
      textAlign(CENTER, CENTER);
      text("SEARCHING FACE...", x + w / 2, y + 40);
    }
  }

  // ---------- 4. letture ----------
  void disegnaLetture(float x, float y, float w, float h, Fotogramma f, boolean live) {
    noStroke();
    fill(0, 160);
    rect(x, y + h - 58, w, 58);            // fascia scura: il testo si legge sopra l'immagine

    textSize(11);
    textAlign(LEFT, TOP);
    fill(FOSFORO);
    text(live ? "CAM_01  " + f.w + "x" + f.h + "  // OPENCV + DEEPFACE" : "CAM_01  WAIT OSC // SIM FEED", x + 8, y + 6);

    int[] m = cam.media;
    String barra = "[";
    for (int i = 0; i < m[1]; i++) barra += i < m[0] ? "#" : ".";
    barra += "]";
    text("SCAN #" + cam.analisi + (cam.analisi > 0 ? "   LAST " + nf(cam.secondiDaAnalisi(), 1, 1) + "s" : ""), x + 8, y + h - 54);
    text("WINDOW " + barra + " " + m[0] + "/" + m[1] + "   FACES " + m[2], x + 8, y + h - 38);
    fill(GIALLO);
    text("MOOD   " + cam.mood, x + 8, y + h - 22);

    if ((millis() / 600) % 2 == 0) {
      fill(255, 40, 60);
      ellipse(x + w - 46, y + 12, 8, 8);
      text(live ? "REC" : "SIM", x + w - 38, y + 6);
    }
  }

  // ---------- nessun video: rumore ----------
  void disegnaSimulato(float x, float y, float w, float h) {
    rumore.beginDraw();
    rumore.loadPixels();
    for (int i = 0; i < rumore.pixels.length; i++) {
      float banda = ((i / rumore.width + frameCount) % 30 < 2) ? 40 : 0;   // riga chiara che scorre
      rumore.pixels[i] = color(random(10, 40) + banda);
    }
    rumore.updatePixels();
    rumore.endDraw();
    tint(90, 255, 140);
    image(rumore, x, y, w, h);
    noTint();
  }
}
