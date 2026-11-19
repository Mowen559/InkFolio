@echo off
chcp 65001 >nul
setlocal
title DeepCloud 移动端仿真器启动器

echo =======================================================
echo          正在启动 DeepCloud 移动端仿真器...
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
    echo [成功] 检测到可执行程序: %EXE_PATH%
    echo 正在唤起客户端...
    start "" "%EXE_PATH%"
    ping 127.0.0.1 -n 2 >nul
    exit /b 0
)

echo [提示] 未检测到预构建程序，正在自动转入【开发热加载模式】构建并拉起...
echo.
ping 127.0.0.1 -n 2 >nul

call "%~dp0启动移动端_开发热加载模式.bat"
