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
        # A pair replaces the range up to, but excluding, the end anchor.
        $value = $change.Value
        if ($value -is [array]) {
            $end = $value[0].Replace("`r`n", "`n")
            $stop = $text.IndexOf($end, $index + $needle.Length, [StringComparison]::Ordinal)
            if ($stop -lt 0) { throw "Missing end of resource binding in $File at $end" }
            $needle = $text.Substring($index, $stop - $index)
            $value = $value[1]
        }
        $text = $text.Replace($needle, $value.Replace("`r`n", "`n"))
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

# An offer owns one reference before its first read. Unwind that reference if
# the authoritative source rejects the request before the caller gets the ID.
Write-CxResourceBinding 'Db/TexRegistry.cs' 'B480E7B70E2920632B0A7B688291787908232A0D521E867497C80323E22592BD' ([ordered]@{
    'if (offer) Enqueue(id.Index, priority);' = 'if (id.IsNull) throw new InvalidOperationException($"Cannot acquire Alloy texture {resref}.");
        if (offer)
        {
            try { Enqueue(id.Index, priority); }
            catch { Release(id); throw; }
        }'
})

# The catalog owns storage and returns the full encoded asset on its owner
# thread. CX owns the offer, decode workers, uploads, revisions and receipts.
Write-CxResourceBinding 'Db/TexRegistry.Load.cs' '3DE2FC8EDA734254BB04C9099AE5C791D596C36A9B4E605CD875483AF0E46FDE' ([ordered]@{
    'public TexLocation Loc;' = 'public TexLocation Loc;
        public byte[]? CatalogBytes;
        public ushort CatalogType;'
    'if (!ResLocate.Ready && !ResLocate.Attach(out string? why))' = @('if (!fast)', 'bool fast = false;
        ')
    'if (_resStandIn.Read != null)' = 'TexKind found;
        try'
    'isRaw = TxiIsProcedural(j.Arturo, j.GridX, j.GridY);
        }
        else if (TryLocateResource' = @('// Auto resolved to whatever', 'isRaw = TxiIsProcedural(j.Arturo, j.GridX, j.GridY);
            j.Clamp = _clamp[i]; j.Nearest = _nearest[i]; j.Mip = _mipmap[i];
            j.Loc = default;
            found = ReadCatalogTexture(j, isRaw);
        }
        catch (Exception error)
        {
            Recycle(j);
            Fail(i, error.Message);
            throw;
        }
        ')
    'Span<byte> name = stackalloc byte[ShaderResource.ResRefBytes + 1];
        TexRegistry.ResRef(resref, name);
        fixed (byte* p = name) return ResLocate.Find(p, PltResType, out _, out _);' = 'return SessionSource?.Read(resref, PltResType) != null;'
    'if (!ResLocate.Ready) return false;' = @('    }

    /// <summary>Where this resref', '// The session catalog announces changes by calling QueueReset.
        return false;
')
    'j.Revision = 0;' = 'j.CatalogBytes = null;
        j.Pixels = null;
        j.Ripple = null;
        j.CatalogType = 0;
        j.Revision = 0;'
    'if (!j.TxiLoc.IsNull) ApplyWorkerTxi(j);' = @('    }

    /// <summary>WORKER: read and apply', 'try { Decode(j, j.CatalogBytes ?? throw new InvalidDataException("Missing texture bytes.")); }
        finally { j.CatalogBytes = null; }
')
    'if (j.Loc.ResType == TgaResType)' = 'if ((j.CatalogBytes != null ? j.CatalogType : j.Loc.ResType) == TgaResType)'
    'if (_resStandIn.Read is { } stand)' = @('    }

    /// <summary>Levels of the geometric chain', 'return SessionSource?.Read(resref, resType);
')
    'if (_log is { } log && LoadFailedOnce(name))' = @('    }

    // ---- handles ----', 'if (_log is { } log && LoadFailedOnce(name))
            log.Always($"TexRegistry refused {name} ({kind}): {why}");
')
    'if (l.Why != null) Fail(id.Index, l.Why, l.Retry);' = 'if (l.Why != null)
        {
            string name = _resref[id.Index] ?? "?";
            Fail(id.Index, l.Why, l.Retry);
            throw new InvalidDataException($"Alloy refused {name}. {l.Why}");
        }'
})

# Palette lookup is the sole nwmain dependency of SetPalette. Leave
# decoding, vertical flip, slot clearing, grading and publication with CX.
Write-CxResourceBinding 'Db/PltPalettes.cs' 'AAEB8E492C6932889E535DF8AD03EE96614A3068213815B1D8B75502EE9AC3BF' ([ordered]@{
    'private static readonly Handles _handles = new();' = 'internal static readonly int[] SlotHeights = new int[Slots];'
    'private static bool _loudNoRes;' = ''
    'if (!ResLocate.Ready && !ResLocate.Attach(out why))' = @('    }

    /// <summary>A palette TGA', 'byte[]? bytes = TexRegistry.ReadResourceBytes(resref, PaletteResType, out why);
        if (bytes == null) { why ??= "missing session TGA"; return false; }
        if (!Decode(bytes, out why, out rgba, out w, out h)) return false;
        if (w != Width || h <= 0 || h > RowsPerSlot)
        { why = $"invalid palette size {w}x{h}"; return false; }
        return true;
')
    'Compose(_master, slot, rgba!, w, h);' = 'Compose(_master, slot, rgba!, w, h);
        SlotHeights[slot] = h;'
    'for (int s = 0; s < Slots; s++) SetPalette(s, Default[s]);' = 'for (int s = 0; s < Slots; s++)
            if (!SetPalette(s, Default[s])) throw new InvalidDataException($"Cannot load palette {Default[s]}.tga.");'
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
