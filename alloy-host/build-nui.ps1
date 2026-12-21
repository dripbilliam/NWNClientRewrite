#Requires -Version 7.2
# Build the upstream single header as a native input library without an SDL or GL backend.
param([Parameter(Mandatory)][string]$OutputDirectory)
$ErrorActionPreference = 'Stop'
if (-not $IsWindows -or -not [Environment]::Is64BitProcess) { throw 'Use x64 PowerShell on Windows.' }
$root = Split-Path -Parent $PSScriptRoot
$pin = 'f101764f7a2ec99e0db7895d148069eda96cce2b' # upstream v4.13.4
$hash = '96F1383BEBB3C0A7EB167A79D3B614C1550DC280F6BA810D3A99F6F9F87409C1'
$obj = Join-Path $root ".cache/alloy-host/nuklear/$pin"
[void][IO.Directory]::CreateDirectory($obj)
$header = Join-Path $obj 'nuklear.h'
if (-not (Test-Path -LiteralPath $header)) {
    $url = "https://raw.githubusercontent.com/Immediate-Mode-UI/Nuklear/$pin/nuklear.h"
    Invoke-WebRequest -Uri $url -OutFile "$header.part" -TimeoutSec 60
    if ((Get-FileHash -LiteralPath "$header.part").Hash -cne $hash) { throw 'Unexpected Nuklear download.' }
    Move-Item -LiteralPath "$header.part" -Destination $header
}
if ((Get-FileHash -LiteralPath $header).Hash -cne $hash) { throw 'Unexpected Nuklear header.' }
$target = [IO.Directory]::CreateDirectory($OutputDirectory).FullName
$vswhere = "${env:ProgramFiles(x86)}/Microsoft Visual Studio/Installer/vswhere.exe"
$vs = & $vswhere -all -products '*' -property installationPath | Where-Object { Test-Path -LiteralPath "$_/VC/Tools/MSVC" } | Select-Object -First 1
if (-not $vs) { throw 'Install the MSVC C++ build tools and Windows SDK.' }
$saved = [Environment]::GetEnvironmentVariables()
Push-Location $obj
try {
    & "$vs/Common7/Tools/Launch-VsDevShell.ps1" -Arch amd64 -HostArch amd64 -SkipAutomaticLocation
    $env:TMP = $obj
    $env:TEMP = $obj
    $exports = @(
        'nk_input_begin','nk_input_motion','nk_input_button','nk_input_end','nk_begin_titled','nk_end','nk_window_find',
        'nk_layout_space_begin','nk_layout_space_end','nk_layout_space_push',
        'nk_layout_row_dynamic','nk_widget_bounds','nk_label','nk_button_label'
    ) | ForEach-Object { "/EXPORT:$_" }
    cl.exe /nologo /std:c17 /wd5287 /O2 /MT /DNDEBUG /LD "/I$obj" "$PSScriptRoot/nui/context.c" /link /OUT:nwnnui.dll @exports
    if ($LASTEXITCODE) { throw 'Could not build nwnnui.dll.' }
    Copy-Item -LiteralPath "$obj/nwnnui.dll" -Destination $target -Force
} finally {
    Pop-Location
    foreach ($key in [Environment]::GetEnvironmentVariables().Keys) {
        [Environment]::SetEnvironmentVariable($key, ($saved[$key] ?? [NullString]::Value))
    }
}
