import oscP5.*;
import netP5.*;

float pos = 0.3;
float neg = 0.3;
float neu = 0.4;
OscP5 oscP5;
String label = "";
int mess = 0;
void setup() {
  textSize(32);
  textAlign(CENTER, CENTER);
  fullScreen();
  noStroke();
  oscP5 = new OscP5(this, 12000);
  background(255, 255, 255);
}
void draw() {
  // Media pesata tra: POS (255, 205, 85), NEG (120, 15, 25), NEU (115, 130, 145)
  float r = pos * 255 + neg * 120 + neu * 115;
  float g = pos * 205 + neg * 15  + neu * 130;
  float b = pos * 85  + neg * 25  + neu * 145;
  if (mess >= 1) {
    background(r, g, b);
    text(label, 20, 20, width - 40, height - 40);
  }
}

void oscEvent(OscMessage msg) {
  if (msg.checkAddrPattern("/eeg/state")) {
    mess  = 1;
    pos = msg.get(0).floatValue();
    neg = msg.get(1).floatValue();
    neu = msg.get(2).floatValue();
  }
  if (msg.checkAddrPattern("/eeg/label")) {
    mess  = 1;
    label = msg.get(0).stringValue();
    if (label.equals("POSITIVE")) label = "HAPPY";
    if (label.equals("NEGATIVE")) label = "SAD";
    if (label.equals("NEUTRAL")) label = "NEUTRAL";
  }
}
