# NeuroSoundscape (`Mindstate`) — Real-Time EEG Affective & Cognitive Engine

Real-time neurophysiological and affective inference system designed for interactive audiovisual installations. The architecture processes EEG signals in parallel across two complementary branches:

* **Branch A — Direct DSP (`10 Hz` / `100 ms`):** Causal filtering, artifact detection with *Sample-and-Hold* protection, Welch PSD spectral estimation across the 5 bands (`Delta`, `Theta`, `Alpha`, `Beta`, `Gamma`), and computation of `FAA` (*Frontal Alpha Asymmetry*) and `TBR` (*Theta/Beta Ratio*).
* **Branch B — Foundation Model AI (`4 Hz` / `250 ms`):** Frozen pre-trained spatio-temporal encoder `brain-bzh/reve-base` paired with two lightweight *Task Heads* to continuously estimate **Focus/Rest**, **Valence**, and **Arousal**.
* **Multi-Target OSC Connectivity:** Simultaneous UDP streaming to **JUCE** (port `9000`), **SuperCollider** (port `57120`), and **Processing** (port `12000`), keeping backward compatibility with `/eeg/state` and `/eeg/label`.

```text
LSL Stream (Simulator / DEAP / EEGMAT / Muse 2)
        │
        ▼
main_realtime.py ──┬── Branch A: DSP + ArtifactGate (10 Hz)
                   └── Branch B: REVE + Task Heads (4 Hz)
        │
        ▼  OSC over UDP
   ┌────┴──────────────┬───────────────────┐
   ▼                   ▼                   ▼
JUCE / OSC Monitor  SuperCollider      Processing
   (UDP 9000)        (UDP 57120)        (UDP 12000)
```

---

## 1. Project Structure

```text
Mindstate/
├── main_realtime.py            # Unified EEG engine (Branch A DSP + Branch B REVE)
├── start_apps.bat              # Windows quick-launch script for the full live stack
├── start_apps.sh               # macOS quick-launch script (same flags as start_apps.bat)
├── requirements.txt            # Python dependencies
├── FUTURE_IMPLEMENTATIONS.txt  # Planned ideas using frozen REVE embeddings
├── README.md
│
├── config/                     # EEG pipeline parameters and OSC mapping (.yaml)
├── processing/                 # Causal filters, ArtifactGate, RingBuffer, DSP features
├── models/                     # REVE wrapper, Task Heads, and baseline calibration
├── bridge/                     # Multi-target OSC sender
├── sources/                    # LSL replayer (synthetic/DEAP/EEGMAT) & OSC Slider GUI
├── checkpoints/                # Pre-trained Task Head weights (8ch already included)
├── data/                       # Ready-to-run sample recordings for teammates
│   ├── eegmat/                 # 2 real PhysioNet EEGMAT files (Rest & Focus)
│   └── deap/                   # 2 lightweight DEAP-format sample .dat files (4 quadrants each)
│
├── audio_visual/               # Audio and visual renderers
│   ├── music.scd               # Default SuperCollider synth (UDP 57120)
│   ├── presets/                # 5 additional SuperCollider soundscape presets
│   │   ├── music_ambient.scd   # Deep Meditative Ambient
│   │   ├── music_strings.scd   # Organic Acoustic & Chamber Strings
│   │   ├── music_cyber.scd     # Cybernetic FM & Polyrhythmic Glitch
│   │   ├── music_choir.scd     # Ethereal Vocal Formant & Cathedral Organ
│   │   └── music_lofi.scd      # Warm Lo-Fi Rhodes & Tape Study
│   └── visual/
│       └── visual.pde          # Processing sketch (UDP 12000)
│
├── mood_midi/                  # Optional mood-based MIDI subsystem
│   ├── webcam_mood_local.py    # Local webcam DeepFace -> real-time MIDI streamer to SuperCollider
│   ├── mood_mmt_generator.py   # Offline MIDI generator using Multitrack Music Transformer
│   └── assets/                 # Per-mood .mid files and mood_bank/
│
├── tools/                      # OSC dashboard (osc_monitor.py) & DSP-only runner (run_dsp_realtime.py)
├── tests/                      # End-to-end real-time stress test
└── training/                   # DEAP/EEGMAT preprocessing and Task Head training scripts
```

