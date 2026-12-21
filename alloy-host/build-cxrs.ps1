#Requires -Version 7.2
# Windows x64, MSVC C++ build tools and Windows SDK. No rustup or global PATH changes.
$ErrorActionPreference = 'Stop'
if (-not $IsWindows -or -not [Environment]::Is64BitProcess) { throw 'Use x64 PowerShell on Windows.' }
$root = Split-Path -Parent $PSScriptRoot
$target = 'x86_64-pc-windows-msvc'
$rust = Join-Path $root '.cache/alloy-toolchain/rust-1.95.0'
$native = Join-Path $root '.cache/alloy-host/native'
$cx = Join-Path $root 'references/cx-standalone-pose'
New-Item -ItemType Directory -Force -Path $rust, "$native/cargo", "$native/tmp" | Out-Null

# Official channel-rust-1.95.0.toml, Windows MSVC .tar.gz component digests.
$packages = [ordered]@{
    'rustc'    = 'b1101cba184fda0da47658772d04423fdb86cc9ed888cac3b29d0e9f55faec53'
    'cargo'    = '2d68113a00b98f0dec6d0e8473f82e08cec00c392115933a57dbfe9d3c8b2d8c'
    'rust-std' = 'aa56f95b4817f562c0ada0abee3511a802a948303404e8fc872d0371ae0693fc'
}
foreach ($part in $packages.Keys) {
    $name = "$part-1.95.0-$target"
    $archive = "$rust/$name.tar.gz"
    $stamp = "$rust/$name.ready"
    if ((Test-Path -LiteralPath $stamp) -and (Get-Content -LiteralPath $stamp -Raw).Trim() -eq $packages[$part]) { continue }
    if (-not (Test-Path -LiteralPath $archive)) {
        curl.exe --fail --silent --show-error --location --proto '=https' --retry 2 --output "$archive.part" "https://static.rust-lang.org/dist/2026-04-16/$name.tar.gz"
        if ($LASTEXITCODE -ne 0) { throw "Could not download $name" }
        Move-Item -LiteralPath "$archive.part" -Destination $archive
    }
    if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ne $packages[$part]) { throw "SHA-256 mismatch for $archive" }
    $component = if ($part -eq 'rust-std') { "rust-std-$target" } else { $part }
    tar.exe -xf $archive -C $rust --strip-components 2 "$name/$component"
    if ($LASTEXITCODE -ne 0) { throw "Could not extract $component" }
    Set-Content -LiteralPath $stamp -Value $packages[$part]
}

# Match CX's Windows static CRT and its JIT self-check's shared library target.
$buildEnv = @{
    CARGO_HOME = "$native/cargo"
    RUSTC = "$rust/bin/rustc.exe"
    CARGO_ENCODED_RUSTFLAGS = '-Ctarget-feature=+crt-static'
    TEMP = "$native/tmp"
    TMP = "$native/tmp"
}
$saved = @{}
Push-Location $root
try {
    foreach ($key in $buildEnv.Keys) {
        $saved[$key] = [Environment]::GetEnvironmentVariable($key)
        [Environment]::SetEnvironmentVariable($key, $buildEnv[$key])
    }
    & "$rust/bin/cargo.exe" rustc --manifest-path "$cx/rust/Cargo.toml" --target-dir "$native/target" --frozen --release --target $target -p cx_ffi --lib --crate-type cdylib -- -C link-arg=/DEFAULTLIB:libcmt -C link-arg=/DEFAULTLIB:kernel32
    if ($LASTEXITCODE -ne 0) { throw 'Could not build cx_ffi' }
} finally {
    foreach ($key in $saved.Keys) { [Environment]::SetEnvironmentVariable($key, ($saved[$key] ?? [NullString]::Value)) }
    Pop-Location
}

$built = "$native/target/$target/release/cx_rs.dll"
$api = Get-Content -LiteralPath "$cx/managed/Graphics/Vulkan/VkBackend.RustState.cs" -Raw
$symbols = [regex]::Matches($api, '\bcxrs_vk_\w+(?=\()').Value | Sort-Object -Unique
if (-not $symbols) { throw 'No Vulkan imports found' }
$symbols += 'cxrs_anim_pose_standalone_init', 'cxrs_anim_pose_standalone_retire', 'cxrs_anim_pose_standalone_shutdown'
$symbols += 'cxrs_hotkey_server_link_standalone_start', 'cxrs_hotkey_server_link_standalone_receive', 'cxrs_hotkey_server_link_standalone_stop'
$symbols += 'cxrs_hotkey_handshake_standalone_accept'
$symbols += 'cxrs_load_bar_standalone'
$symbols += 'cxrs_nui_cx_standalone_start', 'cxrs_nui_cx_standalone_stop', 'cxrs_nui_cx_standalone_open'
$symbols += 'cxrs_nui_cx_standalone_tick', 'cxrs_nui_cx_standalone_close'
$symbols += 'cxrs_nui_widget_standalone_start', 'cxrs_nui_widget_standalone_stop'
$symbols += 'cxrs_nui_widget_standalone_render', 'cxrs_nui_widget_standalone_flush'
$symbols += 'cxrs_mouse_look_window_target_start'
$symbols += 'cxrs_mouse_look_window_activate'
$symbols += 'cxrs_mouse_look_window_feedback_start'
$symbols += 'cxrs_mouse_look_window_request'
$symbols += 'cxrs_tab_target_window_start', 'cxrs_tab_target_window_stop', 'cxrs_tab_target_window_present'
$symbols += 'cxrs_tab_target_window_key', 'cxrs_tab_target_window_click'
$lib = [System.Runtime.InteropServices.NativeLibrary]::Load($built)
try {
    foreach ($symbol in $symbols) { [void][System.Runtime.InteropServices.NativeLibrary]::GetExport($lib, $symbol) }
} finally { [System.Runtime.InteropServices.NativeLibrary]::Free($lib) }
Copy-Item -LiteralPath $built -Destination "$native/cxrs.dll" -Force
Write-Host "Verified $($symbols.Count) Vulkan, pose, server link and load bar exports in $native/cxrs.dll"
