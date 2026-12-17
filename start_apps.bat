@echo off
setlocal EnableExtensions EnableDelayedExpansion

REM ============================================================================
REM  Mindstate / NeuroSoundscape - Start All Applications (from README.md)
REM
REM  Launches:
REM    1. LSL Replayer   (sources.lsl_replayer)
REM    2. EEG Engine     (main_realtime.py)
REM    3. OSC Monitor    (tools.osc_monitor on UDP 9000)
REM    4. SuperCollider  (core\src\music.scd on UDP 57120)
REM    5. Processing     (core\src\visual.pde on UDP 12000)
REM
REM  Optional flags:
REM    --4ch             Use 4-channel montage instead of 8ch
REM    --offline         Pass --offline-backbone to main_realtime.py
REM    --no-calibrate    Set --calibrate-sec 0
REM    --no-artifacts    Disable --inject-artifacts in lsl_replayer
REM    --no-monitor      Do not start OSC Monitor
REM    --no-sc           Do not start SuperCollider
REM    --no-processing   Do not start Processing
REM    --dry-run         Print commands without launching anything
REM ============================================================================

set "ROOT_DIR=%~dp0"
if "%ROOT_DIR:~-1%"=="\" set "ROOT_DIR=%ROOT_DIR:~0,-1%"

set "VENV_PY=%ROOT_DIR%\.venv\Scripts\python.exe"
set "MONTAGE=8ch"
set "CALIBRATE_SEC=15"
set "ARTIFACTS_FLAG=--inject-artifacts"
set "OFFLINE_FLAG="
set "RUN_MONITOR=1"
set "RUN_SC=1"
set "RUN_PROCESSING=1"
set "DRY_RUN=0"

:parse_args
if "%~1"=="" goto :args_done
if /I "%~1"=="--4ch"           set "MONTAGE=4ch"
if /I "%~1"=="--offline"       set "OFFLINE_FLAG=--offline-backbone"
if /I "%~1"=="--no-calibrate"  set "CALIBRATE_SEC=0"
if /I "%~1"=="--no-artifacts"  set "ARTIFACTS_FLAG="
if /I "%~1"=="--no-monitor"    set "RUN_MONITOR=0"
if /I "%~1"=="--no-sc"         set "RUN_SC=0"
if /I "%~1"=="--no-processing" set "RUN_PROCESSING=0"
if /I "%~1"=="--dry-run"       set "DRY_RUN=1"
if /I "%~1"=="--help"          goto :show_help
if /I "%~1"=="-h"              goto :show_help
shift
goto :parse_args

:show_help
echo Usage: start_apps.bat [--4ch] [--offline] [--no-calibrate] [--no-artifacts] [--no-monitor] [--no-sc] [--no-processing] [--dry-run]
exit /b 0

