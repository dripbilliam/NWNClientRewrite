using System.Security.Cryptography;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Graphics.Rhi;
using CX.MdlCheck;
using CX.Rhi;

namespace NWNAnalog.AlloyHost;

// Isolated command-line check. The KEY supplies the seven palettes loaded at
// startup. Only the named input file can satisfy the specular texture request.
internal static class RasterGpuProbe
{
    private const string Name = "wspsc_031_s", Grey = "probe_tga11", Truncated = "probe_badmap";
    private const string Digest = "CA362509EB275A0A7B9E1492842161AD082EBAAF34F84C9815AC7B9BFC075B2F";
    private const int Size = 512, Levels = 10, IndexOffset = 18 + 256 * 3;

#if NWNANALOG_STANDALONE
    // This probe's mounted raster catalog has no world, player or GUI.
    internal static bool Owns(IResourceSource source) => source is Source;
#endif

    private sealed class Source(byte[] input, KeyBif key) : IResourceSource
    {
        private readonly int _owner = Environment.CurrentManagedThreadId;
        internal int Reads { get; private set; }

        public int StorageKind(string name, ushort type)
        {
            if (Environment.CurrentManagedThreadId != _owner)
                throw new InvalidOperationException("Raster probe catalog read from a worker.");
            if (type != 3) return 0;
            if (name is Name or Grey or Truncated) return TexLoadRead.KindLoose;
            return PltPalettes.Default.Contains(name, StringComparer.OrdinalIgnoreCase) ? TexLoadRead.KindBif : 0;
        }

        public byte[]? Read(string name, ushort type)
        {
            if (StorageKind(name, type) == 0) return null;
            if (name is not (Name or Grey or Truncated)) return key.Read(name, type);
            Reads++;
            return name switch
            {
                Name => input,
                Truncated => input[..(IndexOffset + 1)], // complete palette, only one index
                // Type 11, 4x4 R8. Runs of five cross rows around a raw packet of six.
                Grey => [0, 0, 11, 0, 0, 0, 0, 0, 0, 0, 0, 0, 4, 0, 4, 0, 8, 0,
                         0x84, 8, 5, 24, 40, 56, 72, 88, 104, 0x84, 120],
                _ => throw new InvalidOperationException()
            };
        }
    }

    internal static string Check(string path, string keyPath)
    {
        byte[] input = File.ReadAllBytes(path);
        string hash = Convert.ToHexString(SHA256.HashData(input));
        if (hash != Digest)
            throw new InvalidDataException($"Wrong {Name}.tga fixture, SHA-256 {hash}.");
        if (TexRegistry.SessionSource != null || AlloyDevice.VulkanMade != null)
            throw new InvalidOperationException("The raster GPU check requires a fresh host.");

        using var key = new KeyBif(keyPath);
        var source = new Source(input, key);
        string? rejection = null;
        var log = new ExtenderLog { Tap = message =>
        {
            Console.Error.WriteLine(message);
            if (message.Contains(Truncated) && message.Contains("colour map")) rejection = message;
        } };
        try
        {
            var vk = AlloyRenderer.StartHost(log);
            TexRegistry.SessionSource = source;
            (TexId Id, uint Name) indexed, grey;
            TexId bad;
            try
            {
                InstalledPalettes.Load();
#if NWNANALOG_STANDALONE
                if (GameGate.InModule) throw new InvalidOperationException("Raster check requires a catalog without a world.");
#else
                GameGate.InModule = true;
#endif
                indexed = CheckImage(vk, source, Name, Format.Rgba8, Size, Levels, input.AsSpan(IndexOffset, Size * Size));
                // Explicit R8 values for the 4x4, 2x2 and 1x1 levels, all exact integer means.
                grey = CheckImage(vk, source, Grey, Format.R8, 4, 3,
                    [8, 8, 8, 8, 8, 24, 40, 56, 72, 88, 104, 120, 120, 120, 120, 120, 12, 28, 100, 116, 64]);
                bad = CheckRejection(source);
                if (rejection == null) throw new InvalidOperationException("Missing CX colour map failure diagnostic.");
            }
            finally { TexRegistry.EndPreview(); }

            if (TexRegistry.Valid(indexed.Id) || TexRegistry.Valid(grey.Id) || TexRegistry.Valid(bad) ||
                VkTextures.Has(indexed.Name) || VkTextures.Has(grey.Name) || TexRegistry.InFlight != 0 ||
                TexRegistry.FastInFlight != 0 || TexRegistry.CountOwners().References != 0)
                throw new InvalidOperationException("CX retained a raster slot, image or job after retirement.");
            if (vk.Faults != 0 || vk.Presents != 0 || AlloyGate.Failed)
                throw new InvalidOperationException($"Unexpected Vulkan faults {vk.Faults}, presents {vk.Presents}, gate {AlloyGate.CapabilityReason}.");
            return $"Alloy Vulkan {Name}.tga SHA-256 {hash} | {Size}x{Size} RGBA8 exact | {Levels} levels verified through 1x1 | type 11 R8 exact across 3 levels | truncated indexed TGA refused | retired";
        }
        finally { AlloyRenderer.CloseDevice(); }
    }

    private static void WaitForTextures()
    {
        while (!TexRegistry.TexturesReady()) Thread.Sleep(1);
    }

