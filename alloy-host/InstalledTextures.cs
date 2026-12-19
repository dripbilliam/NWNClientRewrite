using static CX.Alloy.TexLoadRead;

namespace CX.Alloy.Db;

internal static unsafe partial class TexRegistry
{
    private static IResourceSource? _sessionSource;
    internal static IResourceSource? SessionSource
    {
        get => _sessionSource;
        set
        {
            ShaderResource.FreshLooseOverride = value == null ? null : value.Read;
            _sessionSource = value;
        }
    }

    private static int _noProgressTicks, _loadingTicks;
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
        if (SessionSource != null) throw new InvalidOperationException("A catalog is already bound.");
        SessionSource = scene;
        InstalledPalettes.Load();
        if (!draw) return;
        CX.Framework.GameGate.InModule = true;
        FrameSnapshot.OwnNoise();
        _log?.Info(PltPalettes.Note());
        // Authored master-palette rows for the standalone preview only.
        PltColors.SetRows(scene.ObjectId, [5, 267, 556, 814, 1079, 1080, 1370, 1371, 1646, 1647]);
    }

    internal static void EndPreview()
    {
        FrameSnapshot.ReleaseHostNoise();
        EndCatalog();
        ModuleEdge();
        RetireCatalogTextures();
    }

    // CX files arrivals at frame start. Once a view enters PrePresent the
    // native pass finishes it. Newly discovered atlases stream into the next view.
    internal static bool TexturesReady()
    {
        int pending = InFlight;
        long before = _uploads;
        if (SessionSource == null || !CX.Framework.GameGate.InModule)
            throw new InvalidOperationException("A world tick needs an active catalog and area.");
        CX.Framework.FrameRegistry.Global.Run(CX.Framework.FramePhase.Start);
        if (OwnersReady())
        {
            _noProgressTicks = 0;
            return true;
        }
        CX.Graphics.FramePump.RunDeferred();
        ++_loadingTicks;
        int remaining = InFlight;
        if (remaining != pending || before != _uploads) _noProgressTicks = 0;
        else if (++_noProgressTicks > 1800)
            throw new TimeoutException($"CX texture queue stalled with {remaining} jobs.");
        return false;
    }

    internal static bool OwnersReady()
    {
        if (InFlight != 0 || FastInFlight != 0) return false;
        lock (_lock)
        {
            if (_samplerQ.Count != 0) return false;
            foreach (var (id, expected) in _checkKind)
            {
                if (Valid(id) && cxrs_tex_slot_refs(_tbl, id.Index) != 0 && KindOf(id) != expected)
                    throw new InvalidDataException($"Unexpected texture kind for {ResrefOf(id)}. Expected {expected}.");
            }
            _checkKind.Clear();
            if (_verifiedSerial == TableSerial) return true;
            // Look at the native owners only when CX changes the registry.
            // Idle cached images deliberately have no live bindless handle.
            for (int i = 1; i < _highCache; ++i)
            {
                if (_state[i] is TexState.Free or TexState.Idle) continue;
                if (_state[i] == TexState.Resident && !_preview[i] && _handle[i] != 0 &&
                    _name[i] != 0 && VkTextures.Resident(_name[i])) continue;
                if (cxrs_tex_slot_refs(_tbl, i) != 0 && cxrs_tex_slot_detached(_tbl, i) == 0)
                    throw new InvalidOperationException($"Alloy texture {_resref[i]} did not reach Vulkan.");
            }
            _verifiedSerial = TableSerial;
            return true;
        }
    }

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
        bool leaving = CX.Framework.GameGate.InModule;
        CX.Framework.GameGate.InModule = false;
        // No view is submitted between catalogs. Deliver the module edge
        // to the public pass slot while its native world gate is closed.
        if (leaving) CasterPass.OnPassSlot();
        SessionSource = null;
        _checkKind.Clear();
        _verifiedSerial = null;
        _noProgressTicks = _loadingTicks = 0;
        _initialUploads = _uploads;
        _initialFailed = _failed;
        _initialAcquires = _acquires;
        _initialHits = _hits;
    }

    // Called only by CX Offer. Read the winning encoded asset while the
    // session owns its catalog. The job takes no callback onto cx-tex.
    private static TexKind ReadCatalogTexture(Job job, bool isRaw)
    {
        var resources = SessionSource ?? throw new InvalidOperationException("No active texture catalog.");
        string name = job.Resref;
        TexKind kind = job.Kind;
        // CX ranks storage before format. Never probe a lower layer
        // when an unsupported or unreadable resource wins.
        ushort type = kind == TexKind.Plt ? PltResType : TexLoad.CatalogRaster(resources, name);
        if (type == 0 && kind == TexKind.Auto) type = PltResType;
        if (type == 0) throw new FileNotFoundException($"Missing raster for {name}.");
        if (type is not (DdsResType or TgaResType or PltResType))
            throw new InvalidDataException($"CX cannot decode the winning texture {name}:{type}.");
        // Only the original TGA can supply the grid or ripple controller.
        if (type == DdsResType && isRaw) type = TgaResType;
        byte[] raw = resources.Read(name, type)
            ?? throw new FileNotFoundException($"Missing texture {name}:{type}.");
        if (type == PltResType && !PltPalettes.Ready)
            throw new InvalidOperationException($"No installed palette for {name}.plt.");
        job.CatalogType = type;
        job.CatalogBytes = raw;
        return type == PltResType ? TexKind.Plt : TexKind.Plain;
    }
}
