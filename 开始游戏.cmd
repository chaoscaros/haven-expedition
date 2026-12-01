@echo off
chcp 65001 >nul
setlocal EnableExtensions DisableDelayedExpansion
set "game_exe=%~dp0build\HavenExpedition.exe"
set "game_pck=%~dp0build\HavenExpedition.pck"
set "log_dir=%~dp0logs"
set "game_log=%~dp0logs\game.log"
set "previous_log=%~dp0logs\game.previous.log"
cd /d "%~dp0"
if not exist "%game_exe%" goto missing_exe
if not exist "%game_pck%" goto missing_pck
if not exist "%log_dir%\" mkdir "%log_dir%" >nul 2>&1
if not exist "%log_dir%\" goto log_failed
if exist "%game_log%" move /y "%game_log%" "%previous_log%" >nul 2>&1
if exist "%game_log%" goto log_failed
type nul > "%game_log%"
if errorlevel 1 goto log_failed
start "" /wait "%game_exe%" --log-file "%game_log%"
set "game_exit=%errorlevel%"
if not "%game_exit%"=="0" goto game_failed
findstr /l /c:"HAVEN_TITLE_READY" "%game_log%" >nul 2>&1
if errorlevel 1 goto title_missing
exit /b 0

:missing_exe
echo ERROR: Game executable is missing. Extract the complete release.
echo Required: "%game_exe%"
set "launch_code=2"
goto failure

:missing_pck
echo ERROR: Game data is missing. Extract the complete release.
echo Required: "%game_pck%"
set "launch_code=3"
goto failure

:log_failed
echo ERROR: Cannot create or rotate game logs. Check folder permissions.
set "launch_code=4"
goto failure

:game_failed
echo ERROR: The game exited with code %game_exit%.
set "launch_code=%game_exit%"
goto failure

:title_missing
echo ERROR: The game exited before the title screen was ready.
set "launch_code=5"
goto failure

:failure
echo Current log, if created: "%game_log%"
echo Previous log, if retained: "%previous_log%"
echo Keep this error message and the logs for troubleshooting.
pause
exit /b %launch_code%
