@echo off
setlocal EnableExtensions EnableDelayedExpansion

REM ============================================================================
REM  Mindstate / NeuroSoundscape - Start All Applications (from README.md)
REM
REM  Launches:
REM    1. SuperCollider  (audio_visual\music.scd on UDP 57120)
REM    2. Processing     (audio_visual\dashboard\dashboard.pde on UDP 12000)
REM    3. Source         (LSL Replayer: synthetic / deap / eegmat, or Slider GUI, or live external LSL)
REM    4. EEG Engine     (main_realtime.py - skipped in slider mode)
REM    5. Webcam Mood    (mood_midi\webcam_mood_local.py -> MIDI to SuperCollider + /cam/frame to Processing)
REM    (Optional: Matplotlib OSC Monitor via --monitor)
REM
REM  Optional flags:
REM    --mode <name>     EEG source: synthetic (default), deap, eegmat, slider, live
REM    --file <path>     Dataset file path (required for --mode deap or --mode eegmat)
REM    --preset <name>   SuperCollider soundscape: default, ambient, strings, cyber, choir, lofi
REM    --4ch             Use 4-channel montage instead of 8ch
REM    --offline         Pass --offline-backbone to main_realtime.py
REM    --no-calibrate    Set --calibrate-sec 0
REM    --no-artifacts    Disable --inject-artifacts in synthetic lsl_replayer
REM    --monitor         Also start Matplotlib OSC Monitor (disabled by default to save CPU/RAM)
REM    --no-monitor      Do not start OSC Monitor (default)
REM    --no-sc           Do not start SuperCollider
REM    --no-camera       Do not start Webcam Mood MIDI controller
REM    --processing      Start Processing dashboard (default)
REM    --no-processing   Do not start Processing
REM    --dry-run         Print commands without launching anything
REM ============================================================================

set "ROOT_DIR=%~dp0"
if "%ROOT_DIR:~-1%"=="\" set "ROOT_DIR=%ROOT_DIR:~0,-1%"

set "VENV_PY=%ROOT_DIR%\.venv\Scripts\python.exe"
set "SOURCE_MODE=synthetic"
set "DATA_FILE="
set "SOUND_PRESET=default"
set "MONTAGE=8ch"
set "CALIBRATE_SEC=15"
set "ARTIFACTS_FLAG=--inject-artifacts"
set "OFFLINE_FLAG="
set "RUN_MONITOR=0"
set "RUN_SC=1"
set "RUN_PROCESSING=1" 
set "RUN_CAMERA=1"
set "DRY_RUN=0"

:parse_args
if "%~1"=="" goto :args_done
if /I "%~1"=="--mode" (
    if "%~2"=="" (
        echo [ERROR] Missing value for --mode. Expected: synthetic, deap, eegmat, slider, or live.
        exit /b 1
    )
    set "SOURCE_MODE=%~2"
    shift
    shift
    goto :parse_args
)
if /I "%~1"=="--file" (
    if "%~2"=="" (
        echo [ERROR] Missing value for --file. Provide a path to a DEAP ^(.dat/.bdf^) or EEGMAT ^(.edf^) file.
        exit /b 1
    )
    set "DATA_FILE=%~2"
    shift
    shift
    goto :parse_args
)
if /I "%~1"=="--preset" (
    if "%~2"=="" (
        echo [ERROR] Missing value for --preset. Expected: default, ambient, strings, cyber, choir, or lofi.
        exit /b 1
    )
    set "SOUND_PRESET=%~2"
    shift
    shift
    goto :parse_args
)
if /I "%~1"=="--4ch"           set "MONTAGE=4ch"
if /I "%~1"=="--offline"       set "OFFLINE_FLAG=--offline-backbone"
if /I "%~1"=="--no-calibrate"  set "CALIBRATE_SEC=0"
if /I "%~1"=="--no-artifacts"  set "ARTIFACTS_FLAG="
if /I "%~1"=="--monitor"       set "RUN_MONITOR=1"
if /I "%~1"=="--no-monitor"    set "RUN_MONITOR=0"
if /I "%~1"=="--no-sc"         set "RUN_SC=0"
if /I "%~1"=="--no-camera"     set "RUN_CAMERA=0"
if /I "%~1"=="--processing"    set "RUN_PROCESSING=1"
if /I "%~1"=="--no-processing" set "RUN_PROCESSING=0"
if /I "%~1"=="--dry-run"       set "DRY_RUN=1"
if /I "%~1"=="--help"          goto :show_help
if /I "%~1"=="-h"              goto :show_help
shift
goto :parse_args

