using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Graphics;
using System.Runtime.InteropServices;
using System.Text;

namespace NWNAnalog.AlloyHost;

// The isolated extension binds the catalog and the stateless CX area turn. The native inputs and
// the session lifetime below are the same ones used by the main client.
public static unsafe partial class LiveClient
{
    private static string _fileError = "";

    private static int Fail(Exception error)
    {
        _fileError = error.ToString();
        return 1;
    }
    internal static string[]? InstalledWeatherModels;
    internal static Action<int>? InstalledThunder;

    internal static Func<UiSoundBinding>? InstalledUiAudio;

    [UnmanagedCallersOnly]
    public static int UiAudio(int generation, ulong owner,
        delegate* unmanaged<ulong, int, byte*, int, short*, int, int, int> play)
    {
        try
        {
            if (generation != 1 || InstalledUiAudio != null || owner == 0 || play == null)
                throw new InvalidDataException("Duplicate or stale fixture UI audio output.");
            InstalledUiAudio = () =>
            {
                var binding = new UiSoundBinding(generation, owner, play);
                try
                {
                    if (RustHost.cxrs_ui_sound_output(owner, generation + 1, null, null) != 0 ||
                        Task.Run(() => RustHost.cxrs_ui_sound_output(owner, generation, null, null)).GetAwaiter().GetResult() != 0)
                        throw new InvalidDataException("Wrong generation or thread retired a CX UI audio device.");
                    return binding;
                }
                catch { binding.Dispose(); throw; }
            };
            return 0;
        }
        catch (Exception error) { _fileError = error.ToString(); return 1; }
    }

    [UnmanagedCallersOnly]
    public static int StormAudio(int generation, ulong owner, delegate* unmanaged<ulong, int, int, int> play)
    {
        try
        {
            if (generation != 1 || InstalledThunder != null)
                throw new InvalidDataException("Duplicate or stale fixture thunder output.");
            InstalledThunder = AreaLightInputs.BindThunder(generation, owner, play);
            return 0;
        }
        catch (Exception error) { _fileError = error.ToString(); return 1; }
    }

    [UnmanagedCallersOnly]
    public static int WeatherModels(int generation, byte** cells, int count)
    {
        try
        {
            if (generation != 1 || InstalledWeatherModels != null)
                throw new InvalidDataException("Duplicate or stale fixture weather input.");
            InstalledWeatherModels = AreaLightInputs.ReadWeatherModels(cells, count);
            return 0;
        }
        catch (Exception error) { _fileError = error.ToString(); return 1; }
    }

    private static SessionCatalog? _testFiles, _nextFiles;

