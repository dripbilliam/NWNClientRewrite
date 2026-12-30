#Requires -Version 7.2
# Publish only the host and extension exercised together by check-host.ps1.
# Bare invocation verifies the installed pair without rebuilding either half.
[CmdletBinding()]
param([string]$Stage, [string]$VerifiedInputs)
$ErrorActionPreference = 'Stop'
$hostDir = Split-Path -Parent $PSScriptRoot
$root = Split-Path -Parent $hostDir
$client = Join-Path $root 'godot-client'
$receipt = Join-Path $root '.cache/alloy-host/client-v0.18.6.json'
$release = '.cache/alloy-host/bin/NWNAnalog.AlloyHost/release_win-x64'
$extension = 'godot-client/.cache/alloy'
$ensure = Join-Path $client 'tools/alloy/ensure-alloy.ps1'
$files = @{
    $release = @('NWNAnalog.AlloyHost.dll','NWNAnalog.AlloyHost.exe','NWNAnalog.AlloyHost.pdb',
        'NWNAnalog.AlloyHost.deps.json','NWNAnalog.AlloyHost.runtimeconfig.json',
        'nwnsync_store.dll','zstd-LICENSE.txt',
        'nwn_inventory_tooltip.dll','cxrs.dll','cxatlas.dll','cxmeshopt.dll','funchook.dll','nwnnui.dll','vma.dll','shaderc_shared.dll')
    $extension = @('alloy.dll','alloy-build.json')
}

function Get-ClientHashes([string]$Base) {
    $result = [ordered]@{}
    foreach ($dir in $release, $extension) {
        $folder = Join-Path $Base $dir
        foreach ($file in Get-ChildItem -LiteralPath $folder -File -Force) {
            if ($file.Name -notin $files[$dir]) { throw "Unexpected file in Alloy release directory: $file" }
        }
        foreach ($name in $files[$dir]) {
            $result["$dir/$name"] = (Get-FileHash -LiteralPath "$folder/$name").Hash
        }
    }
    Get-ChildItem -LiteralPath $hostDir -File -Filter '*.cs' | Sort-Object Name | ForEach-Object {
        $result[$_.Name] = (Get-FileHash -LiteralPath $_.FullName).Hash
    }
    foreach ($name in 'NWNAnalog.AlloyHost.csproj','build-nui.ps1','updates/check-host.ps1','updates/client-build.ps1',
                        'updates/build-inventory-tooltip.ps1','updates/InventoryTooltip.Bridge.rs',
                        '../scripts/build-content-reader.ps1','../scripts/native/zstd-LICENSE.txt',
                        '../godot-client/tools/alloy/cx_inventory.gd','updates/CxVersion.props','updates/packages.v0.18.6.lock.json','updates/v0.18.6.bundle') {
        $result[$name] = (Get-FileHash -LiteralPath "$hostDir/$name").Hash
    }
    Get-ChildItem -LiteralPath "$hostDir/nui" -File | Where-Object { $_.Extension -in '.h','.c','.cpp' } |
        Sort-Object Name | ForEach-Object { $result["nui/$($_.Name)"] = (Get-FileHash -LiteralPath $_.FullName).Hash }
    return $result
}

if ($Stage) {
    $stage = (Resolve-Path -LiteralPath $Stage).Path
    if ($stage -eq $root) { throw 'Use the isolated full host build.' }
    & $ensure -StandaloneOutput "$stage/$extension" -CheckOnly
    $expected = Get-ClientHashes $stage
    $json = $expected | ConvertTo-Json -Compress
    if (!$VerifiedInputs) { return $json }
    if ($VerifiedInputs -cne $json) { throw 'The checked client changed during its integration tests.' }
    # Do not overwrite another worktree, a loaded baseline or its data directories.
    foreach ($dir in @('.cache','.cache/alloy-host','.cache/alloy-host/bin',
            '.cache/alloy-host/bin/NWNAnalog.AlloyHost',$release,'godot-client','godot-client/.cache',$extension)) {
        $dest = Join-Path $root $dir
        if (!(Test-Path -LiteralPath $dest)) { continue }
        if ((Get-Item -LiteralPath $dest -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw "Linked Alloy destination $dest"
        }
        if ($dir -in $release,$extension) {
            foreach ($file in Get-ChildItem -LiteralPath $dest -File -Force) {
                if (!(Test-Path -LiteralPath $receipt) -or $file.Name -notin $files[$dir]) {
                    throw "Keep existing Alloy builds separate. Occupied destination $file"
                }
            }
        }
    }
    $pending = @{}
    try {
        foreach ($dir in $release, $extension) {
            $dest = Join-Path $root $dir
            [void][IO.Directory]::CreateDirectory($dest)
            foreach ($name in $files[$dir]) {
                $target = Join-Path $dest $name
                $temp = Join-Path $dest ([IO.Path]::GetRandomFileName())
                [IO.File]::Copy("$stage/$dir/$name", $temp)
                $pending[$target] = $temp
                if ((Get-FileHash -LiteralPath $temp).Hash -cne $expected["$dir/$name"]) { throw "Copy failed for $name" }
            }
        }
        # A failed copy must leave the previous receipt intact. Roll back a
        # partial replacement, including the first installation into empty directories.
        $installed = [ordered]@{}
        try {
            foreach ($target in $pending.Keys) {
                $backup = $null
                if (Test-Path -LiteralPath $target) {
                    $backup = "$receipt.$([guid]::NewGuid().ToString('N')).bak"
                    [IO.File]::Replace($pending[$target], $target, $backup)
                } else {
                    [IO.File]::Move($pending[$target], $target)
                }
                $installed[$target] = $backup
            }
            & $ensure -StandaloneOutput "$root/$extension" -CheckOnly
            # Backups live outside the two directories checked by Get-ClientHashes.
            if (((Get-ClientHashes $root) | ConvertTo-Json -Compress) -cne $json) { throw 'Installed client differs from tested client.' }
            $temp = "$receipt.$([guid]::NewGuid().ToString('N'))"
            [IO.File]::WriteAllText($temp, $json)
            $pending[$receipt] = $temp
            [IO.File]::Move($temp, $receipt, $true)
        } catch {
            foreach ($target in $installed.Keys) {
                if ($installed[$target]) { [IO.File]::Move($installed[$target], $target, $true) }
                else { [IO.File]::Delete($target) }
            }
            throw
        }
        foreach ($backup in $installed.Values) { if ($backup) { [IO.File]::Delete($backup) } }
    } finally {
        foreach ($temp in $pending.Values) { [IO.File]::Delete($temp) }
    }
} else {
    if (!(Test-Path -LiteralPath $receipt)) {
        throw 'No verified v0.18.6 client installed. Run alloy-host/updates/check-startup.ps1 with -Key and -InstallClient in the isolated checkout.'
    }
    $json = [IO.File]::ReadAllText($receipt)
}
& $ensure -StandaloneOutput "$root/$extension" -CheckOnly
$actual = Get-ClientHashes $root
if (($actual | ConvertTo-Json -Compress) -cne $json) { throw 'Stale v0.18.6 client or source. Repeat the isolated build with -InstallClient.' }
Write-Output "Verified v0.18.6 client and CX Rust $($actual["$release/cxrs.dll"])"