:show_help
echo Usage: start_apps.bat [--mode synthetic^|deap^|eegmat^|slider^|live] [--file ^<path^>] [--preset default^|ambient^|strings^|cyber^|choir^|lofi] [--4ch] [--offline] [--no-calibrate] [--no-artifacts] [--no-monitor] [--no-sc] [--no-camera] [--processing] [--dry-run]
echo.
echo Examples:
echo   start_apps.bat
echo   start_apps.bat --preset ambient
echo   start_apps.bat --mode slider --preset strings
echo   start_apps.bat --mode deap --file data\deap\s01.dat --preset choir
echo   start_apps.bat --mode eegmat --file data\eegmat\Subject00_2.edf --preset cyber
echo   start_apps.bat --mode live --4ch --preset lofi
exit /b 0

:args_done
REM --- Validate source mode ---
set "VALID_MODE=0"
if /I "%SOURCE_MODE%"=="synthetic" set "VALID_MODE=1" & set "SOURCE_MODE=synthetic"
if /I "%SOURCE_MODE%"=="deap"      set "VALID_MODE=1" & set "SOURCE_MODE=deap"
if /I "%SOURCE_MODE%"=="eegmat"    set "VALID_MODE=1" & set "SOURCE_MODE=eegmat"
if /I "%SOURCE_MODE%"=="slider"    set "VALID_MODE=1" & set "SOURCE_MODE=slider"
if /I "%SOURCE_MODE%"=="live"      set "VALID_MODE=1" & set "SOURCE_MODE=live"

if "%VALID_MODE%"=="0" (
    echo [ERROR] Unknown --mode "%SOURCE_MODE%". Valid options: synthetic, deap, eegmat, slider, live.
    exit /b 1
)

REM --- Validate sound preset ---
set "VALID_PRESET=0"
if /I "%SOUND_PRESET%"=="default" set "VALID_PRESET=1" & set "SOUND_PRESET=default" & set "SC_SCRIPT=%ROOT_DIR%\audio_visual\music.scd"
if /I "%SOUND_PRESET%"=="ambient" set "VALID_PRESET=1" & set "SOUND_PRESET=ambient" & set "SC_SCRIPT=%ROOT_DIR%\audio_visual\presets\music_ambient.scd"
if /I "%SOUND_PRESET%"=="strings" set "VALID_PRESET=1" & set "SOUND_PRESET=strings" & set "SC_SCRIPT=%ROOT_DIR%\audio_visual\presets\music_strings.scd"
if /I "%SOUND_PRESET%"=="cyber"   set "VALID_PRESET=1" & set "SOUND_PRESET=cyber"   & set "SC_SCRIPT=%ROOT_DIR%\audio_visual\presets\music_cyber.scd"
if /I "%SOUND_PRESET%"=="choir"   set "VALID_PRESET=1" & set "SOUND_PRESET=choir"   & set "SC_SCRIPT=%ROOT_DIR%\audio_visual\presets\music_choir.scd"
if /I "%SOUND_PRESET%"=="lofi"    set "VALID_PRESET=1" & set "SOUND_PRESET=lofi"    & set "SC_SCRIPT=%ROOT_DIR%\audio_visual\presets\music_lofi.scd"

