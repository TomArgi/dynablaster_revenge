# Run .\release.ps1 v1.2.3 -BuildOnly to test packaging without contacting GitHub.
[CmdletBinding()]
param(
    [Parameter(Mandatory, Position=0)]
    [ValidatePattern('^[a-zA-Z0-9][a-zA-Z0-9._-]*$')]
    [string]$Tag,
    [switch]$BuildOnly,
    [string]$QtDir = "$PSScriptRoot\.build\qt\5.15.2\msvc2019_64",
    [string]$CompilerSetup = "$PSScriptRoot\.build\msvc\setup_x64.bat",
    [string]$Jom = "$PSScriptRoot\.build\jom\jom.exe",
    [string]$RedistDir
)

$ErrorActionPreference = 'Stop'
function Invoke-Checked {
    param([string]$Program, [Parameter(ValueFromRemainingArguments)] [string[]]$Arguments)
    & $Program @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Program failed with exit code $LASTEXITCODE" }
}

Add-Type -AssemblyName System.IO.Compression.FileSystem
Push-Location $PSScriptRoot
$originalPath = $env:Path
try {
    # Make Git available to this script and its child processes only.
    if (!(Get-Command git.exe -CommandType Application -ErrorAction SilentlyContinue)) {
        $gitDir = @(
            "$env:ProgramFiles\Git\cmd"
            "$env:LOCALAPPDATA\Programs\Git\cmd"
            "$env:USERPROFILE\.cache\codex-runtimes\codex-primary-runtime\dependencies\native\git\cmd"
        ) | Where-Object { Test-Path -LiteralPath "$_\git.exe" -PathType Leaf } |
            Select-Object -First 1
        if (!$gitDir) {
            throw 'Git was not found. Install Git for Windows with winget install --id Git.Git -e, then reopen PowerShell.'
        }
        $env:Path = "$gitDir;$env:Path"
    }

    $commit = Invoke-Checked git rev-parse HEAD
    if (Invoke-Checked git status --porcelain --untracked-files=no) {
        throw 'Commit or stash tracked changes before building a release.'
    }
    if (!$BuildOnly) {
        $origin = Invoke-Checked git remote get-url origin
        if ($origin -notmatch '^(?:https://github\.com/|git@github\.com:)([\w.-]+/[\w.-]+?)(?:\.git)?$') {
            throw 'Expected a GitHub origin remote.'
        }
        $repo = $Matches[1]
        Invoke-Checked git check-ref-format "refs/tags/$Tag"
        $remoteCommit = Invoke-Checked gh api "repos/$repo/commits/$commit" --jq .sha
        if ($remoteCommit -ne $commit) { throw 'Push HEAD to GitHub before releasing.' }
        if (Invoke-Checked git ls-remote --tags origin "refs/tags/$Tag") {
            throw "Tag $Tag already exists. Choose a new release tag."
        }
    }

    $QtDir = (Resolve-Path $QtDir).Path
    $CompilerSetup = (Resolve-Path $CompilerSetup).Path
    $Jom = (Resolve-Path $Jom).Path
    $env:Path = "$QtDir\bin;$env:Path"
    $work = Join-Path "$PSScriptRoot\.build\releases" ([guid]::NewGuid().ToString('N').Substring(0,12))
    $source = "$work\src"
    $stage = "$work\package"
    New-Item -ItemType Directory -Path $source,$stage | Out-Null

    # Build exactly the tagged sources, isolated from previous builds and local game history.
    Invoke-Checked git archive --format=zip "--output=$work\source.zip" $commit
    [IO.Compression.ZipFile]::ExtractToDirectory("$work\source.zip", $source)
    foreach ($target in 'client','server') {
        Write-Host "Building $target from $commit"
        $build = New-Item -ItemType Directory "$work\$target"
        @(
            '@echo off'
            "call `"$CompilerSetup`" || exit /b 1"
            "set `"QTDIR=$QtDir`""
            "cd /d `"$build`" || exit /b 1"
            "`"$QtDir\bin\qmake.exe`" `"$source\$target\$target.pro`" CONFIG+=release || exit /b 1"
            "`"$Jom`" -j 8 release || exit /b 1"
        ) | Set-Content "$build\build.cmd" -Encoding ASCII
        Invoke-Checked "$build\build.cmd"
    }

    Copy-Item "$work\client\release\dynablaster.exe","$work\server\release\server.exe","$source\client\lib64\SDL2.dll" $stage
    Copy-Item "$source\client\data" $stage -Recurse
    foreach ($exe in 'dynablaster.exe','server.exe') {
        Invoke-Checked "$QtDir\bin\windeployqt.exe" --release --no-compiler-runtime --no-translations --no-opengl-sw --no-system-d3d-compiler "$stage\$exe"
    }
    if (!$RedistDir) {
        $redist = Get-Item "$PSScriptRoot\.build\downloads\*CRT.Redist.X64.base.vsix"
        if (@($redist).Count -ne 1) { throw 'Specify -RedistDir with the x64 Microsoft.VC143.CRT directory.' }
        [IO.Compression.ZipFile]::ExtractToDirectory($redist.FullName, "$work\crt")
        $RedistDir = (Get-Item "$work\crt\Contents\VC\Redist\MSVC\*\x64\Microsoft.VC143.CRT").FullName
    }
    Copy-Item "$RedistDir\*.dll" $stage
    $archive = "$work\Dynablaster-Revenge-$Tag-win64.zip"
    [IO.Compression.ZipFile]::CreateFromDirectory($stage, $archive)
    $zip = [IO.Compression.ZipFile]::OpenRead($archive)
    try {
        $names = $zip.Entries.FullName -replace '\\','/'
        foreach ($required in 'dynablaster.exe','server.exe','SDL2.dll','Qt5Core.dll','Qt5Gui.dll',
            'Qt5Widgets.dll','Qt5Network.dll','Qt5OpenGL.dll','platforms/qwindows.dll',
            'msvcp140.dll','vcruntime140.dll','vcruntime140_1.dll','data/game/block.hjb') {
            if ($required -notin $names) { throw "Missing release file: $required" }
        }
    } finally {
        $zip.Dispose()
    }
    Write-Host "Verified $archive"
    if (!$BuildOnly) {
        Invoke-Checked gh release create $Tag $archive --repo $repo --target $commit --title "Dynablaster Revenge $Tag" --generate-notes
    }
} finally {
    $env:Path = $originalPath
    Pop-Location
}
