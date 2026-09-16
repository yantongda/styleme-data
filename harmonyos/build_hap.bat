@echo off
setlocal
REM ============================================================
REM  StyleMe HarmonyOS NEXT - HAP build script (Windows)
REM  Prereq: DevEco Studio 5.0+ with HarmonyOS SDK (API 12)
REM  Usage:  double-click, or run:  build_hap.bat [debug|release]
REM  Output: entry\build\default\outputs\default\entry-default-signed.hap
REM ============================================================

set MODE=%1
if "%MODE%"=="" set MODE=debug

echo [1/4] Locating DevEco Studio hvigor toolchain...

set HVIGORW=
set DEVECO_ROOT=

for %%f in (
  "C:\Program Files\Huawei\DevEco Studio\tools\hvigor\bin\hvigorw.js"
  "D:\Program Files\Huawei\DevEco Studio\tools\hvigor\bin\hvigorw.js"
  "D:\DevEco Studio\tools\hvigor\bin\hvigorw.js"
  "C:\DevEco Studio\tools\hvigor\bin\hvigorw.js"
  "C:\Users\%USERNAME%\AppData\Local\Programs\Huawei\DevEco Studio\tools\hvigor\bin\hvigorw.js"
) do (
  if exist "%%~f" (
    set HVIGORW=%%~f
    set DEVECO_ROOT=%%~dpf..\..\..
  )
)

if "%HVIGORW%"=="" (
    echo [ERROR] hvigorw.js not found.
    echo         Please install DevEco Studio 5.0+ first:
    echo         https://developer.huawei.com/consumer/cn/deveco-studio/
    echo         and install HarmonyOS SDK (API 12) on first launch.
    goto fail
)
echo         Found: %HVIGORW%

REM Set SDK home (default DevEco location, or user-set env)
if "%DEVECO_SDK_HOME%"=="" (
    if exist "%LOCALAPPDATA%\Huawei\Sdk" (
        set "DEVECO_SDK_HOME=%LOCALAPPDATA%\Huawei\Sdk"
    )
)
if "%DEVECO_SDK_HOME%"=="" (
    echo [WARN] HarmonyOS SDK not found at default location.
    echo        Set DEVECO_SDK_HOME env var if needed.
)

echo [2/4] Changing to project directory...
cd /d "%~dp0"
if not exist "hvigorfile.ts" (
    echo [ERROR] hvigorfile.ts not found. Run this script from the harmonyos project root.
    goto fail
)

echo [3/4] Building HAP (%MODE% mode)...

set "NODE_EXE=%DEVECO_ROOT%\tools\node\node.exe"
if not exist "%NODE_EXE%" set "NODE_EXE=node"

if /i "%MODE%"=="release" (
    "%NODE_EXE%" "%HVIGORW%" assembleHap --mode module -p module=entry@default -p buildMode=release --no-daemon
) else (
    "%NODE_EXE%" "%HVIGORW%" assembleHap --mode module -p module=entry@default --no-daemon
)
if errorlevel 1 (
    echo.
    echo [FAILED] Build failed. Check:
    echo   1. HarmonyOS SDK installed (DevEco first-launch wizard)
    echo   2. Signing config (Build - Generate Key/CSR, then build-profile.json5 signingConfigs)
    echo   3. Error details above
    goto fail
)

echo [4/4] DONE!
echo.
echo   Output: entry\build\default\outputs\default\entry-default-signed.hap
echo   Install: open project in DevEco Studio, Run - Run 'entry'
echo.
endlocal
exit /b 0

:fail
echo.
echo Build did not finish. See docs\harmonyos_migration.md section 3.
pause
endlocal
exit /b 1
