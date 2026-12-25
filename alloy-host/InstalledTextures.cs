namespace CX.Alloy.Db;

internal static unsafe partial class TexRegistry
{
    private static IResourceSource? _sessionSource;
    internal static IResourceSource? SessionSource
    {
        get => _sessionSource;
        set
        {
            _catalogFailure = null;
            Catalog = value == null ? null : new StandaloneCatalog(ReadRasterResource, RasterWinner, value.StorageKind);
            ShaderResource.FreshLooseOverride = value == null ? null : value.Read;
            _sessionSource = value;
        }
    }

    // CX acquires the reference before calling the catalog. Let it return
    // that ID to its owner even on a broken read. Stop all further catalog
    // probes until detach and report the first error at the host boundary.
    private static Exception? _catalogFailure;

    private static byte[]? ReadRasterResource(string name, ushort type)
    {
        if (_catalogFailure != null) return null;
        try { return SessionSource!.Read(name, type); }
        catch (Exception error) { _catalogFailure = error; return null; }
    }

    private static ushort RasterWinner(string name)
    {
        if (_catalogFailure != null) return 0;
        try { return TexLoad.CatalogRaster(SessionSource!, name); }
        catch (Exception error) { _catalogFailure = error; return 0; }
    }

    internal static void CheckCatalogAccess()
    {
        if (_catalogFailure is { } error)
            throw new InvalidDataException($"Alloy catalog access failed. {error.Message}", error);
    }

    private static int _noProgressTicks, _loadingTicks;
    private static int _previousPending;
    private static int? _verifiedSerial;
    private static long _initialUploads, _initialFailed, _initialAcquires, _initialHits;

    // An object can share a model's Auto slot while its first offer is waiting.
    // These are assertions on generation-checked IDs, never owning references.
    private static readonly Dictionary<TexId, TexKind> _checkKind = new();

    internal static void ExpectKind(TexId id, TexKind expected)
    {
        if (!Valid(id) || expected == TexKind.Auto)
            throw new InvalidDataException("Expected a live texture and a specific material type.");
        TexKind actual = KindOf(id);
        if (actual == expected) return;
        if (actual != TexKind.Auto || (!_checkKind.TryAdd(id, expected) && _checkKind[id] != expected))
            throw new InvalidDataException($"Unexpected texture kind for {ResrefOf(id)}. Expected {expected}.");
    }

    internal static void StartPreview(NWNAnalog.AlloyHost.InstalledScene scene, bool draw = true)
    {
        if (!ReferenceEquals(SessionSource, scene)) throw new InvalidOperationException("Wrong preview catalog.");
        InstalledPalettes.Load();
        if (!draw) return;
#if NWNANALOG_STANDALONE
        NWNAnalog.AlloyHost.WindowInputs.PublishSession(modulePresent: true);
#else
        CX.Framework.GameGate.InModule = true;
#endif
        FrameSnapshot.OwnNoise();
        _log?.Info(PltPalettes.Note());
        // Authored master-palette rows for the standalone preview only.
        PltColors.SetRows(scene.ObjectId, [5, 267, 556, 814, 1079, 1080, 1370, 1371, 1646, 1647]);
    }

    internal static void EndPreview()
    {
        try
        {
            FrameSnapshot.ReleaseStandaloneNoise();
            if (NWNAnalog.AlloyHost.TextureRetirement.LeaveModule()) return;
            if (SessionSource is NWNAnalog.AlloyHost.InstalledScene) DbFeed.ModuleEdge(null);
            else ModuleEdge();
        }
        finally { EndCatalog(); }
    }

    // CX files arrivals at frame start. Once a view enters PrePresent the
    // native pass finishes it. Newly discovered atlases stream into the next view.
    internal static bool TexturesReady() => PrepareTextureFrame(null);

    internal static bool PrepareTextureFrame(NWNAnalog.AlloyHost.LiveArea? streaming)
    {
        int pending = InFlight;
        long before = _uploads;
        if (SessionSource == null || !(CX.Framework.GameGate.InModule ||
#if NWNANALOG_STANDALONE
            NWNAnalog.AlloyHost.RasterGpuProbe.Owns(SessionSource) ||
#endif
            NWNAnalog.AlloyHost.LiveClient.IsPreMainSource(SessionSource)))
            throw new InvalidOperationException("No active area or pregame catalog for this frame.");
        CX.Framework.FrameRegistry.Global.Run(CX.Framework.FramePhase.Start);
        if (OwnersReady(streaming != null))
        {
            _noProgressTicks = 0;
            return true;
        }
        // CX runs the deferred pump inside a presented frame. Invoke it here
        // only when the client must wait without submitting a frame.
        bool present = streaming != null && InFlight > 0 && SamplersReady() && streaming.CanStreamTextures();
        if (!present)
        {
            CX.Graphics.FramePump.RunDeferred();
            ++_loadingTicks;
        }
        int remaining = InFlight;
        // A submitted frame drains queued jobs after this check, including
        // stale or failed requests that will never increment the upload count.
        bool drained = _noProgressTicks != 0 && pending < _previousPending;
        _previousPending = remaining;
        if (drained || remaining != pending || before != _uploads) _noProgressTicks = 0;
        else if (++_noProgressTicks > 1800)
            throw new TimeoutException($"CX texture queue stalled with {remaining} jobs.");
        return present;
    }

