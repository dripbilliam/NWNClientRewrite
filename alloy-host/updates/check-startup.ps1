#Requires -Version 7.2
# Exercise the real v0.18.6 initializer and teardown in isolation. No game is attached.
[CmdletBinding()]
param(
    [string]$BuildRoot = (Join-Path $PSScriptRoot '../../.cache/cx18'),
    [string]$CMake,
    [string]$Key,
    [switch]$CheckNuiChild,
    [switch]$CheckMovies,
    [switch]$InstallClient,
    [switch]$CheckWindowWorld,
    [switch]$Fetch
)

$ErrorActionPreference = 'Stop'
if ($InstallClient -and !$Key) { throw 'Installing the verified client requires -Key.' }
if ($CheckWindowWorld -and !$Key) { throw 'The installed window check requires -Key.' }
if ($CheckMovies -and !$Key) { throw 'The installed movie check requires -Key.' }
if ($CheckNuiChild -and !$Key) { throw 'The installed NUI child check requires -Key.' }
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$stage = (Resolve-Path -LiteralPath $BuildRoot).Path
if ($stage -eq $root -or !$IsWindows -or ![Environment]::Is64BitProcess) { throw 'Use an isolated Windows x64 build root.' }
$native = Join-Path $stage '.cache/alloy-host/native'
$work = Join-Path $stage 'references/cx-standalone-pose'
$tools = Join-Path $root '.cache/alloy-toolchain'
$dotnet = Join-Path $tools 'dotnet/dotnet.exe'
$stock = Join-Path $stage 'references/cx'
$pin = 'd5083fdb8aa0116b9e72f11ae6988de428d88d2f'
if ((git -C $stock rev-parse HEAD) -cne $pin -or (git -C $stock status --porcelain)) { throw 'Expected pristine v0.18.6.' }
if ((git -C $work branch --show-current) -cne 'nwnanalog/update-v0186') { throw 'Use the separate standalone checkout.' }
git -C $work merge-base --is-ancestor $pin HEAD
if ($LASTEXITCODE) { throw 'Standalone branch is not based on v0.18.6.' }
$target = 'x86_64-pc-windows-msvc'
$rust = Join-Path $tools 'rust-1.95.0'
if (!$CMake) {
    $CMake = "$native/cmake-tools/cmake/data/bin/cmake.exe"
    if (!(Test-Path -LiteralPath $CMake)) { $CMake = (Get-Command cmake.exe).Source }
}
$CMake = (Resolve-Path -LiteralPath $CMake).Path

function Confirm-StartupSource([string]$Path, [string]$Id, [string]$Url) {
    if ($Id -notmatch '^[a-f0-9]{40}$') { throw "Invalid dependency pin for $Path" }
    if ($Fetch -and !(Test-Path -LiteralPath "$Path/.git")) {
        if ((Test-Path -LiteralPath $Path) -and (Get-ChildItem -Force -LiteralPath $Path)) { throw "$Path is not empty." }
        git init -q $Path
        if ($LASTEXITCODE) { throw "Cannot initialize $Path" }
        git -C $Path fetch --depth 1 --no-tags $Url $Id
        if ($LASTEXITCODE) { throw "Cannot fetch $Id" }
        git -C $Path -c core.autocrlf=false checkout --detach $Id
        if ($LASTEXITCODE) { throw "Cannot check out $Id" }
    }
    if ((git -C $Path rev-parse HEAD) -cne $Id -or (git -C $Path status --porcelain)) {
        throw "Expected clean pinned dependency $Path. Use -Fetch for an empty cache."
    }
}

$fh = "$native/deps/funchook"
Confirm-StartupSource $fh (git -C $stock rev-parse HEAD:third_party/funchook) 'https://github.com/kubo/funchook.git'
Confirm-StartupSource "$fh/distorm" (git -C $fh rev-parse HEAD:distorm) 'https://github.com/gdabah/distorm.git'
if ((Get-FileHash "$native/check/cxrs.dll").Hash -ne (Get-FileHash "$native/target/$target/release/cx_rs.dll").Hash) {
    throw 'Run the pristine build-vulkan.ps1 control first.'
}

