#!/usr/bin/env bash
# ============================================================================
#  Mindstate / NeuroSoundscape - Start All Applications (macOS)
#
#  macOS version of start_apps.bat: same options, same behaviour.
#
#  Usage:   bash start_apps.sh [options]
#           (or ./start_apps.sh after running  chmod +x start_apps.sh  once)
#
#  Launches (as background processes of THIS terminal):
#    1. SuperCollider  (audio_visual/music.scd on UDP 57120)
#    2. Processing     (audio_visual/dashboard/dashboard.pde on UDP 12000)
#    3. Source         (LSL Replayer: synthetic / deap / eegmat, or Slider GUI, or live external LSL)
#    4. EEG Engine     (main_realtime.py - skipped in slider mode)
#    5. Webcam Mood    (mood_midi/webcam_mood_local.py -> MIDI to SuperCollider + /cam/frame to Processing)
#    (Optional: Matplotlib OSC Monitor via --monitor)
#
#  The output of every app goes to  logs/<app>.log
#  To watch them live, in another terminal:   tail -f logs/*.log
#  Press ENTER (or Ctrl+C) in this terminal to stop everything.
#
#  Options:
#    --mode <name>     EEG source: synthetic (default), deap, eegmat, slider, live
#    --file <path>     Dataset file path (required for --mode deap or --mode eegmat)
#    --preset <name>   SuperCollider soundscape: default, ambient, strings, cyber, choir, lofi
#    --4ch             Use 4-channel montage instead of 8ch
#    --offline         Pass --offline-backbone to main_realtime.py
#    --no-calibrate    Set --calibrate-sec 0
#    --no-artifacts    Disable --inject-artifacts in synthetic lsl_replayer
#    --monitor         Also start Matplotlib OSC Monitor (off by default to save CPU/RAM)
#    --no-monitor      Do not start OSC Monitor (default)
#    --no-sc           Do not start SuperCollider
#    --no-camera       Do not start Webcam Mood controller
#    --processing      Start Processing dashboard (default)
#    --no-processing   Do not start Processing
#    --dry-run         Print commands without launching anything
#
#  Where it looks for the apps (override with environment variables):
#    SuperCollider : SCLANG=/path/to/sclang, else PATH, else /Applications/SuperCollider.app
#    Processing    : PROCESSING_HOME=/path/to/Processing.app, else PATH (processing-java),
#                    else /Applications/Processing*.app
#                    Processing <= 4.3 -> processing-java --sketch=... --run
#                    Processing >= 4.4 -> Processing.app/Contents/MacOS/Processing cli --sketch=... --run
#
#  macOS notes:
#    - The first time, macOS asks to allow camera access for Terminal (webcam mood).
#    - MIDI: use the built-in "IAC Driver" (Audio MIDI Setup > Window > Show MIDI Studio >
#      IAC Driver > "Device is online"); webcam_mood_local.py picks it automatically.
#
#  Written for the bash 3.2 that ships with macOS (no bash 4 features).
# ============================================================================

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VENV_PY="$ROOT_DIR/.venv/bin/python"
LOG_DIR="$ROOT_DIR/logs"
TMP_BASE="${TMPDIR:-/tmp}"
TMP_BASE="${TMP_BASE%/}"

SOURCE_MODE="synthetic"
DATA_FILE=""
SOUND_PRESET="default"
MONTAGE="8ch"
CALIBRATE_SEC="15"
ARTIFACTS_FLAG="--inject-artifacts"
OFFLINE_FLAG=""
RUN_MONITOR=0
RUN_SC=1
RUN_PROCESSING=1
RUN_CAMERA=1
DRY_RUN=0

# python output goes straight to the log files (no buffering)
export PYTHONUNBUFFERED=1

lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }
die()   { echo "[ERROR] $*" >&2; exit 1; }

show_help() {
    cat <<'EOF'
Usage: bash start_apps.sh [--mode synthetic|deap|eegmat|slider|live] [--file <path>]
                          [--preset default|ambient|strings|cyber|choir|lofi] [--4ch] [--offline]
                          [--no-calibrate] [--no-artifacts] [--monitor] [--no-sc] [--no-camera]
                          [--no-processing] [--dry-run]

Examples:
  bash start_apps.sh
  bash start_apps.sh --preset ambient
  bash start_apps.sh --mode slider --preset strings
  bash start_apps.sh --mode deap --file data/deap/sample_deap_01.dat --preset choir
  bash start_apps.sh --mode eegmat --file data/eegmat/Subject00_2.edf --preset cyber
  bash start_apps.sh --mode live --4ch --preset lofi
  bash start_apps.sh --dry-run
EOF
}

