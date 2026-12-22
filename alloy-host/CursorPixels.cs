using System.Runtime.InteropServices;
using CX.Alloy;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    // Hardware cursors can precede the device and area. CX returns RGBA in
    // file order. The system cursor publisher owns the single row reversal.
    [UnmanagedCallersOnly]
    public static int CursorPixels(byte* bytes, int length, byte* rgba, int capacity, int* width, int* height)
    {
        try
        {
            if (bytes == null || length < 18 || rgba == null || width == null || height == null || width == height)
                throw new ArgumentException("Missing cursor TGA or output buffers.");
            var file = new ReadOnlySpan<byte>(bytes, length);
            if (RasterReader.ParseTga(file, out var image, out var why) != RasterReader.Verdict.Pixels)
                throw new InvalidDataException($"CX refused cursor TGA: {why}");
            if (file[16] != 32 || image.Px != 4 || image.W is < 1 or > 256 || image.H is < 1 or > 256)
                throw new InvalidDataException("Cursor requires a 32-bit TGA up to 256 by 256 pixels.");
            if (capacity < image.Bytes)
                throw new ArgumentException("Cursor RGBA output buffer is too small.");
            var pixels = new Span<byte>(rgba, image.Bytes);
            if (file.Overlaps(pixels))
                throw new ArgumentException("Cursor TGA and RGBA buffers overlap.");
            RasterReader.DecodeTga(file, image, pixels);
            *width = image.W;
            *height = image.H;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}
