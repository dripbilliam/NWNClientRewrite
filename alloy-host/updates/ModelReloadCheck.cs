using System.Numerics;
using System.Text;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Alloy.Seam;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

// Re-read installed bytes through CX's regular reload service. The static jar
// and its mobile counterpart share one definition, but only the latter has
// a disabled subtree for the native part-override matcher to restore.
internal static unsafe class ModelReloadCheck
{
    internal static void Run(SessionCatalog source, DbId scene, nint world, DbId placed,
        delegate* unmanaged<nint, nint, nint, nint> create, GroundClickCheck ground)
    {
        int tile = TileBuild.At(scene, TileBuild.CellPos(0, 0, 0));
        if (tile < 0 || !TileBuild.IsStatic(placed)) throw new InvalidDataException("No static reload owners.");
        DbId root = SceneDb.TileObj[tile];
        var terrain = SceneDb.TileModel[tile] ?? throw new InvalidDataException("Missing tile definition.");
        var jar = SceneDb.ObjModel[placed.Index] ?? throw new InvalidDataException("Missing static definition.");
        var pos = SceneDb.TilePos[tile];
        var origin = SceneDb.ObjPos[placed.Index];
        float fade = SceneDb.TileFade[tile], reveal = SceneDb.TileReveal[tile];
        long releases = ModelCache.OverReleases;
        nint shell;
        fixed (byte* key = "plc_x0_jar\0"u8) shell = create((nint)key, 0, 0);
        DbId mobile = Facade.ObjectId(shell);
        if (!SceneDb.Objects.Valid(mobile)) throw new InvalidDataException("No mobile jar.");
        try
        {
            ObjectSlots.JoinScene(mobile, shell, scene, world);
            LiveArea.PoseRoot(mobile, new(4, 4, 0), Quaternion.Identity);
            if (SceneDb.ObjModel[mobile.Index] != jar || TileBuild.IsStatic(mobile))
                throw new InvalidDataException("Mobile and static jars did not share the installed model.");
            var name = jar.Nodes.Select(n => n.Name).First(n =>
            {
                int p = ObjectSlots.PartByName(mobile, n);
                return !string.IsNullOrEmpty(n) && p >= 0 && SceneDb.PartEnabled[p] &&
                    SceneDb.PartMeshDef[p] != null && PartGate.SubtreeHasGeometry(p);
            });
            fixed (byte* node = Encoding.ASCII.GetBytes(name + "\0"))
            {
                var enable = (delegate* unmanaged<nint, nint, int, byte>)LiveArea.GobSlot(shell, 47);
                if (enable(shell, (nint)node, 0) == 0 || SceneDb.PartEnabled[ObjectSlots.PartByName(mobile, name)])
                    throw new InvalidDataException("CX refused the named subtree input.");
            }

            if (ModelHotReload.Reload(["locbad", "locmissing"]) != 0 || ModelCache.FindModel("locbad") != null ||
                SceneDb.TileModel[tile] != terrain || SceneDb.ObjModel[placed.Index] != jar ||
                SceneDb.ObjModel[mobile.Index] != jar || !ModelCache.Holds(jar) || !ModelCache.Holds(terrain))
                throw new InvalidDataException("Rejected reload disturbed an installed owner.");

            int reads = source.ModelReads;
            int swaps = ModelHotReload.Reload([terrain.Name, jar.Name]);
            var nextTile = ModelCache.FindModel(terrain.Name);
            var nextJar = ModelCache.FindModel(jar.Name);
            if (swaps < 3 || source.ModelReads < reads + 2 || nextTile == null || nextJar == null ||
                nextTile == terrain || nextJar == jar || nextTile.ContentHash != terrain.ContentHash ||
                nextJar.ContentHash != jar.ContentHash || ModelCache.Holds(terrain) || ModelCache.Holds(jar) ||
                ModelCache.RefsOf(nextTile) < 1 || ModelCache.RefsOf(nextJar) < 2)
                throw new InvalidDataException($"Unexpected replacement ownership: swaps={swaps} reads={source.ModelReads - reads} " +
                    $"oldTile={ModelCache.RefsOf(terrain)} oldJar={ModelCache.RefsOf(jar)}.");
            if (TileBuild.At(scene, pos) != tile || SceneDb.TileObj[tile] != root || SceneDb.TileModel[tile] != nextTile ||
                !SceneDb.Objects.Valid(root) || SceneDb.ObjModel[root.Index] != nextTile ||
                SceneDb.TileFade[tile] != fade || SceneDb.TileReveal[tile] != reveal ||
                !SceneDb.Objects.Valid(placed) || SceneDb.ObjModel[placed.Index] != nextJar ||
                !TileBuild.IsStatic(placed) || SceneDb.ObjPos[placed.Index] != origin ||
                !SceneDb.Objects.Valid(mobile) || Facade.ObjectId(shell) != mobile || SceneDb.ObjModel[mobile.Index] != nextJar)
                throw new InvalidDataException("Reload lost an installed placement or shell.");
            int replacement = ObjectSlots.PartByName(mobile, name);
            if (replacement < 0 || SceneDb.PartEnabled[replacement] || !PartGate.SubtreeHasGeometry(replacement))
                throw new InvalidDataException($"CX did not restore the disabled {name} subtree.");
            ground.Reloaded();
            Console.WriteLine($"CX model reload swaps={swaps} tile={nextTile.Name} static={nextJar.Name} mobile={name} " +
                "gate=disabled old=unheld rejected=quiet ground=retained");
        }
        catch (Exception error)
        {
            Console.Error.WriteLine($"CX installed model reload failed: {error}");
            throw;
        }
        finally { ObjectSlots.DestroyRecord(mobile); }
        if (SceneDb.Objects.Valid(mobile) || !SceneDb.Objects.Valid(placed) ||
            ModelCache.RefsOf(SceneDb.ObjModel[placed.Index]!) < 1 || ModelCache.OverReleases != releases)
            throw new InvalidDataException("Mobile teardown disturbed the static placement.");
    }
}