    [UnmanagedCallersOnly]
    public static int CheckTextureSessionWithCatalogNames(delegate* unmanaged<byte*, int, byte**, int> read,
        delegate* unmanaged<byte*, int, int> kind,
        delegate* unmanaged<byte*, int, nint, delegate* unmanaged<nint, byte*, int, byte*, void>, long> locate,
        delegate* unmanaged<byte*, int, TextureFile*, byte*, int, int> file,
        delegate* unmanaged<int, nint, delegate* unmanaged<nint, byte*, int, int>, int> enumerate,
        long menuOwner, delegate* unmanaged<long, int, nint,
            delegate* unmanaged<nint, int, byte*, byte*, byte*, int, byte*, long, int, int, int, int, int, int, int>, int> slots,
        delegate* unmanaged<long, int*, int, int> store,
        delegate* unmanaged<long, uint, byte*, long, int, int, int, int, int, int, int> self,
        nint events, delegate* unmanaged<nint, byte*, uint, uint, int, int, uint, byte*, byte*, int, uint, int, double, double, double, uint, int, long, int, void> emit)
    {
        try
        {
            Upgrade.MenuActionCheck.Source = new MenuActionSource(menuOwner, slots);
            Upgrade.MenuActionCheck.Store = () => new CX.Services.Radial.MenuTradeInput(menuOwner, store);
            Environment.SetEnvironmentVariable("CX_MANAGED", typeof(LiveClient).Assembly.Location);
            if (Environment.GetEnvironmentVariable("NWNANALOG_MENU_CHECK") == "1")
            {
                Upgrade.StartupCheck.CheckMenus(() =>
                {
                    var names = Upgrade.MenuPinCheck.Run(Upgrade.MenuActionCheck.Source, self, store);
                    for (int owner = 1; owner <= 2; ++owner)
                    {
                        using var files = new SessionCatalog(read, kind, locate, file, enumerate);
                        CX.Services.Radial.RadialService.CheckTradeFrames(files, names, owner);
                    }
                    if (TexRegistry.SessionSource != null || AlloyDevice.VulkanMade != null)
                        throw new InvalidDataException("Menu-only checks retained a catalog or started Vulkan.");
                }, (log, hooks) =>
                {
                    using var files = new SessionCatalog(read, kind, locate, file, enumerate);
                    TexRegistry.SessionSource = files;
                    try
                    {
                        Upgrade.InventoryLifecycleCheck.Run(log, hooks, queue =>
                        {
                            if (queue.WriteNext(events, emit) != 0 || queue.Count != 0)
                                throw new InvalidDataException("Inventory command did not reach the extension.");
                        });
                    }
                    finally { TexRegistry.SessionSource = null; }
                });
                return 0;
            }
            using var source = new SessionCatalog(read, kind, locate, file, enumerate);
            using var next = new SessionCatalog(read, kind, locate, file, enumerate);
            _testFiles = source;
            _nextFiles = next;
            Upgrade.InventoryFrameCheck.Publish = queue =>
            {
                if (queue.WriteNext(events, emit) != 0 || queue.Count != 0)
                    throw new InvalidDataException("Shortcut did not reach the extension.");
            };
            try { Upgrade.StartupCheck.Main(["--session-textures"]); }
            finally { Upgrade.InventoryFrameCheck.Publish = null; }
            source.Dispose();
            try { source.FileLocation("locfile", 2033); }
            catch (ObjectDisposedException) { return 0; }
            throw new InvalidOperationException("Disposed session provided file locations.");
        }
        catch (Exception error)
        {
            _fileError = error.ToString();
            Console.Error.WriteLine(_fileError);
            return 1;
        }
        finally { Upgrade.MenuActionCheck.Source = null; Upgrade.MenuActionCheck.Store = null; ClearLightInputs(); _testFiles = _nextFiles = null; InstalledWeatherModels = null; InstalledThunder = null; InstalledUiAudio = null; }
    }

    [UnmanagedCallersOnly]
    public static int TextureSessionError(byte* destination, int capacity)
    {
        int size = Encoding.UTF8.GetByteCount(_fileError);
        if (capacity > size && destination != null)
            Encoding.UTF8.GetBytes(_fileError, new Span<byte>(destination, capacity));
        return size;
    }

