@echo off
setlocal
REM ============================================================
REM  StyleMe - DevEco Studio readiness check (Windows)
REM  Run after installing DevEco Studio to verify toolchain.
REM ============================================================

echo [Check] DevEco Studio locations...
set FOUND=

for %%f in (
  "C:\Program Files\Huawei\DevEco Studio\tools\hvigor\bin\hvigorw.js"
  "D:\Program Files\Huawei\DevEco Studio\tools\hvigor\bin\hvigorw.js"
  "D:\DevEco Studio\tools\hvigor\bin\hvigorw.js"
  "C:\DevEco Studio\tools\hvigor\bin\hvigorw.js"
  "C:\Users\%USERNAME%\AppData\Local\Programs\Huawei\DevEco Studio\tools\hvigor\bin\hvigorw.js"
) do (
  if exist "%%~f" (
    echo   [OK] DevEco Studio found: %%~dpf..\..\..
    set FOUND=1
  )
)
if not defined FOUND (
  echo   [MISS] DevEco Studio hvigor not found.
  echo          Install DevEco Studio 5.0+ first.
)

echo.
echo [Check] HarmonyOS SDK locations...
set SDKFOUND=
for %%s in (
  "%LOCALAPPDATA%\Huawei\Sdk"
  "D:\Huawei\Sdk"
  "C:\Huawei\Sdk"
) do (
  if exist "%%~s\12" (
    echo   [OK] HarmonyOS SDK API 12 found: %%~s
    set SDKFOUND=1
  ) else if exist "%%~s" (
    echo   [PART] SDK dir exists but API-12 subfolder not found: %%~s
    set SDKFOUND=1
  )
)
if not defined SDKFOUND (
  echo   [MISS] HarmonyOS SDK not found at default locations.
  echo          Install it from DevEco Studio first-launch wizard
  echo          (Settings - SDK Manager, or the startup dialog).
)

echo.
if defined FOUND if defined SDKFOUND (
  echo ============================================================
  echo   READY. You can now run build_hap.bat to build the HAP.
  echo ============================================================
) else (
  echo   NOT READY yet. See docs\harmonyos_migration.md section 3.
)
pause
endlocal