---

## 2. Environment Setup

Make sure you are using **Python 3.10+** and install all required dependencies:

```bash
# Create and activate a virtual environment (recommended)
python -m venv .venv

# On Windows (PowerShell):
.\.venv\Scripts\activate
# On Linux / macOS:
source .venv/bin/activate

# Install all required packages
pip install -r requirements.txt
```

*(Note: Pre-trained 8-channel checkpoints are already included in `checkpoints/`, so you can run the system right away without retraining. On the first launch without `--offline-backbone`, Hugging Face will automatically download `brain-bzh/reve-base` and `brain-bzh/reve-positions`.)*

---

## 3. Quick Start (Windows — Recommended)

**`start_apps.bat`** automatically launches the entire live pipeline in separate windows (selected EEG source, `main_realtime.py`, OSC Monitor, SuperCollider, and Processing) and stops everything with a single keypress:

```powershell
# Default full launch (synthetic 8ch EEG, default soundscape, 15s calibration)
.\start_apps.bat

# Choose a SuperCollider soundscape preset (default, ambient, strings, cyber, choir, lofi)
.\start_apps.bat --preset ambient
.\start_apps.bat --mode slider --preset strings

# Replay included sample DEAP (4 emotional quadrants, looped) or real EEGMAT recordings
.\start_apps.bat --mode deap --file data\deap\sample_deap_01.dat --preset choir
.\start_apps.bat --mode eegmat --file data\eegmat\Subject00_1.edf --preset ambient
.\start_apps.bat --mode eegmat --file data\eegmat\Subject00_2.edf --preset cyber

# Manual OSC control via Slider GUI (skips LSL Replayer and main_realtime.py)
.\start_apps.bat --mode slider

# Live external EEG headset already streaming over LSL (e.g., 4-channel Muse 2)
.\start_apps.bat --mode live --4ch --preset lofi

# Quick offline test without calibration (no Hugging Face download)
.\start_apps.bat --offline --no-calibrate

# Preview commands without launching anything
.\start_apps.bat --dry-run
```

**Supported `start_apps.bat` flags:**

| Flag | Description |
| :--- | :--- |
| `--mode <name>` | Data source: `synthetic` (default), `deap`, `eegmat`, `slider`, `live` |
| `--file <path>` | Dataset file path (required with `--mode deap` or `--mode eegmat`) |
| `--preset <name>` | SuperCollider soundscape: `default`, `ambient`, `strings`, `cyber`, `choir`, `lofi` |
| `--4ch` | Use 4-channel montage (Muse 2) instead of `8ch` |
| `--offline` | Pass `--offline-backbone` to `main_realtime.py` (no HF download) |
| `--no-calibrate` | Set `--calibrate-sec 0` |
| `--no-artifacts` | Disable `--inject-artifacts` in synthetic LSL replayer |
| `--no-monitor` | Do not launch the OSC Monitor dashboard |
| `--no-sc` | Do not launch SuperCollider |
| `--no-processing` | Do not launch Processing |
| `--dry-run` | Print commands that would run without launching anything |

### macOS — `start_apps.sh`

Same flags as `start_apps.bat`. Every app runs in the background of the same terminal and writes its output to `logs/<app>.log`; press **Enter** (or Ctrl+C) to stop everything.

```bash
python3 -m venv .venv && .venv/bin/python -m pip install -r requirements.txt   # once
bash start_apps.sh --dry-run          # check what it found (SuperCollider, Processing)
bash start_apps.sh --preset ambient
tail -f logs/*.log                    # in another terminal, to watch the apps
```

* Looks for SuperCollider in `/Applications/SuperCollider.app` (override with `SCLANG=/path/to/sclang`) and Processing in `/Applications/Processing*.app` (override with `PROCESSING_HOME=/path/to/Processing.app`). Works with both Processing ≤ 4.3 (`processing-java`) and ≥ 4.4 (`Processing cli`).
* The first time, macOS asks to allow **camera** access for Terminal (webcam mood).
* For MIDI use the built-in **IAC Driver** (Audio MIDI Setup → Show MIDI Studio → IAC Driver → *Device is online*) instead of loopMIDI.

---

## 4. Manual Launch (Linux / macOS / Debugging)

