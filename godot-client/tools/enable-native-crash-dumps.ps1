[CmdletBinding()]
param(
    [string]$DumpDirectory = (Join-Path $PSScriptRoot '../reports/crash-dumps'),
    [ValidateRange(1, 10)][int]$DumpCount = 3,
    [ValidatePattern('^[a-zA-Z0-9_.-]+\.exe$')][string[]]$ExecutableNames = @(
        'Godot_native_core_e_win64.exe', 'Godot_native_core_e_atlas_win64.exe', 'Godot_client_win64.exe'
    ),
    [switch]$CheckOnly
)
$ErrorActionPreference = 'Stop'
if (-not [Environment]::Is64BitProcess) { throw 'Run this script in 64-bit PowerShell.' }
$dumpRoot = [IO.Path]::GetFullPath($DumpDirectory)
$registryRoot = 'HKLM:\SOFTWARE\Microsoft\Windows\Windows Error Reporting\LocalDumps'
if (-not $CheckOnly) {
    $principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Enabling per-client Windows crash dumps requires an elevated PowerShell. No settings were changed.'
    }
    New-Item -ItemType Directory -Path $dumpRoot -Force | Out-Null
}
$policies = foreach ($name in $ExecutableNames) {
    $key = Join-Path $registryRoot $name
    if (-not $CheckOnly) {
        New-Item -Path $key -Force | Out-Null
        New-ItemProperty -LiteralPath $key -Name DumpFolder -Value $dumpRoot -PropertyType ExpandString -Force | Out-Null
        New-ItemProperty -LiteralPath $key -Name DumpType -Value 2 -PropertyType DWord -Force | Out-Null
        New-ItemProperty -LiteralPath $key -Name DumpCount -Value $DumpCount -PropertyType DWord -Force | Out-Null
    }
    $policy = Get-ItemProperty -LiteralPath $key -ErrorAction SilentlyContinue
    [pscustomobject]@{ executable=$name; fullDumps=($null -ne $policy -and $policy.DumpType -eq 2); directory=$policy.DumpFolder; count=$policy.DumpCount }
}
$policies | ConvertTo-Json
if (@($policies | Where-Object { -not $_.fullDumps -or $_.directory -ne $dumpRoot -or $_.count -ne $DumpCount }).Count) {
    throw 'Full crash dump policy is not configured as requested.'
}
