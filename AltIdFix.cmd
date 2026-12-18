@echo off
rem Opens AltIdFix without a visible console. Double-click to run.
rem -ExecutionPolicy Bypass also covers files downloaded from GitHub (no need for Unblock-File).
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0src\Start-AltIdFix.ps1"
