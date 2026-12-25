#Requires -Version 7.2
# Run only in the isolated update tree. Each case starts a new process with its own embedded tables.
[CmdletBinding()]
param(
    [string]$BuildRoot = (Join-Path $PSScriptRoot '../../.cache/cx18'),
    [string]$RustLibrary
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$stage = (Resolve-Path -LiteralPath $BuildRoot).Path
if ($stage -eq $root -or !$IsWindows -or ![Environment]::Is64BitProcess) { throw 'Use an isolated Windows x64 build root.' }
$native = Join-Path $stage '.cache/alloy-host/native'
$work = Join-Path $stage 'references/cx-standalone-pose'
if (!$RustLibrary) { $RustLibrary = Join-Path $native 'check/cxrs.dll' }
$RustLibrary = (Resolve-Path -LiteralPath $RustLibrary).Path
$tools = Join-Path $root '.cache/alloy-toolchain'
$dotnet = Join-Path $tools 'dotnet/dotnet.exe'
$before = [Environment]::GetEnvironmentVariables()
try {
    $env:DOTNET_ROOT = "$tools/dotnet"
    $env:DOTNET_CLI_HOME = "$native/home"
    $env:DOTNET_CLI_TELEMETRY_OPTOUT = '1'
    $env:DOTNET_NOLOGO = '1'
    $env:NUGET_PACKAGES = "$tools/nuget"
    $env:CX_SELFCHECK = '1'
    $run = Join-Path $stage '.cache/layout-check'
    [void][IO.Directory]::CreateDirectory($run)
    $cxTable=Join-Path $work 'managed/Framework/Builds/8193.37-17.tsv'
    $fixture=Join-Path $run 'invalid.tsv'
    $nui=Join-Path $root '.cache/alloy-host/native/nwnnui.dll'
    if(!(Test-Path -LiteralPath $nui)){throw "No native UI library $nui"}
    foreach($case in 'original','valid','missing','malformed','ambiguous'){
        if ($case -eq 'ambiguous') {
            Copy-Item -LiteralPath $cxTable -Destination $fixture -Force
        } else {
            [IO.File]::WriteAllText($fixture, [IO.File]::ReadAllText($cxTable) + "`nunknown-directive`tbroken`n")
        }
        $log="$run/$case.txt"
        & $dotnet build "$PSScriptRoot/LayoutCheck.csproj" -c Release -o "$run/bin" "-p:BaseIntermediateOutputPath=$run/obj/" `
            "-p:Cx=$work" "-p:LayoutCase=$case" "-p:Fixture=$fixture" "-p:NativeFolder=$native" `
            "-p:RustLibrary=$RustLibrary" "-p:RuntimeFolder=$native/runtime" "-p:NuiLibrary=$nui" `
            "-p:RestoreSources=$env:NUGET_PACKAGES" -p:UseSharedCompilation=false -p:NuGetAudit=false --verbosity quiet *> $log
        if($LASTEXITCODE){Get-Content -LiteralPath $log | Select-String -Pattern 'error ' | Select-Object -First 6; throw "Layout $case build failed"}
        & $dotnet "$run/bin/LayoutCheck.dll" $case
        if($LASTEXITCODE){throw "Layout $case trial exited $LASTEXITCODE"}
    }
} finally {
    foreach ($key in [Environment]::GetEnvironmentVariables().Keys) {
        if (!$before.ContainsKey($key)) { [Environment]::SetEnvironmentVariable($key, $null) }
    }
    foreach ($key in $before.Keys) { [Environment]::SetEnvironmentVariable($key, $before[$key]) }
}