$before = [Environment]::GetEnvironmentVariables()
try {
    $env:DOTNET_ROOT = "$tools/dotnet"
    $env:DOTNET_CLI_HOME = "$native/home"
    $env:DOTNET_CLI_TELEMETRY_OPTOUT = '1'
    $env:DOTNET_NOLOGO = '1'
    $env:NUGET_PACKAGES = "$tools/nuget"
    $env:CX_SELFCHECK = '1'
    $env:CARGO_HOME = "$native/cargo"
    $env:CARGO_ENCODED_RUSTFLAGS = '-Ctarget-feature=+crt-static'
    $env:RUSTC = "$rust/bin/rustc.exe"
    $env:TEMP = $env:TMP = "$native/tmp"
    $env:USERPROFILE = "$native/profile"
    $env:APPDATA = "$native/profile/app"
    $env:LOCALAPPDATA = "$native/profile/local"
    foreach ($dir in $env:TEMP, $env:APPDATA, $env:LOCALAPPDATA, $env:DOTNET_CLI_HOME) {
        [void][IO.Directory]::CreateDirectory($dir)
    }
    $vswhere = "${env:ProgramFiles(x86)}/Microsoft Visual Studio/Installer/vswhere.exe"
    $vs = & $vswhere -all -products '*' -property installationPath | Where-Object { Test-Path -LiteralPath "$_/VC/Tools/MSVC" } | Select-Object -First 1
    if (!$vs) { throw 'MSVC and the Windows SDK are required.' }
    & "$vs/Common7/Tools/Launch-VsDevShell.ps1" -Arch amd64 -HostArch amd64 -SkipAutomaticLocation
    $link = Get-Command link.exe -CommandType Application | Where-Object Path -Like '*MSVC*' | Select-Object -First 1
    if (!$link) { throw 'Missing MSVC linker.' }

    $env:CARGO_TARGET_X86_64_PC_WINDOWS_MSVC_LINKER = $link.Path
    $cargo = "$rust/bin/cargo.exe"

    & $CMake -S "$fh" -B "$native/funchook-win" -G "NMake Makefiles" `
        "-DCMAKE_BUILD_TYPE=Release" "-DCMAKE_POLICY_VERSION_MINIMUM=3.5" "-DCMAKE_POLICY_DEFAULT_CMP0091=NEW" "-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded" `
        "-DFUNCHOOK_BUILD_SHARED=ON" "-DFUNCHOOK_BUILD_STATIC=OFF" "-DFUNCHOOK_BUILD_TESTS=OFF"
    if($LASTEXITCODE){throw 'CMake configuration failed'}
    & $CMake --build "$native/funchook-win" --config Release
    if($LASTEXITCODE){throw 'CMake build failed'}

    $manifest="$work/rust/Cargo.toml"
    $archive="$native/cxfsr.lib"
    $digest=(Get-FileHash -LiteralPath $archive).Hash
    foreach ($selection in @('unselected', 'wrong_table', '8193.37-17')) {
        if ($selection -eq 'unselected') { $env:NWNANALOG_CX_RECORD_TABLE = $null }
        else { $env:NWNANALOG_CX_RECORD_TABLE = $selection }
        if ($selection -eq '8193.37-17') { $env:CARGO_TARGET_DIR = "$native/standalone-target" }
        else { $env:CARGO_TARGET_DIR = "$native/control-tests" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_host --lib engine::builds
        if ($LASTEXITCODE) { throw "CX record check failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_core --lib alloy::scene::tests::camera_and_wind_parity_and_edge_cases -- --exact
        if ($LASTEXITCODE) { throw "CX scene wind check failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_core --lib services::day_night::tests
        if ($LASTEXITCODE) { throw "CX day/night rules failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_host --lib services::world::day_night::standalone_bridge::tests
        if ($LASTEXITCODE) { throw "CX raw lighting clock tests failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_host --lib services::camera::free_cam:: -- --test-threads=1
        if ($LASTEXITCODE) { throw "Photo service failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_ffi --lib camera::photo_bridge:: -- --test-threads=1
        if ($LASTEXITCODE) { throw "Photo window interface failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_core --lib movie_plate_fit_fixes_div_by_zero_and_on_screen_saturates
        if ($LASTEXITCODE) { throw "Movie fit failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_host --lib movie_on_screen_pending_dispatch_and_plate_fit
        if ($LASTEXITCODE) { throw "Native movie dispatch failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_ffi --lib -- movie_context_refuses_missing_or_sealed_hosts ffi_roundtrips_seam_assets_and_services --test-threads=1
        if ($LASTEXITCODE) { throw "Movie interface failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_core --lib camera::film:: -- --test-threads=1
        if ($LASTEXITCODE) { throw "Flight motion failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_core --lib alloy::sky::world::tests
        if ($LASTEXITCODE) { throw "CX sky and fog terms failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_core --lib ui::knob_panel::
        if ($LASTEXITCODE) { throw "CX settings tests failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_ffi --lib ui::knob_panel::capture_keys_bridge::tests
        if ($LASTEXITCODE) { throw "CX standalone shortcut capture failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_ffi --lib ui::settings_keys_bridge::tests
        if ($LASTEXITCODE) { throw "CX standalone settings inputs failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_ffi --lib ui::quickbar_keys_bridge::tests
        if ($LASTEXITCODE) { throw "CX window chord gate failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_host --lib services::hud::quickbar::viewport_bridge::tests
        if ($LASTEXITCODE) { throw "CX quickbar viewport inputs failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_host --lib services::hud::inventory::
        if ($LASTEXITCODE) { throw "CX inventory repository failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_core --lib services::quickbar::tests
        if ($LASTEXITCODE) { throw "CX quickbar tests failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_core --lib ui::sound::
        if ($LASTEXITCODE) { throw "CX UI sound tests failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_host --lib ui_sound_override_substitutes_only_stock_open_and_close
        if ($LASTEXITCODE) { throw "CX UI sound routing failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_core --lib ui::widgets::
        if ($LASTEXITCODE) { throw "CX widget tests failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_ffi --lib ui::field_keys_bridge::tests
        if ($LASTEXITCODE) { throw "CX standalone field keys failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_ffi --lib ui::cascade_keys_bridge::tests
        if ($LASTEXITCODE) { throw "CX standalone menu keys failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_core --lib nui::cx_windows::
        if ($LASTEXITCODE) { throw "CX document rules failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_host --lib services::nui::cx_windows::
        if ($LASTEXITCODE) { throw "CX document ownership failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_ffi --lib nui::cold::
        if ($LASTEXITCODE) { throw "CX document ABI failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_ffi --lib nui::hot::widget_inputs::tests
        if ($LASTEXITCODE) { throw "CX widget queue validation failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_host --lib services::nui::hit_test::tests
        if ($LASTEXITCODE) { throw "CX active hit lookup failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_core --lib nui::window_place::
        if ($LASTEXITCODE) { throw "CX window placement rules failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_host --lib services::nui::window_place::
        if ($LASTEXITCODE) { throw "CX window placement inputs failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_host --lib services::ui::ui_input::tests::snap_suppressed
        if ($LASTEXITCODE) { throw "CX window snap modifiers failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_host --lib services::nui::window_style::
        if ($LASTEXITCODE) { throw "CX native window style or layout failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_host --lib services::anim::pose::tests
        if ($LASTEXITCODE) { throw "CX pose rules failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_host --lib services::anim::pose::standalone_bridge::tests
        if ($LASTEXITCODE) { throw "CX pose release failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_ffi --lib host::services::pose_bridge::tests
        if ($LASTEXITCODE) { throw "CX pose startup failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_ffi --lib host::services::shadow_bridge:: -- --test-threads=1
        if ($LASTEXITCODE) { throw "CX shadow and trigger context check failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_ffi --lib ui::window_keys_bridge::tests -- --test-threads=1
        if ($LASTEXITCODE) { throw "CX window key lifetime failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_ffi --lib ui::session_bridge::tests
        if ($LASTEXITCODE) { throw "CX session input check failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_ffi --lib graphics::vk_device::window_bridge::tests
        if ($LASTEXITCODE) { throw "CX window diagnostic check failed for $selection" }
        & $cargo test --manifest-path $manifest --frozen --target $target -p cx_vk --lib device::present::
        if ($LASTEXITCODE) { throw "CX Vulkan window check failed for $selection" }
    }
    & $cargo rustc --manifest-path $manifest --frozen --release --target $target -p cx_ffi --features ffx --lib --crate-type cdylib -- `
        -C "metadata=$digest" -C "link-arg=$archive" -C link-arg=/DEFAULTLIB:libcmt -C link-arg=/DEFAULTLIB:kernel32 *> "$native/bridge-release.log"
    $rc=$LASTEXITCODE
    Get-Content -LiteralPath "$native/bridge-release.log" -Tail 18
    if ($rc) { throw 'Failed to link the CX Rust backend.' }
    $built = "$env:CARGO_TARGET_DIR/$target/release/cx_rs.dll"

    Write-Output "Standalone Rust $((Get-FileHash -LiteralPath $built).Hash)"

    $run = Join-Path $stage '.cache/startup-check'
    [void][IO.Directory]::CreateDirectory($run)
    & "$root/alloy-host/build-nui.ps1" -OutputDirectory "$run/native" -CxRoot $work
    $nui=Join-Path $run 'native/nwnnui.dll'
    $log="$run/build.txt"
    & $dotnet build "$root/alloy-host/updates/StartupCheck.csproj" -c Release -o "$run/bin" "-p:BaseIntermediateOutputPath=$run/obj/" `
        "-p:Cx=$work" "-p:NativeFolder=$native" "-p:RustLibrary=$native/check/cxrs.dll" `
        "-p:RuntimeFolder=$native/runtime" "-p:NuiLibrary=$nui" `
        "-p:RestoreSources=$env:NUGET_PACKAGES" -p:UseSharedCompilation=false -p:NuGetAudit=false --verbosity quiet *> $log
    if($LASTEXITCODE){Get-Content -LiteralPath $log | Select-String -Pattern 'error ' | Select-Object -First 6; throw 'Startup build failed'}
    $storeSource = @()
    if ($env:NWNANALOG_CONTENT_SOURCE_ROOT) { $storeSource = @('-SourceRoot', $env:NWNANALOG_CONTENT_SOURCE_ROOT) }
    & (Get-Process -Id $PID).Path -NoProfile -File "$root/scripts/build-content-reader.ps1" `
        -IfNeeded -AlloyStore -OutputDirectory "$native/nwsync" @storeSource
    if ($LASTEXITCODE) { throw 'NWSync store build failed.' }
    foreach ($name in 'nwnsync_store.dll', 'zstd-LICENSE.txt') {
        Copy-Item -LiteralPath "$native/nwsync/$name" -Destination "$run/bin" -Force
        if ((Get-FileHash -LiteralPath "$run/bin/$name").Hash -ne (Get-FileHash -LiteralPath "$native/nwsync/$name").Hash) {
            throw "Startup dependency differs from NWSync build: $name"
        }
    }
    if((Get-FileHash "$run/bin/cxrs.dll").Hash -ne (Get-FileHash "$native/check/cxrs.dll").Hash){throw 'Unexpected control runtime'}
    & $dotnet "$run/bin/StartupCheck.dll" --reject-unbound
    if($LASTEXITCODE){throw 'Unbound runtime control failed'}
    Copy-Item -LiteralPath $built -Destination "$run/bin/cxrs.dll" -Force
    if((Get-FileHash "$run/bin/cxrs.dll").Hash -ne (Get-FileHash $built).Hash){throw 'Mismatched startup runtime'}
    foreach ($case in '--clock-only', '--weather-only', '--dialog-rows', '--radial-only', '--gate-only', '--gate-no-draw', '--gate-stats', '--photo-startup', '--server-receiver', '--login-original', '--login-standalone', '--check-server-link', '--check-inventory-focus', '--check-nwsync-reader') {
        & $dotnet "$run/bin/StartupCheck.dll" $case
        if ($LASTEXITCODE) { throw "Startup input check failed for $case" }
    }
    if ($Key) {
        $env:CX_SELFCHECK = $null
        if ($CheckNuiChild) {
            & $dotnet "$run/bin/StartupCheck.dll" --nui-widget-original
            if ($LASTEXITCODE) { throw 'The original NUI widget hook control failed.' }
        }
        & $dotnet "$run/bin/StartupCheck.dll" --material (Resolve-Path -LiteralPath $Key).Path
        if ($LASTEXITCODE) { throw 'Installed CX material check failed' }
        & "$PSScriptRoot/check-texture-session.ps1" -BuildRoot $stage -Key $Key -RustLibrary $built -CheckNuiChild:$CheckNuiChild -CheckMovies:$CheckMovies
    } else {
        Write-Output 'Installed material and texture session checks skipped. Supply -Key with nwn_base.key to run it.'
    }
    # Keep CX's deliberate copy failures in a process separate from the real, zero-fault startup.
    foreach ($mode in 'initialize', 'no-clock', 'device-only', 'caster-original', 'profile', 'window') {
        $env:CX_SELFCHECK = if ($mode -in 'profile', 'device-only', 'caster-original', 'window') { $null } else { '1' }
        $result = "$run/$mode.txt"
        $options = @()
        if ($mode -ne 'initialize') { $options += "--$mode" }
        & $dotnet "$run/bin/StartupCheck.dll" @options *> $result
        $rc = $LASTEXITCODE
        Write-Output "Trial $mode exited $rc"
        Get-Content -LiteralPath $result | Select-String 'faults=|CX guarded|CX window|swapchain|CX GUI |gui vk:|CX module owner|CX caster |CX released frame|CX next target|CX viewport |Rust Lit staging|CX camera |Camera words |World shader binding|SelfCheck.*FAIL|SelfCheck SKIPPED|Frame sequence|Gate=|Armed=|hook owner|Unhandled exception|DeviceCheck: passed|Weather.SelfCheck|TexRegistry.UploadApprovedExamples.SelfCheck' |
            ForEach-Object { $_.Line }
        if ($rc) { Get-Content -LiteralPath $result -Tail 14; throw "$mode failure $rc" }
        if ($mode -in 'profile', 'window' -and
            !(Select-String -LiteralPath $result -SimpleMatch 'CX guarded callbacks preserved the stack' -Quiet)) {
            throw 'Frame registry guard check did not run.'
        }
        # Native Rust surface diagnostics are on the process stream, outside the managed log tail.
        if ($mode -eq 'window' -and (
            @(Select-String -LiteralPath $result -SimpleMatch 'CX window quickbar ').Count -ne 10 -or
            @(Select-String -LiteralPath $result -SimpleMatch 'CX window presented ').Count -ne 10 -or
            @(Select-String -LiteralPath $result -SimpleMatch 'CX window released ').Count -ne 2 -or
            @(Select-String -LiteralPath $result -SimpleMatch 'swapchain 800x600 ').Count -lt 2 -or
            @(Select-String -LiteralPath $result -SimpleMatch 'swapchain 640x360 ').Count -lt 4 -or
            (Select-String -LiteralPath $result -Pattern 'ERROR_SURFACE_LOST_KHR|window refused a swapchain' -Quiet))) {
            throw 'Missing presents, wrong resize or stale Win32 surface during window replacement.'
        }
        if ($mode -eq 'profile' -and (@(Select-String -LiteralPath $result -SimpleMatch 'CX quickbar unbound refused, no windows, snap source or models').Count -ne 1 -or
            @(Select-String -LiteralPath $result -SimpleMatch 'CX viewport ').Count -ne 3 -or
            @(Select-String -LiteralPath $result -SimpleMatch 'CX GUI sample ').Count -ne 3 -or
            @(Select-String -LiteralPath $result -SimpleMatch 'CX GUI window ').Count -ne 3 -or
            @(Select-String -LiteralPath $result -SimpleMatch 'CX released frame rect 0x0, scale 1, target 0x0').Count -ne 2 -or
            !(Select-String -LiteralPath $result -SimpleMatch 'CX reopened target 640x360, faults=0' -Quiet) -or
            @(Select-String -LiteralPath $result -SimpleMatch 'idle -> Alloy -> idle, panel transitions and repeated refresh passed').Count -ne 2 -or
            @(Select-String -LiteralPath $result -SimpleMatch 'CX caster slot 0 -> 1 -> 1, views=0').Count -ne 1 -or
            @(Select-String -LiteralPath $result -SimpleMatch 'CX caster frame edge 1 -> 2 -> 2, views=0').Count -ne 1 -or
            @(Select-String -LiteralPath $result -SimpleMatch 'Rust Lit staging').Count -ne 4 -or
            !(Select-String -LiteralPath $result -SimpleMatch 'World shader binding, native terms' -Quiet))) {
            throw 'The client profile did not exercise caster, camera, shader and window lifetimes.'
        }
    }
    if (git -C $stock status --porcelain) { throw 'Release checkout changed.' }
    if ($Key) {
        & "$PSScriptRoot/check-host.ps1" -BuildRoot $stage -Key $Key -RustLibrary $built -NuiLibrary $nui -CheckWindowWorld:$CheckWindowWorld -InstallClient:$InstallClient
    }
} finally {
    foreach ($key in [Environment]::GetEnvironmentVariables().Keys) {
        if (!$before.ContainsKey($key)) { [Environment]::SetEnvironmentVariable($key, $null) }
    }
    foreach ($key in $before.Keys) { [Environment]::SetEnvironmentVariable($key, $before[$key]) }
}
