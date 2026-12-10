@echo off
rem SET-WIFI: saves your Wi-Fi name and password onto this USB stick, for the macOS installer.
rem It runs tools\set-wifi.ps1. Open that file with Notepad to see exactly what it does.
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0tools\set-wifi.ps1"
if errorlevel 1 (
  echo.
  echo SET-WIFI did not finish. Press any key to close this window.
  pause >nul
)
