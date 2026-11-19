@echo off
setlocal
title DeepCloud Mobile Simulator

echo =======================================================
echo          Launching DeepCloud Mobile Simulator...
echo =======================================================
echo.

set "TARGET_DIR="
if exist "%~dp0deepcloud-client\pubspec.yaml" set "TARGET_DIR=%~dp0deepcloud-client"
if not defined TARGET_DIR if exist "%~dp0pubspec.yaml" set "TARGET_DIR=%~dp0"
if not defined TARGET_DIR if exist "%~dp0deepcloud-mobile\pubspec.yaml" set "TARGET_DIR=%~dp0deepcloud-mobile"
if not defined TARGET_DIR if exist "%~dp0..\deepcloud-client\pubspec.yaml" set "TARGET_DIR=%~dp0..\deepcloud-client"

set "EXE_PATH="
if defined TARGET_DIR (
    if exist "%TARGET_DIR%\build\windows\x64\runner\Release\deepcloud_mobile.exe" (
        set "EXE_PATH=%TARGET_DIR%\build\windows\x64\runner\Release\deepcloud_mobile.exe"
    ) else if exist "%TARGET_DIR%\build\windows\x64\runner\Debug\deepcloud_mobile.exe" (
        set "EXE_PATH=%TARGET_DIR%\build\windows\x64\runner\Debug\deepcloud_mobile.exe"
    )
)

if defined EXE_PATH (
    echo [OK] Found executable: %EXE_PATH%
    echo Launching client...
    for %%I in ("%EXE_PATH%") do cd /d "%%~dpI"
    start "" deepcloud_mobile.exe
    ping 127.0.0.1 -n 2 >nul
    exit /b 0
)

echo [Notice] Pre-built executable not found.
echo [Guide] Switching to Hot Reload dev mode...
echo.
ping 127.0.0.1 -n 2 >nul

call "%~dp0run_mobile.bat"