    internal static bool SamplersReady()
    {
        CheckCatalogAccess();
        lock (_lock) return _samplerQ.Count == 0;
    }

    internal static bool OwnersReady(bool streaming = false)
    {
        if (!SamplersReady()) return false;
        bool settled = InFlight == 0 && FastInFlight == 0;
        if (!settled && !streaming) return false;
        lock (_lock)
        {
            foreach (var (id, expected) in _checkKind)
            {
                if (!Valid(id) || cxrs_tex_slot_refs(_tbl, id.Index) == 0) continue;
                if (!settled && StateOf(id) == TexState.Loading && KindOf(id) == TexKind.Auto) continue;
                if (KindOf(id) != expected)
                    throw new InvalidDataException($"Unexpected texture kind for {ResrefOf(id)}. Expected {expected}.");
            }
            if (settled) _checkKind.Clear();
            if (_verifiedSerial == TableSerial) return settled;
            // Look at the native owners only when CX changes the registry.
            // Idle cached images deliberately have no live bindless handle.
            for (int i = 1; i < _highCache; ++i)
            {
                // CX logs failed loads and exposes Final to their owning pass.
                // A settled failure cannot become resident by waiting here.
                if (_state[i] is TexState.Free or TexState.Idle or TexState.Failed) continue;
                if (!settled && _state[i] == TexState.Loading) continue;
                if (_state[i] == TexState.Resident && !_preview[i] && _handle[i] != 0 &&
                    _name[i] != 0 && VkTextures.Resident(_name[i])) continue;
                if (cxrs_tex_slot_refs(_tbl, i) != 0 && cxrs_tex_slot_detached(_tbl, i) == 0)
                    throw new InvalidOperationException($"Alloy texture {_resref[i]} did not reach Vulkan.");
            }
            if (settled) _verifiedSerial = TableSerial;
            return settled;
        }
    }

    // CountOwners reports the active scene. Retirement also has to account for
    // detached owners and idle images that have left that scene.
    internal static void RequireRetiredTable()
    {
        lock (_lock)
        {
            if (cxrs_tex_live(_tbl) == 0 && cxrs_tex_idle_head(_tbl) < 0) return;
            for (int i = 1; i < _highCache; ++i)
                if (_state[i] != TexState.Free)
                    throw new InvalidOperationException($"Texture {_resref[i]} still held after module retirement ({cxrs_tex_slot_refs(_tbl, i)} references).");
            throw new InvalidOperationException("CX texture slots remain after module retirement.");
        }
    }

    internal static bool HasRemints { get { lock (_gate) return _reminted.Count != 0; } }

    // Cold diagnostics count actual references, independently of the number
    // of distinct names the session has read or the idle cache retains.
    internal static (int Textures, int Plts, int References) CountOwners(bool checkLayers = false)
    {
        int textures = 0, plts = 0, references = 0;
        lock (_lock)
        {
            for (int i = 1; i < _highCache; ++i)
            {
                if (_state[i] is TexState.Free or TexState.Idle || cxrs_tex_slot_detached(_tbl, i) != 0) continue;
                int owners = cxrs_tex_slot_refs(_tbl, i);
                if (owners == 0) continue;
                ++textures;
                references += owners;
                if (_kind[i] != TexKind.Plt) continue;
                ++plts;
                if (!checkLayers) continue;
                if (_pltLayers[i] == 0) throw new InvalidDataException($"Alloy did not decode PLT layers for {_resref[i]}.");
                _log?.Info($"Installed PLT {i} has layer mask 0x{_pltLayers[i]:x}.");
            }
        }
        return (textures, plts, references);
    }

    internal static object StreamingStats
    {
        get
        {
            int jobs = InFlight, receipts = FastInFlight;
            lock (_lock) return new
            {
                inFlight = jobs, receipts, loadingTicks = _loadingTicks,
                uploads = _uploads - _initialUploads, failed = _failed - _initialFailed,
                acquires = _acquires - _initialAcquires, shared = _hits - _initialHits,
                residentBytes = cxrs_tex_resident_bytes(_tbl), idleBytes = cxrs_tex_idle_bytes(_tbl)
            };
        }
    }

    internal static void EndCatalog()
    {
        try
        {
            NWNAnalog.AlloyHost.TextureRetirement.LeaveModule();
            NWNAnalog.AlloyHost.TextureRetirement.Complete();
        }
        finally { SessionSource = null; }
        if (FrameSnapshot.StandaloneNoise is { Asked: true } or { Id.IsNull: false })
            throw new InvalidOperationException("CX retained water noise after catalog close.");
        _checkKind.Clear();
        _verifiedSerial = null;
        _noProgressTicks = _loadingTicks = 0;
        _initialUploads = _uploads;
        _initialFailed = _failed;
        _initialAcquires = _acquires;
        _initialHits = _hits;
    }
}
