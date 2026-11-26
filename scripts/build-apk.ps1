<#
.SYNOPSIS
    DeepCloud 移动端多模式 APK 打包脚本

.DESCRIPTION
    支持以下几种构建模式：
      1. arm64     - 高版本现代设备纯 64 位包（体积最小 ~29MB，仅包含 arm64-v8a）
      2. arm32     - 低版本老旧设备/旧电视盒子纯 32 位包（兼容低配，仅包含 armeabi-v7a）
      3. universal - 双架构混合包 FAT APK（开箱即用，同时包含 64 位与 32 位，体积约 46MB）
      4. split     - 一键分架构打包（同时生成各个独立的轻量 APK）

.EXAMPLE
    .\build-apk.ps1 -Mode arm64
    .\build-apk.ps1 -Mode arm32
    .\build-apk.ps1 -Mode universal
    .\build-apk.ps1 -Mode split
#>

[CmdletBinding()]
param(
    [ValidateSet('arm64', 'arm32', 'universal', 'split')]
    [string]$Mode = 'arm64'
)

$ErrorActionPreference = 'Stop'
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Definition
$ClientDir = Split-Path -Parent $ScriptDir

# serious_python 插件所需的构建环境变量
if ([string]::IsNullOrWhiteSpace($env:SERIOUS_PYTHON_SITE_PACKAGES)) {
    $env:SERIOUS_PYTHON_SITE_PACKAGES = "$ClientDir\build\app\intermediates\serious_python_site_packages"
}
if (-not (Test-Path $env:SERIOUS_PYTHON_SITE_PACKAGES)) {
    New-Item -ItemType Directory -Path $env:SERIOUS_PYTHON_SITE_PACKAGES -Force | Out-Null
}

Set-Location $ClientDir
Write-Host "==========================================" -ForegroundColor Cyan
Write-Host " [DeepCloud] 开始 Android APK 打包: 模式 [$Mode]" -ForegroundColor Cyan
Write-Host "==========================================" -ForegroundColor Cyan

switch ($Mode) {
    'arm64' {
        Write-Host "-> 构建高版本纯 64 位包 (arm64-v8a)..." -ForegroundColor Green
        flutter build apk --release --target-platform android-arm64 --target=lib/main.dart
    }
    'arm32' {
        Write-Host "-> 构建低版本纯 32 位包 (armeabi-v7a)..." -ForegroundColor Green
        flutter build apk --release --target-platform android-arm --target=lib/main.dart
    }
    'universal' {
        Write-Host "-> 构建双架构混合包 (arm64-v8a + armeabi-v7a)..." -ForegroundColor Green
        flutter build apk --release --target=lib/main.dart
    }
    'split' {
        Write-Host "-> 一键按架构拆分构建 (split-per-abi)..." -ForegroundColor Green
        flutter build apk --release --split-per-abi --target=lib/main.dart
    }
}

Write-Host "`n✅ 打包完成！输出文件如下：" -ForegroundColor Green
Get-ChildItem -Path "build\app\outputs\flutter-apk\*.apk" | Select-Object Name, @{Name="Size (MB)"; Expression={[math]::Round($_.Length / 1MB, 2)}}, LastWriteTime | Format-Table -AutoSize