# --- Parse arguments (case-insensitive, like the .bat) ---
while [ $# -gt 0 ]; do
    case "$(lower "$1")" in
        --mode)
            [ $# -ge 2 ] || die "Missing value for --mode. Expected: synthetic, deap, eegmat, slider, or live."
            SOURCE_MODE="$(lower "$2")"; shift 2; continue ;;
        --file)
            [ $# -ge 2 ] || die "Missing value for --file. Provide a path to a DEAP (.dat/.bdf) or EEGMAT (.edf) file."
            DATA_FILE="$2"; shift 2; continue ;;
        --preset)
            [ $# -ge 2 ] || die "Missing value for --preset. Expected: default, ambient, strings, cyber, choir, or lofi."
            SOUND_PRESET="$(lower "$2")"; shift 2; continue ;;
        --4ch)           MONTAGE="4ch" ;;
        --offline)       OFFLINE_FLAG="--offline-backbone" ;;
        --no-calibrate)  CALIBRATE_SEC="0" ;;
        --no-artifacts)  ARTIFACTS_FLAG="" ;;
        --monitor)       RUN_MONITOR=1 ;;
        --no-monitor)    RUN_MONITOR=0 ;;
        --no-sc)         RUN_SC=0 ;;
        --no-camera)     RUN_CAMERA=0 ;;
        --processing)    RUN_PROCESSING=1 ;;
        --no-processing) RUN_PROCESSING=0 ;;
        --dry-run)       DRY_RUN=1 ;;
        -h|--help)       show_help; exit 0 ;;
        *)               echo "[WARN] Unknown option ignored: $1" ;;
    esac
    shift
done

# --- Validate source mode ---
case "$SOURCE_MODE" in
    synthetic|deap|eegmat|slider|live) ;;
    *) die "Unknown --mode \"$SOURCE_MODE\". Valid options: synthetic, deap, eegmat, slider, live." ;;
esac

# --- Validate sound preset ---
case "$SOUND_PRESET" in
    default) SC_SCRIPT="$ROOT_DIR/audio_visual/music.scd" ;;
    ambient|strings|cyber|choir|lofi) SC_SCRIPT="$ROOT_DIR/audio_visual/presets/music_$SOUND_PRESET.scd" ;;
    *) die "Unknown --preset \"$SOUND_PRESET\". Valid options: default, ambient, strings, cyber, choir, lofi." ;;
esac

# --- Dataset file (deap / eegmat) ---
if [ "$SOURCE_MODE" = "deap" ] || [ "$SOURCE_MODE" = "eegmat" ]; then
    if [ -z "$DATA_FILE" ]; then
        echo "[ERROR] --mode $SOURCE_MODE requires --file <path>." >&2
        [ "$SOURCE_MODE" = "deap" ]   && echo "Example: bash start_apps.sh --mode deap --file data/deap/sample_deap_01.dat" >&2
        [ "$SOURCE_MODE" = "eegmat" ] && echo "Example: bash start_apps.sh --mode eegmat --file data/eegmat/Subject00_2.edf" >&2
        exit 1
    fi
    if [ -f "$DATA_FILE" ]; then
        # absolute path: the apps are started from the project folder, not from where you are
        DATA_FILE="$(cd "$(dirname "$DATA_FILE")" && pwd)/$(basename "$DATA_FILE")"
    elif [ "$DRY_RUN" = "1" ]; then
        echo "[WARN] Dataset file not found yet: $DATA_FILE"
    else
        die "Dataset file not found: $DATA_FILE"
    fi
fi

# --- Virtual environment ---
if [ ! -x "$VENV_PY" ]; then
    if [ "$DRY_RUN" = "1" ]; then
        echo "[WARN] Virtual environment not found yet at: $VENV_PY"
    else
        echo "[ERROR] Virtual environment not found at: $VENV_PY" >&2
        echo "Run:  python3 -m venv .venv && .venv/bin/python -m pip install -r requirements.txt" >&2
        exit 1
    fi
