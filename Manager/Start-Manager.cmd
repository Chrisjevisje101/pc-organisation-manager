@echo off
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -STA -File "%~dp0Manager.ps1"
