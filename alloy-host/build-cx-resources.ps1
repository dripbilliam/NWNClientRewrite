# Host-only source bindings for pinned CX f95ec922. These classes contain
# direct calls to nwmain's resource manager. Keep the original checkout
# and CX parsers, material cache, shader logic and render passes intact.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$OutputDirectory)
$ErrorActionPreference = 'Stop'
$source = Join-Path $PSScriptRoot '../references/cx/managed/Alloy'
$utf8 = [Text.UTF8Encoding]::new($false)
$folder = [IO.Path]::GetFullPath($OutputDirectory)
[IO.Directory]::CreateDirectory($folder) | Out-Null

function Write-CxResourceBinding([string]$File, [string]$Hash, [Collections.IDictionary]$Changes) {
    $text = [IO.File]::ReadAllText((Join-Path $source $File)).Replace("`r`n", "`n")
    $digest = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($utf8.GetBytes($text)))
    if ($digest -ne $Hash) { throw "Review CX resource binding for changed source $File" }
    foreach ($change in $Changes.GetEnumerator()) {
        $needle = $change.Key.Replace("`r`n", "`n")
        $index = $text.IndexOf($needle, [StringComparison]::Ordinal)
        if ($index -lt 0 -or $index -ne $text.LastIndexOf($needle, [StringComparison]::Ordinal)) {
            throw "Expected one resource binding site in $File at $needle"
        }
        $text = $text.Replace($needle, $change.Value.Replace("`r`n", "`n"))
    }
    $path = Join-Path $folder ([IO.Path]::GetFileName($File))
    if (![IO.File]::Exists($path) -or [IO.File]::ReadAllText($path) -cne $text) {
        [IO.File]::WriteAllText($path, $text, $utf8)
    }
}

# The render services attach before opening a world. OpenArea attaches
# MtrFeed with the session catalog present. Do not absorb corrupt inputs.
Write-CxResourceBinding 'MtrFeed.cs' 'C9FE455086042E075A12D9F01E011DADE10691CC61CA783991EB77F89A80BCF8' ([ordered]@{
    'if (!ResLocate.Attach(out string? why))' = 'if (TexRegistry.SessionSource == null)'
    'log.Always($"MtrFeed: stood down -- {why}; a mesh whose render hint lives in a .mtr gets no tangent frame");' = 'log.Info("MtrFeed awaits the area catalog.");'
    'catch (Exception e)
        {
            _log?.Info($"MtrFeed: ''{name}'' faulted' = 'catch (Exception e) when (TexRegistry.SessionSource == null)
        {
            _log?.Info($"MtrFeed: ''{name}'' faulted'
    'catch (Exception e)
        {
            _log?.Info($"MtrFeed: ''{name}''.shd faulted' = 'catch (Exception e) when (TexRegistry.SessionSource == null)
        {
            _log?.Info($"MtrFeed: ''{name}''.shd faulted'
})

Write-CxResourceBinding 'Db/TexRegistry.Load.cs' '3DE2FC8EDA734254BB04C9099AE5C791D596C36A9B4E605CD875483AF0E46FDE' ([ordered]@{
    'if (_resStandIn.Read is { } stand)' = 'if (SessionSource is { } catalog) return catalog.Read(resref, resType);
        if (_resStandIn.Read is { } stand)'
})

# Both first reads and program compilation must use the same winning .shd.
# An authoritative miss does not consult the other executable.
Write-CxResourceBinding 'Core/ShaderResource.cs' '8997A95FF3720A7076394F9EA7ED35E7A792C07A7C3369BD264573BC13DE9768' ([ordered]@{
    'bool ChainUp => _resManSym' = 'bool ChainUp => Db.TexRegistry.SessionSource != null || _resManSym'
    'if (FreshLooseOverride != null)' = 'if (Db.TexRegistry.SessionSource is { } catalog)
        {
            byte[]? source = catalog.Read(resref, resType);
            foundOnDisk = source != null;
            return source;
        }
        if (FreshLooseOverride != null)'
    'if (foundOnDisk) return null;' = 'if (foundOnDisk || Db.TexRegistry.SessionSource != null) return null;'
})

Write-CxResourceBinding 'Core/VanillaShader.cs' 'AA30724D518EBFE84CA2DE578F9DE203EC491E36730BCDE95A0F171148EEEF31' ([ordered]@{
    'if (foundOnDisk) return null;' = 'if (foundOnDisk || Db.TexRegistry.SessionSource != null) return null;'
})
