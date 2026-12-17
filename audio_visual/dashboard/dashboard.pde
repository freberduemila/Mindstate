// =====================================================================
//  MINDSTATE // NEURO_DASH
//  Dashboard retro (90s / Y2K / cyberpunk) per i dati EEG di Mindstate.
//
//  INGRESSO: messaggi OSC sulla porta 12000 (li spedisce main_realtime.py)
//  USCITA:   lo schermo
//
//  Ogni file (tab) di questo sketch e' una parte:
//    dashboard  -> questo: layout, setup, draw, ingresso OSC, tasti
//    Stato      -> valori ammorbiditi, mood, log eventi, storico
//    Finestre   -> cornici stile sistema operativo anni 90, intestazione, effetto CRT
//    Volto      -> volto 3D wireframe (mesh reale MediaPipe, 468 punti)
//    Cervello   -> cervello 3D a griglia con le aree che si illuminano
//    Webcam     -> finta webcam con analisi del volto (poi la renderemo vera)
//    Grafici    -> mappa del mood, spettro, log, oscilloscopio
//
//  Tasti:  D = modalita' demo (dati finti, per lavorare alla grafica senza motore)
//          M = mesh del volto sopra la webcam vera
//          S = salva uno screenshot nella cartella screens/
//          ESC = chiude
//
//  Librerie da installare (Sketch -> Import Library -> Manage Libraries):
//    oscP5  e  "Video Library for Processing 4"
// =====================================================================

import oscP5.*;
import netP5.*;
import java.util.concurrent.ConcurrentHashMap;
import java.util.HashSet;
import processing.video.*;   // libreria "Video" di Processing: serve per la webcam

OscP5 osc;
Capture cam;                 // la webcam (resta null se non ce n'e' una)
// "rubrica": indirizzo OSC -> ultimo valore ricevuto.
// La scrive oscEvent (quando arriva un messaggio), la legge Stato (a ogni frame).
ConcurrentHashMap<String, Float> valori = new ConcurrentHashMap<String, Float>();

Stato stato;
Volto volto;
Cervello cervello;
Webcam webcam;
PFont fontUI;
PGraphics sfondo;      // griglia di puntini, disegnata una volta sola
PGraphics effettoCRT;  // scanline + bordi scuri, disegnati una volta sola
boolean demo = false;

// La dashboard e' disegnata su una "tela" fissa di 1600x900 (DW x DH), poi ingrandita
// per riempire lo schermo. Cosi' tutte le posizioni restano valide a qualsiasi risoluzione.
final float DW = 1600, DH = 900;
float S = 1, OX = 0, OY = 0;   // ingrandimento e spostamento (per centrare)

// ---------- LAYOUT: {x, y, larghezza, altezza} di ogni finestra ----------
// Per spostare o ridimensionare una sezione cambia solo questi numeri.
float[] L_CAM      = {16, 52, 340, 300};
float[] L_MOOD     = {16, 364, 340, 340};
float[] L_VOLTO    = {368, 52, 600, 652};
float[] L_CERVELLO = {980, 52, 604, 360};
float[] L_SPETTRO  = {980, 424, 604, 280};
float[] L_LOG      = {16, 716, 760, 168};
float[] L_OSCILLO  = {788, 716, 796, 168};

void setup() {
  fullScreen(P2D);           // per averla in finestra: size(1600, 900, P2D);
  smooth(4);
  frameRate(60);
  S  = min(width / DW, height / DH);   // quanto ingrandire per riempire lo schermo
  OX = (width - DW * S) / 2;           // se lo schermo non e' 16:9, centro la tela
  OY = (height - DH * S) / 2;

  fontUI = createFont("Consolas", 32);   // creato grande: resta nitido quando la tela viene ingrandita
  textFont(fontUI);

  osc = new OscP5(this, 12000);   // ascolta sulla porta 12000

  stato    = new Stato();
  volto    = new Volto("canonical_face_model.obj", (int) (iw(L_VOLTO) * S), (int) (ih(L_VOLTO) * S));
  cervello = new Cervello((int) (iw(L_CERVELLO) * S), (int) (ih(L_CERVELLO) * S));
  webcam   = new Webcam();
  sfondo     = creaSfondo();
  effettoCRT = creaEffettoCRT();

  stato.aggiungiLog("BOOT SEQUENCE COMPLETE // LISTENING ON UDP 12000");
  // la webcam ci mette secondi ad avviarsi: la cerco in parallelo ("thread"),
  // altrimenti setup() supera i 5 secondi che Processing concede e lo sketch si blocca
  stato.aggiungiLog("CAMERA: SEARCHING...");
  thread("avviaCamera");
  stato.aggiungiLog("KEYS: [D] DEMO  [M] MESH ON CAM  [S] SCREENSHOT");
}

// cerca le webcam collegate e accende la prima; se qualcosa va storto, resta il feed simulato
void avviaCamera() {
  try {
    String[] camere = Capture.list();
    if (camere.length == 0) {
      stato.aggiungiLog("NO CAMERA FOUND // SIM FEED");
      return;
    }
    printArray(camere);   // la lista compare nella console di Processing
    cam = new Capture(this, camere[0]);
    cam.start();
    stato.aggiungiLog("CAMERA ONLINE: " + camere[0]);
  }
  catch (Exception e) {
    cam = null;
    stato.aggiungiLog("CAMERA ERROR // SIM FEED");
    println(e);
  }
}

