# Installed emitter records only. No client startup, window or clock.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$StockRoot,
    [Parameter(Mandatory)][string]$StandaloneRoot,
    [Parameter(Mandatory)][string]$Key
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$tools = "$root/.cache/alloy-toolchain"
$dotnet = "$tools/dotnet/dotnet.exe"
$installed = "$root/.cache/alloy-host/bin/NWNAnalog.AlloyHost/release_win-x64"
$work = "$root/.cache/emitter-checks/$([Guid]::NewGuid().ToString('N'))"
$keyFile = (Resolve-Path -LiteralPath $Key).Path
if (!$IsWindows -or ![Environment]::Is64BitProcess) { throw 'Expected Windows x64.' }

function Invoke-EmitterPopulationCheck {
    param([string]$Stage, [string]$Label, [string]$Source, [string]$Pin,
          [string]$Project, [string]$Library, [string]$RustHash)
    $cx = "$Stage/references/$Source"
    $native = "$Stage/.cache/alloy-host/native"
    $head = git -C $cx rev-parse HEAD
    if ($LASTEXITCODE -or $head -cne $Pin) { throw "Unexpected $Label source pin." }
    $dirty = git -C $cx status --porcelain
    if ($LASTEXITCODE -or $dirty) { throw "Expected a clean $Label checkout." }
    if ((Get-FileHash -LiteralPath $Library).Hash -ne $RustHash) { throw "Unexpected $Label Rust build." }
    $fixture = "$work/$Label"
    $bin = "$fixture/.cache/alloy-host/bin/NWNAnalog.AlloyHost/release_win-x64"
    $profile = "$fixture/home"
    [void][IO.Directory]::CreateDirectory($profile)
    $env:DOTNET_CLI_HOME = $profile
    $env:APPDATA = $env:LOCALAPPDATA = $env:USERPROFILE = $profile
    $options = @('-p:StartupObject=CX.Alloy.EmitterPopulationCheck', '-p:AssemblyName=NWNAnalog.AlloyHost',
        "-p:BaseIntermediateOutputPath=$fixture/obj/", "-p:Cx=$cx", "-p:NativeFolder=$native",
        "-p:RustLibrary=$Library", "-p:RuntimeFolder=$native/runtime", "-p:NuiLibrary=$installed/nwnnui.dll",
        "-p:RestoreSources=$env:NUGET_PACKAGES", '-p:UseSharedCompilation=false', '-p:NuGetAudit=false')
    & $dotnet build "$PSScriptRoot/$Project" -c Release -o $bin @options --verbosity quiet *> "$fixture/build.txt"
    if ($LASTEXITCODE) { throw "Build failed. See $fixture/build.txt" }
    if ((Get-FileHash -LiteralPath "$bin/cxrs.dll").Hash -ne $RustHash) { throw 'Staged Rust differs.' }
    & $dotnet "$bin/NWNAnalog.AlloyHost.dll" $keyFile *> "$fixture/run.txt"
    if ($LASTEXITCODE -or (Get-Content -LiteralPath "$fixture/run.txt" -Tail 1) -cne 'CX emitter population released') {
        throw "Incomplete $Label run. See $fixture/run.txt"
    }
}

$environment = @{}
foreach ($name in 'DOTNET_CLI_HOME','DOTNET_CLI_TELEMETRY_OPTOUT','DOTNET_NOLOGO','NUGET_PACKAGES',
         'APPDATA','LOCALAPPDATA','USERPROFILE','NWNANALOG_ALLOY_FUNCTIONAL_CHECK') {
    $environment[$name] = [Environment]::GetEnvironmentVariable($name)
}
try {
    $env:DOTNET_CLI_TELEMETRY_OPTOUT = $env:DOTNET_NOLOGO = $env:NWNANALOG_ALLOY_FUNCTIONAL_CHECK = '1'
    $env:NUGET_PACKAGES = "$tools/nuget"
    $stock = (Resolve-Path -LiteralPath $StockRoot).Path
    $standalone = (Resolve-Path -LiteralPath $StandaloneRoot).Path
    Invoke-EmitterPopulationCheck $stock stock cx d5083fdb8aa0116b9e72f11ae6988de428d88d2f EmitterStockCheck.csproj `
        "$stock/.cache/alloy-host/native/check/cxrs.dll" FB8B3899BA890D2B44224E200D905F57C306731ACD2DD852984452DECD389371
    Invoke-EmitterPopulationCheck $standalone standalone cx-standalone-pose 86a020f8c7c822f5876a8599828edd24bb0abf2a StartupCheck.csproj `
        "$installed/cxrs.dll" A643424591234C05CAE735E6510E812C316951A64614C2A4C9BAE55F8F8305FC
    if ((Get-FileHash "$work/stock/run.txt").Hash -ne (Get-FileHash "$work/standalone/run.txt").Hash) {
        throw "Emitter records differ. Compare both run.txt files under $work."
    }
    Get-Content -LiteralPath "$work/stock/run.txt" | Select-String 'registered='
    Write-Output "Identical stock and standalone emitter reports in $work"
} finally {
    foreach ($name in $environment.Keys) { [Environment]::SetEnvironmentVariable($name, $environment[$name]) }
}
