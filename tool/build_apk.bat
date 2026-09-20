@echo off
REM ===================================================================
REM StyleMe release APK build helper (ASCII only, CMD-safe).
REM
REM Verified working recipe on this machine (2026-09-20, APK 157.4 MB):
REM   1) QQPC Manager must be uninstalled/stopped. While it ran, java.exe
REM      was intermittently denied access to Gradle's artifact-transform
REM      .lock files, which surfaced as:
REM        java.io.FileNotFoundException: ...transforms\<hash>\<hash>.lock
REM        (access denied)  +  a MISLEADING follow-up error:
REM        "'kotlin-android' plugin requires one of the Android Gradle plugins"
REM   2) android/gradle.properties already sets org.gradle.workers.max=2,
REM      which removes the remaining lock contention.
REM   3) D:\flutter\bin\flutter.bat has an ASCII fallback that defaults
REM      snapshot_path to the flutter cache snapshot when shared.bat fails
REM      to propagate it (symptom during :app:compileFlutterBuildRelease:
REM      'Could not find a command named ""').
REM
REM If a build still fails with an access-denied .lock, delete the transform
REM cache ONCE (takes ~20 minutes on this machine) and retry:
REM   rmdir /s /q "%USERPROFILE%\.gradle\caches\9.3.1\transforms"
REM
REM Requires: JDK 17 at C:\jdk\jdk-17 and Flutter at D:\flutter
REM ===================================================================
setlocal
set JAVA_HOME=C:\jdk\jdk-17
set FLUTTER_ROOT=D:\flutter
set FLUTTER_UPDATE_CHECK=false
set PUB_HOSTED_URL=https://pub.flutter-io.cn
set FLUTTER_ANALYTICS_DISABLED=true
set NO_PROXY=localhost,127.0.0.1

cd /d D:\StyleMe
echo Building release APK...
call D:\flutter\bin\flutter.bat build apk --release --no-pub
set BUILD_RC=%ERRORLEVEL%

echo.
if "%BUILD_RC%"=="0" (
  echo   OK - artifact: D:\StyleMe\build\app\outputs\flutter-apk\app-release.apk
  echo   Signed with: android/app/upload-key.jks  ^(alias: upload^)
  echo   Verify with: D:\Android\build-tools\36.0.0\apksigner.bat verify --print-certs APK
) else (
  echo   FAILED with code %BUILD_RC%
  echo   - ".lock access denied" or "kotlin-android plugin requires ...":
  echo       QQPC Manager or another AV is blocking java.exe. Uninstall/stop it,
  echo       clear the transform cache once (see header), then retry.
  echo   - "Keystore file ... not found": check android/key.properties storeFile
  echo       ^(it is resolved relative to the android/ directory^).
  echo   - "Could not find a command named": D:\flutter\bin\flutter.bat lost its
  echo       snapshot_path fallback - see the header of this script.
)
echo.
pause
