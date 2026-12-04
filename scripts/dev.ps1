<#
.SYNOPSIS
    DeepCloud Flutter 热启动调试脚本（默认连接远端云服务）

.EXAMPLE
    .\scripts\dev.ps1
    .\scripts\dev.ps1 -Device windows
    .\scripts\dev.ps1 -Local
#>

[CmdletBinding(PositionalBinding = $false)]
param(
    [switch]$Local,
    [string]$Device,
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$ExtraArgs
)

$ErrorActionPreference = 'Stop'
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Definition
$ClientDir = Split-Path -Parent $ScriptDir

Set-Location -Path $ClientDir

$ServerUrl = if ($Local) {
    'http://127.0.0.1:8080'
} elseif ($env:DEEPCLOUD_SERVER_URL) {
    $env:DEEPCLOUD_SERVER_URL
} else {
    'http://192.144.145.23:8080'
}

Write-Host "[Flutter Dev] 目标云端服务: $ServerUrl" -ForegroundColor Cyan

$CmdArgs = @('run', "--dart-define=DEEPCLOUD_SERVER_URL=$ServerUrl")
if ($Device) {
    $CmdArgs += @('-d', $Device)
}
if ($ExtraArgs) {
    $CmdArgs += $ExtraArgs
}

& flutter @CmdArgs
