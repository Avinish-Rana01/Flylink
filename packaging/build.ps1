[CmdletBinding()]
param([ValidateSet('Icon','Engine','Studio','Check','Installer','All')][string]$Target='All')
$ErrorActionPreference='Stop'
function Run-Step([string]$Exe,[string[]]$Options) {
  & $Exe @Options
  if($LASTEXITCODE -ne 0){throw "$Exe exited with $LASTEXITCODE"}
}
$root=(Get-Item -LiteralPath (Join-Path $PSScriptRoot '..')).FullName
$aliasDrive=$null
if($root.Contains('&')){
  $drive=([char[]](70..90) | Where-Object {-not (Test-Path -LiteralPath ("${_}:\"))} | Select-Object -First 1)
  if(!$drive){throw 'Need a free drive letter'}
  $aliasDrive="${drive}:"
  Run-Step 'subst.exe' @($aliasDrive,$root)
  $root="$aliasDrive\"
}
Push-Location -LiteralPath $root
try{
  & .\packaging\generate_icon.ps1
  if($Target -eq 'Icon'){return}
  $ff=$env:FLYLINK_FFMPEG
  if(!$ff){
    $ff=(Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WinGet\Packages\Gyan.FFmpeg.Shared*\*\include\libavcodec\avcodec.h" | Select-Object -First 1).Directory.Parent.Parent.FullName
  }
  if(!(Test-Path "$ff\lib\avcodec.lib")){throw 'Install Gyan.FFmpeg.Shared or set FLYLINK_FFMPEG'}
  $vs=& "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
  $cmake="$vs\Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe"
  if(!(Test-Path $cmake)){$cmake=(Get-Command cmake).Source}
  $ctest=Join-Path (Split-Path $cmake) ctest.exe
  $env:PATH="$ff\bin;$env:PATH"
  Run-Step $cmake @('-S','engine','-B','out/native','-G','Visual Studio 17 2022','-A','x64',"-DFFMPEG=$ff")
  Run-Step $cmake @('--build','out/native','--config','Release','--parallel','4')
  if($Target -eq 'Engine'){return}
  if($Target -in 'All','Check'){
    Run-Step $ctest @('--test-dir','out/native','-C','Release','--output-on-failure')
    Run-Step 'dotnet' @('test','studio/FlylinkStudio.sln','-c','Release')
  }
  Run-Step 'dotnet' @('publish','studio/FlylinkStudio','-c','Release','-r','win-x64','--self-contained','true','-o','out/studio')
  $dest='out/studio'
  New-Item -ItemType Directory -Force "$dest/tools" | Out-Null
  $scrCmd=Get-Command scrcpy.exe -ErrorAction SilentlyContinue
  $scr=if($scrCmd){(Get-Item $scrCmd.Source -Force).FullName}else{(Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WinGet\Packages\Genymobile.scrcpy*\*\scrcpy.exe" -ErrorAction SilentlyContinue | Select-Object -First 1).FullName}
  if(!$scr -or !(Test-Path -LiteralPath $scr)){throw 'Install Genymobile.scrcpy 5.0.1 or add scrcpy.exe to PATH'}
  if((Get-Item -LiteralPath $scr).LinkType){$scr=(Get-Item -LiteralPath $scr).Target}
  if(!((& $scr --version | Select-Object -First 1) -match '^scrcpy 5\.0\.1 ')){throw 'Need scrcpy 5.0.1'}
  $tools=Split-Path $scr
  $serverHash=(Get-FileHash -LiteralPath (Join-Path $tools 'scrcpy-server') -Algorithm SHA256).Hash
  if($serverHash -ne '764EB6F79811D5211FE9DF341120882BA9994C7A61B897D7BF3FB662E53BC536'){throw 'Unexpected scrcpy-server hash'}
  foreach($f in 'adb.exe','AdbWinApi.dll','AdbWinUsbApi.dll','scrcpy-server','LICENSE.txt'){Copy-Item -LiteralPath (Join-Path $tools $f) -Destination "$dest/tools" -Force}
  Copy-Item "$ff\bin\*.dll" $dest -Force
  Copy-Item "$ff\bin\ffmpeg.exe","$ff\bin\ffprobe.exe" "$dest/tools" -Force
  if(Test-Path 'companion\gradlew.bat'){
    if(!$env:JAVA_HOME -and (Test-Path 'C:\Program Files\Android\Android Studio\jbr')){$env:JAVA_HOME='C:\Program Files\Android\Android Studio\jbr'}
    Push-Location 'companion'
    try{ Run-Step '.\gradlew.bat' @('assembleRelease','--quiet') } finally { Pop-Location }
    $apk='companion\app\build\outputs\apk\release\app-release.apk'
    if(Test-Path $apk){
      Copy-Item $apk "$dest/tools/FlylinkCompanion.apk" -Force
      New-Item -ItemType Directory -Force 'dist/Studio' | Out-Null
      Copy-Item $apk 'dist/Studio/FlylinkCompanion.apk' -Force
    }
  }
  Copy-Item "out/native/Release/flylink_engine.dll","engine/src/filter.hlsl","THIRD_PARTY_NOTICES.txt","$ff\LICENSE*" $dest -Force
  $packages=if($env:NUGET_PACKAGES){$env:NUGET_PACKAGES}else{Join-Path $HOME '.nuget\packages'}
  $runtime=(Get-Content "$dest/FlylinkStudio.runtimeconfig.json" -Raw | ConvertFrom-Json).runtimeOptions.includedFrameworks
  foreach($framework in $runtime){
    $name=$framework.name.ToLowerInvariant()
    $src="$packages\$name.runtime.win-x64\$($framework.version)"
    New-Item -ItemType Directory -Force "$dest\licenses\$name" | Out-Null
    Copy-Item "$src\LICENSE*","$src\THIRD-PARTY-NOTICES*" "$dest\licenses\$name" -Force
  }
  if($Target -in 'All','Installer'){
    $iscc=@("$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe","${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe")|Where-Object {Test-Path $_}|Select-Object -First 1
    if(!$iscc){$iscc=(Get-Command iscc.exe).Source}
    Run-Step $iscc @('/Qp','packaging\Flylink.iss')
  }
}finally{
  Pop-Location
  if($aliasDrive){& subst.exe $aliasDrive /D}
}
