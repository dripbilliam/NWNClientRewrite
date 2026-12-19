using CX.Alloy.Mdl;
using static CX.Alloy.TexLoadRead;

namespace CX.Alloy.Db;

internal static unsafe partial class TexRegistry
{
    internal static IResourceSource? SessionSource { get; set; }

    // No CPU-side pixel cache. The active area retains CX references until
    // its objects and passes relinquish their own references on retirement.
    private static int _noProgressTicks;
    private static bool _verifyInstalled;
    private static int _loadingTicks;
    private static readonly Dictionary<string, TexId> InstalledNames = new(StringComparer.OrdinalIgnoreCase);
    private static readonly HashSet<ModelDef> PreloadedModels = new();
    internal static int InstalledCount => InstalledNames.Count;
    internal static int InstalledPlts => InstalledNames.Values.Count(id => KindOf(id) == TexKind.Plt);

    internal static TexId LoadGrass(SessionCatalog resources, string name)
    {
        LoadNames(resources, new(StringComparer.OrdinalIgnoreCase) { [name] = true }, TexKind.Plain);
        return InstalledNames[name];
    }

    internal static string LoadGlow(SessionCatalog resources)
    {
        const string name = "fxpa_dot02";
        LoadNames(resources, new(StringComparer.OrdinalIgnoreCase) { [name] = false }, TexKind.Auto);
        return name;
    }

    internal static int LoadPreview(NWNAnalog.AlloyHost.InstalledScene scene)
    {
        if (SessionSource != null) throw new InvalidOperationException("A catalog is already bound.");
        SessionSource = scene;
        InstalledPalettes.Load();
        int count = LoadInstalled(scene, scene.Model);
        // The standalone single-model probe has no game loop.
        while (!TexturesReady()) Thread.Sleep(1);
        _log?.Info(PltPalettes.Note());
        if (InstalledPlts == 0) return count;
        // Authored master-palette rows for the standalone preview only.
        PltColors.SetRows(scene.ObjectId, [5, 267, 556, 814, 1079, 1080, 1370, 1371, 1646, 1647]);
        foreach (TexId id in InstalledNames.Values)
        {
            if (KindOf(id) != TexKind.Plt) continue;
            if (PltLayersOf(id) == 0) throw new InvalidDataException("Alloy did not decode any PLT layers.");
            _log?.Info($"Installed PLT {id.Index} has layer mask 0x{PltLayersOf(id):x}.");
        }
        return count;
    }

    internal static void LoadActorBitmap(SessionCatalog resources, string bitmap, bool isPlt)
    {
        // The environment name is an object property in Alloy. It never consumes
        // a texture slot. Resolve the game's chosen diffuse override first.
        if (bitmap.Length != 0)
        {
            var kind = isPlt ? TexKind.Plt : TexKind.Plain;
            if (!InstalledNames.TryGetValue(bitmap, out TexId id))
            {
                LoadNames(resources, new(StringComparer.OrdinalIgnoreCase) { [bitmap] = true }, kind);
                id = InstalledNames[bitmap];
            }
            if (KindOf(id) != kind && KindOf(id) != TexKind.Auto)
                throw new InvalidOperationException($"Texture kind disagrees with the selected material for {bitmap}.");
            // Under queue pressure an Auto request may still await its offer.
            if (KindOf(id) == TexKind.Auto && !_checkKind.TryAdd(id, kind) && _checkKind[id] != kind)
                throw new InvalidDataException($"Conflicting pending material types for {bitmap}.");
        }
    }

