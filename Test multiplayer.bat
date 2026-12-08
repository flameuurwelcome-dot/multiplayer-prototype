@echo off
python "%~dp0tools\fetch_terrain3d.py"
if errorlevel 1 exit /b 1
rem Opens two copies of the game side by side: one hosts, one joins it.
rem The black console windows show any errors - send them to Claude if something breaks.
set GODOT=%USERPROFILE%\Documents\Godot\Godot_v4.7.2-stable_win64_console.exe
rem Import assets added since the last Git pull before starting either game.
"%GODOT%" --path "%~dp0." --headless --import
if errorlevel 1 exit /b 1
start "Host log" "%GODOT%" --path "%~dp0." --resolution 960x540 --position 40,80 -- --host
timeout /t 2 /nobreak >nul
start "Guest log" "%GODOT%" --path "%~dp0." --resolution 960x540 --position 1020,80 -- --join 127.0.0.1
