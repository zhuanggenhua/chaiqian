@echo off
setlocal
pushd "%~dp0" || exit /b 1
if exist "chaiqian.exe" (
    "chaiqian.exe" -- --office-cells
) else (
    godot --path "..\godot" -- --office-cells
)
popd