if "%VALID_PRESET%"=="0" (
    echo [ERROR] Unknown --preset "%SOUND_PRESET%". Valid options: default, ambient, strings, cyber, choir, lofi.
    exit /b 1
)

if "%SOURCE_MODE%"=="deap" goto :check_data_file
if "%SOURCE_MODE%"=="eegmat" goto :check_data_file
goto :data_file_ok

:check_data_file
if not defined DATA_FILE (
    echo [ERROR] --mode %SOURCE_MODE% requires --file ^<path^>.
    if "%SOURCE_MODE%"=="deap"   echo Example: start_apps.bat --mode deap --file data\deap\s01.dat
    if "%SOURCE_MODE%"=="eegmat" echo Example: start_apps.bat --mode eegmat --file data\eegmat\Subject00_2.edf
    exit /b 1
)
if not exist "%DATA_FILE%" (
    if "%DRY_RUN%"=="1" (
        echo [WARN] Dataset file not found yet: %DATA_FILE%
    ) else (
        echo [ERROR] Dataset file not found: %DATA_FILE%
        exit /b 1
    )
)

:data_file_ok
if not exist "%VENV_PY%" (
    if "%DRY_RUN%"=="1" (
        echo [WARN] Virtual environment not found yet at: %VENV_PY%
    ) else (
        echo [ERROR] Virtual environment not found at: %VENV_PY%
        echo Run "python -m venv .venv" and install requirements first.
        exit /b 1
    )
)

REM --- Locate SuperCollider (sclang.exe) ---
set "SCLANG="
for /f "delims=" %%I in ('where sclang.exe 2^>nul') do if not defined SCLANG set "SCLANG=%%I"
if not defined SCLANG (
    for /d %%D in ("C:\Program Files\SuperCollider*") do (
        if exist "%%~D\sclang.exe" set "SCLANG=%%~D\sclang.exe"
    )
)
if not defined SCLANG (
    for /d %%D in ("C:\Program Files (x86)\SuperCollider*") do (
        if exist "%%~D\sclang.exe" set "SCLANG=%%~D\sclang.exe"
    )
)

if defined SCLANG (
    for %%I in ("%SCLANG%") do set "SC_DIR=%%~dpI"
    if "!SC_DIR:~-1!"=="\" set "SC_DIR=!SC_DIR:~0,-1!"
)

REM --- Locate Processing ---
REM Processing <= 4.3 ha "processing-java.exe":  processing-java.exe --sketch=... --run
REM Processing >= 4.4 non ce l'ha piu' e usa l'exe principale:  Processing.exe cli --sketch=... --run
REM PROCESSING_CLI contiene gia' le virgolette (il percorso puo' avere spazi) ed eventualmente "cli".
REM Ordine di ricerca:
REM   1. variabile d'ambiente PROCESSING_HOME (cartella di Processing), se l'hai impostata
REM   2. PATH di sistema
REM   3. cartelle di installazione standard (Program Files, Program Files x86, AppData, cartella utente)
set "PROCESSING_CLI="
if defined PROCESSING_HOME call :find_processing_in "%PROCESSING_HOME%"
if not defined PROCESSING_CLI for /f "delims=" %%I in ('where processing-java.exe 2^>nul') do if not defined PROCESSING_CLI set "PROCESSING_CLI="%%I""
if not defined PROCESSING_CLI for /f "delims=" %%I in ('where processing.exe 2^>nul') do if not defined PROCESSING_CLI set "PROCESSING_CLI="%%I" cli"
if not defined PROCESSING_CLI for /d %%D in ("%ProgramFiles%\Processing*" "%ProgramFiles(x86)%\Processing*" "%LOCALAPPDATA%\Programs\Processing*" "%USERPROFILE%\Processing*") do if not defined PROCESSING_CLI call :find_processing_in "%%~D"