    private static (TexId Id, uint Name) CheckImage(VkBackend vk, Source source, string resref, Format format,
                                                    int size, int levels, ReadOnlySpan<byte> expected)
    {
        int reads = source.Reads;
        var id = TexRegistry.Acquire(resref, TexKind.Plain);
        uint name;
        try
        {
            WaitForTextures();
            if (source.Reads != reads + 1 || TexRegistry.CountOwners() != (1, 0, 1) ||
                !TexRegistry.TryResident(id, out name, out ulong handle) || handle == 0 ||
                !VkTextures.Resident(name) || VkTextures.IndexOfHandle(handle) == 0)
                throw new InvalidOperationException($"Expected one resident CX image for {resref}.");
            var image = VkTextures.Image((int)name);
            if (!vk.DescOf(image, out var desc) || desc.Fmt != format ||
                desc.W != size || desc.H != size || desc.Mips != levels || desc.Layers != 1)
                throw new InvalidDataException($"Unexpected Vulkan image for {resref}.");
            byte[] pixels = Readback(vk, image, desc);
            if (format == Format.Rgba8) Verify(pixels, expected);
            else if (!expected.SequenceEqual(pixels))
                throw new InvalidDataException($"Wrong grayscale RLE pixels or mip levels for {resref}.");
        }
        finally { TexRegistry.Release(id); }
        if (TexRegistry.StateOf(id) != TexState.Idle || TexRegistry.Handle(id) != 0)
            throw new InvalidOperationException($"CX retained the released raster handle for {resref}.");
        return (id, name);
    }

    private static TexId CheckRejection(Source source)
    {
        long generation = VkTextures.Generation, bytes = TexRegistry.HeldBytes;
        int reads = source.Reads;
        var id = TexRegistry.Acquire(Truncated, TexKind.Plain);
        try
        {
            WaitForTextures();
            if (source.Reads != reads + 1 || !TexRegistry.Final(id) || TexRegistry.StateOf(id) != TexState.Failed ||
                TexRegistry.Handle(id) != 0 || TexRegistry.TryDrawable(id, out _, out _) ||
                TexRegistry.HeldBytes != bytes || VkTextures.Generation != generation)
                throw new InvalidOperationException("A rejected raster reached the GPU or retained pixels.");
        }
        finally { TexRegistry.Release(id); }
        if (TexRegistry.CountOwners().References != 0 || TexRegistry.InFlight != 0 || TexRegistry.FastInFlight != 0)
            throw new InvalidOperationException("CX retained a failed raster request.");
        return id;
    }

    private static byte[] Readback(VkBackend vk, ImageId image, ImageDesc desc)
    {
        int bytes = 0;
        for (int level = 0; level < desc.Mips; level++)
            bytes += checked((int)VkBackend.LevelBytes(desc, level));
        var read = vk.CreateBuffer(new BufferDesc(bytes, BufferUse.CopyDst, MemoryKind.Readback, desc.Label));
        if (read.IsNull) throw new InvalidOperationException("Cannot allocate raster readback.");
        try
        {
            using var cmd = new CommandList("read CX raster mips");
            int offset = 0;
            for (int level = 0; level < desc.Mips; level++)
            {
                int side = desc.W >> level;
                cmd.CopyImageToBuffer(new CopyToBufferCmd(image, new ImageRegion(level, 0, 0, 0), side, side, read, offset));
                offset += checked((int)VkBackend.LevelBytes(desc, level));
            }
            var pixels = new byte[bytes];
            if (!vk.Submit(cmd) || !vk.WaitSubmitted() || !vk.ReadMapped(read, 0, pixels))
                throw new InvalidOperationException("Vulkan raster readback failed.");
            return pixels;
        }
        finally { vk.Destroy(read); }
    }

    // The pinned type 1 file has an identity grayscale palette. The stored
    // index is the expected value of each RGB channel, in original row order.
    private static void Verify(ReadOnlySpan<byte> pixels, ReadOnlySpan<byte> indices)
    {
        ReadOnlySpan<byte> previous = default;
        for (int level = 0; level < Levels; level++)
        {
            int side = Size >> level;
            var current = pixels[..(side * side * 4)];
            for (int i = 0; i < side * side; i++)
            {
                int p = i * 4;
                byte grey = current[p];
                if (current[p + 1] != grey || current[p + 2] != grey || current[p + 3] != 255)
                    throw new InvalidDataException($"Unexpected RGB or alpha at mip {level}, pixel {i}.");
                if (level == 0)
                {
                    if (grey != indices[i])
                        throw new InvalidDataException($"Wrong {Name} pixel {i}, expected {indices[i]}, got {grey}.");
                    continue;
                }
                // CX uses Vulkan linear blits. Allow one 8-bit unit for
                // device-specific rounding across the two filter axes.
                int row = side * 2 * 4, a = (i / side) * 2 * row + (i % side) * 8;
                int sum = previous[a] + previous[a + 4] + previous[a + row] + previous[a + row + 4];
                if (Math.Abs(grey * 4 - sum) > 4)
                    throw new InvalidDataException($"Wrong {Name} mip {level}, pixel {i}, expected {sum / 4f}, got {grey}.");
            }
            previous = current;
            pixels = pixels[current.Length..];
        }
    }
}
