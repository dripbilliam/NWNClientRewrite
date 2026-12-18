using System.Text;
using CX.Alloy.Mdl;
using CX.MdlCheck;
using static CX.Alloy.TexLoadRead;

namespace CX.Alloy.Db;

internal static unsafe partial class TexRegistry
{
    // One installed KEY, synchronously on the Vulkan thread, before the first
    // recipe fold. Keep the preload references until the scene has its own.
    private static readonly List<TexId> InstalledRefs = new();
    private static readonly Dictionary<string, TexId> InstalledNames = new(StringComparer.OrdinalIgnoreCase);
    private static readonly HashSet<ModelDef> PreloadedModels = new();
    internal static int InstalledCount => InstalledRefs.Count;
    internal static int InstalledPlts => InstalledRefs.Count(id => KindOf(id) == TexKind.Plt);

    internal static TexId LoadGrass(KeyBif resources, string name)
    {
        LoadNames(resources, new(StringComparer.OrdinalIgnoreCase) { [name] = true }, TexKind.Plain);
        return InstalledNames[name];
    }

    internal static string LoadGlow(KeyBif resources)
    {
        const string name = "fxpa_dot02";
        LoadNames(resources, new(StringComparer.OrdinalIgnoreCase) { [name] = false }, TexKind.Auto);
        return name;
    }

    internal static int LoadPreview(NWNAnalog.AlloyHost.InstalledScene scene)
    {
        InstalledPalettes.Load(scene.Resources);
        int count = LoadInstalled(scene.Resources, scene.Model);
        _log?.Info(PltPalettes.Note());
        if (InstalledPlts == 0) return count;
        // Fixed dye indices are for the standalone preview only.
        InstalledPalettes.Apply(scene.ObjectId, [5, 11, 44, 46, 55, 56, 90, 91, 110, 111], false);
        foreach (TexId id in InstalledRefs)
        {
            if (KindOf(id) != TexKind.Plt) continue;
            if (PltLayersOf(id) == 0) throw new InvalidDataException("Alloy did not decode any PLT layers.");
            _log?.Info($"Installed PLT {id.Index} has layer mask 0x{PltLayersOf(id):x}.");
        }
        return count;
    }

    internal static void LoadActorTextures(KeyBif resources, ModelDef model, string bitmap, bool isPlt, string envmap)
    {
        // The environment name is an object property in Alloy. It never consumes
        // a texture slot. Resolve the game's chosen diffuse override first.
        if (bitmap.Length != 0)
        {
            if (!InstalledNames.ContainsKey(bitmap))
                LoadNames(resources, new(StringComparer.OrdinalIgnoreCase) { [bitmap] = true }, isPlt ? TexKind.Plt : TexKind.Auto);
            if (isPlt && KindOf(InstalledNames[bitmap]) != TexKind.Plt)
                throw new InvalidOperationException($"Expected the original PLT for {bitmap}.");
        }
        LoadInstalled(resources, model);
    }

    internal static int LoadInstalled(KeyBif resources, ModelDef model)
    {
        if (!PreloadedModels.Add(model)) return InstalledRefs.Count;
        if (AlloyDevice.VulkanMade == null || VkTextures.Device(_log) == null)
            throw new InvalidOperationException(VkTextures.Absent(_log));
        if (InFlight != 0)
            throw new InvalidOperationException("Installed textures require a fresh, idle scene.");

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

    private static int LoadNames(KeyBif resources, Dictionary<string, bool> names, TexKind kind)
    {
        try
        {
            var pending = new List<(string Name, TexId Id)>();
            foreach (var (name, cuts) in names)
            {
                if (InstalledNames.ContainsKey(name)) continue;
                TexId id = Alloc(name, kind, 0, out bool offer);
                if (id.IsNull) throw new InvalidOperationException($"Cannot allocate Alloy texture {name}.");
                InstalledRefs.Add(id);
                InstalledNames.Add(name, id);
                if (offer) UploadInstalled(resources, name.ToLowerInvariant(), id, cuts, kind);
                pending.Add((name, id));
            }
            // Alloc can reuse an idle image whose old bindless handle retired
            // on area exit. Alloy remints those handles at its Vulkan drain.
            if (pending.Count > 0) Drain();
            foreach (var (name, id) in pending)
            {
                if (!TryResident(id, out uint image, out ulong handle) || handle == 0 || !VkTextures.Resident(image))
                    throw new InvalidOperationException($"Alloy texture {name} did not reach Vulkan.");
                _log?.Info($"Installed texture {name} resident as image {image}.");
            }
            return InstalledRefs.Count;
        }
        catch { ReleaseInstalled(); throw; }
    }

    internal static void ReleaseInstalled()
    {
        foreach (TexId id in InstalledRefs) Release(id);
        InstalledRefs.Clear();
        InstalledNames.Clear();
        PreloadedModels.Clear();
    }

    private static void UploadInstalled(KeyBif resources, string name, TexId id, bool cuts, TexKind kind)
    {
        int i = id.Index;
        string? txi = resources.Read(name, TextFontLoad.ResTxi) is byte[] text ? Encoding.ASCII.GetString(text) : null;
        var job = new Job
        {
            Slot = i, Gen = id.Gen, Resref = name, Kind = TexKind.Plain, Cuts = cuts,
            EnvMap = TxiNamesEnvMap(txi), BumpyShiny = TxiNamesBumpyShiny(txi)
        };
        TxiSampler(i, txi);
        TxiMaterial(i, txi, job);
        job.Clamp = _clamp[i];
        job.Nearest = _nearest[i];
        job.Mip = _mipmap[i];

        // Inside a single KEY the compressed texture wins unless the TXI
        // needs a raster grid. KeyBif already read the complete payload.
        ushort type = TxiIsProcedural(job.Arturo, job.GridX, job.GridY) ? TgaResType : DdsResType;
        byte[]? raw = kind == TexKind.Plt ? null : resources.Read(name, type);
        if (raw == null && kind != TexKind.Plt)
        {
            type = type == TgaResType ? DdsResType : TgaResType;
            raw = resources.Read(name, type);
        }
        if (raw == null)
        {
            type = PltResType;
            raw = resources.Read(name, type)
                ?? throw new FileNotFoundException($"No installed DDS, TGA or PLT for {name}.");
            if (!PltPalettes.Ready) throw new InvalidOperationException($"No installed palette for {name}.plt.");
            job.Kind = TexKind.Plt;
        }
        // Decode needs the resource type, never a second filesystem read.
        job.Loc = new TexLocation(KindBif, 0, name, 0, raw.Length, raw.Length, false, type);
        lock (_lock)
        {
            _cuts[i] = cuts;
            _kind[i] = job.Kind;
            job.Revision = cxrs_tex_slot_revision(_tbl, i);
            cxrs_tex_set_pend(_tbl, i, PendFlight);
        }
        try
        {
            Decode(job, raw);
            Finish(job);
            Landed arrival;
            lock (_gate)
            {
                if (!_landed.TryPeek(out arrival) || arrival.Id != id || arrival.Revision != job.Revision)
                    throw new InvalidOperationException($"Missing Alloy upload receipt for {name}.");
                _landed.Dequeue();
            }
            FileArrival(arrival);
            if (arrival.Why != null) throw new InvalidDataException($"Alloy refused {name}. {arrival.Why}");
        }
        finally { Recycle(job); }
    }
}