If you prefer running each component individually (or on Linux/macOS), open **3 terminals** in the `Mindstate/` root with `.venv` active:

### Terminal 1 — LSL Source (Simulator or Real Headset)
* **Synthetic Mode with Artifacts** (tests rest/focus/emotion transitions and *Sample-and-Hold* gating):
  ```bash
  python -m sources.lsl_replayer --mode synthetic --montage 8ch --inject-artifacts
  ```
* **DEAP Replay** (streams all trials sequentially, prints ground-truth ratings, and loops; pass `--trial N` to loop a single trial):
  ```bash
  # Ready-to-run sample file included in data/deap/ (or replace with real s01.dat .. s32.dat)
  python -m sources.lsl_replayer --mode deap --file data/deap/sample_deap_01.dat --montage 8ch
  ```
* **EEGMAT Real-Subject Replay** (`Subject00_1.edf` = Rest, `Subject00_2.edf` = Mental Arithmetic Focus):
  ```bash
  python -m sources.lsl_replayer --mode eegmat --file data/eegmat/Subject00_2.edf --montage 8ch
  ```
* **Real Hardware (e.g., Muse 2 with BlueMuse / Petal Metrics / `muselsl`):**
  ```bash
  muselsl stream
  ```
  *(Set `stream_name` in `config/pipeline_params.yaml` to match your Muse stream and launch `main_realtime.py` with `--montage 4ch`.)*

### Terminal 2 — Unified EEG Engine (`main_realtime.py`)
```bash
# Standard launch with trained checkpoints and 15s resting baseline calibration
python main_realtime.py --montage 8ch --calibrate-sec 15 --verbose
```
* Useful flags:
  * `--calibrate-sec 0`: skip the initial baseline calibration phase.
  * `--offline-backbone`: use the local fallback encoder without connecting to Hugging Face.
  * `--montage 4ch`: enable the 4-electrode configuration for Muse 2.
* *(Optional)* To run **Branch A (DSP only)** without REVE:
  ```bash
  python -m tools.run_dsp_realtime --montage 8ch --verbose
  ```

### Terminal 3 — OSC Monitoring Dashboard
```bash
python -m tools.osc_monitor --port 9000
```

### Audio & Visual (Manual Launch)
`main_realtime.py` streams all OSC packets simultaneously to ports **9000** (JUCE), **57120** (SuperCollider), and **12000** (Processing):

1. **SuperCollider (Audio — Port `57120`):**
   * Open `audio_visual/music.scd` in the SuperCollider IDE.
   * Boot the audio server: select `s.boot;` and press **`Ctrl + Enter`** (`Cmd + Enter` on macOS).
   * Select the entire file (**`Ctrl + A`**) and press **`Ctrl + Enter`** to start the synths.
   * **To stop audio:** press **`Ctrl + .`** (`Cmd + .` on macOS) or run `s.freeAll;`.
2. **Processing (Visual — Port `12000`):**
   * Open `audio_visual/visual/visual.pde` in the Processing IDE.
   * Ensure the **oscP5** library is installed (*Sketch $\rightarrow$ Import Library... $\rightarrow$ Manage Libraries...*).
   * Press **Run** (Play button).

---

## 5. Optional Tools (OSC Slider GUI & Mood MIDI Selector)

### A. Synthetic OSC Slider GUI (`synthetic_slider_gui.py`)
Isolate individual parameters or test extreme boundary values in SuperCollider / Processing without running the full EEG + LSL pipeline:

```bash
python -m sources.synthetic_slider_gui
```

### B. Webcam Mood MIDI Controller (`webcam_mood_local.py`)
Detect facial emotion locally via webcam (`OpenCV` + `DeepFace`) and stream the matching mood's pre-generated MIDI track to the 4 synth channels in `audio_visual/music.scd` (Channels `0=Sub`, `1=Pad`, `2=Lead`, `9=Perc`):

```bash
python mood_midi/webcam_mood_local.py
```

