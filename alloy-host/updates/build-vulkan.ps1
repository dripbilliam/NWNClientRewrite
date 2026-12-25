#Requires -Version 7.2
# Build the upstream Windows Rust runtime in isolation from the live client.
[CmdletBinding()]
param(
    [string]$BuildRoot = (Join-Path $PSScriptRoot '../../.cache/cx18'),
    [switch]$Fetch
)

$ErrorActionPreference = 'Stop'
if (-not $IsWindows -or ![Environment]::Is64BitProcess) { throw 'Run with x64 PowerShell on Windows.' }
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$stage = (Resolve-Path -LiteralPath $BuildRoot).Path
$cx = Join-Path $stage 'references/cx'
$pin = 'd5083fdb8aa0116b9e72f11ae6988de428d88d2f'
$native = Join-Path $stage '.cache/alloy-host/native'
$runtime = Join-Path $native 'runtime'
$rust = Join-Path $root '.cache/alloy-toolchain/rust-1.95.0'
$target = 'x86_64-pc-windows-msvc'
$manifest = Join-Path $cx 'rust/Cargo.toml'
function Assert-Release {
    $head = git -C $cx rev-parse HEAD
    if ($LASTEXITCODE -or $head -cne $pin) { throw "Expected CX v0.18.6 at $cx" }
    $changes = git -C $cx status --porcelain --untracked-files=all
    if ($LASTEXITCODE -or $changes) { throw "The release must be pristine. $changes" }
}
Assert-Release
if ($stage.TrimEnd([char]92) -eq $root) { throw 'Use a private upgrade root.' }
if (!(Test-Path -LiteralPath "$rust/bin/cargo.exe")) { throw 'The host Rust 1.95 toolchain is required.' }

# Take the versions and native file digests from the same release that consumes them.
$proj = [xml](Get-Content -LiteralPath "$cx/managed/cx_managed.csproj" -Raw)
$hashes = Get-Content -LiteralPath "$cx/tools/nuget-native.sha256"
function Install-ReleaseDll([object[]]$Package, [string]$Name) {
    if ($Package.Count -ne 1) { throw "Missing or ambiguous package for $Name" }
    $id = $Package[0].Include.ToLowerInvariant()
    $version = $Package[0].Version.Trim('[', ']')
    $rows = @($hashes | Where-Object { $_.EndsWith("  $Name") })
    if ($rows.Count -ne 1 -or $rows[0] -notmatch '^([a-f0-9]{64})  ') { throw "No unique pin for $Name" }
    $digest = $Matches[1]
    $dest = Join-Path $runtime $Name
    if (Test-Path -LiteralPath $dest) {
        if ((Get-FileHash -LiteralPath $dest).Hash -ne $digest) { throw "Unexpected existing $Name" }
        return
    }
    $file = "$id.$version.nupkg"
    $path = Join-Path $native $file
    if (!(Test-Path -LiteralPath $path)) {
        if (!$Fetch) { throw "Missing $file. Run with -Fetch to populate the cache." }
        curl.exe --fail --silent --show-error --location --proto '=https' --retry 2 --output "$path.part" "https://api.nuget.org/v3-flatcontainer/$id/$version/$file"
        if ($LASTEXITCODE) { throw "Could not fetch $file" }
        Move-Item -LiteralPath "$path.part" -Destination $path
    }
    $zip = [IO.Compression.ZipFile]::OpenRead($path)
    try {
        $entry = $zip.GetEntry("runtimes/win-x64/native/$Name")
        if (!$entry) { throw "No $Name in $file" }
        [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, "$dest.part", $true)
        if ((Get-FileHash -LiteralPath "$dest.part").Hash -ne $digest) { throw "Wrong digest for $Name" }
        Move-Item -LiteralPath "$dest.part" -Destination $dest
    } finally { $zip.Dispose() }
}

