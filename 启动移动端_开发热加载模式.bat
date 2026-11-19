@echo off
chcp 65001 >nul
setlocal
title DeepCloud Mobile - 开发热加载控制台

echo ============================================================
echo   DeepCloud Mobile 移动端仿真器 (热加载开发调试模式)
echo ============================================================
echo.

REM 1. 智能搜寻与装载 Flutter SDK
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
echo [错误] 未在当前电脑检测到 Flutter SDK！
echo ============================================================
echo 诊断建议:
echo   1. 如果您已安装 Flutter，请将 Flutter 的 bin 目录添加至系统环境变量 PATH；
echo   2. 或将系统环境变量 FLUTTER_HOME 指向您的 Flutter 安装根目录；
echo   3. 常用路径如 D:\flutter\bin 或 C:\flutter\bin。
echo ============================================================
echo.
pause
exit /b 1

:flutter_ready
REM 2. 智能定位 Flutter 客户端工程目录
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
echo [错误] 找不到 Flutter 客户端工程目录 (deepcloud-client)！
echo 检查路径: %~dp0deepcloud-client
echo 请确认本批处理文件位于 deepcloud 根目录或 deepcloud-client 目录下。
echo ============================================================
echo.
pause
exit /b 1

:dir_ready
REM 3. 国内镜像网络加速配置
if "%PUB_HOSTED_URL%"=="" set "PUB_HOSTED_URL=https://pub.flutter-io.cn"
if "%FLUTTER_STORAGE_BASE_URL%"=="" set "FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn"

REM 4. 进入项目目录并启动 Windows 调试会话
cd /d "%TARGET_DIR%"
cls
echo ============================================================
echo   DeepCloud Mobile (Debug Mode - Hot Reload Enabled)
echo ============================================================
echo   项目路径: %TARGET_DIR%
echo.
echo   热加载交互控制指令:
echo     [r]  : 瞬间热加载 (Hot Reload，毫秒级更新 UI 与逻辑)
echo     [R]  : 全局热重启 (Hot Restart，重置应用状态)
echo     [h]  : 查看全部快捷键帮助
echo     [q]  : 安全退出调试会话
echo ============================================================
echo 正在拉起 Flutter Windows 桌面仿真视窗，初次编译约需 20-30 秒，请稍候...
echo.

flutter run -d windows

if %ERRORLEVEL% neq 0 (
    echo.
    echo ============================================================
    echo [启动失败诊断与排障指引]
    echo ============================================================
    echo 常见原因 1: 未开启 Windows「开发者模式」导致符号链接 (Symlink) 创建失败
    echo   -> 解决方案: 请在 Windows 设置中搜索并开启「开发者模式」(Developer Mode)。
    echo.
    echo 常见原因 2: 缺少 Visual Studio 2022 C++ 桌面开发套件
    echo   -> 解决方案: 请运行 VS Installer 勾选「使用 C++ 的桌面开发」。
    echo.
    echo 常见原因 3: 缺少依赖或环境异常
    echo   -> 解决方案: 可在 deepcloud-client 目录下执行 flutter doctor 查验。
    echo ============================================================
)

echo.
echo ============================================================
echo [提示] 调试会话已结束 (退出代码: %ERRORLEVEL%)。
echo 按任意键关闭本窗口...
echo ============================================================
pause >nul
