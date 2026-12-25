#Requires -Version 7.2
param([string]$BuildRoot, [switch]$StaticLibrary, [switch]$Offline)
# Windows x64. Use Git for Windows, Python 3.12, MSVC C++ and the Windows SDK.
# Mirrors references/cx/{tools/ffx/prepare.sh,build-win-native.sh} in our cache.
$ErrorActionPreference = 'Stop'
if (-not $IsWindows -or -not [Environment]::Is64BitProcess) { throw 'Use x64 PowerShell on Windows.' }
$root = Split-Path -Parent $PSScriptRoot
if (!$BuildRoot) { $BuildRoot = $root }
$BuildRoot = (Resolve-Path -LiteralPath $BuildRoot).Path
$cx = Join-Path $BuildRoot 'references/cx'
$native = Join-Path $BuildRoot '.cache/alloy-host/native'
$ff = Join-Path $BuildRoot '.cache/alloy-host/ffx'
$deps = Join-Path $ff 'deps'
$cache = Join-Path $root '.cache/alloy-toolchain/cx-deps'
New-Item -ItemType Directory -Force -Path $deps, $cache, $native | Out-Null

$pins = Get-Content -LiteralPath "$cx/tools/deps.json" -Raw | ConvertFrom-Json
$previousCache = $env:CX_DEPS_CACHE
try {
    $env:CX_DEPS_CACHE = $cache
    foreach ($package in @('ffx-sdk', 'vulkan-headers', 'glslang-win')) {
        $stamp = "$deps/.$package.sha256"
        $pin = $pins.$package
        if ((Test-Path -LiteralPath $stamp) -and (Get-Content -LiteralPath $stamp -Raw).Trim() -eq $pin.sha256) { continue }
        # Use the Windows TLS store for the download. CX checks the pinned archive again before extraction.
        $file = "$cache/$($pin.file)"
        if (-not (Test-Path -LiteralPath $file) -or (Get-FileHash -LiteralPath $file).Hash -ne $pin.sha256) {
            if ($Offline) { throw "Missing or invalid cached $package archive. Run the upgrade build with -Fetch." }
            $url = $pin.url -replace '^https://github.com/([^/]+/[^/]+)/archive/(.+)\.tar\.gz$', 'https://codeload.github.com/$1/tar.gz/$2'
            curl.exe --fail --silent --show-error --location --proto '=https' --retry 2 --output "$file.part" $url
            if ($LASTEXITCODE -ne 0 -or (Get-FileHash -LiteralPath "$file.part").Hash -ne $pin.sha256) { throw "Cannot verify $package" }
            Move-Item -Force -LiteralPath "$file.part" -Destination $file
        }
        py.exe -3.12 -B "$cx/tools/deps.py" $package $deps
        if ($LASTEXITCODE -ne 0 -or (Get-Content -LiteralPath $stamp -Raw).Trim() -ne $pin.sha256) { throw "Could not stage $package" }
    }
} finally { $env:CX_DEPS_CACHE = $previousCache }

