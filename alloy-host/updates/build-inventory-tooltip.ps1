# Compile the public inventory formatter from the clean v0.18.6 crate.
# The standalone cx_host crate would also export its registered service hooks.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$BuildRoot,
    [Parameter(Mandatory)][string]$Output
)
$ErrorActionPreference = 'Stop'
$native = Join-Path $BuildRoot '.cache/alloy-host/native'
$stock = if ($env:NWNANALOG_CX_TEST_ROOT) { $env:NWNANALOG_CX_TEST_ROOT } else { Join-Path $BuildRoot 'references/cx' }
$pin = 'd5083fdb8aa0116b9e72f11ae6988de428d88d2f'
function Assert-InventorySource {
    $head = git -C $stock rev-parse HEAD
    if ($LASTEXITCODE -or $head -cne $pin) { throw 'Inventory tooltips require the pristine v0.18.6 source.' }
    $changes = git -C $stock status --porcelain
    if ($LASTEXITCODE -or $changes) { throw 'The release checkout must stay clean.' }
}
Assert-InventorySource
$rust = (Resolve-Path "$PSScriptRoot/../../.cache/alloy-toolchain/rust-1.95.0/bin").Path
$target = 'x86_64-pc-windows-msvc'
$env:CARGO_TARGET_DIR = "$native/target"
$env:CARGO_HOME = "$native/cargo"
$env:CARGO_ENCODED_RUSTFLAGS = '-Ctarget-feature=+crt-static'
$env:RUSTC = "$rust/rustc.exe"
$vswhere = "${env:ProgramFiles(x86)}/Microsoft Visual Studio/Installer/vswhere.exe"
$vs = & $vswhere -all -products '*' -property installationPath | Where-Object { Test-Path "$_/VC/Tools/MSVC" } | Select-Object -First 1
if (!$vs) { throw 'MSVC and the Windows SDK are required.' }
& "$vs/Common7/Tools/Launch-VsDevShell.ps1" -Arch amd64 -HostArch amd64 -SkipAutomaticLocation
$build = & "$rust/cargo.exe" build --frozen --manifest-path "$stock/rust/Cargo.toml" --release --target $target -p cx_host --message-format=json
if ($LASTEXITCODE) { throw 'Could not build the v0.18.6 inventory owner.' }
$lib = @($build | ConvertFrom-Json | Where-Object { $_.reason -eq 'compiler-artifact' -and $_.target.name -eq 'cx_host' } |
    ForEach-Object { $_.filenames } | Where-Object { $_ -like '*.rlib' })
if ($lib.Count -ne 1) { throw 'Expected one Cargo cx_host library.' }
# Reuse of a prior PDB increments its revision and changes the DLL even with /Brepro.
& $env:RUSTC --edition 2024 --target $target --crate-type cdylib --crate-name nwn_inventory_tooltip -C opt-level=3 -C panic=abort `
    -C target-feature=+crt-static -C link-arg=/Brepro -C strip=symbols -C link-arg=/DEBUG:NONE --extern "cx_host=$($lib[0])" -L "dependency=$env:CARGO_TARGET_DIR/$target/release/deps" `
    "$PSScriptRoot/InventoryTooltip.Bridge.rs" -o "$Output/nwn_inventory_tooltip.dll"
if ($LASTEXITCODE) { throw 'Could not build the project inventory binding.' }
$symbols = & dumpbin /nologo /exports "$Output/nwn_inventory_tooltip.dll"
if ($LASTEXITCODE -or !($symbols -match '^\s*1 number of names\s*$') -or !($symbols -match '\bnwn_inventory_tooltip\b')) {
    throw 'Expected exactly the inventory tooltip export.'
}
Assert-InventorySource