* Automatically loads files from `mood_midi/assets/` (`<mood>.mid` or `mood_bank/<mood>_*.mid`).
* **Windows note:** connecting Python to SuperCollider via MIDI requires a virtual loopback MIDI port (e.g., **loopMIDI**). Create a port in loopMIDI, start `audio_visual/music.scd`, and run `webcam_mood_local.py` (or pass `--midi-port "loopMIDI"`).
* To regenerate new MIDI files offline with the Multitrack Music Transformer (requires downloaded weights in `mmt_pretrained/` and the `mmt/` repo), use `mood_midi/mood_mmt_generator.py`.

---

## 6. Verification & Stress-Test

Before a live session or after code changes, run the end-to-end real-time stress test (~17 seconds), which verifies resting state, `180 uV` eye blinks + flatline (*Sample-and-Hold*), focus state, and LSL disconnect/reconnect recovery:

```bash
python -m tests.stress_test_realtime
```

---

## 7. Soundscape Presets & EEG-to-Sound Mapping Rationale

Select any of the 6 SuperCollider soundscapes via `.\start_apps.bat --preset <name>`. Every preset listens to all `/eeg/*` OSC messages on UDP `57120`, supports the 4 MIDI channels (`Ch 0` Bass, `Ch 1` Chords/Pad, `Ch 2` Lead, `Ch 9` Percussion) for `webcam_mood_local.py`, and includes a built-in generative loop so it responds immediately.

### 1. `default` — NeuroSoundscape Hybrid (`audio_visual/music.scd`)
* **Instruments:** Sub Bass (`Ch 0`), Detuned Morph Pad (`Ch 1`), FM Lead (`Ch 2`), Chinese Gong & Woodblock (`Ch 9`).
* **EEG Mappings & Why:**
  * **Valence** → Reverb mix/room size, pad release length, lead brightness & distortion: positive emotions feel spacious, warm, and open; negative emotions feel drier, darker, and grittier.
  * **Arousal** → Delay speed/feedback, master gain, sub-bass filter, melody note density: higher physiological energy creates faster echoes, fuller dynamics, and busier phrasing.
  * **Focus** → Tempo (`beatDur`), sharper lead attack/release, rhythmic pad gate: active concentration tightens timing and makes articulation crisp.
  * **TBR (Theta/Beta Ratio)** → Pad morph between warm triangle (high Theta) and bright sawtooth (high Beta): reflects dreamy inward states vs. analytical alertness.
  * **FAA (Frontal Alpha Asymmetry)** & **Alpha** → Pad low-pass filter cutoff: left-frontal approach/calm opens up harmonic warmth.
  * **Theta / Beta / Gamma** → Sub/lead warm drive (Theta), FM harmonic richness (Beta), and rhythmic gate depth (Gamma).

### 2. `ambient` — Deep Meditative Ambient (`audio_visual/presets/music_ambient.scd`)
* **Instruments:** Subharmonic Drone (`Ch 0`), Glass Singing Bowl Pad (`Ch 1`), Breathy Flute (`Ch 2`), Tibetan Bell (`Ch 9`).
* **EEG Mappings & Why:**
  * **Delta** → Sub-octave drone depth and weight: slow Delta waves naturally correspond to deep restorative grounding.
  * **Alpha** → Singing bowl upper overtones, bell ring sustain, flute note probability, reverb mix: relaxed wakefulness blossoms into shimmering, sustained resonance.
  * **Theta** → Slow drone beating/pitch drift, flute breath noise, delay feedback: meditative/dreamlike states add organic floating movement and airy texture.
  * **TBR** → Singing bowl swell attack time (`0.6s → 2.8s`): higher mind-wandering produces slower, dreamier chord blooms.
  * **Focus** → Tighter flute attack/release and narrower breath filter Q: attention crystallizes the breathy flute into a purer tone.
  * **Valence** → Reverb room size/brightness and harmonic fifths: pleasant states feel luminous and expansive.
  * **Arousal** → Breathing LFO speed, bell strike density, and tempo: energy gently accelerates the meditative pulse.
  * **FAA** → Singing bowl stereo tilt: maps left/right hemispheric asymmetry into spatial balance.

