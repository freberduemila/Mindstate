// Webcam con filtri retro. Se trova una telecamera usa la tua immagine vera,
// altrimenti mostra il feed simulato (rumore + volto della mesh).
//
// Catena dei filtri, applicata a ogni frame:
//   1. RIDUCO  la camera a 83x68 pixel      -> pixel grossi, look da webcam anni 90
//   2. SPECCHIO destra/sinistra              -> ti vedi come in uno specchio
//   3. GRIGI + CONTRASTO + POSTERIZZAZIONE   -> pochi livelli di luce, aspetto "digitale"
//   4. RUMORE + righe scure                  -> grana video e scanline
//   5. COLORE fosfori verdi, sfumato col colore del mood
//   6. GLITCH durante gli artefatti (righe che scivolano)
//
// Tracciamento VERO del volto: prossimo passo, con MediaPipe (Python) che manda via OSC
// i 468 punti. Per ora il tasto M sovrappone la mesh "fantasma", non allineata al tuo viso.

class Webcam {
  final int PW = 83, PH = 68;                 // risoluzione "bassa" della webcam filtrata
  PGraphics piccola;                          // la camera rimpicciolita (creata al primo uso)
  PGraphics schermo;                          // immagine finale, grande quanto la finestra
  PGraphics rumore = createGraphics(110, 90); // per il feed simulato
  boolean mostraMesh = false;                 // tasto M

  void disegna(float x, float y, float w, float h, Stato s, Volto v) {
    boolean camOk = cam != null && cam.width > 0;
    if (camOk) disegnaCamera(x, y, w, h, s);
    else disegnaSimulato(x, y, w, h);

    // mesh: sempre nel feed simulato, a richiesta (M) sopra la camera vera
    if (!camOk || mostraMesh) {
      float cx = x + w / 2 + (camOk ? 0 : sin(frameCount * 0.013) * 8);
      float cy = y + h / 2 + 6 + (camOk ? 0 : cos(frameCount * 0.011) * 5);
      float sc = h / 24.0;
      noStroke();
      fill(160, 255, 190, camOk ? 110 : 200);
      for (PVector p : v.punti) rect(cx + p.x * sc, cy + p.y * sc, 1.6, 1.6);
    }

    // riquadro di aggancio (per ora fisso al centro: il tracciamento vero arriva con MediaPipe)
    float sc = h / 24.0;
    angoli(x + w / 2 - 8 * sc, y + h / 2 + 6 - 10 * sc, 16 * sc, 20 * sc, 10, color(255, 230, 120));

    // letture
    textSize(11);
    textAlign(LEFT, TOP);
    fill(200, 255, 210);
    text(camOk ? "CAM_01  LIVE  // FILTER: PHOSPHOR" : "CAM_01  NO DEVICE // SIM FEED", x + 8, y + 6);
    text("TRACKING  " + (camOk ? "OFF (NEXT: MEDIAPIPE)" : "SIMULATED"), x + 8, y + h - 46);
    String expr = v.sorriso > 0.15 ? "SMILE" : (v.sorriso < -0.15 ? "FROWN" : "NEUTRAL");
    text("EEG.EXPR  " + expr + "  " + nfs(v.sorriso, 1, 2), x + 8, y + h - 32);
    text("BLINK     " + (s.quality < 0.5 ? "DETECTED" : "--"), x + 8, y + h - 18);

    if ((millis() / 600) % 2 == 0) {
      fill(255, 40, 60);
      ellipse(x + w - 46, y + 12, 8, 8);
      text(camOk ? "REC" : "SIM", x + w - 38, y + 6);
    }
  }

  void disegnaCamera(float x, float y, float w, float h, Stato s) {
    int W = (int) w, H = (int) h;
    if (schermo == null || schermo.width != W || schermo.height != H) schermo = createGraphics(W, H);

    // 1. disegno la camera su un foglio piccolo DENTRO la scheda video (li' arrivano i fotogrammi),
    //    gia' rimpicciolita, centrata e specchiata; poi ne leggo i pixel
    if (piccola == null) piccola = createGraphics(PW, PH, P2D);
    float k = max((float) PW / cam.width, (float) PH / cam.height);   // riempie tutto, taglia i bordi
    piccola.beginDraw();
    piccola.background(0);
    piccola.translate(PW, 0);
    piccola.scale(-1, 1);            // specchio: ti vedi come in uno specchio
    piccola.imageMode(CENTER);
    piccola.image(cam, PW / 2.0, PH / 2.0, cam.width * k, cam.height * k);
    piccola.endDraw();
    piccola.loadPixels();            // copia i pixel dalla scheda video alla memoria

    // colore dei fosfori: verde, con un po' del colore del mood
    color fosforo = lerpColor(color(90, 255, 140), s.colore, 0.3);
    float fr = red(fosforo) / 255.0, fg = green(fosforo) / 255.0, fb = blue(fosforo) / 255.0;

    // glitch: durante un artefatto alcune righe si spostano di lato
    boolean glitch = s.quality < 0.5;
    int rigaGlitch = (int) random(PH), spostamento = (int) random(-8, 8);

    // 2-5. per ogni pixel grosso calcolo il colore una volta, poi riempio il blocco
    schermo.beginDraw();
    schermo.loadPixels();
    float bx = (float) W / PW, by = (float) H / PH;     // dimensione di un pixel grosso
    for (int py = 0; py < PH; py++) {
      int offset = (glitch && abs(py - rigaGlitch) < 3) ? spostamento : 0;
      for (int px = 0; px < PW; px++) {
        int sx = constrain(px + offset, 0, PW - 1);            // (lo specchio e' gia' fatto) + glitch
        float lum = brightness(piccola.pixels[py * PW + sx]);   // 0..255

        lum = constrain((lum - 128) * 1.5 + 128, 0, 255);       // contrasto
        lum = round(lum / 255 * 5) / 5.0 * 255;                 // 6 livelli di luce
        lum += random(-25, 25);                                  // grana
        if (py % 2 == 0) lum *= 0.75;                            // scanline
        lum = constrain(lum, 0, 255);
        color c = color(lum * fr, lum * fg, lum * fb);

        // riempio il blocco di pixel veri corrispondente a questo pixel grosso
        int x0 = (int) (px * bx), x1 = (int) ((px + 1) * bx);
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
