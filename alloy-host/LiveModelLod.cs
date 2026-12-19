using System.Runtime.InteropServices;
using System.Text;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    // Gameplay can need the level-zero skeleton or collision geometry before
    // a world exists. Borrow the requested catalog's bytes for this call only.
    [UnmanagedCallersOnly]
    public static int PrimaryModel(byte* requested, byte* bytes, int length, byte* result, int capacity)
    {
        try
        {
            if (length < 0 || (length != 0 && bytes == null))
                throw new InvalidDataException("Invalid LOD resource.");
            string? text = length == 0 ? null : Encoding.ASCII.GetString(bytes, length);
            var name = LiveArea.PrimaryModel(Text(requested), text, out _, out _, out _, out _);
            if (name.Contains('\0') || Encoding.UTF8.GetByteCount(name) >= capacity)
                throw new InvalidDataException("Invalid primary model name.");
            Write(result, capacity, name);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    // The engine and the early gameplay lookup both use CX's original parser.
    // Keep its token order, optional fields and default distances.
    internal static string PrimaryModel(string name, string? text,
        out float near, out string mid, out float far, out string low)
    {
        ObjectFns.ParseLod(DbAnim.LodEnabled ? text : null, out string high, out near, out mid, out far, out low);
        if (!float.IsFinite(near) || !float.IsFinite(far))
            throw new InvalidDataException($"Nonfinite LOD distance in {name}.lod.");
        return high.Length == 0 ? name : high;
    }

    private static void AcquireObjectModels(int o, string name)
    {
        string? text = DbAnim.LodEnabled ? TexRegistry.ReadResourceText(name, ObjectFns.LodResType) : null;
        string first = PrimaryModel(name, text, out float near, out var mid, out float far, out var low);
        ModelDef? root = null, alt1 = null, alt2 = null;
        try
        {
            root = AcquireModel(first);
            if (mid.Length != 0) alt1 = AcquireModel(mid);
            if (low.Length != 0) alt2 = AcquireModel(low);
        }
        catch
        {
            if (alt1 != null) ModelCache.Release(alt1);
            if (root != null) ModelCache.Release(root);
            throw;
        }
        // Publish only complete records. ObjectSlots.DestroyRecord releases
        // one handle per named level, even if several use the same model.
        SceneDb.ObjModel[o] = root;
        SceneDb.ObjSeamModelName[o] = first;
        SceneDb.ObjSeamLodModel1[o] = alt1;
        SceneDb.ObjSeamLodModel2[o] = alt2;
        SceneDb.ObjSeamLodDist1[o] = near;
        SceneDb.ObjSeamLodDist2[o] = far;
    }
}