// parte da sola quando la webcam ha un fotogramma nuovo: lo legge
void captureEvent(Capture c) {
  c.read();
}

void draw() {
  if (demo) simula();
  stato.aggiorna();

  // le parti 3D si disegnano su "fogli" separati, poi si incollano nelle finestre
  PGraphics foglioVolto = volto.render(stato);
  PGraphics foglioCervello = cervello.render(stato);

  image(sfondo, 0, 0);       // sfondo e effetto CRT coprono tutto lo schermo reale
  pushMatrix();
  translate(OX, OY);         // da qui in poi si disegna sulla tela 1600x900...
  scale(S);                  // ...ingrandita di S volte
  intestazione();

  finestra("CAM_01.EXE // FACE ANALYSIS [SIM]", L_CAM);
  webcam.disegna(ix(L_CAM), iy(L_CAM), iw(L_CAM), ih(L_CAM), stato, volto);

  finestra("MOOD_SPACE.PLT // VALENCE x AROUSAL", L_MOOD);
  mappaMood(ix(L_MOOD), iy(L_MOOD), iw(L_MOOD), ih(L_MOOD), stato);

  finestra("FACE_MESH.3D // EXPRESSION MAP", L_VOLTO);
  image(foglioVolto, ix(L_VOLTO), iy(L_VOLTO), iw(L_VOLTO), ih(L_VOLTO));
  volto.disegnaHUD(ix(L_VOLTO), iy(L_VOLTO), iw(L_VOLTO), ih(L_VOLTO), stato);

  finestra("CORTEX_MAP.3D // 10-20 ACTIVITY [EST.]", L_CERVELLO);
  image(foglioCervello, ix(L_CERVELLO), iy(L_CERVELLO), iw(L_CERVELLO), ih(L_CERVELLO));
  cervello.disegnaLegenda(ix(L_CERVELLO), iy(L_CERVELLO), iw(L_CERVELLO), ih(L_CERVELLO), stato);

  finestra("SPECTRUM.ANL // BANDS + INDICES", L_SPETTRO);
  spettro(ix(L_SPETTRO), iy(L_SPETTRO), iw(L_SPETTRO), ih(L_SPETTRO), stato);

  finestra("EVENT.LOG", L_LOG);
  pannelloLog(ix(L_LOG), iy(L_LOG), iw(L_LOG), ih(L_LOG), stato);

  finestra("SCOPE.SYS // LAST 13 SEC", L_OSCILLO);
  oscilloscopio(ix(L_OSCILLO), iy(L_OSCILLO), iw(L_OSCILLO), ih(L_OSCILLO), stato);

  popMatrix();
  image(effettoCRT, 0, 0);
  if (stato.quality < 0.5) glitchSchermo();
}

// ---------- INGRESSO: parte da sola a ogni messaggio OSC ----------
void oscEvent(OscMessage m) {
  if (m.checkTypetag("f")) {          // "f" = il messaggio contiene un numero decimale
    valori.put(m.addrPattern(), m.get(0).floatValue());
  }
}

// ---------- DEMO: scrive nella rubrica valori finti che cambiano piano ----------
// Serve a lavorare alla grafica senza far girare caschetto finto e motore.
// (Se il motore e' acceso, demo e motore scrivono insieme: tienine acceso uno.)
void simula() {
  float t = millis() * 0.00025;
  valori.put("/eeg/states/focus",   ampio(noise(t, 1)));
  valori.put("/eeg/states/valence", ampio(noise(t, 2)));
  valori.put("/eeg/states/arousal", ampio(noise(t, 3)));
  String[] b = {"delta", "theta", "alpha", "beta", "gamma"};
  for (int i = 0; i < 5; i++) valori.put("/eeg/bands/" + b[i], ampio(noise(t * 3, 10 + i)));
  valori.put("/eeg/indices/faa", ampio(noise(t * 2, 20)) * 2 - 1);
  valori.put("/eeg/indices/tbr", ampio(noise(t * 2, 21)));
  valori.put("/eeg/status/quality", noise(t * 6, 30) > 0.72 ? 0.0 : 1.0);
}

// noise() resta quasi sempre tra 0.3 e 0.7: lo allargo a 0..1
float ampio(float n) {
  return constrain(map(n, 0.28, 0.72, 0, 1), 0, 1);
}

void keyPressed() {
  if (key == 'd' || key == 'D') {
    demo = !demo;
    stato.aggiungiLog(demo ? "DEMO MODE ON // SYNTHETIC DATA" : "DEMO MODE OFF // LIVE OSC");
  }
  if (key == 'm' || key == 'M') {
    webcam.mostraMesh = !webcam.mostraMesh;
  }
  if (key == 's' || key == 'S') {
    saveFrame("screens/neuro-####.png");
    stato.aggiungiLog("SCREENSHOT SAVED");
  }
}
