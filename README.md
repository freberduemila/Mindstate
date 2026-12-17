# NeuroSoundscape (`Mindstate`) — Real-Time EEG Affective & Cognitive Engine

Sistema di inferenza neurofisiologica e affettiva in tempo reale progettato per installazioni audiovisive interattive. L'architettura elabora in parallelo i segnali EEG su due rami complementari:

* **Ramo A — DSP Diretto (`10 Hz` / `100 ms`):** Filtraggio causale, controllo artefatti con protezione *Sample-and-Hold*, stima spettrale (PSD di Welch) sulle 5 bande (`Delta`, `Theta`, `Alpha`, `Beta`, `Gamma`) e calcolo degli indici `FAA` (*Frontal Alpha Asymmetry*) e `TBR` (*Theta/Beta Ratio*).
* **Ramo B — Foundation Model AI (`4 Hz` / `250 ms`):** Encoder spazio-temporale pre-addestrato `brain-bzh/reve-base` (congelato) abbinato a due *Task Head* leggere per stimare continuamente **Focus/Rest**, **Valence** e **Arousal**.
* **Connettività OSC Multi-Target:** Trasmissione simultanea via UDP verso **JUCE** (porta `9000`), **SuperCollider** (porta `57120`) e **Processing** (porta `12000`), mantenendo la retrocompatibilità con `/eeg/state` e `/eeg/label`.

```text
LSL Stream (Simulatore / DEAP / Muse 2)
        │
        ▼
main_realtime.py ──┬── Ramo A: DSP + ArtifactGate (10 Hz)
                   └── Ramo B: REVE + Task Heads (4 Hz)
        │
        ▼  OSC over UDP
   ┌────┴──────────────┬───────────────────┐
   ▼                   ▼                   ▼
JUCE / OSC Monitor  SuperCollider      Processing
   (UDP 9000)        (UDP 57120)        (UDP 12000)
```

---

## 1. Struttura del Progetto

```text
Mindstate/
├── main_realtime.py          # Motore EEG unificato (Ramo A DSP + Ramo B REVE)
├── start_apps.bat            # Script di avvio rapido Windows per tutto lo stack live
├── requirements.txt          # Dipendenze Python
├── README.md
│
├── config/                   # Configurazione pipeline EEG e mappatura OSC (.yaml)
├── processing/               # Filtri causali, ArtifactGate, RingBuffer, feature DSP
├── models/                   # Wrapper REVE, Task Head e calibrazione baseline
├── bridge/                   # Invio pacchetti OSC multi-target
├── sources/                  # Simulatore LSL (sintetico/DEAP) e GUI slider OSC per test manuali
├── checkpoints/              # Pesi pre-addestrati delle Task Head (8ch già inclusi)
│
├── audio_visual/             # Render audio e visivo
│   ├── music.scd             # Synth SuperCollider (UDP 57120)
│   └── visual/
│       └── visual.pde        # Sketch Processing (UDP 12000)
│
├── mood_midi/                # Sottosistema MIDI basato su mood (opzionale)
│   ├── mood_selector_gui.py  # GUI per inviare i file MIDI dei mood a SuperCollider
│   ├── mood_mmt_generator.py # Generatore offline MIDI con Multitrack Music Transformer
│   └── assets/               # File .mid per mood e mood_bank/
│
├── tools/                    # Dashboard OSC (osc_monitor.py) e runner solo-DSP (run_dsp_realtime.py)
├── tests/                    # Stress-test end-to-end in tempo reale
└── training/                 # Script di preparazione DEAP/EEGMAT e addestramento Task Head
```

---

## 2. Setup dell'Ambiente

Assicurati di utilizzare **Python 3.10+** e installa tutte le dipendenze necessarie:

```bash
# Crea e attiva l'ambiente virtuale (consigliato)
python -m venv .venv

# Su Windows:
.venv\Scripts\activate
# Su Linux / macOS:
source .venv/bin/activate

# Installa tutti i pacchetti richiesti
pip install -r requirements.txt
```

*(Nota: i checkpoint pre-addestrati a 8 canali sono già presenti in `checkpoints/`, quindi puoi avviare subito il sistema senza ri-addestrare i modelli. Al primo avvio senza `--offline-backbone`, Hugging Face scaricherà automaticamente i pesi di `brain-bzh/reve-base` e `brain-bzh/reve-positions`.)*

---

## 3. Avvio Rapido (Windows — Consigliato)

Lo script **`start_apps.bat`** avvia automaticamente l'intera pipeline live in finestre separate (LSL Replayer sintetico, `main_realtime.py`, OSC Monitor, SuperCollider e Processing) e permette di fermare tutto premendo un tasto:

