<#
.SYNOPSIS
    墨海云笈 Flutter Windows EXE 标准安装包一键构建脚本

.DESCRIPTION
    1. 编译 Flutter Windows Release 生产二进制
    2. 使用 Inno Setup 编译器将应用与依赖打包为 墨海云笈_Windows_Setup_v<version>.exe
    3. 输出产物至 deepcloud-client/dist/ 目录

.EXAMPLE
    .\scripts\build-windows-exe.ps1
    .\scripts\build-windows-exe.ps1 -SkipBuildWindows
#>

[CmdletBinding()]
param(
    [switch]$SkipBuildWindows
)

$ErrorActionPreference = 'Stop'
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Definition
$ClientDir = Split-Path -Parent $ScriptDir
$RootDir = Split-Path -Parent $ClientDir

Set-Location -Path $ClientDir

Write-Host "========================================" -ForegroundColor Cyan
Write-Host " 墨海云笈 Windows EXE 安装包构建流程 " -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan

# 1. 查找 ISCC 编译器路径
$IsccCandidates = @(
    "$RootDir\bin\innosetup\app\ISCC.exe",
    "$env:ProgramFiles (x86)\Inno Setup 6\ISCC.exe",
    "$env:ProgramFiles\Inno Setup 6\ISCC.exe",
    "$env:ProgramFiles\Inno Setup 7\ISCC.exe"
)
$IsccExe = $null
foreach ($candidate in $IsccCandidates) {
    if (Test-Path $candidate) {
        $IsccExe = $candidate
        break
    }
}
if (-not $IsccExe) {
    $found = Get-Command "iscc" -ErrorAction SilentlyContinue
    if ($found) { $IsccExe = $found.Source }
}
if (-not $IsccExe) {
    Write-Error "未找到 Inno Setup 编译器 (ISCC.exe)。"
    exit 1
}

# 2. 确保 dist 目录存在
$DistDir = Join-Path $ClientDir "dist"
if (-not (Test-Path $DistDir)) {
    New-Item -ItemType Directory -Path $DistDir -Force | Out-Null
}

# 3. 编译 Flutter Windows 产物
$ReleaseExe = Join-Path $ClientDir "build\windows\x64\runner\Release\deepcloud_mobile.exe"
$ServerUrl = if (-not [string]::IsNullOrWhiteSpace($env:DEEPCLOUD_SERVER_URL)) { $env:DEEPCLOUD_SERVER_URL.Trim() } else { 'http://192.144.145.23:8080' }
if (-not $SkipBuildWindows -or -not (Test-Path $ReleaseExe)) {
    Write-Host "`n[1/2] 正在使用最新代码编译 Flutter Windows Release ($ServerUrl)..." -ForegroundColor Yellow
    flutter build windows --release "--dart-define=DEEPCLOUD_SERVER_URL=$ServerUrl"
    if ($LASTEXITCODE -ne 0) {
        Write-Error "Flutter Windows 编译失败，退出码: $LASTEXITCODE"
        exit $LASTEXITCODE
    }
} else {
    Write-Host "`n[1/2] 已跳过编译，使用现有 Release 产物..." -ForegroundColor Green
}

# 4. 执行 Inno Setup 编译打包
Write-Host "`n[2/2] 正在调用 Inno Setup 编译生成 Setup.exe..." -ForegroundColor Yellow
$IssFile = Join-Path $ClientDir "windows\installer.iss"
& $IsccExe $IssFile

if ($LASTEXITCODE -ne 0) {
    Write-Error "Inno Setup 打包失败，退出码: $LASTEXITCODE"
    exit $LASTEXITCODE
}

# 5. 检索安装包产物
$ExeFiles = Get-ChildItem -Path $DistDir -Filter "*Setup*.exe" | Sort-Object LastWriteTime -Descending
if ($ExeFiles.Count -gt 0) {
    $Latest = $ExeFiles[0]
    $SizeMB = [math]::Round($Latest.Length / 1MB, 2)
    Write-Host "`n========================================" -ForegroundColor Green
    Write-Host " [成功] EXE 安装程序已生成！" -ForegroundColor Green
    Write-Host " 安装包路径: $($Latest.FullName)" -ForegroundColor White
    Write-Host " 安装包大小: $SizeMB MB" -ForegroundColor White
    Write-Host "========================================" -ForegroundColor Green
    Write-Host "`n【安装说明】" -ForegroundColor Cyan
    Write-Host "双击 $($Latest.Name) 即可启动标准向导安装，选择路径、创建桌面快捷方式，且支持控制面板彻底卸载！"
} else {
    Write-Warning "未在 $DistDir 找到生成的 Setup.exe 安装包。"
}