:args_done
if not exist "%VENV_PY%" (
    echo [ERROR] Virtual environment not found at: %VENV_PY%
    echo Run "python -m venv .venv" and install requirements first.
    exit /b 1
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

REM --- Locate Processing CLI (processing-java.bat) ---
set "PROCESSING_CLI="
for /f "delims=" %%I in ('where processing-java.bat 2^>nul') do if not defined PROCESSING_CLI set "PROCESSING_CLI=%%I"
if not defined PROCESSING_CLI (
    for /d %%D in ("C:\Program Files\Processing*") do (
        if exist "%%~D\processing-java.bat" set "PROCESSING_CLI=%%~D\processing-java.bat"
    )
)

echo ============================================================================
echo  Mindstate / NeuroSoundscape - Starting All Applications
echo ============================================================================
echo  Project root   : %ROOT_DIR%
echo  Python (.venv) : %VENV_PY%
echo  Montage        : %MONTAGE%
echo  Calibration    : %CALIBRATE_SEC%s
if defined SCLANG (echo  SuperCollider  : %SCLANG%) else (echo  SuperCollider  : NOT FOUND)
if defined PROCESSING_CLI (echo  Processing CLI : %PROCESSING_CLI%) else (echo  Processing CLI : NOT FOUND)
echo ============================================================================
echo.

REM --- Build README commands ---
set "CMD_LSL="%VENV_PY%" -m sources.lsl_replayer --mode synthetic --montage %MONTAGE% %ARTIFACTS_FLAG%"
set "CMD_ENGINE="%VENV_PY%" "%ROOT_DIR%\main_realtime.py" --montage %MONTAGE% --calibrate-sec %CALIBRATE_SEC% --verbose %OFFLINE_FLAG%"
set "CMD_MONITOR="%VENV_PY%" -m tools.osc_monitor --port 9000"
set "SC_SCRIPT=%ROOT_DIR%\core\src\music.scd"
set "SKETCH_DIR=%TEMP%\mindstate_sketch\visual"

if "%DRY_RUN%"=="1" (
    echo [DRY RUN] Terminal 1 - LSL Replayer:
    echo   !CMD_LSL!
    echo [DRY RUN] Terminal 2 - EEG Engine:
    echo   !CMD_ENGINE!
    if "%RUN_MONITOR%"=="1" (
        echo [DRY RUN] Terminal 3 - OSC Monitor:
        echo   !CMD_MONITOR!
    )
    if "%RUN_SC%"=="1" (
        if defined SCLANG (
            echo [DRY RUN] SuperCollider ^(UDP 57120^):
            echo   "!SCLANG!" "!SC_SCRIPT!"
        ) else (
            echo [DRY RUN] SuperCollider: skipped ^(sclang.exe not found^)
        )
    )
    if "%RUN_PROCESSING%"=="1" (
        if defined PROCESSING_CLI (
            echo [DRY RUN] Processing ^(UDP 12000^):
            echo   copy "%ROOT_DIR%\core\src\visual.pde" "!SKETCH_DIR!\visual.pde"
            echo   "!PROCESSING_CLI!" --sketch="!SKETCH_DIR!" --run
        ) else (
            echo [DRY RUN] Processing: skipped ^(processing-java.bat not found^)
        )
    )
    exit /b 0
)

REM --- 1. SuperCollider (Audio - Port 57120) ---
set "STARTED_SC=0"
if "%RUN_SC%"=="1" (
    if defined SCLANG (
        if exist "%SC_SCRIPT%" (
            echo [1/5] Starting SuperCollider ^(core\src\music.scd on port 57120^)...
            start "Mindstate - SuperCollider" /D "%ROOT_DIR%" cmd /k ""%SCLANG%" "%SC_SCRIPT%""
            set "STARTED_SC=1"
            timeout /t 2 /nobreak >nul
        ) else (
            echo [WARN] SuperCollider script not found: %SC_SCRIPT%
        )
    ) else (
        echo [WARN] SuperCollider ^(sclang.exe^) not found. Open core\src\music.scd manually.
    )
)

REM --- 2. Processing (Visual - Port 12000) ---
if "%RUN_PROCESSING%"=="1" (
    if defined PROCESSING_CLI (
        if exist "%ROOT_DIR%\core\src\visual.pde" (
            echo [2/5] Starting Processing ^(core\src\visual.pde on port 12000^)...
            if not exist "%SKETCH_DIR%" mkdir "%SKETCH_DIR%"
            copy /Y "%ROOT_DIR%\core\src\visual.pde" "%SKETCH_DIR%\visual.pde" >nul
            start "Mindstate - Processing" /D "%ROOT_DIR%" cmd /k ""%PROCESSING_CLI%" --sketch="%SKETCH_DIR%" --run"
        ) else (
            echo [WARN] Processing sketch not found: %ROOT_DIR%\core\src\visual.pde
        )
    ) else (
        echo [WARN] Processing CLI not found. Open core\src\visual.pde manually.
    )
)

REM --- 3. Terminal 1: LSL Replayer ---
echo [3/5] Starting LSL Replayer ^(synthetic %MONTAGE%^)...
start "Mindstate - LSL Replayer" /D "%ROOT_DIR%" cmd /k "!CMD_LSL!"
timeout /t 2 /nobreak >nul

REM --- 4. Terminal 2: Unified EEG Engine ---
echo [4/5] Starting Unified EEG Engine ^(main_realtime.py^)...
start "Mindstate - EEG Engine" /D "%ROOT_DIR%" cmd /k "!CMD_ENGINE!"

REM --- 5. Terminal 3: OSC Monitor Dashboard ---
if "%RUN_MONITOR%"=="1" (
    echo [5/5] Starting OSC Monitor Dashboard ^(port 9000^)...
    start "Mindstate - OSC Monitor" /D "%ROOT_DIR%" cmd /k "!CMD_MONITOR!"
)

echo.
echo ============================================================================
echo  All requested applications have been launched!
echo  - OSC Monitor   : UDP 9000
echo  - SuperCollider : UDP 57120
echo  - Processing    : UDP 12000
echo.
echo  Press any key in THIS window to stop all Mindstate windows...
echo ============================================================================
pause >nul

echo.
echo Stopping Mindstate applications...
taskkill /FI "WINDOWTITLE eq Mindstate - *" /T /F >nul 2>&1
if "%STARTED_SC%"=="1" (
    taskkill /IM scsynth.exe /F >nul 2>&1
    taskkill /IM sclang.exe /F >nul 2>&1
)
echo Done.
endlocal
exit /b 0