### 3. `strings` — Organic Acoustic & Chamber Strings (`audio_visual/presets/music_strings.scd`)
* **Instruments:** Bowed Cello (`Ch 0`), Chamber String Ensemble (`Ch 1`), Plucked Harp/Koto via Karplus-Strong (`Ch 2`), Frame Drum / Bodhran (`Ch 9`).
* **EEG Mappings & Why:**
  * **Valence** → String vibrato warmth, ensemble release, concert hall room size/brightness: emotional warmth maps directly to expressive string vibrato and open hall acoustics.
  * **Arousal** → Bow rosin texture, cello filter bite, harp/drum density, master gain: excitement increases physical bow pressure and rhythmic activity.
  * **Focus** → Plucked harp string damping, frame drum skin decay, and chamber tempo: higher focus sharpens rhythmic and acoustic precision (like crisp pizzicato/spiccato).
  * **TBR** → Cello and ensemble bow attack time: high TBR yields lyrical, slow legato swells; low TBR gives immediate, articulate bowing.
  * **Theta** → Cello release overlap and warm wooden resonance: deepens lyrical sustain.
  * **Beta / Gamma** → Upper-string sheen (Beta) and plucked harp brightness (Gamma): active thinking adds crisp upper harmonics.
  * **FAA** → Ensemble stereo stage placement: shifts the acoustic perspective across the concert stage.

### 4. `cyber` — Cybernetic FM & Polyrhythmic Glitch (`audio_visual/presets/music_cyber.scd`)
* **Instruments:** Acid/Reese FM Bass (`Ch 0`), Metallic FM Matrix Pad (`Ch 1`), Crystalline FM Arp (`Ch 2`), Micro-Glitch Electro Perc (`Ch 9`).
* **EEG Mappings & Why:**
  * **Beta** → Bass FM feedback and matrix pad FM modulation index: active analytical cognition generates denser, more complex FM sidebands.
  * **Gamma** → Arp harmonic sparkle, arp density, and high-frequency glitch zaps: high-frequency cognitive binding translates into crisp digital micro-detail.
  * **Focus** → Polyrhythmic clock speed, crisp arp/hi-hat decay, and matrix pulse gate: laser-sharp attention locks in tight, staccato cybernetic grooves.
  * **Valence** → FM carrier-to-modulator ratio (consonant integer `2.0` / `3.0` when positive vs. metallic inharmonic `2.41` / `3.14` when negative): directly turns emotional valence into harmonic consonance vs. metallic tension.
  * **Arousal** → Bass filter resonance/drive, ping-pong delay feedback, and percussion density: drives electronic intensity and momentum.
  * **FAA** → Matrix filter cutoff, pan spread, and right-channel ping-pong delay offset: maps hemispheric balance into stereo motion.
  * **TBR** → Matrix pulse-width duty cycle: subtly shifts the synth's timbral hollowness.

### 5. `choir` — Ethereal Vocal Formant & Cathedral Organ (`audio_visual/presets/music_choir.scd`)
* **Instruments:** Cathedral Pedal Organ (`Ch 0`), Formant Choir Pad (`Ch 1`), Solo Soprano / Theremin Voice (`Ch 2`), Tubular Bells & Timpani (`Ch 9`).
* **EEG Mappings & Why:**
  * **Valence** → Choir vowel formant morphing (`Ooh` dark/inward at low valence → open radiant `Aah`/`Eeh` at high valence) + cathedral reverb air + soprano presence: human vowel brightness is one of the strongest perceptual cues for emotional valence.
  * **Delta** → 16-foot organ sub-pedal pipe weight and timpani sustain: anchors deep slow-wave states with monumental low-end resonance.
  * **Arousal** → Organ upper-pipe registration, soprano vibrato rate/depth, bell chime probability, and dynamic swell: emotional activation builds dramatic choral power.
  * **Focus** → Solo soprano pitch stability (reduces pitch wander): high focus tightens vocal intonation from dreamy drift to pure centered pitch.
  * **Alpha** → Choir airy breathiness and smooth release tail: calm states blend voices into a soft halo.
  * **TBR** → Choral attack bloom time (`0.25s → 1.8s`): higher mind-wandering creates slower cathedral swells.
  * **FAA** → Antiphonal stereo gallery balance: spreads the choir across left and right wings.

