@echo off
setlocal
title DeepCloud Mobile - Dev Console (Hot Reload)

echo ============================================================
echo   DeepCloud Mobile (Debug Mode - Hot Reload Enabled)
echo ============================================================
echo.

REM 1. Auto detect and load Flutter SDK
where flutter >nul 2>&1
if %ERRORLEVEL% equ 0 goto flutter_ready

if exist "D:\flutter\bin\flutter.bat" (
    set "PATH=D:\flutter\bin;%PATH%"
    goto flutter_check
)
if exist "%FLUTTER_HOME%\bin\flutter.bat" (
    set "PATH=%FLUTTER_HOME%\bin;%PATH%"
    goto flutter_check
)
if exist "C:\flutter\bin\flutter.bat" (
    set "PATH=C:\flutter\bin;%PATH%"
    goto flutter_check
)
if exist "C:\src\flutter\bin\flutter.bat" (
    set "PATH=C:\src\flutter\bin;%PATH%"
    goto flutter_check
)
if exist "%LOCALAPPDATA%\flutter\bin\flutter.bat" (
    set "PATH=%LOCALAPPDATA%\flutter\bin;%PATH%"
    goto flutter_check
)

:flutter_check
where flutter >nul 2>&1
if %ERRORLEVEL% equ 0 goto flutter_ready

echo ============================================================
echo [ERROR] Flutter SDK not found on this machine!
echo ============================================================
echo Suggestions:
echo   1. Add your Flutter 'bin' directory to system PATH.
echo   2. Or set FLUTTER_HOME environment variable to your Flutter path.
echo   3. Common paths: D:\flutter\bin or C:\flutter\bin.
echo ============================================================
echo.
pause
exit /b 1

:flutter_ready
REM 2. Locate project directory
set "TARGET_DIR="
if exist "%~dp0deepcloud-client\pubspec.yaml" set "TARGET_DIR=%~dp0deepcloud-client"
if not defined TARGET_DIR if exist "%~dp0pubspec.yaml" set "TARGET_DIR=%~dp0"
if not defined TARGET_DIR if exist "%~dp0deepcloud-mobile\pubspec.yaml" set "TARGET_DIR=%~dp0deepcloud-mobile"
if not defined TARGET_DIR if exist "%~dp0..\deepcloud-client\pubspec.yaml" set "TARGET_DIR=%~dp0..\deepcloud-client"

if not defined TARGET_DIR goto dir_not_found
goto dir_ready

:dir_not_found
echo.
echo ============================================================
echo [ERROR] Flutter client project directory not found!
echo Checked path: %~dp0deepcloud-client
echo ============================================================
echo.
pause
exit /b 1

:dir_ready
REM 3. Mirror acceleration
if "%PUB_HOSTED_URL%"=="" set "PUB_HOSTED_URL=https://pub.flutter-io.cn"
if "%FLUTTER_STORAGE_BASE_URL%"=="" set "FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn"

REM 4. Enter directory and run
cd /d "%TARGET_DIR%"
if "%DEEPCLOUD_SERVER_URL%"=="" set "DEEPCLOUD_SERVER_URL=http://192.144.145.23:8080"
cls
echo ============================================================
echo   DeepCloud Mobile (Debug Mode - Hot Reload Enabled)
echo ============================================================
echo   Project: %TARGET_DIR%
echo   Server : %DEEPCLOUD_SERVER_URL%
echo.
echo   Hot Reload Controls:
echo     [r]  : Hot Reload (instant UI and logic reload)
echo     [R]  : Hot Restart (restart application state)
echo     [h]  : Help (show all controls)
echo     [q]  : Quit (terminate debug session)
echo ============================================================
echo Launching Flutter Windows application, please wait...
echo.

flutter run -d windows --dart-define=DEEPCLOUD_SERVER_URL=%DEEPCLOUD_SERVER_URL%

if %ERRORLEVEL% neq 0 (
    echo.
    echo ============================================================
    echo [Troubleshooting Guide]
    echo ============================================================
    echo Cause 1: Windows 'Developer Mode' is not enabled.
    echo          Flutter requires Symlink permissions to build plugins.
    echo   -> Solution: Search and enable 'Developer Mode' in Windows Settings.
    echo.
    echo Cause 2: Visual Studio C++ desktop development workload missing.
    echo   -> Solution: Install 'Desktop development with C++' in VS Installer.
    echo.
    echo Cause 3: Dependency or environment issue.
    echo   -> Solution: Run 'flutter doctor' under deepcloud-client directory.
    echo ============================================================
)

echo.
echo ============================================================
echo [INFO] Session ended (ExitCode: %ERRORLEVEL%).
echo Press any key to close this window...
echo ============================================================
pause >nul