$before = [Environment]::GetEnvironmentVariables()
Push-Location $stage
try {
    $env:CARGO_HOME = "$native/cargo"
    $env:CARGO_TARGET_DIR = "$native/target"
    $env:CARGO_ENCODED_RUSTFLAGS = '-Ctarget-feature=+crt-static'
    $env:RUSTC = "$rust/bin/rustc.exe"
    $env:TMP = $env:TEMP = "$native/tmp"
    $env:CX_SELFCHECK = '1'
    foreach ($dir in $runtime, $env:CARGO_HOME, $env:CARGO_TARGET_DIR, $env:TEMP) {
        [void][IO.Directory]::CreateDirectory($dir)
    }
    Install-ReleaseDll @($proj.Project.ItemGroup.PackageReference | Where-Object Include -eq 'Silk.NET.Shaderc.Native') 'shaderc_shared.dll'
    Install-ReleaseDll @($proj.Project.ItemGroup.PackageDownload | Where-Object Include -eq 'Vortice.VulkanMemoryAllocator') 'vma.dll'

    $cargo = "$rust/bin/cargo.exe"
    if ($Fetch) {
        & $cargo fetch --locked --manifest-path $manifest --target $target
        if ($LASTEXITCODE) { throw 'Cargo dependency fetch failed.' }
    }
    & "$PSScriptRoot/../build-cxfsr.ps1" -BuildRoot $stage -StaticLibrary -Offline:(!$Fetch)
    # Cargo cannot see a changed external library. Include its digest in the final crate's metadata.
    $archive = "$native/cxfsr.lib"
    $digest = (Get-FileHash -LiteralPath $archive).Hash

    & "$PSScriptRoot/../build-cxatlas.ps1" -BuildRoot $stage
    $vswhere = "${env:ProgramFiles(x86)}/Microsoft Visual Studio/Installer/vswhere.exe"
    $vs = & $vswhere -all -products '*' -property installationPath | Where-Object { Test-Path -LiteralPath "$_/VC/Tools/MSVC" } | Select-Object -First 1
    if (!$vs) { throw 'MSVC and the Windows SDK are required.' }
    & "$vs/Common7/Tools/Launch-VsDevShell.ps1" -Arch amd64 -HostArch amd64 -SkipAutomaticLocation
    $link = Get-Command link.exe -CommandType Application | Where-Object Path -Like '*MSVC*' | Select-Object -First 1
    if (!$link) { throw 'Missing MSVC linker.' }
    # Same vendored sources and compilation flags as CX build-win-native.sh.
    # The NWNAnalog managed host resolves the four P/Invokes from a DLL.
    $mesh = "$cx/native/meshoptimizer"
    $sources = @("$mesh/vcacheoptimizer.cpp", "$mesh/overdrawoptimizer.cpp", "$mesh/vfetchoptimizer.cpp",
                 "$mesh/simplifier.cpp", "$cx/native/cxmeshopt.cpp")
    $exports = @('/EXPORT:cx_meshopt_optimize_indices', '/EXPORT:cx_meshopt_optimize_vertex_fetch',
                 '/EXPORT:cx_meshopt_simplify', '/EXPORT:cx_meshopt_simplify_sloppy')
    [void][IO.Directory]::CreateDirectory("$native/mesh-obj")
    Push-Location "$native/mesh-obj"
    try {
        & cl.exe /nologo /O2 /MT /GS- /EHs-c- /GR- /DNDEBUG /DMESHOPTIMIZER_ALLOC_EXPORT /LD @sources /link "/OUT:$native/cxmeshopt.dll" @exports
        if ($LASTEXITCODE) { throw 'Could not build the CX meshoptimizer library.' }
    } finally { Pop-Location }

    $env:CARGO_TARGET_X86_64_PC_WINDOWS_MSVC_LINKER = $link.Path
    & $cargo rustc --manifest-path $manifest --frozen --release --target $target -p cx_ffi --features ffx --lib --crate-type cdylib -- -C "metadata=$digest" -C "link-arg=$archive" -C link-arg=/DEFAULTLIB:libcmt -C link-arg=/DEFAULTLIB:kernel32
    if ($LASTEXITCODE) { throw 'Failed to link the CX Rust backend.' }
    $built = "$env:CARGO_TARGET_DIR/$target/release/cx_rs.dll"
    & py.exe -3.12 -B "$PSScriptRoot/check-vulkan.py" $cx $built $runtime
    if ($LASTEXITCODE) { throw 'CX Vulkan checks failed.' }

    $tools = Join-Path $root '.cache/alloy-toolchain'
    $env:DOTNET_ROOT = "$tools/dotnet"
    $env:DOTNET_CLI_HOME = "$native/home"
    $env:DOTNET_CLI_TELEMETRY_OPTOUT = '1'
    $env:DOTNET_NOLOGO = '1'
    $env:NUGET_PACKAGES = "$tools/nuget"
    $env:USERPROFILE = "$native/profile"
    $env:APPDATA = "$native/profile/app"
    $env:LOCALAPPDATA = "$native/profile/local"
    foreach ($dir in $env:DOTNET_CLI_HOME, $env:APPDATA, $env:LOCALAPPDATA) {
        [void][IO.Directory]::CreateDirectory($dir)
    }
    $dotnet = "$env:DOTNET_ROOT/dotnet.exe"
    $check = "$native/check"
    & $dotnet build "$PSScriptRoot/VulkanCheck.csproj" -c Release -o $check "-p:BaseIntermediateOutputPath=$native/check-obj/" `
        "-p:Cx=$cx" "-p:RuntimeFolder=$runtime" "-p:NativeFolder=$native" "-p:RustLibrary=$built" "-p:RestoreSources=$env:NUGET_PACKAGES" `
        -p:UseSharedCompilation=false -p:NuGetAudit=false -clp:ErrorsOnly
    if ($LASTEXITCODE) { throw 'Managed Vulkan check build failed.' }
    & $dotnet "$check/VulkanCheck.dll"
    if ($LASTEXITCODE) { throw 'CX managed Vulkan checks failed.' }
    $gpuLog = "$native/gpu-tests.log"
    & $dotnet "$check/VulkanCheck.dll" --gpu *> $gpuLog
    $gpuStatus = $LASTEXITCODE
    Get-Content -LiteralPath $gpuLog | Select-String 'SelfCheck FAIL|SKIPPED|Exception|GpuGolden.SelfCheck:|GPU check log|^Skipped ' |
        ForEach-Object { Write-Host $_.Line }
    Assert-Release
    if ($gpuStatus) { throw "CX GPU suite failed. See $gpuLog" }
    Copy-Item -LiteralPath $built -Destination "$runtime/cxrs.dll" -Force
    foreach ($file in 'cxatlas.dll', 'cxmeshopt.dll') {
        Copy-Item -LiteralPath "$native/$file" -Destination "$runtime/$file" -Force
    }
    Write-Host "Verified v0.18.6 Rust backend in $runtime"
} finally {
    Pop-Location
    foreach ($key in [Environment]::GetEnvironmentVariables().Keys) {
        if (!$before.ContainsKey($key)) { [Environment]::SetEnvironmentVariable($key, $null) }
    }
    foreach ($key in $before.Keys) { [Environment]::SetEnvironmentVariable($key, $before[$key]) }
}