    private static void CheckPalettes(SessionCatalog source, CX.Graphics.Rhi.VkBackend device)
    {
        foreach (string palette in PltPalettes.Default)
            if (source.FileLocation(palette, 3).IsNull)
                throw new InvalidDataException($"Catalog did not supply {palette}");
        Console.WriteLine($"CX palette locations available: {PltPalettes.Slots}");
        InstalledPalettes.Load();
        var sent = PltPalettes.Sent.ToArray();
        int slotBytes = PltPalettes.RowBytes * PltPalettes.RowsPerSlot;
        for (int slot = 0; slot < PltPalettes.Slots; slot++)
            if (!sent.AsSpan(slot * slotBytes, slotBytes).ContainsAnyExcept((byte)0))
                throw new InvalidDataException($"Empty palette slot {slot}");

        if (source.FileLocation("locbad", 3).IsNull)
            throw new InvalidDataException("Corrupt palette fixture missing");
        var copy = new PltPalettes.VkCopy();
        try
        {
            PltPalettes.SendVk(device, ref copy, "CX session palette");
            var first = copy.Image;
            long sends = PltPalettes.Sends, loads = PltPalettes.Loads;
            if (first.IsNull || copy.Sends != sends || !device.DescOf(first, out var desc) ||
                desc.W != PltPalettes.Width || desc.H != PltPalettes.Height)
                throw new InvalidDataException("Incomplete palette upload");
            foreach (string name in new[] { "locmissing", "locbad" })
            {
                if (PltPalettes.SetPalette(0, name))
                    throw new InvalidDataException($"Unexpected palette {name}");
                TexRegistry.CheckCatalogAccess();
                PltPalettes.Create();
                if (loads != PltPalettes.Loads || sends != PltPalettes.Sends ||
                    !PltPalettes.Sent.SequenceEqual(sent))
                    throw new InvalidDataException("A failed palette read changed the published palette");
            }
            if (!PltPalettes.SetPalette(0, PltPalettes.Default[0]) ||
                PltPalettes.ReloadMatching([PltPalettes.Default[1]], all: false) != 1)
                throw new InvalidDataException("Palette recovery or reload failed");
            TexRegistry.CheckCatalogAccess();
            PltPalettes.Create();
            PltPalettes.SendVk(device, ref copy, "CX session palette");
            if (copy.Image != first || copy.Sends != sends + 1 || PltPalettes.Loads != loads + 2 ||
                !PltPalettes.Sent.SequenceEqual(sent))
                throw new InvalidDataException("Palette re-publication failed");
            Console.WriteLine($"CX palette upload verified: {PltPalettes.Note()}");
        }
        finally { if (!copy.Image.IsNull) device.Destroy(copy.Image); }
    }

    private static void WaitForCatalogUpload(TexId id)
    {
        long deadline = Environment.TickCount64 + 12000;
        while (!TexRegistry.Resident(id) && !TexRegistry.Final(id))
        {
            TexRegistry.Drain();
            TexRegistry.Tick();
            if (Environment.TickCount64 >= deadline) throw new TimeoutException(TexRegistry.Note());
            Thread.Sleep(1);
        }
        TexRegistry.CheckCatalogAccess();
    }

    private static TexId CheckPrivateIcon(SessionCatalog source, CX.Graphics.Rhi.VkBackend device, string visit, TexId previous)
    {
        const string key = "NWNANALOG_CHECK_PRIVATE_VISIT", name = "gd_sync_icon";
        string? prior = Environment.GetEnvironmentVariable(key);
        int reads = source.RasterReads, locations = source.RasterLocations;
        TexId id = default;
        uint texture = 0;
        ulong handle = 0;
        Environment.SetEnvironmentVariable(key, visit);
        try
        {
            TexRegistry.SessionSource = source;
            bool detached = false;
            try
            {
                // The job must open the winning store through its own location callback.
                id = TexRegistry.Acquire(name, TexKind.Plain, priority: false);
                WaitForCatalogUpload(id);
                if (id.IsNull || id == previous || (!previous.IsNull && id.Gen == previous.Gen) ||
                    source.RasterLocations <= locations || source.RasterReads != reads ||
                    !TexRegistry.TryResident(id, out texture, out handle) || handle == 0 ||
                    !VkTextures.Resident(texture) || !device.DescOf(VkTextures.Image((int)texture), out var desc) ||
                    desc.W != 16 || desc.H != 16 || !TexRegistry.TryMean(id, out var mean))
                    throw new InvalidDataException($"Private NWSync {visit} failed to upload a fresh {name}. {TexRegistry.Note()}");
                // The authored A and B TGAs have the same name and dimensions, with distinct solid colors.
                var expected = visit == "A" ? new System.Numerics.Vector3(240, 170, 20) : new System.Numerics.Vector3(40, 100, 220);
                if (System.Numerics.Vector3.Distance(mean * 255, expected) > 1 ||
                    TexLoad.CatalogRaster(source, name) != 3 || source.FileLocation(name, 3).Kind != TexLoadRead.KindNwSync ||
                    TexRegistry.SourceChanged(id, name, TexKind.Plain))
                    throw new InvalidDataException($"Private NWSync {visit} loaded the wrong {name} image. Mean={mean}");
                TexRegistry.CheckCatalogAccess();
                detached = TexRegistry.ModuleEdge().Detached == 1;
                if (!detached || !TexRegistry.TryResident(id, out var held, out var retained) ||
                    held != texture || retained != handle)
                    throw new InvalidDataException("CX lost the held private icon at module withdrawal.");
            }
            finally
            {
                if (!id.IsNull) TexRegistry.Release(id);
                if (!detached) TexRegistry.ModuleEdge();
                TextureRetirement.Complete();
            }
        }
        finally
        {
            try { TexRegistry.SessionSource = null; }
            finally { Environment.SetEnvironmentVariable(key, prior); }
        }
        if (TexRegistry.Valid(id) || VkTextures.Has(texture) || VkTextures.IndexOfHandle(handle) != 0 ||
            TexRegistry.TextureFiles != null || source.RasterReads != reads)
            throw new InvalidDataException("CX retained a withdrawn private icon or used a host raster read.");
        bool answered = NwSyncReader.TryRead("gd_sync_icon"u8, 3, out var bytes, out _, out var status);
        NativeMemory.Free(bytes);
        if (answered || status != NwSyncReader.ReadStatus.Closed)
            throw new InvalidDataException("CX retained the withdrawn private manifest.");
        Console.WriteLine($"CX private NWSync {visit} {name} TGA 16x16 id={id.Value} resident=true detached=true retired=true closed=true");
        return id;
    }