    internal static int LoadInstalled(IResourceSource resources, ModelDef model)
    {
        if (!PreloadedModels.Add(model)) return InstalledNames.Count;
        if (AlloyDevice.VulkanMade == null || VkTextures.Device(_log) == null)
            throw new InvalidOperationException(VkTextures.Absent(_log));

        var names = new Dictionary<string, bool>(StringComparer.OrdinalIgnoreCase);
        foreach (var node in model.Nodes)
        {
            // EmitterSim acquires these atlases by name on the first live
            // particle. Chunk emitters spawn models and never use an atlas.
            if (node.Emitter is { IsChunk: false, Texture.Length: > 0 } emitter)
                names.TryAdd(emitter.Texture, false);
            if (node.Mesh is not { Render: true } mesh) continue;
            MtrDef? material = MtrDef.Of(mesh);
            bool additive = node.ContentFlags != 0 && mesh.RenderHint.Equals("additive", StringComparison.OrdinalIgnoreCase);
            for (int slot = 0; slot < DrawRecipe.TexSlots; slot++)
            {
                string name = DrawRecipe.SlotName(slot, material, mesh);
                if (name.Length == 0) continue;
                names[name] = (slot == 0 && !additive) || names.GetValueOrDefault(name);
            }
        }
        // FrameSnapshot also acquires this global texture outside the model slots.
        names.TryAdd("solid_noise", false);
        return LoadNames(resources, names, TexKind.Auto);
    }

    private static int LoadNames(IResourceSource resources, Dictionary<string, bool> names, TexKind kind)
    {
        if (!ReferenceEquals(resources, SessionSource))
            throw new InvalidOperationException("Texture request from a different catalog.");
        foreach (var (name, cuts) in names)
        {
            if (InstalledNames.ContainsKey(name)) continue;
            TexId id = Acquire(name, kind, cuts: cuts, priority: false);
            InstalledNames.Add(name, id);
            _verifyInstalled = true;
        }
        return InstalledNames.Count;
    }

    private static readonly Dictionary<TexId, TexKind> _checkKind = new();

    // Run on the owning thread before acquiring a swapchain image. A pending
    // attempt returns to the normal game loop without claiming a present.
    // Drain once per attempt, then file receipts before checking residency.
    // Work already decoded between frames can draw immediately.
    internal static bool TexturesReady()
    {
        int pending = InFlight;
        long before = _uploads;
        Drain();
        Tick();
        if (pending != 0 || before != _uploads) _verifyInstalled = true;
        int remaining = InFlight;
        if (remaining != 0 || FastInFlight != 0)
        {
            ++_loadingTicks;
            // The game can be minimized for an arbitrary time between calls.
            if (remaining != pending || before != _uploads) _noProgressTicks = 0;
            else if (++_noProgressTicks > 1800)
                throw new TimeoutException($"CX texture queue stalled with {remaining} jobs.");
            return false;
        }
        _noProgressTicks = 0;
        if (!_verifyInstalled) return true;
        foreach (var (name, id) in InstalledNames)
        {
            if (!TryResident(id, out uint image, out ulong handle) || handle == 0 || !VkTextures.Resident(image))
                throw new InvalidOperationException($"Alloy texture {name} did not reach Vulkan.");
            if (_checkKind.TryGetValue(id, out var expected) && KindOf(id) != expected)
                throw new InvalidDataException($"Unexpected texture kind for {name}.");
        }
        _checkKind.Clear();
        _verifyInstalled = false;
        return true;
    }

    internal static object StreamingStats => new
    {
        inFlight = InFlight, receipts = FastInFlight, loadingTicks = _loadingTicks,
        uploads = _uploads - _initialUploads, failed = _failed - _initialFailed
    };
    private static long _initialUploads, _initialFailed;

    internal static void ReleaseInstalled()
    {
        foreach (TexId id in InstalledNames.Values) Release(id);
        InstalledNames.Clear();
        PreloadedModels.Clear();
        _checkKind.Clear();
        _verifyInstalled = false;
        _noProgressTicks = 0;
        _loadingTicks = 0;
        _initialUploads = _uploads;
        _initialFailed = _failed;
        SessionSource = null;
    }

    // Called only by CX Offer. Read the winning encoded asset while the
    // session owns its catalog. The job takes no callback onto cx-tex.
    private static TexKind ReadCatalogTexture(Job job, bool isRaw)
    {
        var resources = SessionSource ?? throw new InvalidOperationException("No active texture catalog.");
        string name = job.Resref;
        TexKind kind = job.Kind;
        // The catalog ranks storage before format. Never probe a lower layer
        // when an unsupported or unreadable resource wins.
        ushort type = kind == TexKind.Plt ? PltResType : resources.RasterType(name);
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
