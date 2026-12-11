@echo off
rem INTERNAL-BOOT - lets the laptop start macOS without this USB stick. Double-click it in Windows.
rem It runs tools\internal-boot.ps1 as administrator; open that file with Notepad to see exactly
rem what it does. 1 copies EFI\OC from this stick to the laptop's own EFI partition and adds
rem "macOS (OpenCore)" to the end of the F12 start menu. 2 takes both away again. 3 is 1 for a
rem laptop that already has an EFI\OC made some other way: that folder is saved on this stick first.
setlocal EnableExtensions
title macOS without the USB stick
fltmc >nul 2>&1 || goto :elevate
pushd "%~dp0" || goto :nostick
if not exist "tools\internal-boot.ps1" goto :nostick

call :run Status
echo.
echo   1  Start macOS without the stick: copy OpenCore to the laptop, or update it
echo   2  Undo: take OpenCore off the laptop again
echo   3  Like 1, when the laptop already has an OpenCore copy INTERNAL-BOOT did not make:
echo      that copy is saved on this stick first, then replaced
echo   X  Close and change nothing
echo.
choice /c 123x /n /m "  Press 1, 2, 3 or X: "
set "KEY=%errorlevel%"
if "%KEY%"=="1" call :run Install
if "%KEY%"=="2" call :run Remove
if "%KEY%"=="3" call :run Replace
goto :bye

:run
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\internal-boot.ps1" -Action %1
exit /b %errorlevel%

:elevate
if /i "%~1"=="asked" goto :noadmin
echo   Windows will ask for administrator rights. Click Yes.
powershell.exe -NoProfile -Command "Start-Process -FilePath '%~f0' -ArgumentList 'asked' -Verb RunAs" || goto :noadmin
endlocal
exit /b 0

:noadmin
echo.
echo   INTERNAL-BOOT needs administrator rights, and Windows did not give them.
echo   Double-click INTERNAL-BOOT again and click Yes when Windows asks.
goto :bye

:nostick
echo.
echo   Run this from the USB stick: open the stick in File Explorer and
echo   double-click INTERNAL-BOOT there.

:bye
echo.
pause
popd
endlocal
