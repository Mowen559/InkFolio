<#
.SYNOPSIS
  读取本地 android/key.properties 与 Release 签名密钥，生成或一键推送至 GitHub Actions Secrets。
.EXAMPLE
  # 仅查看/导出到本地剪贴板（不推送）
  .\scripts\export-android-signing-secrets.ps1
  # 登录 gh auth login 后直接一键同步到 Mowen559/deepcloud-client
  .\scripts\export-android-signing-secrets.ps1 -PushToGitHub -Repo "Mowen559/deepcloud-client"
#>
param(
    [switch]$PushToGitHub,
    [string]$Repo = "Mowen559/deepcloud-client",
    [string]$GhExe = "gh"
)

$ErrorActionPreference = "Stop"
$clientDir = Split-Path -Parent $PSScriptRoot
$androidDir = Join-Path $clientDir "android"
$propsFile = Join-Path $androidDir "key.properties"

if (-not (Test-Path $propsFile)) {
    throw "未找到 $propsFile，请先确保已生成本地 Release 签名配置。"
}

$props = @{}
Get-Content $propsFile | ForEach-Object {
    $line = $_.Trim()
    if ($line -and -not $line.StartsWith("#") -and $line.Contains("=")) {
        $idx = $line.IndexOf("=")
        $props[$line.Substring(0, $idx).Trim()] = $line.Substring($idx + 1).Trim()
    }
}

$storeRel = $props["storeFile"]
$storePath = if ([System.IO.Path]::IsPathRooted($storeRel)) { $storeRel } else { Join-Path $androidDir $storeRel }
if (-not (Test-Path $storePath)) {
    throw "未找到签名密钥文件: $storePath"
}

$b64 = [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($storePath))
$storePassword = $props["storePassword"]
$keyAlias = $props["keyAlias"]
$keyPassword = $props["keyPassword"]

if ($PushToGitHub) {
    $b64 | & $GhExe secret set ANDROID_KEYSTORE_BASE64 -R $Repo
    $storePassword | & $GhExe secret set ANDROID_KEYSTORE_PASSWORD -R $Repo
    $keyAlias | & $GhExe secret set ANDROID_KEY_ALIAS -R $Repo
    $keyPassword | & $GhExe secret set ANDROID_KEY_PASSWORD -R $Repo
    Write-Host "✅ 已将 4 个 Android Release 签名 Secrets 同步至 $Repo" -ForegroundColor Green
    exit 0
}

$b64Path = Join-Path $androidDir "keystore\ANDROID_KEYSTORE_BASE64.txt"
Set-Content -Path $b64Path -Value $b64 -NoNewline -Encoding Ascii
Write-Host "已导出 Base64 到 gitignored 文件: $b64Path" -ForegroundColor Cyan
Write-Host "请在 GitHub 仓库 ($Repo -> Settings -> Secrets and variables -> Actions) 配置以下 4 项：" -ForegroundColor Yellow
Write-Host "  1. ANDROID_KEYSTORE_BASE64   -> 粘贴 $b64Path 全文"
Write-Host "  2. ANDROID_KEYSTORE_PASSWORD -> 对应 android/key.properties 中的 storePassword"
Write-Host "  3. ANDROID_KEY_ALIAS         -> $keyAlias"
Write-Host "  4. ANDROID_KEY_PASSWORD      -> 对应 android/key.properties 中的 keyPassword"
