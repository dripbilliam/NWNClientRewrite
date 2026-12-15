[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Binary,
    [Parameter(Mandatory)][string[]]$Symbols,
    [string]$ArchiveDirectory = (Join-Path $PSScriptRoot '../.tools/crash-symbols')
)
$ErrorActionPreference = 'Stop'
$binaryPath = (Resolve-Path -LiteralPath $Binary).Path
$binaryHash = (Get-FileHash -LiteralPath $binaryPath -Algorithm SHA256).Hash.ToLowerInvariant()
$directory = Join-Path ([IO.Path]::GetFullPath($ArchiveDirectory)) $binaryHash
New-Item -ItemType Directory -Path $directory -Force | Out-Null
function Save-ExactFile([string]$File) {
    $source = (Resolve-Path -LiteralPath $File).Path
    $digest = (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash.ToLowerInvariant()
    $destination = Join-Path $directory (Split-Path -Leaf $source)
    if (-not (Test-Path -LiteralPath $destination)) { [IO.File]::Copy($source, $destination, $false) }
    if ((Get-FileHash -LiteralPath $destination -Algorithm SHA256).Hash.ToLowerInvariant() -ne $digest) {
        throw 'A retained crash artifact differs; refusing to overwrite it.'
    }
    @{ file=$destination; sha256=$digest; bytes=(Get-Item -LiteralPath $destination).Length }
}
$savedBinary = Save-ExactFile $binaryPath
$savedSymbols = @($Symbols | ForEach-Object { Save-ExactFile $_ })
if (-not $savedSymbols.Count) { throw 'A symbol artifact from the same build is required.' }
$manifest = @{version=1; binarySha256=$binaryHash; binary=$savedBinary; symbols=$savedSymbols; scope='Artifacts supplied together by the build; never pair symbols from a different rebuild.'}
$manifestFile = Join-Path $directory 'symbols.json'
[IO.File]::WriteAllText($manifestFile, ($manifest | ConvertTo-Json -Depth 6) + "`n")
$manifestFile
