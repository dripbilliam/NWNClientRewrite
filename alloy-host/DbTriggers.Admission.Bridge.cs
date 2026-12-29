#if NWNANALOG_STANDALONE
using System.Numerics;
using CX.Framework;

namespace CX.Alloy.Db;

internal static unsafe partial class DbTriggers
{
    private static Entry? StandaloneEntry(DbId scene, uint id)
    {
        if (_hooks.Create != null || id == 0 || scene.IsNull || scene != DbScene.World()) return null;
        for (int i = 0; i < Count; ++i)
        {
            Entry entry = At(i);
            if (entry.Scene == scene && entry.Payload == id) return entry;
        }
        return null;
    }

    internal static bool AddStandalone(DbId scene, uint id, ReadOnlySpan<Vector3> outline, ReadOnlySpan<int> indices)
    {
        if (_hooks.Create != null || scene.IsNull || scene != DbScene.World() || id == 0 ||
            StandaloneEntry(scene, id) != null || outline.Length < 3 || indices.Length < 3 ||
            RustHost.P17DbTriggerTriVertCount(indices.Length) != indices.Length) return false;
        foreach (int i in indices)
            if ((uint)i >= (uint)outline.Length) return false;

        // Rust keys a prism by address. Keep its actual outline stable for the
        // lifetime of the CX entry, independent of the borrowed network buffers.
        var points = GC.AllocateArray<Vector3>(outline.Length, pinned: true);
        outline.CopyTo(points);
        fixed (Vector3* p = points)
        {
            var entry = new Entry
            {
                Ptr = (nint)p, Scene = scene, Payload = id, Outline = points, Tris = new Vector3[indices.Length]
            };
            return Publish(entry, points, indices);
        }
    }

    internal static bool RemoveStandalone(DbId scene, uint id)
    {
        if (StandaloneEntry(scene, id) is not { } entry) return false;
        Remove(entry.Ptr);
        return true;
    }
}
#endif