```bat
:: Avvio completo standard (8 canali, calibrazione 15s, artefatti simulati)
start_apps.bat

:: Test rapido offline senza calibrazione (utile senza connessione a Hugging Face)
start_apps.bat --offline --no-calibrate

:: Solo pipeline Python (senza SuperCollider e Processing)
start_apps.bat --no-sc --no-processing

:: Anteprima dei comandi senza avviare nulla
start_apps.bat --dry-run
```

**Flag supportati da `start_apps.bat`:**

| Flag | Effetto |
| :--- | :--- |
| `--4ch` | Usa il montaggio a 4 canali (Muse 2) invece di `8ch` |
| `--offline` | Passa `--offline-backbone` a `main_realtime.py` (nessun download HF) |
| `--no-calibrate` | Imposta `--calibrate-sec 0` |
| `--no-artifacts` | Disabilita `--inject-artifacts` nel simulatore LSL |
| `--no-monitor` | Non avvia la dashboard grafica OSC |
| `--no-sc` | Non avvia SuperCollider |
| `--no-processing` | Non avvia Processing |
| `--dry-run` | Stampa i comandi che verrebbero eseguiti senza lanciarli |

---

## 4. Avvio Manuale (Linux / macOS / Debug)

Se preferisci lanciare i componenti singolarmente (o su Linux/macOS), apri **3 terminali** nella root `Mindstate/` con `.venv` attivo:

### Terminale 1 — Sorgente LSL (Simulatore o Caschetto Reale)
* **Modalità Sintetica con Artefatti** (testa transizioni riposo/focus/emozioni e il blocco *Sample-and-Hold*):
  ```bash
  python -m sources.lsl_replayer --mode synthetic --montage 8ch --inject-artifacts
  ```
* **Modalità Replay Soggetto Reale DEAP** (riproduce in tempo reale i 40 trial etichettati):
  ```bash
  python -m sources.lsl_replayer --mode deap --file data/deap/s01.dat --montage 8ch
  ```
* **Hardware Reale (es. Muse 2 con BlueMuse / Petal Metrics / `muselsl`):**
  ```bash
  muselsl stream
  ```
  *(Imposta `stream_name` in `config/pipeline_params.yaml` sul nome dello stream Muse e avvia `main_realtime.py` con `--montage 4ch`.)*

### Terminale 2 — Motore EEG Unificato (`main_realtime.py`)
```bash
# Avvio standard con checkpoint addestrati e 15s di calibrazione iniziale a riposo
python main_realtime.py --montage 8ch --calibrate-sec 15 --verbose
```
* Flag utili:
  * `--calibrate-sec 0`: salta la fase di calibrazione iniziale.
  * `--offline-backbone`: usa l'encoder locale di fallback senza connettersi a Hugging Face.
  * `--montage 4ch`: attiva la configurazione a 4 elettrodi per Muse 2.
* *(Opzionale)* Per eseguire **solo il ramo DSP** senza REVE:
  ```bash
  python -m tools.run_dsp_realtime --montage 8ch --verbose
  ```

### Terminale 3 — Dashboard Grafica di Monitoraggio OSC
```bash
python -m tools.osc_monitor --port 9000
```

### Audio & Visual (Avvio Manuale)
`main_realtime.py` trasmette automaticamente i pacchetti OSC sulle porte **9000** (JUCE), **57120** (SuperCollider) e **12000** (Processing):

1. **SuperCollider (Audio — Porta `57120`):**
   * Apri `audio_visual/music.scd` nell'IDE di SuperCollider.
   * Avvia il server audio: seleziona `s.boot;` e premi **`Ctrl + Invio`** (`Cmd + Invio` su macOS).
   * Seleziona tutto il file (**`Ctrl + A`**) e premi **`Ctrl + Invio`** per avviare i synth.
   * **Per fermare i suoni:** premi **`Ctrl + .`** (`Cmd + .` su macOS) oppure esegui `s.freeAll;`.
2. **Processing (Visual — Porta `12000`):**
   * Apri `audio_visual/visual/visual.pde` nell'IDE di Processing.
   * Verifica che sia installata la libreria **oscP5** (*Sketch $\rightarrow$ Import Library... $\rightarrow$ Manage Libraries...*).
   * Premi **Run** (triangolo Play).

---

## 5. Strumenti Opzionali (Slider OSC & Selettore Mood MIDI)

### A. GUI Slider OSC per Test Audio/Visivi (`synthetic_slider_gui.py`)
Per isolare singoli parametri o testare valori estremi su SuperCollider / Processing senza avviare l'intera pipeline EEG + LSL:

```bash
python -m sources.synthetic_slider_gui
```

