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
    'private static readonly Handles _handles = new();' = ''
    'private static bool _loudNoRes;' = ''
    'if (!ResLocate.Ready && !ResLocate.Attach(out why))' = @('    }

    /// <summary>A palette TGA', 'byte[]? bytes = TexRegistry.ReadResourceBytes(resref, PaletteResType, out why);
        if (bytes == null) { why ??= "missing session TGA"; return false; }
        if (!Decode(bytes, out why, out rgba, out w, out h)) return false;
        if (w != Width || h <= 0 || h > RowsPerSlot)
        { why = $"invalid palette size {w}x{h}"; return false; }
        return true;
')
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

# NWNAnalog already owns the Win32 Vulkan surface. Use the interval on
# that surface. There is no SDL swap or GL state to restore in this client.
Write-CxResourceBinding 'ScreenOwner.cs' '83C624E895BACEF445DD6AEB2492EFC979E44850FE9E1FFBE36C36E335AA2A49' ([ordered]@{
    'private static ExtenderLog? _log;' = 'private static ExtenderLog? _log;
    internal static void AttachWindowLog(ExtenderLog log) => _log = log;'
    'internal static bool Armed => _origClear != null && _swap != null;' = 'internal static bool Armed => _log != null && AlloyDevice.VulkanMade is { HostWindowAttached: true };'
    'return Owned && PresentVulkan();' = 'return window != IntPtr.Zero && Owned && AlloyDevice.VulkanMade?.HostWindowHandle == window && PresentVulkan();'
    '            _reset();
            return true;
        }
        if (_log == null || AlloyDevice.Vulkan(_log) is not VkBackend vk || !vk.Present(_interval != null ? _interval() : 1, _log))' = '            return true;
        }
        if (_log == null || AlloyDevice.Vulkan(_log) is not VkBackend vk || !vk.Present(vk.HostInterval, _log))'
    '            _vk.Refused++;
            _reset();' = '            _vk.Refused++;'
    '        _reset();
        _vk.Presents++;' = '        _vk.Presents++;'
    'vk.HasScreen && vk.Present(_interval != null ? _interval() : 1, _log);' = 'vk.HasScreen && vk.Present(vk.HostInterval, _log);'
    'internal static string Stats() => _origClear == null' = 'internal static string Stats() => !Armed'
})

# The NWNAnalog session supplies original CX runtime records and a SceneDb
# draw provider, with no dependency on nwmain's executable offsets and GL entry points.
Write-CxResourceBinding 'Core/AlloyGate.cs' 'D025BC3C6C3A1A159C8CBD8ED2E5E93A8F5CAF36A29254B4C0EE39467094A9BE' ([ordered]@{
    'if (!DrawFunnelService.Armed)' = 'if (Renderer.DrawHooks.Boot != DrawFunnelService.DrawModeBatch || Db.DbFeed.Draw == null)'
    'if (!RspShim.Armed)' = 'if (Db.SeamDraw.Pass == null || !FrameDelta.Ready)'
    'the RenderSinglePass shim never armed (an engine symbol or draw funnel did not resolve)' = 'missing CX world pass or application frame clock'
    '_terms.LayoutOk = EngineLayout.Require(log, "Alloy");' = 'EngineLayout.RequireHostRuntimeLayout();
        EngineLayout.RequireParticleLayout();
        _terms.LayoutOk = EngineLayout.HostRuntimeBytes > 0 && EngineLayout.ParticleStride == 120;'
})

# The client desktop owns its own windows. An uninitialized nwmain UI would
# replace the session gate with the state of nwmain's absent chat window.
Write-CxResourceBinding 'Db/SeamDraw.cs' '048423C5F50D9F1F2A2CEF2050864D491368A82A95A29629F78BC4F35C174B6F' ([ordered]@{
    'CX.Ui.UiHostService.RecordWindowsForDbFrame();' = '// NWNAnalog desktop windows are already submitted by the client.'
})

# The real database world pass can discover a particle atlas after folding.
# Admission must precede any submission or acquisition of the display image.
Write-CxResourceBinding 'Scene/AlloyRenderer.DbPass.cs' 'E903031F4E47411F4A1469419ABEADC36E4594E8ED6EDF592BB0EAE65455B5AE' ([ordered]@{
    '        _dbPassScene = scene;' = '        if (!AdmitHostResources(scene, camera)) return;
        _dbPassScene = scene;'
})

. (Join-Path $PSScriptRoot 'bind-frame-registry.ps1')
. (Join-Path $PSScriptRoot 'bind-frame-inputs.ps1')

# Share the pinned renderer's own registration block, including the lifetime
# subscriptions, the pass registry, EndFrame and the deferred upload order.
# Initialization of nwmain executable hooks stays outside this entry point.
Write-CxResourceBinding 'AlloyRenderer.cs' '356E681D25EF4919C8EBBB86FC35BC5C74DE6D12C270E484F4188CF51ADB6F8F' ([ordered]@{
    '        DbFeed.Attach(log);' = '        AttachWorldPasses(log);
        InstallEngineHooks(log, hooks);
    }

    internal static void AttachWorldPasses(ExtenderLog log)
    {
        DbFeed.Attach(log);'
    '        // #117: ahead of every stand-down -- a broken pass order' = '    }

    private static void InstallEngineHooks(ExtenderLog log, HookService hooks)
    {
        // #117: ahead of every stand-down -- a broken pass order'
    '        FrameRegistry.Global.Register(FramePhase.PostPresent, 20, EndFrame, "AlloyRenderer.endFrame", log);' = '        if (!FrameRegistry.Global.Register(FramePhase.PostPresent, 20, EndFrame, "AlloyRenderer.endFrame", log))
            throw new InvalidOperationException("CX refused its post-present callback.");'
})

# FramePump does not consume the executable hook service. Its normal priority-10
# callback still runs after SeamDraw. A first-use wait has work but no image.
Write-CxResourceBinding '../Graphics/FramePump.cs' '0FFB8D240B3C3F1194ECE4BF1FFFF5FAFBC8C2C42AC68C0CFAE4222B0C8C13E9' ([ordered]@{
    'public void Initialize(ExtenderLog log, HookService hooks)' = 'public void Initialize(ExtenderLog log, HookService? hooks = null)'
    '        FrameRegistry.Global.Register(FramePhase.PrePresent, 10, OnFrame, "FramePump.deferred", log);' = '        if (!FrameRegistry.Global.Register(FramePhase.PrePresent, 10, OnFrame, "FramePump.deferred", log))
            throw new InvalidOperationException("CX refused its deferred frame callback.");'
    '        Presents++;' = '        if (CX.Alloy.AlloyDevice.VulkanMade is not { HostFrameHeld: true })
        {
            RunDeferred();
            return;
        }
        Presents++;'
})
