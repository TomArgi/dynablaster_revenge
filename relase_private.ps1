param([string]$QtDir = "$PSScriptRoot\.build\qt\5.15.2\msvc2019_64")

$ErrorActionPreference = 'Stop'
$QtDir = (Resolve-Path -LiteralPath $QtDir).Path
& "$PSScriptRoot\build.ps1" -QtDir $QtDir

Add-Type -AssemblyName System.IO.Compression.FileSystem
$output = Join-Path $PSScriptRoot 'release'
$archive = Join-Path $PSScriptRoot 'release.zip'
$work = Join-Path $PSScriptRoot ".build\private-$([guid]::NewGuid().ToString('N'))"
$stage = Join-Path $work 'release'
$oldPath = $env:Path
$oldQt = $env:QTDIR
New-Item -ItemType Directory -Path $stage -Force | Out-Null
try {
    $env:QTDIR = $QtDir
    $env:Path = "$QtDir\bin;$oldPath"
    $server = New-Item -ItemType Directory -Force -Path "$PSScriptRoot\.build\server"
    Push-Location -LiteralPath $server.FullName
    try {
        & $env:ComSpec /d /c 'call ..\msvc\setup_x64.bat && qmake ..\..\server\server.pro CONFIG+=release && ..\jom\jom.exe -j 8 release'
        if ($LASTEXITCODE -ne 0) { throw 'Server build failed.' }
    } finally { Pop-Location }

    Copy-Item -LiteralPath "$PSScriptRoot\.build\client\release\dynablaster.exe",
        "$PSScriptRoot\.build\server\release\server.exe","$PSScriptRoot\client\lib64\SDL2.dll" -Destination $stage
    Copy-Item -LiteralPath "$PSScriptRoot\client\data" -Destination $stage -Recurse

    # Restore the distributed settings without changing the player's local files.
    & git -C $PSScriptRoot archive --format=zip "--output=$work\settings.zip" HEAD client/data/game.ini client/data/server.ini
    if ($LASTEXITCODE -ne 0) { throw 'Could not read the default settings from Git.' }
    [IO.Compression.ZipFile]::ExtractToDirectory("$work\settings.zip", "$work\defaults")
    Copy-Item "$work\defaults\client\data\*.ini" "$stage\data" -Force

    foreach ($exe in 'dynablaster.exe','server.exe') {
        & "$QtDir\bin\windeployqt.exe" --release --no-compiler-runtime --no-translations "$stage\$exe"
        if ($LASTEXITCODE -ne 0) { throw "Qt deployment failed for $exe." }
    }
    $redist = @(Get-Item "$PSScriptRoot\.build\downloads\*CRT.Redist.X64.base.vsix")
    if ($redist.Count -ne 1) { throw 'Expected one x64 CRT redist package in .build\downloads.' }
    [IO.Compression.ZipFile]::ExtractToDirectory($redist[0].FullName, "$work\crt")
    Copy-Item "$work\crt\Contents\VC\Redist\MSVC\*\x64\Microsoft.VC143.CRT\*.dll" $stage

    foreach ($file in 'dynablaster.exe','server.exe','SDL2.dll','Qt5Core.dll','Qt5Gui.dll',
        'Qt5Widgets.dll','Qt5Network.dll','Qt5OpenGL.dll','platforms\qwindows.dll',
        'msvcp140.dll','vcruntime140.dll','vcruntime140_1.dll','data\game\block.hjb','data\logo\stim.png') {
        if (!(Test-Path -LiteralPath "$stage\$file" -PathType Leaf)) { throw "Missing release file: $file" }
    }
    Write-Host 'Creating release.zip...'
    [IO.Compression.ZipFile]::CreateFromDirectory($stage, "$work\release.zip",
        [IO.Compression.CompressionLevel]::Optimal, $true)

    # Only replace the previous package once the new one is complete.
    foreach ($path in $output,$archive) {
        if (Test-Path -LiteralPath $path) {
            $item = Get-Item -LiteralPath $path -Force
            if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint -or
                $item.PSIsContainer -ne ($path -eq $output)) { throw "Unexpected output path: $path" }
        }
    }
    if (Test-Path -LiteralPath $output) { Move-Item -LiteralPath $output -Destination "$work\previous" }
    Move-Item -LiteralPath $stage -Destination $output
    Move-Item -LiteralPath "$work\release.zip" -Destination $archive -Force
    Write-Host "Ready: $output and $archive"
} finally {
    $env:Path = $oldPath
    $env:QTDIR = $oldQt
    if ((Test-Path -LiteralPath "$work\previous") -and !(Test-Path -LiteralPath $output)) {
        Move-Item -LiteralPath "$work\previous" -Destination $output
    }
    Remove-Item -LiteralPath $work -Recurse -Force
}
