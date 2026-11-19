@echo off
chcp 65001 >nul
setlocal
title DeepCloud 桌面自适应客户端启动程序

echo =======================================================
echo          正在启动 DeepCloud 桌面自适应客户端...
echo =======================================================
echo.

set "CLIENT_DIR="
if exist "%~dp0deepcloud-client\pubspec.yaml" set "CLIENT_DIR=%~dp0deepcloud-client"
if not defined CLIENT_DIR if exist "%~dp0pubspec.yaml" set "CLIENT_DIR=%~dp0"
if not defined CLIENT_DIR if exist "%~dp0deepcloud-mobile\pubspec.yaml" set "CLIENT_DIR=%~dp0deepcloud-mobile"

set "EXE_PATH="
if defined CLIENT_DIR (
    if exist "%CLIENT_DIR%\build\windows\x64\runner\Release\deepcloud_mobile.exe" (
        set "EXE_PATH=%CLIENT_DIR%\build\windows\x64\runner\Release\deepcloud_mobile.exe"
    ) else if exist "%CLIENT_DIR%\build\windows\x64\runner\Debug\deepcloud_mobile.exe" (
        set "EXE_PATH=%CLIENT_DIR%\build\windows\x64\runner\Debug\deepcloud_mobile.exe"
    )
)

if not defined EXE_PATH (
    echo [提示] 尚未检测到预编译的桌面端程序 (deepcloud_mobile.exe)。
    echo [引导] 正在自动为您切换至【开发热加载模式】(flutter run -d windows)...
    echo.
    ping 127.0.0.1 -n 2 >nul
    call "%~dp0启动移动端_开发热加载模式.bat"
    exit /b 0
)

echo [1/2] 检测到客户端程序: %EXE_PATH%
echo [2/2] 正在启动客户端...
for %%I in ("%EXE_PATH%") do cd /d "%%~dpI"
start "" deepcloud_mobile.exe

echo.
echo [成功] DeepCloud 客户端已顺利启动！本窗口将在 3 秒后自动关闭。
ping 127.0.0.1 -n 3 >nul
exit /b 0