### 6. `lofi` — Warm Lo-Fi Rhodes & Tape Study (`audio_visual/presets/music_lofi.scd`)
* **Instruments:** Warm Upright/Electric Bass (`Ch 0`), Rhodes Electric Piano (`Ch 1`), Muted Jazz Synth Lead (`Ch 2`), Dusty Brush Kit (`Ch 9`).
* **EEG Mappings & Why:**
  * **Alpha** → Rhodes stereo tremolo/autopan depth and warm delay feedback: Alpha (relaxed flow, ideal for studying) drives the signature hypnotic Rhodes sway.
  * **Theta** → Analog tape wow/flutter pitch wobble and subtle vinyl crackle: daydreaming/creative drift gives the sound nostalgic, hazy tape character.
  * **Focus** → Stabilizes tape wobble (clearer pitch), sharpens lead attack, tightens brush snare decay, and steadies groove tempo: concentration clears the haze and locks into the beat.
  * **Valence** → Rhodes FM bell tine brightness, jazz lead warmth, and master tape high-end rolloff: positive moods bring glassy tine sparkle; negative moods feel dusty and mellow.
  * **Arousal** → Bass/master tape saturation, melody frequency, and brush-kit energy: higher energy pushes the groove forward with warmer analog drive.
  * **TBR** → Bass low-pass rolloff and Rhodes sustain decay: higher TBR makes the harmony softer and more lingering.
  * **FAA** → Stereo Rhodes pan center: gently shifts the electric piano across the stereo field.

---

## 8. OSC Message Map

| OSC Address | Rate | Range | Meaning |
| :--- | :---: | :---: | :--- |
| `/eeg/status/quality` | `10 Hz` | `0.0` / `1.0` | `1.0` = clean signal; `0.0` = artifact detected (*Sample-and-Hold* active) |
| `/eeg/bands/delta` .. `gamma` | `10 Hz` | `[0.0, 1.0]` | Normalized relative power across the 5 EEG frequency bands |
| `/eeg/indices/faa` | `10 Hz` | `[-1.0, 1.0]` | *Frontal Alpha Asymmetry* (approach / frontal valence) |
| `/eeg/indices/tbr` | `10 Hz` | `[0.0, 1.0]` | *Theta/Beta Ratio* (slow-wave / executive control ratio) |
| `/eeg/states/focus` | `4 Hz` | `[0.0, 1.0]` | Active focus vs. rest probability (REVE + EEGMAT) |
| `/eeg/states/valence` | `4 Hz` | `[0.0, 1.0]` | Emotional pleasantness (REVE + DEAP) |
| `/eeg/states/arousal` | `4 Hz` | `[0.0, 1.0]` | Emotional activation / energy (REVE + DEAP) |
| `/eeg/state` | `4 Hz` | `[pos, neg, neu]` | Backward-compatible 3-state vector for SuperCollider / Processing |
| `/eeg/label` | `4 Hz` | `"POS"/"NEG"/"NEU"` | Backward-compatible dominant state label |

---

## 9. Training Task Heads from Scratch (Optional / Advanced)

Only needed if you want to retrain `FocusRestHead` and `AffectiveRegressionHead` (for example, to generate **4-channel** checkpoints for Muse 2). Ready-to-use `8ch` checkpoints are already included in `checkpoints/`.

### A. Download Datasets
1. **EEGMAT (PhysioNet — CLI download):**
   Download all 36 subjects (`Subject00` – `Subject35`, `*_1.edf` rest and `*_2.edf` mental arithmetic):
   ```bash
   mkdir -p data/eegmat
   wget -r -N -c -np -nH --cut-dirs=4 -A "*.edf" \
     https://physionet.org/files/eegmat/1.0.0/ -P data/eegmat/
   ```
2. **DEAP (Queen Mary University of London — Free registration required):**
   * Download `data_preprocessed_python.zip` from the official DEAP portal.
   * Extract the 32 files **`s01.dat` – `s32.dat`** into `data/deap/`.

### B. Preprocessing & LOSO Training
```bash
# 8-channel montage
python -m training.prepare_deap --raw-dir data/deap --montage 8ch
python -m training.prepare_eegmat --raw-dir data/eegmat --montage 8ch
python -m training.train_heads --montage 8ch

# 4-channel montage (Muse 2: AF7, AF8, TP9, TP10)
python -m training.prepare_deap --raw-dir data/deap --montage 4ch
python -m training.prepare_eegmat --raw-dir data/eegmat --montage 4ch
python -m training.train_heads --montage 4ch
```
