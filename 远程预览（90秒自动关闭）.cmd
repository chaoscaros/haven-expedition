@echo off
setlocal
set "HAVEN_PREVIEW_SCRIPT=%~dp0tools\remote_preview.ps1"
if not exist "%HAVEN_PREVIEW_SCRIPT%" exit /b 1
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -Command "$a='-NoLogo -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File '+[char]34+$env:HAVEN_PREVIEW_SCRIPT+[char]34; Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList $a -WindowStyle Hidden"
exit /b %errorlevel%
