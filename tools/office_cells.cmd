@echo off
setlocal
pushd "%~dp0" || exit /b 1
if exist "chaiqian.exe" (
    "chaiqian.exe" %*
) else (
    godot --path "..\godot" %*
)
set "result=%errorlevel%"
popd
exit /b %result%
