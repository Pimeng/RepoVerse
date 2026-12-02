[CmdletBinding()]
param(
    [ValidateSet('Build', 'Run', 'Smoke', 'Export', 'Verify')]
    [string]$Action = 'Run',
    [ValidateSet('Debug', 'Release')]
    [string]$Profile = 'Debug',
    [ValidateSet('Windows Desktop', 'Linux', 'macOS')]
    [string]$Preset,
    [string]$Godot = $env:REPOVERSE_GODOT,
    [string]$Repository
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path $PSScriptRoot -Parent
$Project = Join-Path $Root 'apps/desktop'
$DesktopOutput = Join-Path $Root 'target/release/desktop'
$RequiredGodot = '4.6.3.stable'
if (-not $Preset) {
    $Preset = if ($IsWindows) { 'Windows Desktop' } elseif ($IsMacOS) { 'macOS' } else { 'Linux' }
}
if (-not $Godot -and $IsWindows) {
    $Bundled = Join-Path $Root 'target/tools/Godot_v4.6.3-stable_win64_console.exe'
    if (Test-Path -LiteralPath $Bundled) { $Godot = $Bundled }
}
if (-not $Godot) {
    $Godot = (Get-Command godot -ErrorAction SilentlyContinue).Source
}

function Invoke-Checked {
    param([string]$Program, [string[]]$Arguments)
    & $Program @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Program exited with code $LASTEXITCODE" }
}

function Invoke-SceneSmoke([string]$Name, [string[]]$Arguments, [string]$Marker) {
    $directory = Join-Path $Root 'target/desktop-smoke'
    New-Item -ItemType Directory -Force -Path $directory | Out-Null
    $log = Join-Path $directory "$Name-$PID.log"
    Invoke-Checked $Godot (@('--headless', '--log-file', $log, '--path', $Project) + $Arguments)
    # A runtime script error can abort one callback while the SceneTree still exits successfully.
    $output = Get-Content -Raw -LiteralPath $log
    if ($output -match '(?m)^(SCRIPT ERROR|SHADER ERROR|ERROR):' -or $output -notmatch $Marker) {
        throw "Incomplete $Name smoke test. See $log"
    }
}

function Build-Extension([string]$Mode) {
    $argsForCargo = @('build', '--locked', '-p', 'repoverse-gdextension')
    if ($Mode -eq 'Release') { $argsForCargo += '--release' }
    $metadata = cargo metadata --no-deps --format-version 1 | ConvertFrom-Json
    if ($LASTEXITCODE -ne 0) { throw 'cargo metadata failed' }
    $filename = if ($IsWindows) { 'repoverse_gdextension.dll' }
        elseif ($IsMacOS) { 'librepoverse_gdextension.dylib' } else { 'librepoverse_gdextension.so' }
    $modePath = $Mode.ToLowerInvariant()
    $location = Join-Path $Project "extensions/$modePath"
    New-Item -ItemType Directory -Force $location | Out-Null
    if ($IsMacOS -and $Action -eq 'Export' -and $Mode -eq 'Release') {
        $targets = @('aarch64-apple-darwin', 'x86_64-apple-darwin')
        $libraries = foreach ($target in $targets) {
            Invoke-Checked cargo ($argsForCargo + @('--target', $target)) | Out-Host
            Join-Path $metadata.target_directory "$target/$modePath/$filename"
        }
        Invoke-Checked lipo (@('-create') + $libraries + @('-output', (Join-Path $location $filename)))
    } else {
        $artifactDirectory = Join-Path $metadata.target_directory $modePath
        if ($IsWindows -and $Mode -eq 'Release') {
            # Use the same CRT for Rust and bundled SQLite. An explicit target
            # leaves host proc macros and build scripts on their normal runtime.
            $triple = 'x86_64-pc-windows-msvc'
            $cargoHome = if ($env:CARGO_HOME) { $env:CARGO_HOME }
                else { Join-Path ([Environment]::GetFolderPath('UserProfile')) '.cargo' }
            $cargoHome = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($cargoHome)
            $sysroot = rustc --print sysroot
            if ($LASTEXITCODE -ne 0) { throw 'rustc --print sysroot failed' }
            # Panic locations and generated bindings can embed paths from the build host.
            $rustFlags = @('-C', 'target-feature=+crt-static',
                "--remap-path-prefix=$Root=.", "--remap-path-prefix=$cargoHome=/cargo",
                "--remap-path-prefix=$($metadata.target_directory)=/target", "--remap-path-prefix=$sysroot=/rust-toolchain")
            $targetFlags = ConvertTo-Json -InputObject $rustFlags -Compress
            $argsForCargo += @('--target', $triple, '--config', "target.$triple.rustflags=$targetFlags")
            $artifactDirectory = Join-Path $metadata.target_directory "$triple/$modePath"
        }
        Invoke-Checked cargo $argsForCargo
        Copy-Item -LiteralPath (Join-Path $artifactDirectory $filename) -Destination $location -Force
    }
}

function Read-DesktopVersion {
    $config = Get-Content -LiteralPath (Join-Path $Project 'project.godot') -Raw
    $version = [regex]::Match($config, '(?m)^config/version\s*=\s*"(\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?)"\s*$')
    if (-not $version.Success) { throw 'Set config/version in project.godot to a desktop release version.' }
    return $version.Groups[1].Value
}

function Invoke-PortableSmoke {
    param(
        [string]$Executable,
        [string]$Repo,
        [string]$GitDir,
        [string]$Log,
        [string]$Mode,
        [string]$Marker
    )
    if (Test-Path -LiteralPath $Log) { Remove-Item -LiteralPath $Log }
    $start = [Diagnostics.ProcessStartInfo]::new()
    $start.FileName = $Executable
    $start.WorkingDirectory = Split-Path $Executable -Parent
    $start.UseShellExecute = $false
    $start.Environment['PATH'] = @((Join-Path $env:SystemRoot 'System32'), $env:SystemRoot, $GitDir) -join ';'
    foreach ($argument in @('--log-file', $Log, '--', $Mode, $Repo)) {
        $start.ArgumentList.Add($argument)
    }
    $process = [Diagnostics.Process]::Start($start)
    try {
        if (-not $process.WaitForExit(60000)) {
            $process.Kill($true)
            $null = $process.WaitForExit(5000)
            throw "Portable $Mode timed out. See $Log"
        }
        if ($process.ExitCode -ne 0) {
            throw "Portable $Mode exited with code $($process.ExitCode). See $Log"
        }
    } finally {
        $process.Dispose()
    }
    $output = Get-Content -LiteralPath $Log -Raw
    if ($output -match '(?m)^(SCRIPT ERROR|SHADER ERROR|ERROR):' -or $output -notmatch $Marker) {
        throw "Portable $Mode did not complete the expected scene check. See $Log"
    }
    $Matches[0]
}

function Verify-WindowsPackage([string]$Repo) {
    if (-not $IsWindows -or $Preset -ne 'Windows Desktop') {
        throw 'Portable package verification requires Windows and the Windows Desktop preset.'
    }
    if (-not $Repo -or -not (Test-Path -LiteralPath $Repo -PathType Container)) {
        throw 'Provide -Repository with the path to a local Git repository containing commits.'
    }
    $git = Get-Command git -CommandType Application | Select-Object -First 1
    $gitDir = Split-Path $git.Source -Parent
    $version = Read-DesktopVersion
    $package = Join-Path $DesktopOutput "RepoVerse-v$version-windows-x86_64.zip"
    $hash = (Get-FileHash -LiteralPath $package -Algorithm SHA256).Hash.ToLowerInvariant()
    $checksum = (Get-Content -LiteralPath "$package.sha256" -Raw).Trim()
    if ($checksum -cne "$hash  $(Split-Path $package -Leaf)") { throw "Checksum mismatch for $package" }

    $packedBytes = (Get-Item -LiteralPath $package).Length
    $archive = [IO.Compression.ZipFile]::OpenRead($package)
    try {
        $expected = @('RepoVerse.exe', 'repoverse_gdextension.dll', 'ThirdPartyNotices.txt')
        if ($archive.Entries.Count -ne $expected.Count -or
            (Compare-Object $expected $archive.Entries.FullName -CaseSensitive)) {
            throw 'The portable archive should contain the application, native extension and notices at its root.'
        }
        $unpackedBytes = [long]($archive.Entries | Measure-Object -Property Length -Sum).Sum
    } finally {
        $archive.Dispose()
    }
    if ($packedBytes -ge 500000000 -or $unpackedBytes -ge 500000000) {
        throw 'The portable release exceeds the 500 MB limit.'
    }

    $tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd([IO.Path]::DirectorySeparatorChar)
    $tempPath = Join-Path $tempRoot ('repoverse-portable-' + [Guid]::NewGuid())
    New-Item -ItemType Directory -Path $tempPath | Out-Null
    try {
        Expand-Archive -LiteralPath $package -DestinationPath $tempPath
        $executable = Join-Path $tempPath 'RepoVerse.exe'
        $fileVersion = [Diagnostics.FileVersionInfo]::GetVersionInfo($executable)
        $nativeVersion = $version.Split('-')[0] + '.0'
        if ($fileVersion.FileVersion -ne $nativeVersion -or $fileVersion.ProductVersion -ne $nativeVersion) {
            throw "Unexpected file or product version in the portable application. Expected $nativeVersion."
        }
        $logs = Join-Path $DesktopOutput 'verification'
        New-Item -ItemType Directory -Force -Path $logs | Out-Null
        $log2D = Join-Path $logs 'portable-2d.log'
        $logCode = Join-Path $logs 'portable-code.log'
        $log3D = Join-Path $logs 'portable-3d.log'
        $topology = Invoke-PortableSmoke $executable $Repo $gitDir $log2D '--smoke' '(?m)^RepoVerse smoke: .+$'
        $spatial = Invoke-PortableSmoke $executable $Repo $gitDir $log3D '--smoke-spatial' '(?m)^RepoVerse spatial smoke: .+$'
        $city = Invoke-PortableSmoke $executable $Repo $gitDir $logCode '--smoke-code' '(?m)^RepoVerse code smoke: .+$'
        [pscustomobject]@{
            CodeWorld = $city.Trim()
            Package = $package
            SHA256 = $hash
            PackedBytes = $packedBytes
            UnpackedBytes = $unpackedBytes
            ProductVersion = $fileVersion.ProductVersion
            WorkingDirectory = $tempPath
            Topology = $topology.Trim()
            Spatial = $spatial.Trim()
            Logs = $logs
        }
    } finally {
        $resolved = (Resolve-Path -LiteralPath $tempPath).Path
        if ([IO.Path]::GetDirectoryName($resolved) -eq $tempRoot -and
            (Split-Path $resolved -Leaf) -like 'repoverse-portable-*') {
            Remove-Item -LiteralPath $resolved -Recurse -Force
        }
    }
}

if ($Repository) {
    $Repository = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Repository)
}
Push-Location $Root
try {
    if ($Action -eq 'Verify') {
        Verify-WindowsPackage $Repository
        return
    }
    Build-Extension $Profile
    if ($Action -eq 'Build') { return }
    if (-not $Godot) {
        throw 'Set REPOVERSE_GODOT to the Godot 4.6.3 stable console executable.'
    }
    $version = & $Godot --version
    if ($LASTEXITCODE -ne 0 -or -not "$version".StartsWith($RequiredGodot)) {
        throw "Expected Godot $RequiredGodot and found $version"
    }

    # This project uses script/scene resources. Godot needs the extension manifest
    # before the first non-editor launch, even on a clean checkout.
    $godotCache = Join-Path $Project '.godot'
    New-Item -ItemType Directory -Force $godotCache | Out-Null
    Set-Content -LiteralPath (Join-Path $godotCache 'extension_list.cfg') -Value 'res://extensions/repoverse.gdextension' -Encoding utf8NoBOM
    if ($Action -eq 'Run') {
        if ($Profile -eq 'Release') {
            throw 'Use Debug to run from source. Use Export to run the release application.'
        }
        $appArgs = @('--path', $Project)
        if ($Repository) { $appArgs += @('--', '--open', $Repository) }
        Invoke-Checked $Godot $appArgs
    } elseif ($Action -eq 'Smoke') {
        if ($Profile -eq 'Release') { throw 'Use Debug for the headless project smoke test.' }
        if ($Repository) {
            Invoke-SceneSmoke 'desktop' @('--script', 'res://tests/scenario.gd', '--', '--no-restore', '--scenario', 'smoke', $Repository) 'RepoVerse desktop smoke passed'
            Invoke-SceneSmoke 'workspace-comparison' @('--script', 'res://tests/workspace_comparison.gd') 'workspace comparison passed'
        } else {
            $TestRepo = Join-Path ([IO.Path]::GetTempPath()) ('repoverse-smoke-' + [Guid]::NewGuid())
            New-Item -ItemType Directory -Path $TestRepo | Out-Null
            try {
                $fixtureGit = @('-C', $TestRepo, '-c', 'init.templateDir=', '-c',
                    'core.hooksPath=.repoverse-no-hooks', '-c', 'core.autocrlf=false')
                Invoke-Checked git ($fixtureGit + @('init', '--quiet', '--initial-branch=main'))
                $source = Join-Path $TestRepo 'src'
                New-Item -ItemType Directory -Path $source | Out-Null
                Set-Content -LiteralPath (Join-Path $source 'lib.rs') -Value 'pub fn fixture() -> bool { true }' -Encoding utf8
                Set-Content -LiteralPath (Join-Path $TestRepo 'README.md') -Value '# RepoVerse Desktop' -Encoding utf8
                $fixtureCommit = $fixtureGit + @('-c', 'user.name=RepoVerse', '-c', 'user.email=desktop@example.invalid',
                    '-c', 'commit.gpgsign=false', 'commit', '--quiet', '-m')
                Invoke-Checked git ($fixtureGit + @('add', '--', 'README.md', 'src/lib.rs'))
                Invoke-Checked git ($fixtureCommit + 'Initial desktop fixture')
                Add-Content -LiteralPath (Join-Path $TestRepo 'README.md') -Value 'Second fixture revision.'
                Invoke-Checked git ($fixtureGit + @('add', '--', 'README.md'))
                Invoke-Checked git ($fixtureCommit + 'Revise desktop fixture')
                Invoke-SceneSmoke 'desktop' @('--script', 'res://tests/scenario.gd', '--',
                    '--no-restore', '--scenario', 'smoke', $TestRepo, '--fixture') 'RepoVerse spatial smoke passed'
                Invoke-SceneSmoke 'workspace-comparison' @('--script', 'res://tests/workspace_comparison.gd', '--',
                    '--no-restore', '--comparison-fixture', $TestRepo) 'workspace comparison passed'
                Invoke-SceneSmoke 'workspace-editing' @('--script', 'res://tests/workspace_editing.gd', '--',
                    '--no-restore', '--workspace-fixture', $TestRepo) 'RepoVerse workspace editing passed'
                Invoke-SceneSmoke 'code-world' @('--script', 'res://tests/code_world_smoke.gd', '--',
                    '--no-restore', '--code-fixture', $TestRepo) 'RepoVerse Code World pipeline passed'
                Set-Content -LiteralPath (Join-Path $source 'engine.rs') -Value 'pub fn celsius(f: f64) -> f64 { (f - 32.0) * 5.0 / 9.0 }' -Encoding utf8
                Invoke-Checked git ($fixtureGit + @('add', '--', 'src/engine.rs'))
                Invoke-Checked git ($fixtureCommit + 'Add lifecycle fixture')
                $runtime = Join-Path $TestRepo 'runtime'
                New-Item -ItemType Directory -Path $runtime | Out-Null
                Invoke-Checked git ($fixtureGit + @('mv', '--', 'src/engine.rs', 'runtime/engine.rs'))
                Invoke-Checked git ($fixtureCommit + 'Move engine into runtime')
                Add-Content -LiteralPath (Join-Path $runtime 'engine.rs') -Value 'pub fn fahrenheit(c: f64) -> f64 { c * 9.0 / 5.0 + 32.0 }'
                Invoke-Checked git ($fixtureGit + @('add', '--', 'runtime/engine.rs'))
                Invoke-Checked git ($fixtureCommit + 'Add Fahrenheit conversion')
                Invoke-SceneSmoke 'historical-analysis' @('--script', 'res://tests/historical_analysis.gd', '--',
                    '--no-restore', '--history-fixture', $TestRepo) 'RepoVerse historical analysis passed'
                Invoke-SceneSmoke 'research' @('--script', 'res://tests/research_smoke.gd', '--',
                    '--no-restore', '--research-fixture', $TestRepo) 'RepoVerse research smoke passed'
            } finally {
                $resolved = (Resolve-Path -LiteralPath $TestRepo).Path
                $tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd([IO.Path]::DirectorySeparatorChar)
                if ([IO.Path]::GetDirectoryName($resolved) -eq $tempRoot -and (Split-Path $resolved -Leaf) -like 'repoverse-smoke-*') {
                    Remove-Item -LiteralPath $resolved -Recurse -Force
                }
            }
        }
        Invoke-SceneSmoke 'playback' @('--script', 'res://tests/playback.gd') 'RepoVerse playback smoke passed'
        Invoke-SceneSmoke 'workspace-model' @('--script', 'res://tests/workspace_model.gd') 'RepoVerse workspace model passed'
    } else {
        if (($Preset -eq 'Windows Desktop' -and -not $IsWindows) -or
            ($Preset -eq 'Linux' -and ($IsWindows -or $IsMacOS)) -or ($Preset -eq 'macOS' -and -not $IsMacOS)) {
            throw 'Run this script on the target OS so the native library matches the export preset.'
        }
        if ($Profile -eq 'Release') { Build-Extension Debug } else { Build-Extension Release }
        $destination = $DesktopOutput
        New-Item -ItemType Directory -Force $destination | Out-Null
        $filename = switch ($Preset) {
            'Windows Desktop' { 'RepoVerse.exe' }
            'Linux' { 'RepoVerse.x86_64' }
            'macOS' { 'RepoVerse.zip' }
        }
        Invoke-Checked $Godot @('--headless', '--path', $Project, '--export-release', $Preset, (Join-Path $destination $filename))
        $notice = Join-Path $destination 'ThirdPartyNotices.txt'
        Invoke-Checked $Godot @('--headless', '--path', $Project, '--script', 'res://tests/notices.gd', '--', $notice)
        $licenses = cargo tree --locked -p repoverse-gdextension -e normal,build --prefix none --format '{p} | {l} | {r}'
        if ($LASTEXITCODE -ne 0) { throw 'cargo tree failed' }
        $localPackagePath = ' \(' + [regex]::Escape($Root + [IO.Path]::DirectorySeparatorChar) + '[^)]+\)(?= \|)'
        $licenses = $licenses -replace $localPackagePath, ''
        Add-Content -LiteralPath $notice -Value (@('', '', 'Rust dependency license metadata', '') + $licenses)
        if ($Preset -eq 'Windows Desktop') {
            $desktopVersion = Read-DesktopVersion
            $package = Join-Path $destination "RepoVerse-v$desktopVersion-windows-x86_64.zip"
            Compress-Archive -LiteralPath @(
                (Join-Path $destination $filename),
                (Join-Path $destination 'repoverse_gdextension.dll'),
                $notice
            ) -DestinationPath $package -Force
            $hash = (Get-FileHash -LiteralPath $package -Algorithm SHA256).Hash.ToLowerInvariant()
            Set-Content -LiteralPath "$package.sha256" -Value "$hash  $(Split-Path $package -Leaf)" -Encoding ascii
        }
        Get-ChildItem -LiteralPath $destination | Select-Object Name, Length
    }
} finally {
    Pop-Location
}
