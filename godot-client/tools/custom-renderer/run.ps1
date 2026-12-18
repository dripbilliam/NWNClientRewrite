# Run the renderer preview and its visual checks on the client's secondary display.
param(
    [switch]$Triangle,
    [switch]$Admitted,
    [switch]$Separate,
    [string[]]$Options = @(),
    [string]$LogFile,
    [switch]$Verified
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../native-window-screen.ps1')
$screen = Get-NativeSecondaryScreen
if ($screen -lt 0) { throw 'Connect a secondary monitor to run the graphical preview.' }

$root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$start = [Diagnostics.ProcessStartInfo]::new()
if ($Verified) {
    # Resolve exactly the binary and kernel used by the live client.
    $selector = Join-Path $root 'tools/native-performance-runtime.cjs'
    $executable = & node -e "require(process.argv[1]).selectPerformanceRuntime(process.argv[2], 'verified-native').then(r => console.log(r.executable))" $selector $root
    if ($LASTEXITCODE -ne 0 -or -not $executable) { throw 'Cannot verify the native client runtime.' }
    $start.FileName = $executable
} else {
    $start.FileName = Join-Path $root '.tools/Godot_v4.7.2-stable_win64.exe'
}
$start.WorkingDirectory = $root
$start.UseShellExecute = $false
$start.WindowStyle = [Diagnostics.ProcessWindowStyle]::Normal
if ($Admitted -and $Triangle) { throw 'Choose one renderer check.' }
if ($Admitted -and $Options -notcontains '--client') {
    & (Join-Path $PSScriptRoot 'ensure-terrain-reader.ps1')
}
$scene = if ($Triangle) { 'triangle' } elseif ($Admitted) { 'admitted_check' } else { 'tile' }
$resolution = if ($Triangle) { '640x400' } else { '960x720' }
$arguments = @('--path', $root, '--windowed', '--screen', "$screen", '--resolution', $resolution,
    '--rendering-driver', 'vulkan', '--rendering-method', 'forward_plus', '--disable-vsync')
if ($Separate) { $arguments += @('--render-thread', 'separate') }
if ($LogFile) {
    if (Test-Path -LiteralPath $LogFile) { throw 'Choose a new log file for the renderer run.' }
    $arguments += @('--log-file', [IO.Path]::GetFullPath($LogFile))
}
if ($Options -contains '--check' -or ($Options -like '--bench=*')) {
    $arguments += @('--quit-after', '5000')
}
foreach ($item in $arguments + @('--script', "res://tools/custom-renderer/$scene.gd", '--') + $Options) {
    $start.ArgumentList.Add($item)
}
$process = [Diagnostics.Process]::Start($start)
Write-Output "Renderer PID $($process.Id) on secondary screen $screen"
$process.WaitForExit()
if ($process.ExitCode -ne 0) { throw "Renderer exited with code $($process.ExitCode)" }
