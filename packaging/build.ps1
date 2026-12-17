[CmdletBinding()]
param([ValidateSet("Check", "Android", "AndroidRelease", "Windows", "Installer", "All")][string]$Target="Check")
$ErrorActionPreference="Stop"
$project=(Get-Item -LiteralPath (Join-Path $PSScriptRoot '..')).FullName
$aliasDrive=$null
$location=$project
function Invoke-FlylinkStep {
    param([string]$Tool,[string[]]$Options)
    & $Tool @Options
    if ($LASTEXITCODE -ne 0) {throw "$Tool exited with $LASTEXITCODE"}
}
function Find-InnoSetup {
    $cmd = Get-Command iscc -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $candidates = @(
        (Join-Path $env:LOCALAPPDATA 'Programs\Inno Setup 6\ISCC.exe'),
        (Join-Path ${env:ProgramFiles(x86)} 'Inno Setup 6\ISCC.exe')
    )
    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-Path -LiteralPath $candidate)) { return $candidate }
    }
    throw "Inno Setup 6 (ISCC.exe) not found on PATH or standard install directories."
}
function Invoke-Check {
    param([string]$Root)
    Set-Location -LiteralPath (Join-Path $Root 'app')
    Invoke-FlylinkStep 'flutter' @('analyze')
    Invoke-FlylinkStep 'flutter' @('test','--dart-define=PREVIEWS=true')
    Set-Location -LiteralPath (Join-Path $Root 'backend')
    Invoke-FlylinkStep 'npm' @('install','--no-audit','--no-fund')
    Invoke-FlylinkStep 'npm' @('run','check')
    Invoke-FlylinkStep 'npm' @('test')
}
if ($project.Contains('&')) {
    $drive=([char[]](70..90) | Where-Object { -not (Test-Path -LiteralPath ("${_}:\")) } | Select-Object -First 1)
    if (-not $drive) {throw "A free drive letter is required for this path."}
    $aliasDrive="${drive}:"
    Invoke-FlylinkStep 'subst.exe' @($aliasDrive,$project)
    $location="$aliasDrive\"
}
$appDir = Join-Path $location 'app'
Push-Location -LiteralPath $appDir
try {
    Invoke-FlylinkStep 'flutter' @('pub','get')
    switch($Target) {
        'Check' {
            Invoke-Check -Root $location
        }
        'Android' {
            Invoke-FlylinkStep 'flutter' @('build','apk','--debug')
        }
        'AndroidRelease' {
            Invoke-FlylinkStep 'flutter' @('build','apk','--release')
            Invoke-FlylinkStep 'flutter' @('build','appbundle','--release')
        }
        'Windows' {
            Invoke-FlylinkStep 'flutter' @('build','windows','--release')
        }
        'Installer' {
            Invoke-FlylinkStep 'flutter' @('build','windows','--release')
            $iscc = Find-InnoSetup
            Invoke-FlylinkStep $iscc @((Join-Path $location 'packaging\Flylink.iss'))
        }
        'All' {
            Invoke-Check -Root $location
            Set-Location -LiteralPath $appDir
            Invoke-FlylinkStep 'flutter' @('build','apk','--debug')
            Invoke-FlylinkStep 'flutter' @('build','apk','--release')
            Invoke-FlylinkStep 'flutter' @('build','appbundle','--release')
            Invoke-FlylinkStep 'flutter' @('build','windows','--release')
            $iscc = Find-InnoSetup
            Invoke-FlylinkStep $iscc @((Join-Path $location 'packaging\Flylink.iss'))
        }
    }
} finally {
    Pop-Location
    if ($aliasDrive) { & subst.exe $aliasDrive /D }
}
