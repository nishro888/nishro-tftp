@echo off
REM Build Nishro TFTP as a Windows one-folder .exe distribution.
REM Output: dist\nishro_tftp\nishro_tftp.exe
REM
REM Run from the v1\ directory. Requires:
REM   - pip install -r requirements.txt
REM   - pip install pyinstaller
REM   - MinGW-w64 (mingw32-make, gcc) -- for the native C engine
REM   - Npcap SDK at C:\Npcap-SDK (override with NPCAP_SDK=...)

setlocal
cd /d "%~dp0"

REM ---- Locate a Python that has the project deps installed ----
REM Search order (first match wins):
REM   1. Project venv     ..\.venv\Scripts\python.exe    (recommended)
REM   2. Legacy hardcoded C:\Program Files\Python313     (kept for continuity)
REM   3. py launcher      py -3      (any 3.x)
REM   4. python on PATH
REM
REM If NONE of them has the required imports, we bail with a clear message
REM (and instructions) instead of silently building a broken exe.
set PY=
if exist "..\.venv\Scripts\python.exe" (
    set PY="..\.venv\Scripts\python.exe"
    goto :got_py
)
if exist "C:\Program Files\Python313\python.exe" (
    set PY="C:\Program Files\Python313\python.exe"
    goto :got_py
)
where py >nul 2>nul
if %errorlevel% == 0 (
    set PY=py -3
    goto :got_py
)
where python >nul 2>nul
if %errorlevel% == 0 (
    set PY=python
    goto :got_py
)
echo ERROR: no Python interpreter found. Install Python 3.11 or later.
goto :err

:got_py
echo Using Python: %PY%
%PY% -c "import yaml, scapy, fastapi, aioftp, psutil" 2>nul
if errorlevel 1 (
    echo ERROR: project dependencies not installed under %PY%
    echo Run one of:
    echo    %PY% -m pip install -r requirements.txt
    echo    ..\.venv\Scripts\python.exe -m pip install -r requirements.txt
    goto :err
)

%PY% -m PyInstaller --version >nul 2>nul
if errorlevel 1 (
    echo PyInstaller not found. Installing...
    %PY% -m pip install pyinstaller || goto :err
)

echo.
echo [1/3] Cleaning old build artifacts...
if exist build rmdir /s /q build
if exist dist rmdir /s /q dist

echo.
echo [2/3] Building native C TFTP engine (c_core\)...
where mingw32-make >nul 2>nul
if errorlevel 1 (
    echo WARNING: mingw32-make not on PATH; skipping C engine rebuild.
    echo          The bundled exe will ship whatever c_core\bin\nishro_core.exe
    echo          currently exists. Install MSYS2 mingw-w64 and re-run to refresh.
) else (
    pushd c_core
    mingw32-make
    if errorlevel 1 (
        popd
        goto :err
    )
    popd
)

echo.
echo [3/3] Running PyInstaller...
%PY% -m PyInstaller nishro_tftp.spec --clean --noconfirm || goto :err

echo.
echo =========================================================
echo  BUILD OK
echo  Output:  dist\nishro_tftp\nishro_tftp.exe
echo.
echo  To deploy:
echo    1. Copy the whole dist\nishro_tftp\ folder to the target machine
echo    2. Ensure Npcap is installed on the target (npcap.com)
echo    3. Right-click nishro_tftp.exe -> Run as administrator
echo =========================================================
exit /b 0

:err
echo.
echo BUILD FAILED
exit /b 1
