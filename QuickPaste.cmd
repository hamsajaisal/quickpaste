@echo off
rem Quick Paste launcher. Double-click this file, or let Windows start it.
rem It runs QuickPaste.ps1 with Windows PowerShell, which is already on the computer.

setlocal

rem Windows marks files that came from the internet. Unblock our own script quietly.
powershell -NoProfile -ExecutionPolicy Bypass -Command "try { Get-ChildItem -LiteralPath '%~dp0' -Filter *.ps1 -ErrorAction Stop | Unblock-File } catch { }" >nul 2>&1

start "" conhost.exe --headless powershell -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0QuickPaste.ps1"

endlocal