# Patch a private SDK copy. A new upstream patch or generator gets a fresh work directory.
$patchFile = "$cx/native/ffx/sdk-1.1.4.patch"
$generator = "$cx/tools/ffx/ffx_shaders.py"
$tag = (Get-FileHash -LiteralPath $patchFile).Hash.Substring(0,12) + '-' + (Get-FileHash -LiteralPath $generator).Hash.Substring(0,12)
$work = "$ff/$tag"
$sdk = "$work/sdk"
$shaders = "$work/shaders"
$obj = "$work/obj"
New-Item -ItemType Directory -Force -Path $obj | Out-Null
Push-Location $work
try {
    if (-not (Test-Path -LiteralPath "$sdk/.patched") -or (Get-Content -LiteralPath "$sdk/.patched" -Raw).Trim() -ne $pins.'ffx-sdk'.sha256) {
        Copy-Item -Recurse -Force -LiteralPath "$deps/FidelityFX-SDK-1.1.4/sdk" -Destination $work
        $patch = Join-Path (Split-Path -Parent (Split-Path -Parent (Get-Command git.exe).Source)) 'usr/bin/patch.exe'
        & $patch -p1 -s -i (Resolve-Path -Relative -LiteralPath $patchFile).Replace('\','/')
        if ($LASTEXITCODE -ne 0) { throw 'Could not patch the private SDK copy' }
        Set-Content -LiteralPath "$sdk/.patched" -Value $pins.'ffx-sdk'.sha256
    }
    $shaderKey = $pins.'ffx-sdk'.sha256 + $pins.'glslang-win'.sha256
    if (-not (Test-Path -LiteralPath "$shaders/.stamp") -or (Get-Content -LiteralPath "$shaders/.stamp" -Raw).Trim() -ne $shaderKey) {
        py.exe -3.12 -B $generator "$deps/glslang.exe" $sdk $shaders
        if ($LASTEXITCODE -ne 0) { throw 'Could not compile FidelityFX shader permutations' }
        Set-Content -LiteralPath "$shaders/.stamp" -Value $shaderKey
    }
} finally { Pop-Location }

$includes = @("$deps/Vulkan-Headers-vulkan-sdk-1.4.363.0/include", "$sdk/include", "$sdk/include/FidelityFX/host",
    "$sdk/src/shared", "$sdk/src/backends/shared", "$sdk/src/components", $shaders) | ForEach-Object { "/I$_" }
$sources = @(Get-Content -LiteralPath "$cx/tools/ffx/sources.txt" | Where-Object { $_ } | ForEach-Object { "$sdk/src/$_" }) + "$cx/native/ffx/cxfsr.cpp"
$symbols = @('cxfsr_create','cxfsr_dispatch','cxfsr_destroy','cxfsr_vram','cxfsr_phase_count','cxffx_ring','cxdof_create','cxdof_dispatch','cxdof_destroy')
$exports = $symbols | ForEach-Object { "/EXPORT:$_" }
$vswhere = "${env:ProgramFiles(x86)}/Microsoft Visual Studio/Installer/vswhere.exe"
$vs = & $vswhere -all -products '*' -property installationPath | Where-Object { Test-Path -LiteralPath "$_/VC/Tools/MSVC" } | Select-Object -First 1
if (-not $vs) { throw 'Install the MSVC C++ build tools and Windows SDK.' }
$saved = [Environment]::GetEnvironmentVariables()
Push-Location $obj
try {
    & "$vs/Common7/Tools/Launch-VsDevShell.ps1" -Arch amd64 -HostArch amd64 -SkipAutomaticLocation
    $env:TMP = $obj
    $env:TEMP = $obj
    $options = @('/nologo', '/std:c++17', '/O2', '/MT', '/GS-', '/EHs-c-', '/GR-', '/DNDEBUG',
        '/D_HAS_EXCEPTIONS=0', '/DFFX_FSR3UPSCALER', '/DFFX_DOF', '/MP3')
    if ($StaticLibrary) {
        # Rust cx_vk calls these entry points directly. A DLL import library would leave a runtime dependency.
        & cl.exe @options /c @includes @sources
        if ($LASTEXITCODE) { throw 'Could not compile the FidelityFX objects' }
        $objects = @($sources | ForEach-Object { [IO.Path]::GetFileNameWithoutExtension($_) + '.obj' })
        & lib.exe /nologo "/OUT:$native/cxfsr.lib" @objects
        if ($LASTEXITCODE) { throw 'Could not archive cxfsr.lib' }
        $members = (& dumpbin.exe /nologo /linkermember:1 "$native/cxfsr.lib") -join "`n"
        if ($LASTEXITCODE) { throw 'Could not read the FidelityFX archive' }
        foreach ($symbol in $symbols) {
            if ($members -notmatch "(?m)\s$symbol\s*$") { throw "Missing FidelityFX function $symbol" }
        }
        Write-Host "Verified $($symbols.Count) FidelityFX functions in $native/cxfsr.lib"
        return
    }
    & cl.exe @options /LD @includes @sources /link /OUT:cxfsr.dll @exports
    if ($LASTEXITCODE) { throw 'Could not build cxfsr.dll' }
} finally {
    Pop-Location
    foreach ($key in [Environment]::GetEnvironmentVariables().Keys) {
        [Environment]::SetEnvironmentVariable($key, ($saved[$key] ?? [NullString]::Value))
    }
}

$lib = [System.Runtime.InteropServices.NativeLibrary]::Load("$obj/cxfsr.dll")
try {
    foreach ($symbol in $symbols) { [void][System.Runtime.InteropServices.NativeLibrary]::GetExport($lib, $symbol) }
} finally { [System.Runtime.InteropServices.NativeLibrary]::Free($lib) }
Copy-Item -Force -LiteralPath "$obj/cxfsr.dll" -Destination "$native/cxfsr.dll"
Write-Host "Verified $($symbols.Count) FidelityFX exports in $native/cxfsr.dll"
