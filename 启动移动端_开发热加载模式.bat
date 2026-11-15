@echo off
setlocal
chcp 936 >nul
title DeepCloud 移动端仿真器 (热加载调试模式)

echo ============================================================
echo   DeepCloud Mobile (Debug Mode - Hot Reload Enabled)
echo ============================================================
echo.

REM 1. 自动定位工程目录
set "TARGET_DIR=%~dp0deepcloud-mobile"
if not exist "%TARGET_DIR%\pubspec.yaml" (
    if exist "%~dp0pubspec.yaml" (
        set "TARGET_DIR=%~dp0"
    ) else if exist "D:\mowen\deepcloud\deepcloud-mobile\pubspec.yaml" (
        set "TARGET_DIR=D:\mowen\deepcloud\deepcloud-mobile"
    ) else if exist "D:\deepcloud\deepcloud-mobile\pubspec.yaml" (
        set "TARGET_DIR=D:\deepcloud\deepcloud-mobile"
    )
)

if not exist "%TARGET_DIR%\pubspec.yaml" (
    echo [错误] 未能找到 deepcloud-mobile 工程目录！
    echo 检查路径: %TARGET_DIR%
    pause
    exit /b 1
)

REM 2. 补全 Flutter SDK 路径与国内镜像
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
    echo [错误] 系统中未找到 Flutter SDK！
    echo 请确认 D:\flutter 是否存在。
    pause
    exit /b 1
)

if "%PUB_HOSTED_URL%"=="" set "PUB_HOSTED_URL=https://pub.flutter-io.cn"
if "%FLUTTER_STORAGE_BASE_URL%"=="" set "FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn"

REM 3. 切换至工程目录并启动
cd /d "%TARGET_DIR%"
echo [就绪] 工程目录: %TARGET_DIR%
echo [操作说明]
echo   - 在本控制台按 [r] : 即时热重载 (Hot Reload)
echo   - 在本控制台按 [R] : 重启状态 (Hot Restart)
echo   - 在本控制台按 [q] : 退出仿真器
echo ============================================================
echo 正在启动 Flutter Windows 仿真器...
echo.

flutter run -d windows

if errorlevel 1 (
    echo.
    echo ============================================================
    echo [构建中断排查指引]
    echo 核心原因: Windows 桌面端构建原生插件需要符号链接 (Symlink) 权限。
    echo.
    echo 解决步骤 (只需操作一次):
    echo 1. 按任意键将自动为您呼出 Windows【开发者设置】窗口；
    echo 2. 将【开发人员模式】开关设置为【开】；
    echo 3. 重新双击本脚本即可顺利起播！
    echo ============================================================
    pause
    start ms-settings:developers
)