using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Framework;
using CX.Services.Chat.Core;
using CX.Services.CombatText;
using CX.Services.Nameplate;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    // Exercise the same native callbacks without starting a window or a GPU.
    [UnmanagedCallersOnly]
    public static int CheckCatalogWithFiles(delegate* unmanaged<byte*, int, byte**, int> read,
                                   delegate* unmanaged<byte*, int, int> kind,
                                   delegate* unmanaged<byte*, int, nint, delegate* unmanaged<nint, byte*, int, byte*, void>, long> locate,
                                   delegate* unmanaged<byte*, int, TextureFile*, byte*, int, int> file)
    {
        try
        {
            if (_resources != null || _area != null || _vk != null)
                throw new InvalidOperationException("The catalog check requires an idle headless client.");
            // The same library root as StartWindow. MeshArena's CPU allocations
            // use the staged VMA library even when there is no Vulkan device.
            Environment.SetEnvironmentVariable("CX_MANAGED", typeof(LiveClient).Assembly.Location);
            using var source = new SessionCatalog(read, kind, locate, file);
            byte[]? model = source.ReadFixture("auditmdl", 2002);
            if (model == null || !model.AsSpan().SequenceEqual(new byte[] { 0, 1, 127, 128, 255 }))
                throw new InvalidDataException("Wrong catalog model or alias.");
            foreach (ushort type in new ushort[] { 2002, 2016 })
            {
                try { source.Read("auditmdl", type); }
                catch (InvalidOperationException) { continue; }
                throw new InvalidOperationException("The synchronous model path is still reachable.");
            }
            // Exercise production CX material and shader resolution against a
            // fresh catalog, including repeated misses on bitmap-only assets.
            TexRegistry.SessionSource = source;
            try
            {
                if (TexLoad.CatalogRaster(source, "auditrgb") != 3 ||
                    TexLoad.CatalogRaster(source, "audittie") != 2033 ||
                    source.StorageKind("auditrgb", 3) != 2 || source.StorageKind("auditrgb", 2033) != 3 ||
                    source.Read("auditrgb", 3) is not byte[] image ||
                    !image.AsSpan().SequenceEqual(new byte[] { 255, 3, 0 }))
                    throw new InvalidDataException("Wrong winning catalog raster.");
                if (source.ReadFixture("auditnone", 2002) != null || TexLoad.CatalogRaster(source, "auditnone") != 0)
                    throw new InvalidDataException("Unexpected data for a missing resource.");
                CheckTextureFiles(source);
                var log = new ExtenderLog();
                ModelCache.Attach(log);
                MeshArena.Attach(log);
                TileBuild.Attach(log);
                TexRegistry.Attach(log);
                PltColors.Attach(log);
                InstalledPalettes.Load();
                AttachMaterialFeed(log);
                var material = MtrDef.ResolveImmediate("auditmat");
                TexRegistry.CheckCatalogAccess();
#if NWNANALOG_STANDALONE
                bool shaderSource = ReferenceEquals(TexRegistry.TextureFiles, source) &&
                    ShaderResource.FreshLooseOverride == null && VanillaShader.Winner.Content == null;
#else
                bool shaderSource = ShaderResource.FreshLooseOverride?.Target == source;
#endif
                if (!ShaderResource.ChainUp || !shaderSource ||
                    ShaderResource.Override("cx_no_such_1", log) != null ||
                    MdlParser.MaterialHint!("auditmat") != 2 || material?.Textures[0] != "auditrgb" || material.ShaderVs != "auditvs" ||
                    material.ShaderFs != "auditfs" ||
                    MtrFeed.ShaderText("auditvs") != "// vertex" || MtrFeed.ShaderText("auditfs") != "// fragment" ||
                    VanillaShader.ChainText("auditvs") != "// vertex" || VanillaShader.ChainText("auditfs") != "// fragment")
                    throw new InvalidDataException("CX did not resolve the authored material and shader sources.");
                for (int i = 0; i < 100; ++i)
                {
                    MtrFeed.WarmOne("auditnone");
                    MtrFeed.WarmOne("auditmat");
                    if (MtrDef.Resolve("auditnone") != null || MtrDef.Resolve("auditmat") != material)
                        throw new InvalidDataException("CX material answers changed without an override.");
                }
                if (source.MaterialRequests != 2)
                    throw new InvalidDataException($"Expected two material reads, got {source.MaterialRequests}.");
                if (source.HasFixture("pmh0", 2002))
                {
                    var installed = MtrDef.ResolveImmediate("oldf_head");
                    TexRegistry.CheckCatalogAccess();
                    if (installed?.ShaderVs != "vslit_sm" || installed.ShaderFs != "fslit_sm" ||
                        !installed.Parameters.Exists(p => p.Name == "Roughness" && p.Values is [0.65f]) ||
                        MtrDef.ResolveImmediate("oldf_head") != installed || source.MaterialRequests != 3)
                        throw new InvalidDataException("CX failed to resolve and cache the installed oldf_head material.");
                }
                CheckCombatTextLifetime();
                TexRegistry.CheckCatalogTextures();
                source.InstallModels();
                RegisterObjectFactory(FrameRegistry.Global, new ExtenderLog());
                if (Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_RECORDING_NOTICE") == "1")
                {
                    RecordingNotice.Check(log);
                    if (source.HasFixture("pmh0", 2002)) LiveArea.CheckLoadingNotice(source);
                }
                CatalogModelProbe.Check(source);
                if (source.HasFixture("pmh0", 2002)) ModelChurnProbe.Check(source);
                TileReferenceCheck.Check(source);
                ObjectReferenceCheck.Check(source);
                AuthoredLodCheck.Check(source);
                if (source.HasFixture("pmh0", 2002))
                {
                    TileLightProbe.Check(source);
                    if (!MeshSimplify.SelfCheck(log)) throw new InvalidOperationException("CX mesh simplification check failed.");
                    TileSeamProbe.Check(source);
                }
                TileReplacementProbe.Check(source);
                if (AlloyGate.Failed) throw new InvalidOperationException(AlloyGate.CapabilityReason);
            }
            finally
            {
                try
                {
                    try
                    {
                        DbFeed.ModuleEdge(null);
                        TextureRetirement.Complete();
                    }
                    finally { TexRegistry.SessionSource = null; }
                    if (ShaderResource.FreshLooseOverride != null || ShaderResource.ChainUp ||
                        MtrFeed.ShaderText("auditvs") != null || MtrFeed.ShaderText("auditfs") != null ||
                        MtrDef.Answered?.Invoke("auditmat") == true || MtrDef.Answered?.Invoke("oldf_head") == true)
                        throw new InvalidOperationException("CX retained retired material or shader data.");
                }
                finally
                {
                    if (ReferenceEquals(ModelCache.Source, source)) ModelCache.SetSource(null);
                }
            }
            source.Dispose();
            try { source.Read("auditmdl", 2002); }
            catch (ObjectDisposedException) { return 0; }
            throw new InvalidOperationException("A retired catalog remained readable.");
        }
        catch (Exception error) { return Fail(error); }
    }

    // Exercise the real CX ring and live slots without a scene, actors or a window.
    private static void CheckCombatTextLifetime()
    {
        var table = new FloatyTable();
        var first = new PlateIdentity(0xffffffff, NameplateNative.TypeCreature, 0x80000001, 11, 21);
        var disclosed = first with { KnownLifetime = 22 };
        var replacement = first with { NativeLifetime = 12, KnownLifetime = 23 };
        var other = first with { Id = 0x80000005 };
        var damage = ColorRunParser.Parse("3");
        var banner = ColorRunParser.Parse("*hit*");
        void Note(PlateIdentity who, FloatyKind kind = FloatyKind.Damage)
        {
            if (!table.Note(who.Id, kind, kind == FloatyKind.Damage ? damage : banner, 1f, 1f, 1f, who))
                throw new InvalidOperationException("CX rejected a combat text lifetime probe entry.");
        }
        int Withdraw(PlateIdentity who) => table.WithdrawStandalone(who.Id, who.NativeLifetime, who.KnownLifetime);
        int Advance(long now) => table.Advance(now, 6, 1000f, 1500f);

        // Leave the 128-entry ring two slots from the end. The withdrawals
        // below must compact across the wrap without reordering survivors.
        for (int i = 0; i < 126; ++i)
        {
            Note(other);
            if (Advance(i) != 1 || Withdraw(other) != 1)
                throw new InvalidOperationException("CX retained a withdrawn combat text slot.");
        }
        Note(first);
        Note(disclosed);
        Note(first, FloatyKind.Banner);
        Note(other, FloatyKind.Banner);
        if (table.PendingCount != 4 || table.StandaloneIds().Length != 2 ||
            Withdraw(first) != 2 || Withdraw(first) != 0 || table.PendingCount != 2 ||
            Advance(126) != 2 || table.Live[0].Identity != disclosed || table.Live[1].Identity != other ||
            table.Live[0].Kind != FloatyKind.Damage || table.Live[1].Kind != FloatyKind.Banner)
            throw new InvalidOperationException("CX lost or reordered pending combat text at disclosure replacement.");

        // The same object number can identify a new actor before the old
        // withdrawal arrives. The replacement has its own stack and clock.
        Note(replacement);
        if (Advance(127) != 3 || table.Live[2].Identity != replacement || table.Live[2].Stack != 0)
            throw new InvalidOperationException("CX combat text crossed native lifetimes.");
        long sequence = table.Live[2].Seq;
        Note(disclosed, FloatyKind.Banner);
        Note(replacement);
        if (Withdraw(disclosed with { NativeLifetime = replacement.NativeLifetime }) != 0 ||
            Withdraw(disclosed) != 2 || Withdraw(disclosed) != 0 || table.LiveCount != 2 ||
            table.PendingCount != 1 || table.Live[0].Identity != other || table.Live[1].Seq != sequence ||
            Advance(128) != 3 || table.Live[2].Identity != replacement || table.Live[2].Stack != 1 ||
            table.PendingCount != 0 || table.Expired != 0 || table.Overflow != 0)
            throw new InvalidOperationException("CX withdrew the wrong live or pending combat text.");
        if (Advance(1127) != 2 || table.Expired != 1 || Advance(1128) != 1 || table.Expired != 2 ||
            table.Live[0].Identity != other || table.StandaloneIds() is not [0x80000005])
            throw new InvalidOperationException("CX confused combat text expiry with withdrawal.");

        Note(replacement);
        table.Clear();
        if (table.PendingCount != 0 || table.LiveCount != 0 || table.StandaloneIds().Length != 0 ||
            Advance(1129) != 0 || table.Expired != 2)
            throw new InvalidOperationException("CX retained combat text after area release.");
    }
}
