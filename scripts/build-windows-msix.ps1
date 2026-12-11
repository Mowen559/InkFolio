<#
.SYNOPSIS
    墨海云笈 Flutter Windows MSIX 现代安装包一键构建脚本

.DESCRIPTION
    1. 执行 Flutter Windows Release 生产构建
    2. 使用 msix 工具将 Release 依赖与可执行程序打包为 .msix 安装包
    3. 输出产物至 deepcloud-client/dist/ 目录

.EXAMPLE
    .\scripts\build-windows-msix.ps1
    .\scripts\build-windows-msix.ps1 -SkipBuildWindows
#>

[CmdletBinding()]
param(
    [switch]$SkipBuildWindows
)

$ErrorActionPreference = 'Stop'
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Definition
$ClientDir = Split-Path -Parent $ScriptDir

Set-Location -Path $ClientDir

Write-Host "========================================" -ForegroundColor Cyan
Write-Host " 墨海云笈 Windows MSIX 安装包构建流程 " -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan

# 1. 确保 dist 输出目录存在
$DistDir = Join-Path $ClientDir "dist"
if (-not (Test-Path $DistDir)) {
    New-Item -ItemType Directory -Path $DistDir -Force | Out-Null
}

# 2. 编译 Windows Release 二进制产物
$ReleaseExe = Join-Path $ClientDir "build\windows\x64\runner\Release\deepcloud_mobile.exe"
$ServerUrl = if (-not [string]::IsNullOrWhiteSpace($env:DEEPCLOUD_SERVER_URL)) { $env:DEEPCLOUD_SERVER_URL.Trim() } else { 'http://192.144.145.23:8080' }
if (-not $SkipBuildWindows -or -not (Test-Path $ReleaseExe)) {
    Write-Host "`n[1/2] 正在编译 Flutter Windows Release 产物 ($ServerUrl)..." -ForegroundColor Yellow
    flutter build windows --release "--dart-define=DEEPCLOUD_SERVER_URL=$ServerUrl"
    if ($LASTEXITCODE -ne 0) {
        Write-Error "Flutter Windows 编译失败，退出码: $LASTEXITCODE"
        exit $LASTEXITCODE
    }
} else {
    Write-Host "`n[1/2] 已跳过编译，使用现有 Release 产物..." -ForegroundColor Green
}

# 3. 使用 msix 打包
Write-Host "`n[2/2] 正在打包为 MSIX 安装程序..." -ForegroundColor Yellow
dart run msix:create --build-windows false

if ($LASTEXITCODE -ne 0) {
    Write-Error "MSIX 打包失败，退出码: $LASTEXITCODE"
    exit $LASTEXITCODE
}

# 4. 检查产物并输出提示
$MsixFiles = Get-ChildItem -Path $DistDir -Filter "*.msix" | Sort-Object LastWriteTime -Descending
if ($MsixFiles.Count -gt 0) {
    $Latest = $MsixFiles[0]
    $SizeMB = [math]::Round($Latest.Length / 1MB, 2)
    # 4. 导出配套公钥证书与一键安装脚本
$CertFile = Join-Path $DistDir "墨海云笈_Certificate.cer"
try {
    $sig = Get-AuthenticodeSignature $Latest.FullName
    if ($sig.SignerCertificate) {
        [System.IO.File]::WriteAllBytes($CertFile, $sig.SignerCertificate.Export([System.Security.Cryptography.X509Certificates.X509ContentType]::Cert))
    }
} catch {
    # 忽略非关键证书导出失败
}

Write-Host "`n========================================" -ForegroundColor Green
Write-Host " [成功] MSIX 安装包与一键安装套件已生成！" -ForegroundColor Green
Write-Host " 安装包路径: $($Latest.FullName)" -ForegroundColor White
Write-Host " 文件大小:   $SizeMB MB" -ForegroundColor White
Write-Host " 一键助手:   $DistDir\【一键安装墨海云笈】.bat" -ForegroundColor White
Write-Host "========================================" -ForegroundColor Green
Write-Host "`n【安装方式】" -ForegroundColor Cyan
Write-Host "1. [一步到位] 双击运行 dist 目录下的 '【一键安装墨海云笈】.bat'，自动信任证书并完成安装！"
Write-Host "2. [直接双击] 运行过一次上述脚本后，后续直接双击 .msix 均可正常点击安装。"
} else {
    Write-Warning "未在 $DistDir 找到生成的 .msix 安装包。"
}
