#Requires -Version 7.2
[CmdletBinding()]
param([switch]$RebuildNative, [switch]$CheckNuiInputs)
$ErrorActionPreference = 'Stop'
if (-not $IsWindows -or -not [Environment]::Is64BitProcess) { throw 'Use x64 PowerShell on Windows.' }
$root = Split-Path -Parent $PSScriptRoot
$cx = Join-Path $root 'references/cx'
$pin = 'f95ec922b75d9b34d6577016e6deb6f0a8e84281'
if (-not (Test-Path -LiteralPath "$cx/managed/cx_managed.csproj")) {
    throw "Place the NWNCX:EE checkout at $cx (commit $pin). See alloy-host/README.md."
}
$head = git -C $cx rev-parse HEAD
if ($LASTEXITCODE -or $head -ne $pin) { throw "Expected CX $pin, found $head." }
$changes = git -C $cx status --porcelain --untracked-files=all -- managed native rust tools/ffx tools/mdlcheck tools/deps.py tools/deps.json
if ($LASTEXITCODE -or $changes) { throw "The pinned Alloy sources have local changes. $changes" }

# Approved standalone entries live on a separate CX branch. The
# original source tree remains at its pin. Restore an absent worktree only.
$posePin = '70cdb5aa3f7945dace954527db5bea3a29a6f8c3'
$poseCx = Join-Path $root 'references/cx-standalone-pose'
$bundle = Join-Path $PSScriptRoot 'standalone-pose.bundle'
$listed = git -C $cx bundle list-heads $bundle
if ($LASTEXITCODE -or $listed -cne "$posePin refs/heads/nwnanalog/standalone-pose") { throw 'Unexpected standalone CX bundle.' }
if (-not (Test-Path -LiteralPath $poseCx)) {
    git -C $cx bundle unbundle $bundle
    if ($LASTEXITCODE) { throw 'Could not import the standalone CX commit.' }
    git -C $cx worktree add --detach $poseCx $posePin
    if ($LASTEXITCODE) { throw "Could not create the separate standalone CX checkout in $poseCx." }
}
$poseHead = git -C $poseCx rev-parse HEAD
if ($LASTEXITCODE -or $poseHead -ne $posePin) { throw "Expected standalone CX $posePin, found $poseHead." }
$poseBase = '3a626f5a74ebc24dc83591b8dc9f5c43e0783cb5'
$parent = git -C $poseCx rev-parse "$poseBase^"
if ($LASTEXITCODE -or $parent -ne $pin) { throw 'Unexpected standalone CX base revision.' }
git -C $poseCx merge-base --is-ancestor $poseBase $posePin
if ($LASTEXITCODE) { throw 'Missing approved standalone CX base.' }
git -C $poseCx diff --quiet $poseBase $posePin -- rust
if ($LASTEXITCODE -gt 1) { throw 'Could not check the standalone Rust tree.' }
$rustPin = if ($LASTEXITCODE -eq 0) { $poseBase } else { $posePin }
$changes = git -C $poseCx status --porcelain --untracked-files=all -- managed native rust tools
if ($LASTEXITCODE -or $changes) { throw "Standalone CX sources have local changes. $changes" }

$tools = Join-Path $root '.cache/alloy-toolchain'
$out = Join-Path $root '.cache/alloy-host'
$project = Join-Path $PSScriptRoot 'NWNAnalog.AlloyHost.csproj'
$sdk = '10.0.405'
$dotnet = "$tools/dotnet/dotnet.exe"
if (-not (Test-Path -LiteralPath "$tools/dotnet/sdk/$sdk/dotnet.dll")) {
    New-Item -ItemType Directory -Path "$tools/dotnet" -Force | Out-Null
    $filename = "dotnet-sdk-$sdk-win-x64.zip"
    $archive = "$tools/$filename"
    # SHA-512 from Microsoft's .NET 10 release manifest.
    $hash = '0f6f74b00a3a610520f722ae54ef00fdd5039df797eae23f42ed705a0d7d156759ca4aedbf888f5039d60d75e9a547e330e03e3f73a567a06c519fb09237c282'
    if (-not (Test-Path -LiteralPath $archive)) {
        curl.exe --fail --silent --show-error --location --proto '=https' --retry 2 --output "$archive.part" "https://builds.dotnet.microsoft.com/dotnet/Sdk/$sdk/$filename"
        if ($LASTEXITCODE) { throw 'Failed to download the local .NET SDK.' }
        Move-Item -LiteralPath "$archive.part" -Destination $archive
    }
    if ((Get-FileHash -LiteralPath $archive -Algorithm SHA512).Hash -ne $hash) { throw 'Wrong SDK hash.' }
    [IO.Compression.ZipFile]::ExtractToDirectory($archive, "$tools/dotnet", $true)
}

