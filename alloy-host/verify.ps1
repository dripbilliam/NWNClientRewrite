#Requires -Version 7.2
[CmdletBinding()]
param(
    [string]$Key = (Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Steam/steamapps/common/Neverwinter Nights/data/nwn_base.key'),
    [string]$Model = 'plc_x0_jar',
    [switch]$Show,
    [switch]$Stream,
    [switch]$Present,
    [switch]$DeferredReferences
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$out = Join-Path $root '.cache/alloy-host'
$keyPath = (Resolve-Path -LiteralPath $Key).Path
& "$PSScriptRoot/build.ps1"
$dotnet = Join-Path $root '.cache/alloy-toolchain/dotnet/dotnet.exe'
$bin = Join-Path $out 'bin/NWNAnalog.AlloyHost/release_win-x64'
$hostDll = Join-Path $bin 'NWNAnalog.AlloyHost.dll'

function Invoke-AlloyHostCheck([string]$Option, [string[]]$Parameters = @()) {
    $log = Join-Path $out ($Option.TrimStart('-') + '.log')
    & $dotnet $hostDll $Option @Parameters 2>&1 | Tee-Object -FilePath $log | Select-Object -Last 1
    if ($LASTEXITCODE) { throw "$Option returned $LASTEXITCODE. See $log" }
    if (Select-String -LiteralPath $log -Pattern 'worker fault|TexRegistry: .*did not load|HARD FAILURE' -Quiet) {
        throw "An Alloy resource failed. See $log"
    }
}

# Each check owns a fresh process. Alloy keeps global scene and device state.
Invoke-AlloyHostCheck '--check-scene'
Invoke-AlloyHostCheck '--check-model' @($keyPath, $Model)
if ($Stream) { Invoke-AlloyHostCheck '--check-stream' @($keyPath) }
if ($Present) { Invoke-AlloyHostCheck '--check-present' @($keyPath) }
Invoke-AlloyHostCheck '--check-draw' @($keyPath, $Model)

# Preserve a human-readable test image. The interactive window presents its
# own Vulkan swapchain, with no CPU pixels in the display path.
Add-Type -AssemblyName System.Drawing
$pixels = [IO.File]::ReadAllBytes("$bin/host-data/world.bgra")
if ($pixels.Length -ne 640 * 360 * 4) { throw 'Invalid offscreen readback size.' }
$pin = [Runtime.InteropServices.GCHandle]::Alloc($pixels, [Runtime.InteropServices.GCHandleType]::Pinned)
try {
    $bitmap = [Drawing.Bitmap]::new(640, 360, 640 * 4, [Drawing.Imaging.PixelFormat]::Format32bppRgb, $pin.AddrOfPinnedObject())
    try { $bitmap.Save("$out/world.png", [Drawing.Imaging.ImageFormat]::Png) }
    finally { $bitmap.Dispose() }
} finally { $pin.Free() }
Write-Host "Offscreen image saved to $out/world.png"

if ($Show) { Invoke-AlloyHostCheck '--show' @($keyPath, $Model) }
if ($DeferredReferences) { Invoke-AlloyHostCheck '--check-gpu' }
