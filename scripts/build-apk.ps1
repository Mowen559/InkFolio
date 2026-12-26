<#
.SYNOPSIS
    墨海云笈 移动端多模式 APK 打包脚本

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
    [string]$Mode = 'arm64',
    [switch]$RefreshPythonDist
)

$ErrorActionPreference = 'Stop'
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Definition
$ClientDir = Split-Path -Parent $ScriptDir

function Test-PythonDistComplete {
    param([string]$DistDir)
    if ([string]::IsNullOrWhiteSpace($DistDir) -or -not (Test-Path $DistDir)) { return $false }
    foreach ($abi in @('arm64-v8a', 'armeabi-v7a', 'x86_64')) {
        $abiDir = Join-Path $DistDir $abi
        foreach ($lib in @('libpython3.12.so', 'libpythonbundle.so', 'libpythonsitepackages.so')) {
            if (-not (Test-Path (Join-Path $abiDir $lib))) { return $false }
        }
    }
    return $true
}

# serious_python 插件所需的构建环境变量（优先复用本地 Python 缓存，避免从 GitHub 重复下载）
$LocalPythonCacheRoot = if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
    Join-Path $env:LOCALAPPDATA "deepcloud"
} else {
    Join-Path $HOME ".cache\deepcloud"
}
$PersistedPythonDist = Join-Path $LocalPythonCacheRoot "serious_python_dist"
$PersistedSitePackages = Join-Path $LocalPythonCacheRoot "serious_python_site_packages"
$BuildPythonDist = Join-Path $ClientDir "build\serious_python_dist"
$BuildSitePackages = Join-Path $ClientDir "build\app\intermediates\serious_python_site_packages"

if ([string]::IsNullOrWhiteSpace($env:SERIOUS_PYTHON_SITE_PACKAGES)) {
    if ((Test-Path $BuildSitePackages) -and (Get-ChildItem -Path $BuildSitePackages -ErrorAction SilentlyContinue | Select-Object -First 1)) {
        $env:SERIOUS_PYTHON_SITE_PACKAGES = $BuildSitePackages
    } elseif ((Test-Path $PersistedSitePackages) -and (Get-ChildItem -Path $PersistedSitePackages -ErrorAction SilentlyContinue | Select-Object -First 1)) {
        $env:SERIOUS_PYTHON_SITE_PACKAGES = $PersistedSitePackages
    } else {
        $env:SERIOUS_PYTHON_SITE_PACKAGES = $BuildSitePackages
    }
}
if (-not (Test-Path $env:SERIOUS_PYTHON_SITE_PACKAGES)) {
    New-Item -ItemType Directory -Path $env:SERIOUS_PYTHON_SITE_PACKAGES -Force | Out-Null
}

if ($RefreshPythonDist) {
    $env:FORCE_PYTHON_DOWNLOAD = 'true'
    Remove-Item Env:\SERIOUS_PYTHON_BUILD_DIST -ErrorAction SilentlyContinue
    Write-Host "-> 已开启 -RefreshPythonDist，将忽略本地 Python 缓存并重新拉取" -ForegroundColor Yellow
} elseif ([string]::IsNullOrWhiteSpace($env:SERIOUS_PYTHON_BUILD_DIST)) {
    foreach ($candidate in @($BuildPythonDist, $PersistedPythonDist, (Join-Path $ClientDir "build\cached_python_dist"))) {
        if (Test-PythonDistComplete $candidate) {
            $env:SERIOUS_PYTHON_BUILD_DIST = $candidate
            Write-Host "-> 优先复用本地 Python 运行时缓存: $candidate" -ForegroundColor Green
            break
        }
    }
    if ((Test-PythonDistComplete $BuildPythonDist) -and -not (Test-PythonDistComplete $PersistedPythonDist)) {
        New-Item -ItemType Directory -Path $PersistedPythonDist -Force | Out-Null
        Copy-Item -Path "$BuildPythonDist\*" -Destination $PersistedPythonDist -Recurse -Force
    }
}

function Configure-GradleProxyFromEnv {
    if (-not [string]::IsNullOrWhiteSpace($env:JAVA_TOOL_OPTIONS)) { return }

    $parseProxy = {
        param([string]$RawUrl)
        if ([string]::IsNullOrWhiteSpace($RawUrl)) { return $null }
        $candidate = $RawUrl.Trim()
        if ($candidate -notmatch '^[a-zA-Z][a-zA-Z0-9+.-]*://') {
            $candidate = "http://$candidate"
        }
        $uri = $null
        if (-not [Uri]::TryCreate($candidate, [UriKind]::Absolute, [ref]$uri)) { return $null }
        if ($uri.Scheme -notin @('http', 'https') -or [string]::IsNullOrWhiteSpace($uri.Host) -or $uri.Port -le 0) {
            return $null
        }
        return @{ Host = $uri.Host; Port = $uri.Port }
    }

    $httpProxy = & $parseProxy $env:HTTP_PROXY
    $httpsProxy = & $parseProxy $env:HTTPS_PROXY
    if (-not $httpProxy -and $httpsProxy) { $httpProxy = $httpsProxy }
    if (-not $httpsProxy -and $httpProxy) { $httpsProxy = $httpProxy }
    if (-not $httpProxy -and -not $httpsProxy) { return }

    $jvmProps = @(
        "-Dhttp.proxyHost=$($httpProxy.Host)"
        "-Dhttp.proxyPort=$($httpProxy.Port)"
        "-Dhttps.proxyHost=$($httpsProxy.Host)"
        "-Dhttps.proxyPort=$($httpsProxy.Port)"
        '"-Dhttp.nonProxyHosts=localhost|127.0.0.1|*.aliyun.com|*.flutter-io.cn"'
    )
    $env:JAVA_TOOL_OPTIONS = $jvmProps -join ' '
    Write-Host "-> 已为 Gradle 透传代理配置 ($($httpsProxy.Host):$($httpsProxy.Port))" -ForegroundColor DarkCyan
}

