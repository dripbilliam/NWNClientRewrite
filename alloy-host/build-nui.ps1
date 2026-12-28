#Requires -Version 7.2
# Build the native Nuklear and JSON inputs without an SDL or GL backend.
param([Parameter(Mandatory)][string]$OutputDirectory, [string]$CxRoot)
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
# Same nlohmann header as the project's NWNX reference. The CX scanner
# expects a release MSVC document and borrows it only during admission.
$jsonPin = '9107532f28b3de5789a08244193c007ea0f6c13b'
$jsonHash = '7804B38146921D03374549C9E2A5E3ACDA097814C43CAF2B96A0278E58DF26E0'
$jsonPath = 'NWNXLib/External/json/json.hpp'
$jsonDirectory = [IO.Directory]::CreateDirectory("$root/.cache/alloy-host/json/$jsonPin").FullName
$jsonHeader = Join-Path $jsonDirectory 'json.hpp'
if (-not (Test-Path -LiteralPath $jsonHeader)) {
    $reference = "$root/references/nwnxee-unified/$jsonPath"
    if ((Test-Path -LiteralPath $reference) -and (Get-FileHash -LiteralPath $reference).Hash -ceq $jsonHash) {
        Copy-Item -LiteralPath $reference -Destination $jsonHeader
    } else {
        $url = "https://raw.githubusercontent.com/nwnxee/unified/$jsonPin/$jsonPath"
        Invoke-WebRequest -Uri $url -OutFile "$jsonHeader.part" -TimeoutSec 60
        if ((Get-FileHash -LiteralPath "$jsonHeader.part").Hash -cne $jsonHash) { throw 'Unexpected NUI JSON download.' }
        Move-Item -LiteralPath "$jsonHeader.part" -Destination $jsonHeader
    }
}
if ((Get-FileHash -LiteralPath $jsonHeader).Hash -cne $jsonHash) { throw 'Unexpected NUI JSON header.' }
# The stable CX solver hooks the real release Kiwi methods. Use the
# unmodified CX exception frames only from the verified v0.18.6 source.
if ($CxRoot) {
    $thunk = Join-Path $CxRoot 'native/cxthunk.c'
    if ((Get-FileHash -LiteralPath $thunk).Hash -cne 'DF980214480915B03920D03E93298271408962ADEAA6EEC9134482898884A9BC') {
        throw 'Expected the v0.18.6 CX native thunks.'
    }
    $kiwiPin = 'f6996f7e0c29de121abf24e80745d3f2eba2c62e' # nucleic/kiwi 1.4.8
    $kiwiDirectory = [IO.Directory]::CreateDirectory("$root/.cache/alloy-host/kiwi").FullName
    $archive = "$kiwiDirectory/$kiwiPin.zip"
    if (-not (Test-Path -LiteralPath $archive)) {
        Invoke-WebRequest -Uri "https://codeload.github.com/nucleic/kiwi/zip/$kiwiPin" -OutFile $archive -TimeoutSec 60
    }
    if ((Get-FileHash -LiteralPath $archive).Hash -cne '91D6C6A6236B1ECF457E48A38459C457A1BCB759F588A909D26F5B76E91A4EE5') {
        throw 'Unexpected Kiwi archive.'
    }
    [IO.Compression.ZipFile]::ExtractToDirectory($archive, $kiwiDirectory, $true)
    $kiwi = "$kiwiDirectory/kiwi-$kiwiPin"
}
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
        'nk_layout_row_dynamic','nk_widget_bounds','nk_label','nk_label_wrap','nk_button_label',
        'nk_input_scroll','nk_input_unicode','nk_input_key',
        'nk_window_is_closed','nk_window_close','nk_window_collapse','nk_window_get_bounds','nk_window_set_bounds',
        'nk_window_is_collapsed','nk_layout_row_template_begin','nk_layout_row_template_push_dynamic',
        'nk_layout_row_template_push_variable','nk_layout_row_template_push_static','nk_layout_row_template_end',
        'nk_group_begin','nk_group_end','nk_spacer',
        'nk_widget_disable_begin','nk_widget_disable_end','nk_list_view_begin',
        'nk_list_view_end',
        'nk_checkbox_label','nk_selectable_label','nk_option_label',
        'nk_slider_int','nk_slider_float','nk_progress',
        'nk_combo_begin_label','nk_combo_item_label','nk_combo_end',
        'nk_edit_string','nk_color_pick','nk_color_cf',
        'nk_rgba_cf','nk_window_get_content_region','nk_combo_begin_color',
        'nk_edit_unfocus','nk_widget_is_mouse_clicked','nk_image','nk_image_id',
        'nk_subimage_id','nk_button_image',
        'nk_chart_begin','nk_chart_begin_colored','nk_chart_add_slot',
        'nk_chart_add_slot_colored','nk_chart_push_slot','nk_chart_end',
        'nk_window_get_canvas','nk_widget_is_hovered','nk_input_is_mouse_down',
        'nk_push_scissor','nk_stroke_line','nk_stroke_curve',
        'nk_stroke_rect','nk_fill_rect','nk_stroke_circle',
        'nk_fill_circle','nk_stroke_arc','nk_fill_arc',
        'nk_stroke_polyline','nk_fill_polygon','nk_draw_image',
        'nk_draw_text'
    ) | ForEach-Object { "/EXPORT:$_" }
    cl.exe /nologo /std:c++17 /EHsc /O2 /MT /DNDEBUG /c "/I$jsonDirectory" "$PSScriptRoot/nui/NuiJson.Bridge.cpp"
    if ($LASTEXITCODE) { throw 'Could not build the native NUI JSON input.' }
    $solver = @()
    if ($CxRoot) {
        cl.exe /nologo /std:c17 /O2 /MT /DNDEBUG /c $thunk
        if ($LASTEXITCODE) { throw 'Could not compile the native CX thunks.' }
        # Keep all Kiwi calls out of line, including internal substitutions.
        cl.exe /nologo /std:c++17 /EHs /O2 /Ob0 /MT /DNDEBUG /c "/I$kiwi" "/I$obj" "$PSScriptRoot/nui/NuiSolver.Bridge.cpp" "$PSScriptRoot/nui/ServerNuiLayout.cpp"
        if ($LASTEXITCODE) { throw 'Could not compile native Kiwi inputs.' }
        $solver = @('NuiSolver.Bridge.obj', 'ServerNuiLayout.obj', 'cxthunk.obj')
        $exports += @('/EXPORT:cx_kiwi_set_cbs','/EXPORT:cx_kiwi_set_origs','/EXPORT:cx_optimize_thunk','/EXPORT:cx_optimize_set_orig')
    }
    cl.exe /nologo /std:c17 /wd5287 /O2 /MT /DNDEBUG /LD "/I$obj" "$PSScriptRoot/nui/context.c" NuiJson.Bridge.obj @solver /link /OUT:nwnnui.dll @exports
    if ($LASTEXITCODE) { throw 'Could not build nwnnui.dll.' }
    Copy-Item -LiteralPath "$obj/nwnnui.dll" -Destination $target -Force
} finally {
    Pop-Location
    foreach ($key in [Environment]::GetEnvironmentVariables().Keys) {
        [Environment]::SetEnvironmentVariable($key, ($saved[$key] ?? [NullString]::Value))
    }
}