echo ============================================================================
echo  Mindstate / NeuroSoundscape - Starting All Applications
echo ============================================================================
echo  Project root   : %ROOT_DIR%
echo  Python (.venv) : %VENV_PY%
echo  Source mode    : %SOURCE_MODE%
echo  Sound preset   : %SOUND_PRESET%
if defined DATA_FILE echo  Dataset file   : %DATA_FILE%
if not "%SOURCE_MODE%"=="slider" (
    echo  Montage        : %MONTAGE%
    echo  Calibration    : %CALIBRATE_SEC%s
)
if defined SCLANG (echo  SuperCollider  : %SCLANG%) else (echo  SuperCollider  : NOT FOUND)
if defined PROCESSING_CLI (echo  Processing CLI : !PROCESSING_CLI!) else (echo  Processing CLI : NOT FOUND)
echo ============================================================================
echo.

REM --- Build commands based on --mode ---
set "RUN_LSL=0"
set "RUN_ENGINE=0"
set "RUN_SLIDER=0"

if "%SOURCE_MODE%"=="synthetic" (
    set "RUN_LSL=1"
    set "RUN_ENGINE=1"
    set "CMD_LSL="%VENV_PY%" -m sources.lsl_replayer --mode synthetic --montage %MONTAGE% %ARTIFACTS_FLAG%"
)
if "%SOURCE_MODE%"=="deap" (
    set "RUN_LSL=1"
    set "RUN_ENGINE=1"
    set "CMD_LSL="%VENV_PY%" -m sources.lsl_replayer --mode deap --file "%DATA_FILE%" --montage %MONTAGE%"
)
if "%SOURCE_MODE%"=="eegmat" (
    set "RUN_LSL=1"
    set "RUN_ENGINE=1"
    set "CMD_LSL="%VENV_PY%" -m sources.lsl_replayer --mode eegmat --file "%DATA_FILE%" --montage %MONTAGE%"
)
if "%SOURCE_MODE%"=="live" (
    set "RUN_ENGINE=1"
)
if "%SOURCE_MODE%"=="slider" (
    set "RUN_SLIDER=1"
    set "CMD_SLIDER="%VENV_PY%" -m sources.synthetic_slider_gui"
)

set "CMD_ENGINE="%VENV_PY%" "%ROOT_DIR%\main_realtime.py" --montage %MONTAGE% --calibrate-sec %CALIBRATE_SEC% --verbose %OFFLINE_FLAG%"
set "CMD_MONITOR="%VENV_PY%" -m tools.osc_monitor --port 9000"
set "CMD_CAMERA="%VENV_PY%" "%ROOT_DIR%\mood_midi\webcam_mood_local.py""
set "SC_TEMP_SCRIPT=%TEMP%\mindstate_music.scd"
set "SKETCH_DIR=%ROOT_DIR%\audio_visual\dashboard"

if "%DRY_RUN%"=="1" (
    if "%RUN_LSL%"=="1" (
        echo [DRY RUN] Terminal 1 - LSL Replayer ^(%SOURCE_MODE%^):
        echo   !CMD_LSL!
    )
    if "%SOURCE_MODE%"=="live" (
        echo [DRY RUN] Terminal 1 - External LSL stream expected ^(e.g. muselsl stream^)
    )
    if "%RUN_ENGINE%"=="1" (
        echo [DRY RUN] Terminal 2 - EEG Engine:
        echo   !CMD_ENGINE!
    )
    if "%RUN_SLIDER%"=="1" (
        echo [DRY RUN] Terminal 1 - Synthetic OSC Slider GUI:
        echo   !CMD_SLIDER!
    )
    if "%RUN_MONITOR%"=="1" (
        echo [DRY RUN] Terminal 3 - OSC Monitor:
        echo   !CMD_MONITOR!
    )
    if "%RUN_CAMERA%"=="1" (
        echo [DRY RUN] Terminal 4 - Webcam Mood ^(MIDI -^> SuperCollider^):
        echo   !CMD_CAMERA!
    )
    if "%RUN_SC%"=="1" (
        if defined SCLANG (
            echo [DRY RUN] SuperCollider ^(UDP 57120^):
            echo   copy /Y "!SC_SCRIPT!" "!SC_TEMP_SCRIPT!"
            echo   "!SCLANG!" "!SC_TEMP_SCRIPT!"
        ) else (
            echo [DRY RUN] SuperCollider: skipped ^(sclang.exe not found^)
        )
    )
    if "%RUN_PROCESSING%"=="1" (
        if defined PROCESSING_CLI (
            echo [DRY RUN] Processing ^(UDP 12000^):
            echo   !PROCESSING_CLI! --sketch="!SKETCH_DIR!" --run
        ) else (
            echo [DRY RUN] Processing: skipped ^(Processing not found^)
        )
    )
    exit /b 0
)

