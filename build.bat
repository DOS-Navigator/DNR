@echo off
setlocal EnableExtensions

set "ROOT=%~dp0"
cd /d "%ROOT%"

if /I "%~1"=="clean" (
    if exist build rmdir /s /q build
    if exist dist rmdir /s /q dist
    if exist src\pascal\embedded_resources.inc del /f /q src\pascal\embedded_resources.inc
    if exist src\pascal\embedded_fonts.inc del /f /q src\pascal\embedded_fonts.inc
    echo Cleaned build, dist, and embedded_resources.inc.
    exit /b 0
)

where fpc >nul 2>&1
if errorlevel 1 (
    echo ERROR: Free Pascal Compiler fpc.exe not found on PATH.
    echo Install via: scoop install freepascal  OR  choco install freepascal
    exit /b 1
)

for /f "delims=" %%V in ('fpc -iV') do set "FPC_VER=%%V"
for /f "delims=" %%O in ('fpc -iSO') do set "HOST_OS=%%O"
for /f "delims=" %%P in ('fpc -iSP') do set "HOST_CPU=%%P"
for /f "delims=" %%O in ('fpc -iTO') do set "DEFAULT_OS=%%O"
for /f "delims=" %%P in ('fpc -iTP') do set "DEFAULT_CPU=%%P"

set "TARGET_OS=%DEFAULT_OS%"
set "TARGET_CPU=%DEFAULT_CPU%"
if /I "%~1"=="win64" (
    set "TARGET_OS=win64"
    set "TARGET_CPU=x86_64"
) else if /I "%~1"=="win32" (
    set "TARGET_OS=win32"
    set "TARGET_CPU=i386"
)

set "HOST_DIR=build\host-%HOST_OS%-%HOST_CPU%"
set "UNIT_DIR=build\units-%TARGET_OS%-%TARGET_CPU%"
set "OUT_BIN=dist\dn-%TARGET_OS%-%TARGET_CPU%.exe"
set "FPC_COMMON=-Mtp -CPPACKRECORD=1 -Ci- -Sg -Si -O2 -Xs -dDN -dFPC -Fisrc/pascal -Fusrc/pascal -Fusrc/pascal/gui -Fisrc/pascal/gui"

if not exist "%HOST_DIR%" mkdir "%HOST_DIR%"
if not exist "%UNIT_DIR%" mkdir "%UNIT_DIR%"
if not exist dist mkdir dist

echo === DOS Navigator Revived (DNR) Build ===
echo Compiler: FPC %FPC_VER% ^| Target: %TARGET_OS%-%TARGET_CPU%
echo.

echo [1/4] Compiling host resource and help compilers (RCP, TVHC, MKRES)...
fpc -O2 -Xs -FU"%HOST_DIR%" -o"%HOST_DIR%\mkres.exe" src\pascal\MKRES.PAS
if errorlevel 1 exit /b 1
rem RCP is compiled from the units of dn, and some of them need the fonts
"%HOST_DIR%\mkres.exe" --fonts RESOURCE/FONTS src/pascal/embedded_fonts.inc
if errorlevel 1 exit /b 1
fpc %FPC_COMMON% %HOST_FPCFLAGS% -FU"%HOST_DIR%" -o"%HOST_DIR%\rcp.exe" src\pascal\RCP.PAS
if errorlevel 1 exit /b 1
fpc %FPC_COMMON% %HOST_FPCFLAGS% -FU"%HOST_DIR%" -o"%HOST_DIR%\tvhc.exe" src\pascal\TVHC.PAS
if errorlevel 1 exit /b 1

echo [2/4] Compiling English and Russian resources (.DLG, .LNG, .HLP)...
"%HOST_DIR%\rcp.exe"
if errorlevel 1 exit /b 1
"%HOST_DIR%\tvhc.exe" RESOURCE\ENGLISH\DNHELP.HTX build\DN.HLP build\DNHELP.PAS
if errorlevel 1 exit /b 1
"%HOST_DIR%\tvhc.exe" RESOURCE\RUSSIAN\DNHELP.HTX build\DNRUS.HLP build\DNRUSHELP.PAS
if errorlevel 1 exit /b 1

echo [3/4] Embedding resources into monolithic Pascal include...
"%HOST_DIR%\mkres.exe" build src/pascal/embedded_resources.inc
if errorlevel 1 exit /b 1

rem -WR writes the relocation table: without it Windows cannot move the program in memory (DYNAMICBASE has
rem no effect) and refuses to start it in an app container (error 623).
echo [4/4] Compiling monolithic binary (%OUT_BIN%)...
windres -I src/pascal -i src/pascal/dn_win.rc -O res -o build/dn_win.res
if errorlevel 1 exit /b 1
rem The programs dn carries: build\tools\<target>\*.pak, made by tools\bundle
set "TOOLS_FLAG="
if exist "build\tools\%TARGET_OS%-%TARGET_CPU%\fd.pak" (
    python tools\bundle\pack.py rc "build\tools\%TARGET_OS%-%TARGET_CPU%" build\dn_tools.rc
    if errorlevel 1 exit /b 1
    windres -i build/dn_tools.rc -O res -o build/dn_tools.res
    if errorlevel 1 exit /b 1
    set "TOOLS_FLAG=-dDN_TOOLS"
) else (
    echo NOTE: no built-in fd, TMSU, ExifTool, ELinks and Himalaya in this build, see tools\bundle.
)
rem PDFium, from the same place, is linked in
if exist "build\tools\%TARGET_OS%-%TARGET_CPU%\libdnrpdf.a" (
    set "TOOLS_FLAG=%TOOLS_FLAG% -dDN_PDF -Flbuild\tools\%TARGET_OS%-%TARGET_CPU%"
) else (
    echo NOTE: no PDF documents in this build, see tools\bundle.
)
rem Units compiled with and without the tools differ
del /q "%UNIT_DIR%\dngpak.*" "%UNIT_DIR%\dngpdf.*" 2>nul
fpc -T%TARGET_OS% -P%TARGET_CPU% %FPC_COMMON% -Fibuild -dEMBED_RESOURCES -dDN_WIN_RES %TOOLS_FLAG% -WR %EXTRA_FPCFLAGS% -FU"%UNIT_DIR%" -o"%OUT_BIN%" src\pascal\DN.PAS
if errorlevel 1 exit /b 1

copy /y "%OUT_BIN%" build\dn.exe >nul
copy /y "%OUT_BIN%" dist\dn.exe >nul

echo.
echo === Build succeeded ===
for %%F in ("%OUT_BIN%") do echo Output: %%~dpnxF (%%~zF bytes)
"%OUT_BIN%" --version
endlocal
exit /b 0
