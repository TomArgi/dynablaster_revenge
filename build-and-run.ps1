param([string]$QtDir = "$PSScriptRoot\.build\qt\5.15.2\msvc2019_64")

$ErrorActionPreference = 'Stop'
$QtDir = (Resolve-Path -LiteralPath $QtDir).Path
& "$PSScriptRoot\build.ps1" -QtDir $QtDir

$oldPath = $env:Path
try {
    $env:Path = "$QtDir\bin;$PSScriptRoot\client\lib64;$oldPath"
    # The game resolves data/logo and other assets relative to client.
    Start-Process -FilePath "$PSScriptRoot\.build\client\release\dynablaster.exe" -WorkingDirectory "$PSScriptRoot\client"
}
finally {
    $env:Path = $oldPath
}
