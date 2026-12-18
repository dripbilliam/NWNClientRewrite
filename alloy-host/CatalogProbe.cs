using System.Runtime.InteropServices;
using CX.Alloy.Db;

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
            if (_resources != null || _area != null)
                throw new InvalidOperationException("An area already owns the resource catalog.");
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
            source.Dispose();
            try { source.Read("auditmdl", 2002); }
            catch (ObjectDisposedException) { return 0; }
            throw new InvalidOperationException("A retired catalog remained readable.");
        }
        catch (Exception error) { return Fail(error); }
    }
}