    internal static void ExerciseTextureSession(ExtenderLog log, HookService hooks)
    {
        var source = _testFiles ?? throw new InvalidOperationException("Expected a live session");
        var device = VkTextures.Device(log) ?? throw new InvalidDataException(VkTextures.Absent(log));
        var acquired = new List<TexId>();
        TexId noise;
        source.StoreLog = log;
        if (_nextFiles != null) _nextFiles.StoreLog = log;
        TexRegistry.SessionSource = source;
        try
        {
            if (!ReferenceEquals(TexRegistry.TextureFiles, source) || TexRegistry.ResourceStandIn != null)
                throw new InvalidDataException("The production texture source did not bind");
            if (TexLoad.CatalogRaster(source, "locmissing") != 0 || !source.FileLocation("locmissing", 2033).IsNull)
                throw new InvalidDataException("Missing file resolved");
            CheckPalettes(source, device);
            CheckFile("locfile", TexLoadRead.KindBif);
            CheckFile("locarchive", TexLoadRead.KindErf);
            CheckFile("loc_alias", TexLoadRead.KindLoose);
            CheckFile("locplt", TexLoadRead.KindBif, TexKind.Auto);
            CheckFile("locsync", TexLoadRead.KindBif, TexKind.Plt);
            if (source.RasterReads != 0 || source.PltReads != 0)
                throw new InvalidDataException("Unexpected host raster or PLT reads");
            string lanes = TexRegistry.Note();
            if (!lanes.Contains(", 1 sync, 1 urgent", StringComparison.Ordinal))
                throw new InvalidDataException($"Unexpected foreground jobs: {lanes}");
            Console.WriteLine("CX catalog lanes " + lanes);
            CheckCombatTextLifetime();
            Console.WriteLine("CX combat catalog ring=wrapped disclosure=separate withdrawal=exact expiry=isolated clear=empty");
            Upgrade.ModelSessionCheck.Run(source, log);
            Upgrade.WorldSessionCheck.Run(source, log, hooks);
            noise = Upgrade.NoiseSessionCheck.Current();

            void CheckFile(string name, byte kind, TexKind request = TexKind.Plain)
            {
                bool plt = request != TexKind.Plain;
                if (plt ? !TexRegistry.PltExists(name) || source.FileLocation(name, 6).Kind != kind
                        : TexLoad.CatalogRaster(source, name) != 2033 || source.FileLocation(name, 2033).Kind != kind)
                    throw new InvalidDataException($"Unexpected file for {name}");
                int before = plt ? source.PltLocations : source.RasterLocations;
                var id = TexRegistry.Acquire(name, request, priority: false);
                acquired.Add(id);
                try
                {
                    if (request == TexKind.Auto)
                    {
                        TexRegistry.PromoteUrgent(id);
                        TexRegistry.PromoteUrgent(id);
                    }
                    if (request == TexKind.Plt && !TexRegistry.EnsureResidentSync(id))
                        throw new InvalidDataException("Synchronous PLT load failed");
                    WaitForCatalogUpload(id);
                    if ((plt ? source.PltLocations : source.RasterLocations) <= before)
                        throw new InvalidDataException($"CX did not request a file location for {name}");
                    if (!TexRegistry.TryResident(id, out uint texture, out var handle) || handle == 0 ||
                        !VkTextures.Resident(texture) || !device.DescOf(VkTextures.Image((int)texture), out var desc) ||
                        desc.W == 0 || desc.H == 0 || TexRegistry.SourceChanged(id, name, request) ||
                        TexRegistry.KindOf(id) != (plt ? TexKind.Plt : TexKind.Plain))
                        throw new InvalidDataException($"Missing or changed image {name}");
                    TexRegistry.CheckCatalogAccess();
                    string result = plt ? "CX PLT upload" : "CX live catalog upload";
                    Console.WriteLine($"{result} {name}, kind={kind} {desc.W}x{desc.H} {desc.Fmt} mips={desc.Mips}");
                }
                finally { TexRegistry.Release(id); }
            }
        }
        finally
        {
            try
            {
                DbFeed.ModuleEdge(log);
                TexRegistry.Drain();
                TexRegistry.Tick();
            }
            finally { TexRegistry.SessionSource = null; }
        }
        if (TexRegistry.TextureFiles != null || TexRegistry.InFlight != 0 || device.Faults != 0 ||
            acquired.Any(TexRegistry.Valid) ||
            TexRegistry.LocatePalette(PltPalettes.Default[0], 3, out _, out string? why) || why == null)
            throw new InvalidDataException("Texture session release failed");
        Upgrade.TilesetEnvironmentCheck.Detached();
        Upgrade.NoiseSessionCheck.Reopen(noise, source, _nextFiles ?? throw new InvalidOperationException());
        TexRegistry.RequireRetiredTable();
        if (ShaderResource.ChainUp || ShaderResource.FreshLooseOverride != null ||
            VanillaShader.FromContent(Unseen.LookRef) || ShaderResource.Override(Unseen.LookRef, log) != null)
            throw new InvalidDataException("Shader reader retained after release.");
        int shadowSlot = RustHost.CasterSnapshot().FrameSeq;
        Upgrade.ModuleSessionCheck.Run(_nextFiles, log);
        if (RustHost.CasterSnapshot().FrameSeq != shadowSlot || CasterPass.CascadeCount != 0 || CasterPass.LastViews != 0)
            throw new InvalidDataException("The menu advanced or revived a world shadow pass.");
        TexRegistry.RequireRetiredTable();
        TexRegistry.SessionSource = _nextFiles;
        try { Upgrade.WorldSessionCheck.Run(_nextFiles, log, hooks, reentry: true); }
        finally { TexRegistry.SessionSource = null; }
        TextureRetirement.Complete();
        Console.WriteLine("CX shadow reentry and retirement verified.");
        if (!string.IsNullOrEmpty(Environment.GetEnvironmentVariable("NWNANALOG_CHECK_PRIVATE_NWSYNC")))
        {
            var first = CheckPrivateIcon(source, device, "A", default);
            CheckPrivateIcon(_nextFiles, device, "B", first);
        }
        if (TexRegistry.InFlight != 0 || TexRegistry.FastInFlight != 0 || device.Faults != 0)
            throw new InvalidDataException("Catalog reopen did not settle.");
        Console.WriteLine("CX native catalog release verified.");
    }
}
