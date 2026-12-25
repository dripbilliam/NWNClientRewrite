using System.Numerics;
using CX.Alloy.Db;
using CX.Rhi;
using CX.Alloy;
using CX.Framework;
using CX.Graphics.Rhi;

namespace NWNAnalog.Upgrade;

internal static class ResidencyCheck
{
    // Inspect actual occupancy around a real texture eviction and a variable-size mesh upload.
    internal static void Run(ExtenderLog log, int pieces)
    {
        var dev = VkBackend.TryCreate(log, capMib: 3072) ?? throw new InvalidOperationException("No device");
        var meshes = new List<int>();
        var textures = new List<uint>();
        BufferId marker = default;
        int Dropped() => textures.Count(id => !VkTextures.Resident(id));
        void Show(string label)
        {
            dev.LargestHeap(out long size, out long blocks, out long held);
            var id = MeshArena.VkVbo(MeshArena.Fmt.Static);
            Console.WriteLine($"{label} cap={size} reserved={blocks} held={held} free={size - held} unused={blocks - held} count={textures.Count} evicted={Dropped()} vbo={id.Value} sys={dev.InSystemRam(id)}");
        }
        void Add(int vertices)
        {
            var key = (ulong)(100000 + meshes.Count);
            var index = MeshArena.AcquireRaw(key, MeshArena.Fmt.Static, vertices, new float[vertices * 12],
                new ushort[] { 0, 1, 2 }, 3, null, 0, null, 0, Vector3.Zero, Vector3.One);
            if (index <= 0) throw new InvalidOperationException($"Acquire failed {index}");
            meshes.Add(index);
        }
        try
        {
            VkTextures.DeviceForCheck(dev);
            marker = dev.CreateBuffer(new BufferDesc(64, BufferUse.CopyDst | BufferUse.CopySrc, MemoryKind.Device, "readback"));
            if (marker.IsNull) throw new InvalidOperationException("Readback allocation refused");
            if (!MeshArena.ResetForCheck()) throw new InvalidOperationException("Live arena");
            Add(1000);
            MeshArena.VkPumpForCheck(dev);
            Show("initial");
            var sample = new SamplerDesc(Filter.Linear, Filter.Linear, MipMode.None, Wrap.Clamp);
            while (Dropped() == 0 && textures.Count < 205)
            {
                uint gl = VkTextures.NewName();
                textures.Add(gl);
                var image = VkTextures.Create(dev, gl, Format.Rgba8, 2048, 2048, 1, false, sample, "pressure probe");
                if (image.IsNull || dev.InSystemRam(image)) throw new InvalidOperationException("No local texture");
                if (Dropped() > 0) Show("first eviction");
            }
            int before = Dropped();
            if (before == 0) throw new InvalidOperationException("No pressure");
            Show("before");
            dev.LargestHeap(out long cap, out _, out long held);
            var old = MeshArena.VkVbo(MeshArena.Fmt.Static);
            for (int n = 0; n < pieces; n++) Add(60000);
            MeshArena.VkPumpForCheck(dev);
            Show($"after {pieces}");
            var grown = MeshArena.VkVbo(MeshArena.Fmt.Static);
            if (grown.IsNull || grown.Value == old.Value || dev.InSystemRam(grown))
                throw new InvalidOperationException("Expected a new device-local buffer");
            int additional = Dropped() - before;
            Console.WriteLine($"New evictions {additional}");
            // Even the vertex data alone exceeds all free bytes. CX must make room on a single heap.
            if (dev.DeviceLocalHeapSizes().Length == 1 && pieces * 60_000L * 48 > cap - held && additional == 0)
                throw new InvalidOperationException("No eviction under actual heap pressure");
        }
        finally
        {
            foreach (var mesh in meshes) MeshArena.Release(mesh);
            MeshArena.FrameEdgeForCheck();
            foreach (var id in textures) VkTextures.Forget(id);
            VkTextures.DeviceForCheck(null);
            MeshArena.VkForgetForCheck();
            MeshArena.ResetForCheck();
            if (!marker.IsNull) dev.Destroy(marker);
            dev.Dispose();
        }
    }
}
