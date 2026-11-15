@echo off
setlocal
title DeepCloud Mobile Runner

echo ============================================================
echo   DeepCloud Mobile (Debug Mode - Hot Reload Enabled)
echo ============================================================
echo.

set "TARGET_DIR=%~dp0deepcloud-mobile"
if not exist "%TARGET_DIR%\pubspec.yaml" (
    if exist "%~dp0pubspec.yaml" set "TARGET_DIR=%~dp0"
)

where flutter >nul 2>&1
if errorlevel 1 (
    if exist "D:\flutter\bin\flutter.bat" (
        set "PATH=D:\flutter\bin;%PATH%"
    ) else if exist "%FLUTTER_HOME%\bin\flutter.bat" (
        set "PATH=%FLUTTER_HOME%\bin;%PATH%"
    )
)

where flutter >nul 2>&1
if errorlevel 1 (
    echo [Error] Flutter SDK not found! Please check D:\flutter.
    pause
    exit /b 1
)

if "%PUB_HOSTED_URL%"=="" set "PUB_HOSTED_URL=https://pub.flutter-io.cn"
if "%FLUTTER_STORAGE_BASE_URL%"=="" set "FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn"

cd /d "%TARGET_DIR%"
echo [Ready] Target directory: %TARGET_DIR%
echo [Controls]
echo   - Press [r] : Hot Reload
echo   - Press [R] : Hot Restart
echo   - Press [q] : Quit
echo ============================================================
echo Launching Flutter Windows Simulator...
echo.

flutter run -d windows

if errorlevel 1 (
    echo.
    echo ============================================================
    echo [Troubleshooting Guide]
    echo Cause: Flutter requires Symlink permissions to build Windows plugins.
    echo Solution: Enable 'Developer Mode' in Windows Settings.
    echo Press any key to open Windows Developer Settings...
    echo ============================================================
    pause
    start ms-settings:developers
)