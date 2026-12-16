@echo off
setlocal
if not exist "%~dp0WebView2\app\PCOrganisationManager.exe" (
  echo De WebView2-versie is nog niet gebouwd. Start Start-Manager.cmd voor WinForms.
  exit /b 1
)
start "" "%~dp0WebView2\app\PCOrganisationManager.exe"