$native = "$out/native"
foreach ($lib in 'cxrs', 'cxfsr', 'cxatlas') {
    $stamp = "$native/$lib.build"
    $script = "$PSScriptRoot/build-$lib.ps1"
    $sourcePin = if ($lib -eq 'cxrs') { $rustPin } else { $pin }
    $version = "$sourcePin $((Get-FileHash -LiteralPath $script).Hash)"
    if ($RebuildNative -or -not (Test-Path -LiteralPath "$native/$lib.dll") -or
        -not (Test-Path -LiteralPath $stamp) -or (Get-Content -LiteralPath $stamp -Raw).Trim() -ne $version) {
        & $script
        Set-Content -LiteralPath $stamp -Value $version
    }
}

$nuiScript = "$PSScriptRoot/build-nui.ps1"
$nuiVersion = "$((Get-FileHash -LiteralPath $nuiScript).Hash) $((Get-FileHash -LiteralPath "$PSScriptRoot/nui/context.c").Hash)"
$nuiStamp = "$native/nwnnui.build"
if ($RebuildNative -or -not (Test-Path -LiteralPath "$native/nwnnui.dll") -or
    -not (Test-Path -LiteralPath $nuiStamp) -or (Get-Content -LiteralPath $nuiStamp -Raw).Trim() -ne $nuiVersion) {
    & $nuiScript -OutputDirectory $native
    Set-Content -LiteralPath $nuiStamp -Value $nuiVersion
}

# The test build never overwrites a live client's host assembly or DLL.
if ($CheckNuiInputs) {
    $jui = Join-Path $root 'runtime-logs/local-multiplayer-server/override/godot_nui_jui.jui'
    if (-not (Test-Path -LiteralPath $jui) -or
        (Get-FileHash -LiteralPath $jui).Hash -cne '0681DDA6631D46B142C472B081FE9F5E8D3507193641694025521E4CD72595C8') {
        throw 'Expected the resource-backed grandchild from the local GodotNui6 module.'
    }
    $out = Join-Path $out 'nui56/isolated'
    $bin = Join-Path $out 'bin/NWNAnalog.AlloyHost/release_win-x64'
    [void][IO.Directory]::CreateDirectory($out)
    $child = Join-Path $out 'child.json'
    & node "$PSScriptRoot/nui/check-child.mjs" $child
    if ($LASTEXITCODE) { throw 'Failed to read the installed child window.' }
    & node "$PSScriptRoot/nui/check-session.mjs" (Join-Path $out 'session.json')
    if ($LASTEXITCODE) { throw 'Failed to capture decoded NUI fixture inputs.' }
    $nuiKey = Join-Path $root '../FullDecomp/NwnRootInstall/data/nwn_base.key'
    if (-not (Test-Path -LiteralPath $nuiKey)) { throw 'Missing installed base key for the NUI draw check.' }
}

$settings = @{
    DOTNET_ROOT = "$tools/dotnet"
    DOTNET_CLI_HOME = "$tools/home"
    NUGET_PACKAGES = "$tools/nuget"
    DOTNET_NOLOGO = '1'
    DOTNET_CLI_TELEMETRY_OPTOUT = '1'
}
$saved = @{}
try {
    foreach ($key in $settings.Keys) {
        $saved[$key] = [Environment]::GetEnvironmentVariable($key)
        [Environment]::SetEnvironmentVariable($key, $settings[$key])
    }
    & $dotnet restore $project --artifacts-path $out --locked-mode
    if ($LASTEXITCODE) { throw 'Alloy package restore failed.' }
    & $dotnet build $project --configuration Release --artifacts-path $out --no-restore -p:UseSharedCompilation=false
    if ($LASTEXITCODE) { throw 'Alloy host build failed.' }
    if ($CheckNuiInputs) {
        & "$bin/NWNAnalog.AlloyHost.exe" --check-nui-inputs $jui $nuiKey $child
        if ($LASTEXITCODE) { throw 'Nuklear input lifetime check failed.' }
    }
} finally {
    foreach ($key in $saved.Keys) { [Environment]::SetEnvironmentVariable($key, $saved[$key]) }
}