set "PID_FILE=%TEMP%\mindstate_pids.txt"
if exist "%PID_FILE%" del /Q "%PID_FILE%" >nul 2>&1

REM --- 1. SuperCollider (Audio - Port 57120) ---
set "STARTED_SC=0"
if "%RUN_SC%"=="1" (
    if defined SCLANG (
        if exist "%SC_SCRIPT%" (
            echo [1/6] Starting SuperCollider ^(preset: %SOUND_PRESET% on port 57120^)...
            REM Copy to ASCII TEMP path to avoid sclang boost::filesystem error on accented folders
            REM Start in SC_DIR so sclang.exe can locate scsynth.exe even if not on PATH
            copy /Y "%SC_SCRIPT%" "%SC_TEMP_SCRIPT%" >nul
            set "CMD_SC="%SCLANG%" "%SC_TEMP_SCRIPT%""
            call :launch "[MindstateApp] SuperCollider" "%SC_DIR%" CMD_SC
            set "STARTED_SC=1"
            timeout /t 2 /nobreak >nul
        ) else (
            echo [WARN] SuperCollider script not found: %SC_SCRIPT%
        )
    ) else (
        echo [WARN] SuperCollider ^(sclang.exe^) not found. Open audio_visual\music.scd manually.
    )
)

REM --- 2. Processing (Dashboard - Port 12000) ---
if "%RUN_PROCESSING%"=="1" (
    if defined PROCESSING_CLI (
        if exist "%SKETCH_DIR%\dashboard.pde" (
            echo [2/6] Starting Processing Dashboard ^(audio_visual\dashboard\dashboard.pde on port 12000^)...
            set "CMD_PROC=!PROCESSING_CLI! --sketch="%SKETCH_DIR%" --run"
            call :launch "[MindstateApp] Processing" "%ROOT_DIR%" CMD_PROC
        ) else (
            echo [WARN] Processing sketch not found: %SKETCH_DIR%\dashboard.pde
        )
    ) else (
        echo [WARN] Processing CLI not found. Open audio_visual\dashboard\dashboard.pde manually.
    )
)

REM --- 3. Source (LSL Replayer or Slider GUI) ---
if "%RUN_LSL%"=="1" (
    echo [3/6] Starting LSL Replayer ^(%SOURCE_MODE% %MONTAGE%^)...
    call :launch "[MindstateApp] LSL Replayer" "%ROOT_DIR%" CMD_LSL
    timeout /t 2 /nobreak >nul
)
if "%SOURCE_MODE%"=="live" (
    echo [3/6] Live mode: waiting for external LSL stream ^(e.g. Muse 2 / muselsl^)...
)
if "%RUN_SLIDER%"=="1" (
    echo [3/6] Starting Synthetic OSC Slider GUI...
    call :launch "[MindstateApp] Slider GUI" "%ROOT_DIR%" CMD_SLIDER
)