fi

# --- Locate SuperCollider (sclang) ---
SCLANG="${SCLANG:-}"
if [ -z "$SCLANG" ] && command -v sclang >/dev/null 2>&1; then
    SCLANG="$(command -v sclang)"
fi
if [ -z "$SCLANG" ]; then
    for app in "/Applications/SuperCollider.app" "$HOME/Applications/SuperCollider.app" /Applications/SuperCollider*/SuperCollider.app; do
        if [ -x "$app/Contents/MacOS/sclang" ]; then SCLANG="$app/Contents/MacOS/sclang"; break; fi
    done
fi
SC_DIR=""
[ -n "$SCLANG" ] && SC_DIR="$(dirname "$SCLANG")"

# --- Locate Processing ---
# PROC_CMD = the command (as a list) that runs a sketch, without the --sketch/--run part
PROC_CMD=()
find_processing_in() {   # $1 = a Processing.app (or a folder that contains one)
    local app="$1"
    [ ${#PROC_CMD[@]} -gt 0 ] && return 0
    [ -d "$app/Processing.app" ] && app="$app/Processing.app"
    if [ -x "$app/Contents/MacOS/processing-java" ]; then
        PROC_CMD=("$app/Contents/MacOS/processing-java")          # Processing <= 4.3
    elif [ -x "$app/Contents/MacOS/Processing" ]; then
        PROC_CMD=("$app/Contents/MacOS/Processing" cli)           # Processing >= 4.4
    fi
    return 0
}
[ -n "${PROCESSING_HOME:-}" ] && find_processing_in "$PROCESSING_HOME"
if [ ${#PROC_CMD[@]} -eq 0 ] && command -v processing-java >/dev/null 2>&1; then
    PROC_CMD=("$(command -v processing-java)")
fi
if [ ${#PROC_CMD[@]} -eq 0 ]; then
    for app in "/Applications/Processing.app" "$HOME/Applications/Processing.app" /Applications/Processing*.app "$HOME"/Applications/Processing*.app; do
        [ -d "$app" ] && find_processing_in "$app"
    done
fi

# --- Summary ---
echo "============================================================================"
echo " Mindstate / NeuroSoundscape - Starting All Applications (macOS)"
echo "============================================================================"
echo " Project root   : $ROOT_DIR"
echo " Python (.venv) : $VENV_PY"
echo " Source mode    : $SOURCE_MODE"
echo " Sound preset   : $SOUND_PRESET"
[ -n "$DATA_FILE" ] && echo " Dataset file   : $DATA_FILE"
if [ "$SOURCE_MODE" != "slider" ]; then
    echo " Montage        : $MONTAGE"
    echo " Calibration    : ${CALIBRATE_SEC}s"
fi
echo " SuperCollider  : ${SCLANG:-NOT FOUND}"
if [ ${#PROC_CMD[@]} -gt 0 ]; then echo " Processing CLI : ${PROC_CMD[*]}"; else echo " Processing CLI : NOT FOUND"; fi
echo "============================================================================"
echo

# --- Build commands based on --mode ---
RUN_LSL=0; RUN_ENGINE=0; RUN_SLIDER=0
case "$SOURCE_MODE" in
    synthetic)
        RUN_LSL=1; RUN_ENGINE=1
        CMD_LSL=("$VENV_PY" -m sources.lsl_replayer --mode synthetic --montage "$MONTAGE")
        [ -n "$ARTIFACTS_FLAG" ] && CMD_LSL+=("$ARTIFACTS_FLAG") ;;
    deap|eegmat)
        RUN_LSL=1; RUN_ENGINE=1
        CMD_LSL=("$VENV_PY" -m sources.lsl_replayer --mode "$SOURCE_MODE" --file "$DATA_FILE" --montage "$MONTAGE") ;;
    live)
        RUN_ENGINE=1 ;;
    slider)
        RUN_SLIDER=1
        CMD_SLIDER=("$VENV_PY" -m sources.synthetic_slider_gui) ;;
esac

CMD_ENGINE=("$VENV_PY" "$ROOT_DIR/main_realtime.py" --montage "$MONTAGE" --calibrate-sec "$CALIBRATE_SEC" --verbose)
[ -n "$OFFLINE_FLAG" ] && CMD_ENGINE+=("$OFFLINE_FLAG")
CMD_MONITOR=("$VENV_PY" -m tools.osc_monitor --port 9000)
CMD_CAMERA=("$VENV_PY" "$ROOT_DIR/mood_midi/webcam_mood_local.py")
SC_TEMP_SCRIPT="$TMP_BASE/mindstate_music.scd"
SKETCH_DIR="$ROOT_DIR/audio_visual/dashboard"
CMD_SC=("$SCLANG" "$SC_TEMP_SCRIPT")
CMD_PROC=("${PROC_CMD[@]}" "--sketch=$SKETCH_DIR" --run)

show_cmd() { printf '   '; printf '%q ' "$@"; echo; }

if [ "$DRY_RUN" = "1" ]; then
    if [ "$RUN_LSL" = "1" ];    then echo "[DRY RUN] LSL Replayer ($SOURCE_MODE):"; show_cmd "${CMD_LSL[@]}"; fi
    if [ "$SOURCE_MODE" = "live" ]; then echo "[DRY RUN] External LSL stream expected (e.g. muselsl stream)"; fi
    if [ "$RUN_ENGINE" = "1" ]; then echo "[DRY RUN] EEG Engine:"; show_cmd "${CMD_ENGINE[@]}"; fi
    if [ "$RUN_SLIDER" = "1" ]; then echo "[DRY RUN] Synthetic OSC Slider GUI:"; show_cmd "${CMD_SLIDER[@]}"; fi
    if [ "$RUN_MONITOR" = "1" ]; then echo "[DRY RUN] OSC Monitor:"; show_cmd "${CMD_MONITOR[@]}"; fi
    if [ "$RUN_CAMERA" = "1" ]; then echo "[DRY RUN] Webcam Mood (MIDI -> SuperCollider):"; show_cmd "${CMD_CAMERA[@]}"; fi
    if [ "$RUN_SC" = "1" ]; then
        if [ -n "$SCLANG" ]; then
            echo "[DRY RUN] SuperCollider (UDP 57120):"
            show_cmd cp "$SC_SCRIPT" "$SC_TEMP_SCRIPT"
            show_cmd "${CMD_SC[@]}"
        else
            echo "[DRY RUN] SuperCollider: skipped (sclang not found)"
        fi
    fi
    if [ "$RUN_PROCESSING" = "1" ]; then
        if [ ${#PROC_CMD[@]} -gt 0 ]; then echo "[DRY RUN] Processing (UDP 12000):"; show_cmd "${CMD_PROC[@]}"
        else echo "[DRY RUN] Processing: skipped (Processing not found)"; fi
    fi
    exit 0
fi

# --- Launching and stopping ---
mkdir -p "$LOG_DIR"
PIDS=()

# launch <name> <working dir> <command...>: starts it in background, output -> logs/<name>.log
launch() {
    local name="$1" dir="$2"
    shift 2
    ( cd "$dir" && exec "$@" ) >"$LOG_DIR/$name.log" 2>&1 &
    PIDS+=($!)
    echo "      PID $!  ->  logs/$name.log"
}

# kills a process and all its children (e.g. Processing -> java, sclang -> scsynth)
kill_tree() {
    local child
    for child in $(pgrep -P "$1" 2>/dev/null); do kill_tree "$child"; done
    kill "$1" 2>/dev/null
}

STARTED_SC=0
STOPPED=0
cleanup() {
    [ "$STOPPED" = "1" ] && return
    STOPPED=1
    echo
    echo "Stopping Mindstate applications..."
    local p
    for p in "${PIDS[@]}"; do kill_tree "$p"; done
    sleep 1
    for p in "${PIDS[@]}"; do kill -9 "$p" 2>/dev/null; done
    if [ "$STARTED_SC" = "1" ]; then
        pkill -x scsynth 2>/dev/null
        pkill -x sclang 2>/dev/null
    fi
    echo "Done."
}
trap 'cleanup; exit 0' INT TERM

# --- 1. SuperCollider (Audio - Port 57120) ---
if [ "$RUN_SC" = "1" ]; then
    if [ -n "$SCLANG" ]; then
        if [ -f "$SC_SCRIPT" ]; then
            echo "[1/6] Starting SuperCollider (preset: $SOUND_PRESET on port 57120)..."
            cp "$SC_SCRIPT" "$SC_TEMP_SCRIPT"
            launch supercollider "$SC_DIR" "${CMD_SC[@]}"
            STARTED_SC=1
            sleep 2
        else
            echo "[WARN] SuperCollider script not found: $SC_SCRIPT"
        fi
    else
        echo "[WARN] SuperCollider (sclang) not found. Open audio_visual/music.scd manually."
    fi
fi

# --- 2. Processing (Dashboard - Port 12000) ---
if [ "$RUN_PROCESSING" = "1" ]; then
    if [ ${#PROC_CMD[@]} -gt 0 ]; then
        if [ -f "$SKETCH_DIR/dashboard.pde" ]; then
            echo "[2/6] Starting Processing Dashboard (audio_visual/dashboard on port 12000)..."
            launch processing "$ROOT_DIR" "${CMD_PROC[@]}"
        else
            echo "[WARN] Processing sketch not found: $SKETCH_DIR/dashboard.pde"
        fi
    else
        echo "[WARN] Processing not found. Open audio_visual/dashboard/dashboard.pde manually."
    fi
fi

# --- 3. Source (LSL Replayer or Slider GUI) ---
if [ "$RUN_LSL" = "1" ]; then
    echo "[3/6] Starting LSL Replayer ($SOURCE_MODE $MONTAGE)..."
    launch lsl_replayer "$ROOT_DIR" "${CMD_LSL[@]}"
    sleep 2
fi
if [ "$SOURCE_MODE" = "live" ]; then
    echo "[3/6] Live mode: waiting for external LSL stream (e.g. Muse 2 / muselsl)..."
fi
if [ "$RUN_SLIDER" = "1" ]; then
    echo "[3/6] Starting Synthetic OSC Slider GUI..."
    launch slider_gui "$ROOT_DIR" "${CMD_SLIDER[@]}"
fi

# --- 4. Unified EEG Engine ---
if [ "$RUN_ENGINE" = "1" ]; then
    echo "[4/6] Starting Unified EEG Engine (main_realtime.py)..."
    launch eeg_engine "$ROOT_DIR" "${CMD_ENGINE[@]}"
fi

# --- 5. OSC Monitor Dashboard ---
if [ "$RUN_MONITOR" = "1" ]; then
    echo "[5/6] Starting OSC Monitor Dashboard (port 9000)..."
    launch osc_monitor "$ROOT_DIR" "${CMD_MONITOR[@]}"
fi

# --- 6. Webcam Mood -> MIDI Controller ---
if [ "$RUN_CAMERA" = "1" ]; then
    if [ -f "$ROOT_DIR/mood_midi/webcam_mood_local.py" ]; then
        # check that the webcam libraries are installed (without importing them: tensorflow is slow)
        if ! "$VENV_PY" -c "import importlib.util as u, sys; sys.exit(0 if all(u.find_spec(m) for m in ('cv2', 'deepface', 'tensorflow')) else 1)" >/dev/null 2>&1; then
            echo "[WARN] Webcam Mood skipped: opencv-python / deepface / tensorflow are not installed in .venv."
            echo "       Run:  .venv/bin/python -m pip install -r requirements.txt"
        else
            echo "[6/6] Starting Webcam Mood controller (mood_midi/webcam_mood_local.py)..."
            launch webcam_mood "$ROOT_DIR" "${CMD_CAMERA[@]}"
        fi
    else
        echo "[WARN] Webcam Mood script not found: $ROOT_DIR/mood_midi/webcam_mood_local.py"
    fi
fi

echo
echo "============================================================================"
echo " All requested applications have been launched!"
echo " - Source mode   : $SOURCE_MODE"
[ "$RUN_MONITOR" = "1" ]    && echo " - OSC Monitor   : UDP 9000"
echo " - SuperCollider : UDP 57120"
[ "$RUN_CAMERA" = "1" ]     && echo " - Webcam Mood   : MIDI -> SuperCollider"
[ "$RUN_PROCESSING" = "1" ] && echo " - Processing    : UDP 12000"
echo
echo " Logs: $LOG_DIR   (live view:  tail -f logs/*.log)"
echo " Press ENTER (or Ctrl+C) in THIS terminal to stop all Mindstate apps..."
echo "============================================================================"
read -r _
cleanup
exit 0
