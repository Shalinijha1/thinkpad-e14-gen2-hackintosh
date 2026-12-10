@echo off
rem BOOT-SETUP - choose how this USB stick starts macOS. Double-click it in Windows.
rem It copies four files from Boot-setups\<setup> into EFI\ on this stick and checks each copy.
rem It changes nothing on the laptop's own disk.
setlocal EnableExtensions
title Boot setup on this USB stick
pushd "%~dp0" || goto :nostick
if not exist "Boot-setups\1-fast\config.plist" goto :nostick

set "NOW=unknown"
for %%S in (1-fast 2-graphics 3-old) do (
    fc /b "Boot-setups\%%S\config.plist" "EFI\OC\config.plist" >nul 2>&1 && set "NOW=%%S"
)

echo.
echo   Boot setups on this USB stick
echo   -----------------------------
echo   1  Fast       starts quickly, no graphics driver
echo   2  Graphics   starts quickly, with the WhateverXe graphics driver
echo   3  Old        the slow setup that installed macOS (saves notes on the stick)
echo.
echo   In use now:   %NOW%
echo.
echo   If you installed the graphics package and macOS no longer starts,
echo   follow part C "IF macOS DOES NOT START" in SPEED-UP.txt.
echo.
choice /c 123x /n /m "  Press 1, 2 or 3 to switch, or X to close: "
set "KEY=%errorlevel%"
set "PICK="
if "%KEY%"=="1" set "PICK=1-fast"
if "%KEY%"=="2" set "PICK=2-graphics"
if "%KEY%"=="3" set "PICK=3-old"
if not defined PICK goto :bye

call :put BOOTx64.efi EFI\BOOT\BOOTx64.efi || goto :failed
call :put OpenCore.efi EFI\OC\OpenCore.efi || goto :failed
call :put OpenRuntime.efi EFI\OC\Drivers\OpenRuntime.efi || goto :failed
call :put config.plist EFI\OC\config.plist || goto :failed
echo.
echo   Done. The stick now starts with setup %PICK%.
echo   Next time you start macOS: tap F12 and choose the USB entry.
goto :bye

:put
copy /y /b "Boot-setups\%PICK%\%~1" "%~2" >nul || exit /b 1
fc /b "Boot-setups\%PICK%\%~1" "%~2" >nul || exit /b 1
exit /b 0

:failed
echo.
echo   Could not write to the stick. Is it still plugged in?
echo   Plug it in again and run BOOT-SETUP again.
goto :bye

:nostick
echo.
echo   Run this from the USB stick: open the stick in File Explorer and
echo   double-click BOOT-SETUP there.

:bye
echo.
pause
popd
endlocal
