#if NWNANALOG_STANDALONE
using CX.Alloy.Db;
using CX.Engine;
using CX.Framework;

namespace CX.Alloy;

internal static unsafe partial class GrassField
{
    // A standalone world supplies the native material array and option fields for
    // the active scene. The atlas references last through all bakes in that scene.
    private sealed class StandaloneGrass(DbId scene, int count)
    {
        internal readonly DbId Scene = scene;
        // EngineList is the native {items, count} header for the live material array.
        internal readonly byte[] Header = GC.AllocateArray<byte>(
            Math.Max(EngineLayout.ListItems + IntPtr.Size, EngineLayout.ListItemCount + sizeof(int)), pinned: true);
        internal readonly TexId[] Atlases = new TexId[count];
    }
    private static StandaloneGrass? _standalone;

    internal static void AttachStandalone(ExtenderLog log, DbId scene, CAurGrassInfo records, int count,
                                          byte* enabled, float* far, float* near)
    {
        if (_off || _standalone != null || !_binBucket.IsNull || !_grassInfo.IsNull || _grassEnabled != null ||
            !SceneDb.Scenes.Valid(scene) || !SceneDb.SceneIsWorld[scene.Index] || TexRegistry.CatalogReader == null ||
            records.IsNull || count is <= 0 or > MaxGrassMaterials || enabled == null || far == null || near == null)
            throw new InvalidOperationException("Invalid standalone grass world, catalog or material array.");
        var world = new StandaloneGrass(scene, count);
        try
        {
            for (int m = 0; m < count; m++)
            {
                CAurGrassInfo info = records[m];
                if (info.InUse == 0) continue;
                var field = System.Runtime.InteropServices.MemoryMarshal.CreateReadOnlySpan(ref info.Name, 32);
                int length = field.IndexOf((byte)0);
                if (length <= 0) throw new ArgumentException($"Invalid grass atlas name at material {m}.");
                string name = System.Text.Encoding.ASCII.GetString(field[..length]);
                TexId id = world.Atlases[m] = TexRegistry.Acquire(name, TexKind.Plain, cuts: true);
                if (!TexRegistry.Valid(id))
                    throw new InvalidOperationException($"Could not acquire grass atlas {name}.");
            }
        }
        catch
        {
            ReleaseAtlases(world);
            throw;
        }
        fixed (byte* header = world.Header)
        {
            var materials = new EngineList((nint)header);
            materials.Items = records.Ptr;
            materials.Count = count;
            _grassInfo = materials;
        }
        _log = log;
        _grassEnabled = enabled;
        _farDist = far;
        _nearRadius = near;
        _standalone = world;
    }

    // The pass collects the database scene set by DrawOwned, without game bins.
    private static bool StandaloneWorldInPass
        => _standalone is { } world && world.Scene == AlloyRenderer.DbPassScene &&
           SceneDb.Scenes.Valid(world.Scene);

    // Resolve again each frame. A preview can be replaced before the next draw.
    private static int StandaloneAtlas(int material)
    {
        TexId id = _standalone!.Atlases[material];
        return TexRegistry.TryResident(id, out uint name, out _) ? (int)name : 0;
    }

    internal static void CheckStandaloneAtlases(DbId scene)
    {
        if (_standalone is not { } world || world.Scene != scene || !SceneDb.Scenes.Valid(scene))
            throw new InvalidOperationException("Wrong standalone grass scene.");
        foreach (TexId id in world.Atlases)
            if (!id.IsNull && (!TexRegistry.Valid(id) || TexRegistry.Final(id)))
                throw new InvalidOperationException($"Unavailable grass atlas {TexRegistry.ResrefOf(id)}.");
    }

    private static void ReleaseAtlases(StandaloneGrass world)
    {
        foreach (TexId id in world.Atlases)
            if (!id.IsNull) TexRegistry.Release(id);
    }

    internal static void DetachStandalone(DbId scene)
    {
        if (_standalone is not { } world) return; // admission may have failed before the grid was complete
        if (scene != world.Scene) throw new InvalidOperationException("Wrong standalone grass scene retired.");
        _grassInfo = default;
        _standalone = null;
        _grassEnabled = null;
        _farDist = _nearRadius = null;
        // A completed submit can deliver its callback during a later area's uploads.
        GrassReadState read = _gr;
        _gr = new GrassReadState { Gen = unchecked(read.Gen + 1) };
        read.Cl?.Dispose();
        if (!read.Buf.IsNull) read.Dev!.Destroy(read.Buf);
        // Scene destruction runs GrassField.Forget via CX's pass registry.
        _prepGen = -1;
        _seen = 0;
        VkDrew(default, false);
        Array.Clear(_vkg.Live);
        Array.Clear(_vkg.Tids);
        _vkg.PushWasN = -1;
        ReleaseAtlases(world);
        _log = null;
    }
}
#endif
