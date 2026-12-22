param([string]$QtDir = "$PSScriptRoot\.build\qt\5.15.2\msvc2019_64")

$ErrorActionPreference = 'Stop'
$buildDir = "$PSScriptRoot\.build\client"
$exe = "$buildDir\release\dynablaster.exe"
foreach ($file in @("$QtDir\bin\qmake.exe", "$PSScriptRoot\.build\msvc\setup_x64.bat",
                    "$PSScriptRoot\.build\jom\jom.exe", "$PSScriptRoot\client\client.pro")) {
    if (!(Test-Path -LiteralPath $file -PathType Leaf)) { throw "Missing build dependency: $file" }
}

$oldQt = $env:QTDIR
$oldPath = $env:Path
$envQt = (Resolve-Path -LiteralPath $QtDir).Path
New-Item -ItemType Directory -Force -Path $buildDir | Out-Null
Push-Location -LiteralPath $buildDir
try {
    $env:QTDIR = $envQt
    $env:Path = "$envQt\bin;$oldPath"
    # Keep MSVC's environment in the same process as qmake and jom.
    & $env:ComSpec /d /c 'call ..\msvc\setup_x64.bat && qmake ..\..\client\client.pro CONFIG+=release && ..\jom\jom.exe -j 8 release'
    if ($LASTEXITCODE -ne 0) { throw "Client build failed (exit code $LASTEXITCODE)." }
    if (!(Test-Path -LiteralPath $exe -PathType Leaf)) { throw "Missing build output: $exe" }
    Write-Host "Built $exe"
}
finally {
    $env:Path = $oldPath
    $env:QTDIR = $oldQt
    Pop-Location
}