Set-Location $ClientDir
Configure-GradleProxyFromEnv
$ServerUrl = if (-not [string]::IsNullOrWhiteSpace($env:DEEPCLOUD_SERVER_URL)) { $env:DEEPCLOUD_SERVER_URL.Trim() } else { 'http://192.144.145.23:8080' }
Write-Host "==========================================" -ForegroundColor Cyan
Write-Host " [墨海云笈] 开始 Android APK 打包: 模式 [$Mode]" -ForegroundColor Cyan
Write-Host " -> 目标云端服务: $ServerUrl" -ForegroundColor Cyan
Write-Host "==========================================" -ForegroundColor Cyan

$BuildStartedAt = Get-Date
$global:LASTEXITCODE = 0
switch ($Mode) {
    'arm64' {
        Write-Host "-> 构建高版本纯 64 位包 (arm64-v8a)..." -ForegroundColor Green
        flutter build apk --release --target-platform android-arm64 --target=lib/main.dart "--dart-define=DEEPCLOUD_SERVER_URL=$ServerUrl"
    }
    'arm32' {
        Write-Host "-> 构建低版本纯 32 位包 (armeabi-v7a)..." -ForegroundColor Green
        flutter build apk --release --target-platform android-arm --target=lib/main.dart "--dart-define=DEEPCLOUD_SERVER_URL=$ServerUrl"
    }
    'universal' {
        Write-Host "-> 构建双架构混合包 (arm64-v8a + armeabi-v7a)..." -ForegroundColor Green
        flutter build apk --release --target=lib/main.dart "--dart-define=DEEPCLOUD_SERVER_URL=$ServerUrl"
    }
    'split' {
        Write-Host "-> 一键按架构拆分构建 (split-per-abi)..." -ForegroundColor Green
        flutter build apk --release --split-per-abi --target=lib/main.dart "--dart-define=DEEPCLOUD_SERVER_URL=$ServerUrl"
    }
}

if ($LASTEXITCODE -ne 0) {
    Write-Host "`n❌ Android APK 打包失败！flutter build apk 退出码: $LASTEXITCODE" -ForegroundColor Red
    exit $LASTEXITCODE
}

$PubspecPath = Join-Path $ClientDir "pubspec.yaml"
$AppVersion = "1.0.0"
if (Test-Path $PubspecPath) {
    $verMatch = Select-String -Path $PubspecPath -Pattern '^version:\s*([0-9]+\.[0-9]+\.[0-9]+)' | Select-Object -First 1
    if ($verMatch) { $AppVersion = $verMatch.Matches[0].Groups[1].Value }
}
$DistDir = Join-Path $ClientDir "dist"
if (-not (Test-Path $DistDir)) { New-Item -ItemType Directory -Path $DistDir -Force | Out-Null }

$ApkOutDir = Join-Path $ClientDir "build\app\outputs\flutter-apk"
$ExpectedApkNames = switch ($Mode) {
    'split' { @('app-armeabi-v7a-release.apk', 'app-arm64-v8a-release.apk', 'app-x86_64-release.apk') }
    default { @('app-release.apk') }
}

$CopiedApks = @()
foreach ($apkName in $ExpectedApkNames) {
    $apkPath = Join-Path $ApkOutDir $apkName
    if (-not (Test-Path $apkPath)) { continue }
    $apk = Get-Item -Path $apkPath
    if ($apk.LastWriteTime -lt $BuildStartedAt.AddSeconds(-5)) {
        Write-Warning "跳过非本次构建的旧产物: $($apk.Name) ($($apk.LastWriteTime))"
        continue
    }
    $suffix = if ($apk.Name -match '^app-(.+)-release\.apk$') { "_$($Matches[1])" } else { "" }
    $destPath = Join-Path $DistDir "墨海云笈_v${AppVersion}${suffix}.apk"
    Copy-Item -Path $apk.FullName -Destination $destPath -Force
    $CopiedApks += (Get-Item -Path $destPath)
}

if ($CopiedApks.Count -eq 0) {
    throw "未在 $ApkOutDir 找到本次构建 ($Mode) 生成的新 APK 产物，请检查构建输出。"
}

Write-Host "`n✅ 打包完成！输出文件如下：" -ForegroundColor Green
$CopiedApks | Select-Object Name, @{Name="Size (MB)"; Expression={[math]::Round($_.Length / 1MB, 2)}}, LastWriteTime | Format-Table -AutoSize
