# NeuroSoundscape (`Mindstate`) — Real-Time EEG Affective & Cognitive Engine

Sistema di inferenza neurofisiologica e affettiva in tempo reale progettato per installazioni audiovisive interattive. L'architettura elabora in parallelo i segnali EEG su due rami complementari:

* **Ramo A — DSP Diretto (`10 Hz` / `100 ms`):** Filtraggio causale, controllo artefatti con protezione *Sample-and-Hold*, stima spettrale (PSD di Welch) sulle 5 bande (`Delta`, `Theta`, `Alpha`, `Beta`, `Gamma`) e calcolo degli indici `FAA` (*Frontal Alpha Asymmetry*) e `TBR` (*Theta/Beta Ratio*).
* **Ramo B — Foundation Model AI (`4 Hz` / `250 ms`):** Encoder spazio-temporale pre-addestrato `brain-bzh/reve-base` (congelato) abbinato a due *Task Head* leggere per stimare continuamente **Focus/Rest**, **Valence** e **Arousal**.
* **Connettività OSC Multi-Target:** Trasmissione simultanea via UDP verso **JUCE** (porta `9000`), **SuperCollider** (porta `57120`) e **Processing** (porta `12000`), mantenendo la retrocompatibilità con `/eeg/state` e `/eeg/label`.

---

## 1. Setup dell'Ambiente

Assicurati di utilizzare **Python 3.10+** e installa tutte le dipendenze necessarie:

```bash
# Crea e attiva l'ambiente virtuale (consigliato)
python -m venv .venv

# Su Windows:
.venv\Scripts\activate
# Su Linux / macOS:
source .venv/bin/activate

# Installa i pacchetti richiesti
pip install -r requirements.txt
pip install einops>=0.7.0 pylsl python-osc matplotlib scipy scikit-learn pyyaml mne transformers huggingface_hub
```

*(Nota: al primo avvio senza `--offline-backbone`, Hugging Face scaricherà automaticamente i pesi di `brain-bzh/reve-base` e `brain-bzh/reve-positions`).*

---

## 2. Download e Preparazione dei Dataset (Milestone 3 & 4)

Per addestrare le due *Task Head* (`FocusRestHead` e `AffectiveRegressionHead`) servono i dataset **EEGMAT** (carico cognitivo / calcolo mentale) e **DEAP** (emozioni Valence/Arousal).

### A. Scaricare i Dataset
1. **EEGMAT (PhysioNet — Download automatico via terminale):**
   Puoi scaricare direttamente i 36 soggetti (`Subject00` – `Subject35`, file `*_1.edf` riposo e `*_2.edf` compito mentale) usando `wget` oppure il pacchetto `wfdb`:
   ```bash
   mkdir -p data/eegmat
   # Scarica tutti i file .edf da PhysioNet:
   wget -r -N -c -np -nH --cut-dirs=4 -A "*.edf" \
     https://physionet.org/files/eegmat/1.0.0/ -P data/eegmat/
   ```
2. **DEAP (Queen Mary University of London — Richiede registrazione gratuita):**
   * Richiedi l'accesso sul portale ufficiale DEAP e scarica l'archivio **`data_preprocessed_python.zip`**.
   * Estrai i 32 file **`s01.dat` – `s32.dat`** dentro la cartella `data/deap/`.

### B. Preprocessing e Addestramento delle Task Head
Esegui il preprocessing causale e l'addestramento con validazione *Leave-One-Subject-Out* (LOSO) per il montaggio a **8 canali** (e opzionalmente a **4 canali** per **Muse 2**):

```bash
# 1. Prepara i tensori preprocessati (200 Hz, filtro causale 1-45 Hz + CAR)
python -m training.prepare_deap --raw-dir data/deap --montage 8ch
python -m training.prepare_eegmat --raw-dir data/eegmat --montage 8ch

# 2. Addestra le Task Head sopra REVE congelato (salva in checkpoints/)
python -m training.train_heads --montage 8ch

# (Opzionale) Ripeti per il montaggio a 4 canali (Muse 2: AF7, AF8, TP9, TP10)
python -m training.prepare_deap --raw-dir data/deap --montage 4ch
python -m training.prepare_eegmat --raw-dir data/eegmat --montage 4ch
python -m training.train_heads --montage 4ch
```

---

## 3. Suite di Test e Verifica (Integrità e Robustezza)

Prima di una sessione dal vivo o dopo modifiche al codice, esegui questi test per verificare l'intera pipeline:

```bash
# 1. Test unitario dei moduli DSP, ArtifactGate, RingBuffer, REVE e OSC
python verify_pipeline.py

# 2. Stress-test di robustezza in tempo reale (~17 secondi):
# Verifica riposo -> blink 180 uV + flatline (Sample-and-Hold) -> focus -> disconnessione/riconnessione LSL
python -m tests.stress_test_realtime
```

---

## 4. Esecuzione del Sistema Completo dal Vivo

Apri **3 terminali** nella root `Mindstate-main/` (con `.venv` attivo):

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
  *(In questo caso imposta `stream_name` in `config/pipeline_params.yaml` sul nome dello stream Muse e avvia `main_realtime.py` con `--montage 4ch`)*.

### Terminale 2 — Motore EEG Unificato (`main_realtime.py`)
```bash
# Avvio standard con checkpoint addestrati e 15s di calibrazione iniziale a riposo
python main_realtime.py --montage 8ch --calibrate-sec 15 --verbose
```
* Flag utili:
  * `--calibrate-sec 0`: salta la fase di calibrazione iniziale.
  * `--offline-backbone`: usa l'encoder locale di fallback senza connettersi a Hugging Face.
  * `--montage 4ch`: attiva la configurazione a 4 elettrodi per Muse 2.

### Terminale 3 — Dashboard Grafica di Monitoraggio OSC
```bash
python -m tools.osc_monitor --port 9000
```

---

## 5. Avvio della Parte Audio e Visiva (SuperCollider & Processing)

`main_realtime.py` invia automaticamente tutti i pacchetti OSC in parallelo sulle porte **9000** (JUCE), **57120** (SuperCollider) e **12000** (Processing):

1. **SuperCollider (Audio — Porta `57120`):**
   * Apri `core/src/music.scd` nell'IDE di SuperCollider.
   * Avvia il server audio: seleziona `s.boot;` e premi **`Ctrl + Invio`** (`Cmd + Invio` su macOS).
   * Seleziona tutto il file (**`Ctrl + A`**) e premi **`Ctrl + Invio`** per avviare i synth.
   * **Per fermare i suoni:** premi **`Ctrl + .`** (`Cmd + .` su macOS) oppure esegui `s.freeAll;`.
2. **Processing (Visual — Porta `12000`):**
   * Apri `core/src/visual.pde` nell'IDE di Processing.
   * Verifica che sia installata la libreria **oscP5** (*Sketch $\rightarrow$ Import Library... $\rightarrow$ Manage Libraries...*).
   * Premi **Run** (triangolo Play).

---

## 6. Mappa dei Messaggi OSC Trasmessi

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