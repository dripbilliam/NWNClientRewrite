using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    // Exercise the same native callbacks without starting a window or a GPU.
    [UnmanagedCallersOnly]
    public static int CheckCatalogWithCatalogNames(delegate* unmanaged<byte*, int, byte**, int> read,
                                   delegate* unmanaged<byte*, int, int> kind,
                                   delegate* unmanaged<byte*, int, nint, delegate* unmanaged<nint, byte*, int, byte*, void>, long> locate,
                                   delegate* unmanaged<byte*, int, TextureFile*, byte*, int, int> file,
                                   delegate* unmanaged<int, nint, delegate* unmanaged<nint, byte*, int, int>, int> names)
    {
        try
        {
            if (_resources != null || _area != null || _vk != null)
                throw new InvalidOperationException("The catalog check requires an idle headless client.");
            // The same library root as StartWindow. MeshArena's CPU allocations
            // use the staged VMA library even when there is no Vulkan device.
            Environment.SetEnvironmentVariable("CX_MANAGED", typeof(LiveClient).Assembly.Location);
            using var source = new SessionCatalog(read, kind, locate, file, names);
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
#if NWNANALOG_STANDALONE
                // The headless catalog call has no renderer startup to attach the native shader chain.
                RustHost.Attach(log);
                ShaderResource.Attach();
#endif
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
                int rastersBefore = source.RasterLocations, pltsBefore = source.PltLocations;
                TexRegistry.CheckCatalogTextures();
                if (source.RasterLocations <= rastersBefore || source.PltLocations <= pltsBefore)
                    throw new InvalidDataException("CX did not receive both raster and PLT locations.");
                source.InstallModels();
                CX.Alloy.Seam.ObjectFns.ResourcePresent = source.HasModel;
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
                    CX.Alloy.Seam.ObjectFns.ResourcePresent = ModelFeed.Present;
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
}
