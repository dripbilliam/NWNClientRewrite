using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    // Exercise the same native callbacks without starting a window or a GPU.
    [UnmanagedCallersOnly]
    public static int CheckCatalog(delegate* unmanaged<byte*, int, byte**, int> read,
                                   delegate* unmanaged<byte*, int> raster)
    {
        try
        {
            if (_resources != null || _area != null || _vk != null)
                throw new InvalidOperationException("The catalog check requires an idle headless client.");
            using var source = new SessionCatalog(read, raster);
            byte[]? model = source.Read("auditmdl", 2002);
            if (model == null || !model.AsSpan().SequenceEqual(new byte[] { 0, 1, 127, 128, 255 }))
                throw new InvalidDataException("Wrong catalog model or alias.");
            if (source.RasterType("auditrgb") != 3 ||
                source.Read("auditrgb", 3) is not byte[] image ||
                !image.AsSpan().SequenceEqual(new byte[] { 255, 3, 0 }))
                throw new InvalidDataException("Wrong winning catalog raster.");
            if (source.Read("auditnone", 2002) != null || source.RasterType("auditnone") != 0)
                throw new InvalidDataException("Unexpected data for a missing resource.");
            // Exercise production CX material and shader resolution against a
            // fresh catalog, including repeated misses on bitmap-only assets.
            TexRegistry.SessionSource = source;
            try
            {
                var log = new ExtenderLog();
                TexRegistry.Attach(log);
                PltColors.Attach(log);
                MtrFeed.Attach(log);
                MtrFeed.WarmOne("auditmat");
                var material = MtrDef.Resolve("auditmat");
                if (material?.Textures[0] != "auditrgb" || material.ShaderVs != "auditvs" ||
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
                TexRegistry.CheckCatalogTextures();
            }
            finally
            {
                TexRegistry.SessionSource = null;
                MtrFeed.ModuleEdge();
                MtrDef.Forget();
            }
            source.Dispose();
            try { source.Read("auditmdl", 2002); }
            catch (ObjectDisposedException) { return 0; }
            throw new InvalidOperationException("A retired catalog remained readable.");
        }
        catch (Exception error) { return Fail(error); }
    }
}