REM --- 4. Unified EEG Engine ---
if "%RUN_ENGINE%"=="1" (
    echo [4/6] Starting Unified EEG Engine ^(main_realtime.py^)...
    call :launch "[MindstateApp] EEG Engine" "%ROOT_DIR%" CMD_ENGINE
)

REM --- 5. OSC Monitor Dashboard ---
if "%RUN_MONITOR%"=="1" (
    echo [5/6] Starting OSC Monitor Dashboard ^(port 9000^)...
    call :launch "[MindstateApp] OSC Monitor" "%ROOT_DIR%" CMD_MONITOR
)

REM --- 6. Webcam Mood -> MIDI Controller ---
REM (every window is opened with "cmd /k": if an app crashes, its window stays open with the error)
if "%RUN_CAMERA%"=="1" (
    if exist "%ROOT_DIR%\mood_midi\webcam_mood_local.py" (
        REM check that the webcam libraries are installed (without importing them: tensorflow is slow)
        "%VENV_PY%" -c "import importlib.util as u, sys; sys.exit(0 if all(u.find_spec(m) for m in ('cv2', 'deepface', 'tensorflow')) else 1)" >nul 2>&1
        if errorlevel 1 (
            echo [WARN] Webcam Mood skipped: opencv-python / deepface / tensorflow are not installed in .venv.
            echo        Run:  .venv\Scripts\python.exe -m pip install -r requirements.txt
        ) else (
            echo [6/6] Starting Webcam Mood MIDI Controller ^(mood_midi\webcam_mood_local.py^)...
            call :launch "[MindstateApp] Webcam Mood" "%ROOT_DIR%" CMD_CAMERA
        )
    ) else (
        echo [WARN] Webcam Mood script not found: %ROOT_DIR%\mood_midi\webcam_mood_local.py
    )
)

echo.
echo ============================================================================
echo  All requested applications have been launched!
echo  - Source mode   : %SOURCE_MODE%
if "%RUN_MONITOR%"=="1" echo  - OSC Monitor   : UDP 9000
echo  - SuperCollider : UDP 57120
if "%RUN_CAMERA%"=="1" echo  - Webcam Mood   : MIDI -^> SuperCollider
if "%RUN_PROCESSING%"=="1" echo  - Processing    : UDP 12000
echo.
echo  Press any key in THIS window to stop all Mindstate windows...
echo ============================================================================
pause >nul

echo.
echo Stopping Mindstate applications and closing terminals...
if exist "%PID_FILE%" (
    for /f "usebackq delims=" %%P in ("%PID_FILE%") do (
        taskkill /PID %%P /T /F >nul 2>&1
    )
    del /Q "%PID_FILE%" >nul 2>&1
)
if "%STARTED_SC%"=="1" (
    taskkill /IM scsynth.exe /F >nul 2>&1
    taskkill /IM sclang.exe /F >nul 2>&1
)
echo Done.
endlocal
exit /b 0

:find_processing_in
REM %1 = una cartella dove potrebbe esserci Processing. Imposta PROCESSING_CLI se lo trova.
REM (niente blocchi tra parentesi: un percorso come "Program Files (x86)" li romperebbe)
if exist "%~1\processing-java.exe" set "PROCESSING_CLI="%~1\processing-java.exe""
if not defined PROCESSING_CLI if exist "%~1\Processing.exe" set "PROCESSING_CLI="%~1\Processing.exe" cli"
exit /b 0

:launch
set "_TITLE=%~1"
set "_WORKDIR=%~2"
set "_CMD=!%~3!"
for /f %%P in ('powershell -NoProfile -Command "$p = Start-Process -FilePath cmd.exe -WorkingDirectory $env:_WORKDIR -ArgumentList '/k', ('title ' + $env:_TITLE + ' ' + [char]38 + ' ' + $env:_CMD) -PassThru; $p.Id"') do (
    >>"%PID_FILE%" echo %%P
)
exit /b 0
