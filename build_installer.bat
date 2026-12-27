@echo off
REM ============================================================================
REM  Nishro TFTP - one-shot Windows installer build
REM ----------------------------------------------------------------------------
REM  Output: installer\Output\NishroTFTP-Setup-X.Y.Z.exe
REM
REM  Steps:
REM    1. Run build_exe.bat to produce the PyInstaller one-folder bundle.
REM    2. Verify a bundled Npcap installer exists at installer\npcap.exe.
REM    3. Locate Inno Setup's ISCC.exe (PATH first, then default install dir).
REM    4. Compile the installer.
REM
REM  Run from the v1\ directory.
REM ============================================================================

setlocal
cd /d "%~dp0"

echo.
echo === [1/4] Building PyInstaller bundle (build_exe.bat) ===
call build_exe.bat
if errorlevel 1 (
    echo.
    echo BUILD FAILED at the PyInstaller stage. Fix above and re-run.
    exit /b 1
)

echo.
echo === [2/4] Checking bundled Npcap installer ===
if not exist "installer\npcap.exe" (
    echo ERROR: installer\npcap.exe is missing.
    echo.
    echo   Download the latest free Npcap installer from
    echo     https://npcap.com/#download
    echo   and save it as installer\npcap.exe -- then re-run this script.
    echo.
    exit /b 1
)
echo Found installer\npcap.exe.

echo.
echo === [3/4] Locating Inno Setup compiler (ISCC.exe) ===
set ISCC=
where iscc >nul 2>nul
if %errorlevel% == 0 (
    set ISCC=iscc
    goto :have_iscc
)
if exist "C:\Program Files (x86)\Inno Setup 6\ISCC.exe" (
    set ISCC="C:\Program Files (x86)\Inno Setup 6\ISCC.exe"
    goto :have_iscc
)
if exist "C:\Program Files\Inno Setup 6\ISCC.exe" (
    set ISCC="C:\Program Files\Inno Setup 6\ISCC.exe"
    goto :have_iscc
)
REM winget can install Inno Setup at user scope (no elevation prompt), which
REM lands under %LocalAppData%\Programs\. Check there too so a one-line
REM ``winget install JRSoftware.InnoSetup`` is enough -- no PATH edit needed.
if exist "%LocalAppData%\Programs\Inno Setup 6\ISCC.exe" (
    set ISCC="%LocalAppData%\Programs\Inno Setup 6\ISCC.exe"
    goto :have_iscc
)

echo ERROR: Inno Setup 6 compiler not found.
echo Install from https://jrsoftware.org/isdl.php (Unicode build)
echo or run:  winget install JRSoftware.InnoSetup
exit /b 1

:have_iscc
echo Using %ISCC%.

echo.
echo === [4/4] Compiling installer ===
%ISCC% installer\nishro_tftp.iss
if errorlevel 1 (
    echo.
    echo BUILD FAILED at the Inno Setup stage. Check the script for syntax issues.
    exit /b 1
)

echo.
echo =========================================================
echo  INSTALLER BUILD OK
echo  Output:  installer\Output\NishroTFTP-Setup-*.exe
echo.
echo  Smoke test:
echo    1. Copy the setup.exe to a clean Windows 10/11 box.
echo    2. Double-click; UAC will prompt.
echo    3. Accept defaults; Npcap installs silently if absent.
echo    4. Launch from the desktop shortcut.
echo    5. Browse to http://127.0.0.1:8011.
echo =========================================================
exit /b 0
