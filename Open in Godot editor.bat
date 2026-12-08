@echo off
python "%~dp0tools\fetch_terrain3d.py"
if errorlevel 1 exit /b 1
rem Opens this project straight in the Godot editor (no Import step needed).
start "" "%USERPROFILE%\Documents\Godot\Godot_v4.7.2-stable_win64.exe" --path "%~dp0." --editor
