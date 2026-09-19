@echo off
REM ===================================================================
REM StyleMe release APK build helper (ASCII only, CMD-safe).
REM
REM Why this script exists:
REM   This machine's security software intermittently denies java.exe
REM   access to Gradle's transform cache lock files, which surfaces as:
REM     java.io.FileNotFoundException: ...transforms\<hash>\<hash>.lock
REM     (access denied)  +  a MISLEADING follow-up error:
REM     "'kotlin-android' plugin requires one of the Android Gradle plugins"
REM   Clearing the transform cache before each build works around it.
REM
REM Before running:
REM   1) Fully quit QQPC Manager (tray icon AND its background service), or
REM      reboot the machine.
REM   2) Optionally add these folders to your AV exclusion list:
REM        %USERPROFILE%\.gradle
REM        D:\StyleMe\.gradle_home
REM        D:\StyleMe\android
REM
REM Requires: JDK 17 at C:\jdk\jdk-17 and Flutter at D:\flutter
REM ===================================================================
setlocal
set JAVA_HOME=C:\jdk\jdk-17
set FLUTTER_ROOT=D:\flutter
set FLUTTER_UPDATE_CHECK=false
set PUB_HOSTED_URL=https://pub.flutter-io.cn
set FLUTTER_ANALYTICS_DISABLED=true

echo [1/3] clearing stale Gradle transform cache (safe: it is regenerated)...
if exist "%USERPROFILE%\.gradle\caches\9.3.1\transforms" (
  rmdir /s /q "%USERPROFILE%\.gradle\caches\9.3.1\transforms" 2>nul
)
if exist "D:\StyleMe\.gradle_home\caches\9.3.1\transforms" (
  rmdir /s /q "D:\StyleMe\.gradle_home\caches\9.3.1\transforms" 2>nul
)

echo [2/3] building release APK...
cd /d D:\StyleMe
call D:\flutter\bin\flutter.bat build apk --release --no-pub
set BUILD_RC=%ERRORLEVEL%

echo [3/3] result:
if "%BUILD_RC%"=="0" (
  echo   OK - artifact: D:\StyleMe\build\app\outputs\flutter-apk\app-release.apk
) else (
  echo   FAILED with code %BUILD_RC%
  echo   If the error mentions ".lock (access denied)" or
  echo   "'kotlin-android' plugin requires one of the Android Gradle plugins",
  echo   the security software is still blocking java.exe.
  echo   Reboot the machine (not just closing the tray icon) and retry.
)
echo.
pause
