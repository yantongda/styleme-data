@echo off
REM StyleMe on-device verification helper (ASCII only, CMD-safe).
REM Usage examples:
REM   verify_download.bat status
REM   verify_download.bat install
REM   verify_download.bat mobile
REM   verify_download.bat shot b_mobile_dialog
REM   verify_download.bat logs b_mobile
REM   verify_download.bat guidance
setlocal
set SCRIPT=%~dp0verify_download_device.py
set PY=C:\Users\Administrator\.workbuddy\binaries\python\versions\3.11.9\python.exe
if not exist "%PY%" set PY=python
"%PY%" "%SCRIPT%" %*
echo.
pause