### B. Selettore Mood MIDI (`mood_selector_gui.py`)
Per riprodurre brani MIDI associati ai 7 mood verso i 4 canali synth di `audio_visual/music.scd` (Canali `0=Sub`, `1=Pad`, `2=Lead`, `9=Perc`):

```bash
python mood_midi/mood_selector_gui.py
```

* Legge automaticamente i file in `mood_midi/assets/` (`<mood>.mid` o `mood_bank/<mood>_*.mid`).
* **Nota Windows:** per collegare Python a SuperCollider via MIDI serve una porta MIDI virtuale loopback (es. **loopMIDI**). Crea una porta in loopMIDI, selezionala nel menu a tendina della GUI e avvia `audio_visual/music.scd`.
* Per rigenerare offline nuovi file MIDI con il Multitrack Music Transformer (richiede i pesi scaricati in `mmt_pretrained/` e il repo `mmt/`), usa `mood_midi/mood_mmt_generator.py`.

---

## 6. Verifica e Stress-Test

Prima di una sessione dal vivo o dopo modifiche al codice, esegui lo stress-test end-to-end (~17 secondi), che verifica riposo, blink `180 uV` + flatline (*Sample-and-Hold*), focus e disconnessione/riconnessione LSL:

```bash
python -m tests.stress_test_realtime
```

---

## 7. Mappa dei Messaggi OSC Trasmessi

| Indirizzo OSC | Frequenza | Range | Significato |
| :--- | :---: | :---: | :--- |
| `/eeg/status/quality` | `10 Hz` | `0.0` / `1.0` | `1.0` = segnale pulito; `0.0` = artefatto rilevato (*Sample-and-Hold* attivo) |
| `/eeg/bands/delta` .. `gamma` | `10 Hz` | `[0.0, 1.0]` | Potenza relativa normalizzata delle 5 bande spettrali |
| `/eeg/indices/faa` | `10 Hz` | `[-1.0, 1.0]` | *Frontal Alpha Asymmetry* (approccio / valenza frontale) |
| `/eeg/indices/tbr` | `10 Hz` | `[0.0, 1.0]` | *Theta/Beta Ratio* (rapporto onde lente / controllo esecutivo) |
| `/eeg/states/focus` | `4 Hz` | `[0.0, 1.0]` | Probabilità di concentrazione attiva vs. riposo (REVE + EEGMAT) |
| `/eeg/states/valence` | `4 Hz` | `[0.0, 1.0]` | Piacevolezza emotiva interiore (REVE + DEAP) |
| `/eeg/states/arousal` | `4 Hz` | `[0.0, 1.0]` | Attivazione / energia emotiva interiore (REVE + DEAP) |
| `/eeg/state` | `4 Hz` | `[pos, neg, neu]` | Vettore retrocompatibile a 3 stati per SuperCollider / Processing |
| `/eeg/label` | `4 Hz` | `"POS"/"NEG"/"NEU"` | Etichetta dominante retrocompatibile |

---

## 8. Addestramento da Zero delle Task Head (Opzionale / Avanzato)

Questa sezione serve solo se vuoi ri-addestrare `FocusRestHead` e `AffectiveRegressionHead` (ad esempio per generare i checkpoint a **4 canali** per Muse 2). I checkpoint `8ch` sono già pronti in `checkpoints/`.

### A. Scaricare i Dataset
1. **EEGMAT (PhysioNet — Download automatico via terminale):**
   Scarica i 36 soggetti (`Subject00` – `Subject35`, file `*_1.edf` riposo e `*_2.edf` compito mentale):
   ```bash
   mkdir -p data/eegmat
   wget -r -N -c -np -nH --cut-dirs=4 -A "*.edf" \
     https://physionet.org/files/eegmat/1.0.0/ -P data/eegmat/
   ```
2. **DEAP (Queen Mary University of London — Registrazione gratuita):**
   * Scarica `data_preprocessed_python.zip` dal portale ufficiale DEAP.
   * Estrai i 32 file **`s01.dat` – `s32.dat`** in `data/deap/`.

### B. Preprocessing e Training (LOSO)
```bash
# Montaggio 8 canali
python -m training.prepare_deap --raw-dir data/deap --montage 8ch
python -m training.prepare_eegmat --raw-dir data/eegmat --montage 8ch
python -m training.train_heads --montage 8ch

# Montaggio 4 canali (Muse 2: AF7, AF8, TP9, TP10)
python -m training.prepare_deap --raw-dir data/deap --montage 4ch
python -m training.prepare_eegmat --raw-dir data/eegmat --montage 4ch
python -m training.train_heads --montage 4ch
```
