using System.Runtime.InteropServices;
using System.Security.Cryptography;
using CX.Alloy;

namespace NWNAnalog.AlloyHost;

// Keep the upstream codec and its world-loader ownership check separate. A codec pass alone cannot admit an image.
internal static unsafe class RasterOwnershipCheck
{
    internal static string Run(string? specularPath, bool loader)
    {
        var refused = new List<string>();
        // Two palette entries starting at index 5. The file stores BGR(A).
        byte[] indexed = Tga(1, 3, 8, [1, 2, 3, 4, 5, 6, 6, 5, 6], paletteBits: 24);
        Expect("indexed", indexed, new(3, 1, 3), [6, 5, 4, 3, 2, 1, 6, 5, 4]);
        byte[] mappedRun = Tga(9, 3, 8, [1, 2, 3, 0, 4, 5, 6, 123, 0x81, 6, 0, 5], paletteBits: 32);
        Expect("indexed RLE", mappedRun, new(3, 1, 4), [6, 5, 4, 123, 6, 5, 4, 123, 3, 2, 1, 0]);
        byte[] grayRun = Tga(11, 4, 8, [0x81, 7, 1, 8, 9]);
        Expect("grayscale RLE", grayRun, new(4, 1, 1), [7, 7, 8, 9]);
        Expect("true color", Tga(2, 2, 32, [1, 2, 3, 99, 4, 5, 6, 255]),
            new(2, 1, 4), [3, 2, 1, 99, 6, 5, 4, 255]);

        Refuse("truncated palette", indexed.AsSpan(0, 18 + 5));
        indexed[^1] = 7;
        Refuse("index past palette", indexed);
        Refuse("incomplete indexed RLE packet", mappedRun.AsSpan()[..^1]);
        Refuse("incomplete grayscale RLE packet", grayRun.AsSpan()[..^1]);

        Refuse("unsupported 16-bit grayscale RLE", Tga(11, 1, 16, [0x80, 1, 2]));
        string result = (loader ? "CX PrepareTga" : "CX ParseTga / DecodeTga") + " passed types 1, 9, 11, 2 and refused 5 invalid or unsupported inputs";
        if (specularPath is null) return Finish();

        // Golden RGB digest from the file's 256 BGR entries in stored scanline order.
        const string source = "CA362509EB275A0A7B9E1492842161AD082EBAAF34F84C9815AC7B9BFC075B2F";
        const string rgb = "DE22D77C480F3A084D1E0DE64D74D7BBF332CC9C10920477823D2AB665657FD8";
        byte[] raw = File.ReadAllBytes(specularPath);
        CheckDigest("wspsc_031_s input", raw, source);
        Expect("wspsc_031_s", raw, new(512, 512, 3), default, rgb);
        result += $", wspsc_031_s 512x512 RGB SHA256={rgb}";
        return Finish();

        string Finish()
        {
            if (refused.Count != 0)
                throw new InvalidDataException("Unmodified CX PrepareTga refused " + string.Join(" | ", refused));
            return result;
        }

        void Expect(string name, ReadOnlySpan<byte> file, RasterReader.Raster expected,
                    ReadOnlySpan<byte> pixels, string? digest = null)
        {
            if (!loader)
            {
                if (RasterReader.ParseTga(file, out var parsed, out var error) != RasterReader.Verdict.Pixels)
                    throw new InvalidDataException($"{name} failed the CX parser ({error})");
                var decoded = new byte[parsed.Bytes];
                RasterReader.DecodeTga(file, parsed, decoded);
                Compare(name, expected, new(parsed.W, parsed.H, parsed.Px), pixels, decoded, digest);
                return;
            }
            byte* data = RasterReader.PrepareTga(file, out var shape, out var why);
            if (data == null)
            {
                refused.Add($"{name} ({why})");
                return;
            }
            try { Compare(name, expected, shape, pixels, new ReadOnlySpan<byte>(data, shape.Bytes), digest); }
            finally { NativeMemory.Free(data); }
        }
    }

    private static byte[] Tga(byte type, byte width, byte depth, ReadOnlySpan<byte> body, byte paletteBits = 0)
    {
        byte[] file = new byte[18 + body.Length];
        file[2] = type;
        if (paletteBits != 0)
        {
            file[1] = 1;
            file[3] = 5;
            file[5] = 2;
            file[7] = paletteBits;
        }
        file[12] = width;
        file[14] = 1;
        file[16] = depth;
        if (depth == 32) file[17] = 8;
        body.CopyTo(file.AsSpan(18));
        return file;
    }

    private static void Compare(string name, RasterReader.Raster expected, RasterReader.Raster shape,
                                ReadOnlySpan<byte> pixels, ReadOnlySpan<byte> decoded, string? digest)
    {
        if (shape != expected) throw new InvalidDataException($"{name} expected {expected}, got {shape}");
        if (digest != null) CheckDigest(name, decoded, digest);
        else if (!decoded.SequenceEqual(pixels))
            throw new InvalidDataException($"{name} expected {Convert.ToHexString(pixels)}, got {Convert.ToHexString(decoded)}");
    }

    private static void Refuse(string name, ReadOnlySpan<byte> file)
    {
        if (RasterReader.ParseTga(file, out _, out _) == RasterReader.Verdict.Pixels)
            throw new InvalidDataException($"CX parser accepted {name}");
        byte* data = RasterReader.PrepareTga(file, out var shape, out var why);
        if (data != null)
        {
            NativeMemory.Free(data);
            throw new InvalidDataException($"CX PrepareTga accepted {name}");
        }
        if (shape != default || string.IsNullOrWhiteSpace(why))
            throw new InvalidDataException($"CX PrepareTga did not cleanly refuse {name}");
    }

    private static void CheckDigest(string name, ReadOnlySpan<byte> bytes, string expected)
    {
        string actual = Convert.ToHexString(SHA256.HashData(bytes));
        if (actual != expected) throw new InvalidDataException($"{name} expected SHA256={expected}, got {actual}");
    }
}
