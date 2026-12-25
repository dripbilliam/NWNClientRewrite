using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Graphics;
using System.Runtime.InteropServices;
using System.Text;

namespace NWNAnalog.AlloyHost;

// The isolated extension binds only check_catalog. All four native inputs and
// the session lifetime below are the same ones used by the main client.
public static unsafe partial class LiveClient
{
    private static string _fileError = "";
    private static SessionCatalog? _testFiles;

    [UnmanagedCallersOnly]
    public static int CheckTextureSession(delegate* unmanaged<byte*, int, byte**, int> read,
        delegate* unmanaged<byte*, int, int> kind,
        delegate* unmanaged<byte*, int, nint, delegate* unmanaged<nint, byte*, int, byte*, void>, long> locate,
        delegate* unmanaged<byte*, int, TextureFile*, byte*, int, int> file)
    {
        try
        {
            Environment.SetEnvironmentVariable("CX_MANAGED", typeof(LiveClient).Assembly.Location);
            using var source = new SessionCatalog(read, kind, locate, file);
            _testFiles = source;
            Upgrade.StartupCheck.Main(["--session-textures"]);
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
        finally { _testFiles = null; }
    }

    [UnmanagedCallersOnly]
    public static int TextureSessionError(byte* destination, int capacity)
    {
        int size = Encoding.UTF8.GetByteCount(_fileError);
        if (capacity > size && destination != null)
            Encoding.UTF8.GetBytes(_fileError, new Span<byte>(destination, capacity));
        return size;
    }

    internal static void ExerciseTextureSession(ExtenderLog log)
    {
        var source = _testFiles ?? throw new InvalidOperationException("Expected a live session");
        var device = VkTextures.Device(log) ?? throw new InvalidDataException(VkTextures.Absent(log));
        TexRegistry.SessionSource = source;
        try
        {
            if (!ReferenceEquals(TexRegistry.TextureFiles, source) || TexRegistry.ResourceStandIn != null)
                throw new InvalidDataException("The production texture source did not bind");
            if (TexLoad.CatalogRaster(source, "locmissing") != 0 || !source.FileLocation("locmissing", 2033).IsNull)
                throw new InvalidDataException("Missing file resolved");
            foreach (var (name, kind) in new[] { ("locfile", TexLoadRead.KindBif),
                ("locarchive", TexLoadRead.KindErf), ("loc_alias", TexLoadRead.KindLoose) })
            {
                if (TexLoad.CatalogRaster(source, name) != 2033 || source.FileLocation(name, 2033).Kind != kind)
                    throw new InvalidDataException($"Unexpected file for {name}");
                var id = TexRegistry.Acquire(name, TexKind.Plain, priority: false);
                try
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
                    if (!TexRegistry.TryResident(id, out uint texture, out var handle) || handle == 0 ||
                        !VkTextures.Resident(texture) || !device.DescOf(VkTextures.Image((int)texture), out var desc) ||
                        desc.W == 0 || desc.H == 0 || TexRegistry.SourceChanged(id, name, TexKind.Plain))
                        throw new InvalidDataException($"Missing or changed image {name}");
                    TexRegistry.CheckCatalogAccess();
                    Console.WriteLine($"CX live catalog upload {name}, kind={kind} {desc.W}x{desc.H} {desc.Fmt} mips={desc.Mips}");
                }
                finally { TexRegistry.Release(id); }
            }
            if (source.RasterReads != 0) throw new InvalidDataException("Unexpected host raster reads");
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
        if (TexRegistry.TextureFiles != null || TexRegistry.InFlight != 0 || device.Faults != 0)
            throw new InvalidDataException("Texture session release failed");
        Console.WriteLine("CX native catalog release verified.");
    }
}
