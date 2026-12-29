using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;

namespace NWNAnalog.AlloyHost;

// The same placements, parser workers and cache as a live area. No view is
// published. Keep one tile outstanding to exercise retirement during admission.
internal static class CatalogModelProbe
{
    private const string Body = "auditbody";
    private const string Base = "auditbase";

    private static void Require(bool condition, string step)
    {
        if (!condition) throw new InvalidOperationException("Alloy catalog models failed at " + step);
    }

    private static void Reject(Action action, string step)
    {
        try { action(); }
        catch (InvalidDataException) { return; }
        throw new InvalidOperationException("Alloy accepted " + step);
    }

    private static void Piece(LiveArea area, uint id, string model, string anchor = "")
        => area.Piece(id, model, anchor, 1f, false, "", false, "", anchor.Length == 0 ? -1 : 0, anchor.Length != 0);

    private static void Owners(LiveArea area, ModelDef model, int expected)
    {
        var members = DbScene.Members(area.Scene);
        int placements = 0;
        for (int i = 0; i < members.Count; ++i)
        {
            var obj = members[i];
            if (SceneDb.Objects.Valid(obj) && ReferenceEquals(SceneDb.ObjModel[obj.Index], model))
                ++placements;
        }
        int refs = ModelCache.RefsOf(model);
        Require(placements == expected && refs == expected,
            $"{model.Name}: {placements} placements and {refs} references, expected {expected}");
    }

    // Use installed KEY/BIF data through the same catalog workers as the
    // live area. The portable test runs separately with no installation.
    private static void Installed(LiveArea area, SessionCatalog source, HashSet<ModelDef> seen)
    {
        int start = source.ModelReads;
        area.Place(20, "plc_x0_jar", 9);
        area.Pose(20, Vector3.UnitY, Quaternion.Identity, 1f);
        area.Place(21, "PLC_X0_JAR", 9);
        area.Pose(21, Vector3.UnitX, Quaternion.Identity, 1f);
        var jar = ModelCache.FindModel("plc_x0_jar") ?? throw new InvalidDataException("Missing installed jar.");
        seen.Add(jar);
        Owners(area, jar, 2);
        Require(jar.Nodes.Length == 14 && source.ModelReads == start + 1, "shared jar from installed archive");

#if NWNANALOG_STANDALONE
        ModelCompileCheck.Installed(source, jar);
#endif
        area.Light(20, true, Vector3.UnitZ, Vector3.One);
        var lamp = ModelCache.FindModel("fx_placeable01") ?? throw new InvalidDataException("Missing installed light.");
        seen.Add(lamp);
        int before = source.ModelReads;
        area.Light(20, true, Vector3.UnitY, Vector3.UnitX);
        Owners(area, lamp, 1);
        Require(source.ModelReads == before, "lamp update reuses model");
        try
        {
            area.Remove(20);
            throw new InvalidDataException("Removed a prop with a live lamp.");
        }
        catch (InvalidOperationException e) when (e.Message.Contains("Detach the light")) { }
        Owners(area, jar, 2);
        Owners(area, lamp, 1);
        area.Unlight(20);
        Require(ModelCache.Idle(lamp), "lamp retired");
        // A standalone light may deliberately share the server's object ID.
        area.Light(20, false, Vector3.UnitY, Vector3.One);
        area.Remove(20);
        Owners(area, lamp, 1);
        area.Unlight(20);
        Owners(area, jar, 1);
        area.Remove(21);
        Require(ModelCache.Idle(jar), "last installed prop retired");

        area.Actor(22);
        Piece(area, 22, "pmh0_head001");
        area.ActorPose(22, Vector3.One, 0, 1, 1);
        var head = ModelCache.FindModel("pmh0_head001") ?? throw new InvalidDataException("Missing installed head.");
        seen.Add(head);
        Require(head.Nodes.Length == 2 && ModelCache.RefsOf(head) == 1, "installed actor head");
        area.RemoveActor(22);
        Require(ModelCache.Idle(head), "installed actor retired");
    }

    internal static void Check(SessionCatalog source)
    {
        Require(ReferenceEquals(ModelCache.Source, source) && ReferenceEquals(TexRegistry.SessionSource, source) &&
                ModelCache.Resident == 0 && SceneDb.Objects.Live == 0 && SceneDb.Scenes.Live == 0, "fresh source");
        // Each good catalog aliases the same key to a different triangle.
        // Compare the original winning bytes with the CX worker's content identity.
        var bytes = source.ReadFixture(Body, 2002) ?? throw new InvalidDataException("Missing fixture MDL.");
        ulong hash = MdlParser.ContentHash(bytes);
#if NWNANALOG_STANDALONE
        ModelCompileCheck.FreshBatch(source, hash);
#endif
        var seen = new HashSet<ModelDef>();
        ModelDef Cached(string name)
        {
            var model = ModelCache.FindModel(name) ?? throw new InvalidOperationException($"CX did not cache {name}.");
            seen.Add(model);
            return model;
        }

        // CX frees an unreferenced range at the next frame edge.
        MeshArena.FrameEdgeForCheck();
        long holders = MeshArena.Holders;
        int meshes = MeshArena.MeshCount;
        long? budget = ModelCache.BudgetOverride;
        long over = ModelCache.OverReleases, recovered = ModelCache.Recovered;
        try
        {
            ModelCache.BudgetOverride = long.MaxValue;
            using var area = new LiveArea(source, 1, 3, 1, 1f);
            int reads = source.ModelReads;
            long parsed = ModelCache.Parsed;
            area.Actor(1);
            Piece(area, 1, Body);
            area.ActorPose(1, Vector3.Zero, 0, 1, 1);
            var root = Cached(Body);
            var parent = Cached(Base);
            Require(root.FromAscii && root.ContentHash == hash && root.Find("grip") >= 0 &&
                    ReferenceEquals(root.Super, parent) && ModelCache.DepthOf(root) == 1 &&
                    ModelCache.RefsOf(parent) == 1, "one-hop MDL and supermodel");
            Owners(area, root, 1);

            area.Actor(2);
            Piece(area, 2, "AUDITBODY");
            Piece(area, 2, Base, "grip");
            Reject(() => Piece(area, 2, Base, "grip"), "a duplicate graft");
            area.ActorPose(2, Vector3.UnitX, 0, 1, 1);
            Require(area.ActorPieces == 3 && ModelCache.RefsOf(parent) == 2, "duplicate graft released");
            Owners(area, root, 2);

            area.Place(3, Body, 9);
            area.Pose(3, Vector3.UnitY, Quaternion.Identity, 1f);
            Reject(() => area.Place(3, Body, 9), "a duplicate prop");
            area.Place(4, Body, 9);
            Require(ModelCache.RefsOf(root) == 4, "unposed prop owner");
            area.Remove(4);
            Owners(area, root, 3);
            Require(source.ModelReads == reads + 2 && ModelCache.Parsed == parsed + 2,
                "one read and parse per distinct MDL");
            area.RemoveActor(2);
            Owners(area, root, 2);
            Require(ModelCache.RefsOf(parent) == 1, "graft released, inherited model retained");
            area.Remove(3);
            Owners(area, root, 1);
            area.RemoveActor(1);
            Owners(area, root, 0);
            Require(ModelCache.Idle(root) && ModelCache.RefsOf(parent) == 1, "idle child holds its supermodel");

            // A host-side dictionary keyed by name would now return the old object.
            Require(ModelCache.Invalidate(Body) && !ModelCache.Holds(root) && ModelCache.Idle(parent),
                "evict idle root");
            area.Actor(5);
            Piece(area, 5, Body);
            area.ActorPose(5, Vector3.UnitX, 0, 1, 1);
            var fresh = Cached(Body);
            Require(!ReferenceEquals(root, fresh) && ReferenceEquals(fresh.Super, parent) &&
                    fresh.ContentHash == hash && source.ModelReads == reads + 3 && ModelCache.Parsed == parsed + 3,
                "re-admission through the live cache");
            Owners(area, fresh, 1);

            // CX's TileBuild resolves <name>.wok by a different typed alias
            // and retains the invisible floor with each tile.
            int floors = source.WalkmeshReads;
            // A stock selection can name a missing bitmap. Only a matching
            // placeholder should cause CX to request it.
            int rasters = source.RasterReads;
            var owners = TexRegistry.CountOwners();
            area.Tile(0, Body, 0, 0, Vector3.Zero, Vector3.Zero, "t_flag02", 1, 1, 1);
            area.Tile(1, Body, 0, 1, Vector3.Zero, Vector3.Zero, "", 0, 0, 0);
            Require(SceneDb.TileReplaceTex[TileBuild.At(area.Scene, 0, 0)] == "t_flag02" &&
                    SceneDb.TileReplaceTex[TileBuild.At(area.Scene, 1, 0)] == null &&
                    source.RasterReads == rasters && TexRegistry.CountOwners() == owners,
                    "tile without replace_tex acquired a replacement");
            var ranges = TileBuild.Plan(fresh).Ranges;
            Require(ranges.Length == 1 && ranges[0] >= 0, "shared tile geometry allocated in CX MeshArena");
            var wok = Cached(Body + ModelFeed.WokSuffix);
            Require(wok.FromAscii && wok.Nodes.Any(node => node.Kind == NodeKind.Aabb &&
                    node.Aabb?.Tree.Length == 1 && node.Mesh is { WalkMesh: true, Faces.Length: 1 } mesh &&
                    mesh.Faces[0].Surface == 4) && source.WalkmeshReads == floors + 1 &&
                    source.ModelReads == reads + 3, "separate aliased walkmesh");
            Owners(area, wok, 2);
            Owners(area, fresh, 3);

            reads = source.ModelReads;
            parsed = ModelCache.Parsed;
            var broken = ModelCache.Acquire("auditbad", out string? why);
            if (broken != null) ModelCache.Release(broken);
            Require(broken == null && !string.IsNullOrEmpty(why) && ModelCache.FindModel("auditbad") == null &&
                    source.ModelReads == reads + 1 && ModelCache.Parsed == parsed + 1 &&
                    ModelCache.Recovered == recovered, "malformed winning MDL refused without retry");
            Reject(() => area.Place(6, "auditnone", 9), "a missing prop model");
            long missing = ModelCache.MissingSupers, cycles = ModelCache.Cycles;
            area.Actor(7);
            Reject(() => Piece(area, 7, "auditorphan"), "a missing supermodel");
            Reject(() => Piece(area, 7, "auditcyclea"), "a cyclic supermodel");
            Require(ModelCache.MissingSupers > missing && ModelCache.Cycles > cycles &&
                    area.ActorPieces == 1 && area.PropCount == 0, "chain refusals left no placements");
            Piece(area, 7, Body);
            var beforeGraft = (SceneDb.Objects.Live, SceneDb.Parts.Live, area.ActorPieces, CX.Alloy.Seam.CallbackList.Alive);
            Reject(() => Piece(area, 7, "auditorphan", "grip"), "a graft with a missing parent");
            Reject(() => Piece(area, 7, "auditcyclea", "grip"), "a cyclic graft");
            Require(beforeGraft == (SceneDb.Objects.Live, SceneDb.Parts.Live, area.ActorPieces, CX.Alloy.Seam.CallbackList.Alive),
                "rejected grafts changed native owners");
            Piece(area, 7, Base, "grip");
            area.ActorPose(7, Vector3.Zero, 0, 1, 1);
            area.RemoveActor(7);
            foreach (string name in new[] { "auditorphan", "auditcyclea", "auditcycleb" })
                if (ModelCache.FindModel(name) is { } refused) seen.Add(refused);
            if (source.HasFixture("plc_x0_jar", 2002)) Installed(area, source, seen);
            area.Dispose();
            Require(MeshArena.RefsOf(ranges[0]) == 1 && TileBuild.HasPlan(fresh),
                "only the cached merge plan holds the tile range");
            Require(ModelCache.Idle(fresh) && ModelCache.Idle(wok) && ModelCache.RefsOf(parent) == 1,
                "area released actor, tile and walkmesh owners");
        }
        finally
        {
            ModelCache.BudgetOverride = budget;
            DbFeed.ModuleEdge(null);
        }
        // SetSource(null) would wipe even detached leaked references.
        MeshArena.FrameEdgeForCheck();
        Require(MeshArena.Holders == holders && MeshArena.MeshCount == meshes,
            $"mesh retirement, holders {holders} to {MeshArena.Holders}, meshes {meshes} to {MeshArena.MeshCount}");
        Require(seen.All(model => !ModelCache.Holds(model)) && ModelCache.Resident == 0 &&
                ModelCache.OverReleases == over && ModelCache.Recovered == recovered &&
                SceneDb.Scenes.Live == 0 && SceneDb.Cameras.Live == 0 && SceneDb.Tiles.Live == 0 &&
                SceneDb.Objects.Live == 0 && SceneDb.Parts.Live == 0, "module retirement before source detach");
        DetachedOwners(source);
    }

    // Negative control. Leave one owner of each kind across a module
    // change. Empty name indices alone would miss both of these leaks.
    private static void DetachedOwners(SessionCatalog source)
    {
        var check = new ModelLifetimeCheck();
        var model = ModelCache.Acquire(Base) ?? throw new InvalidDataException("Missing control model.");
        TexId texture = default;
        try
        {
            texture = TexRegistry.Acquire("auditpixel", TexKind.Plain);
            check.Observe(model);
            check.ObserveTexture(texture);
            Require(check.ValidTextures == 1 && ModelCache.RefsOf(model) == 1, "control acquisition");
            DbFeed.ModuleEdge(null);
            Require(ModelCache.FindModel(Base) == null && ModelCache.Resident == 0 &&
                    TexRegistry.CountOwners().References == 0 && check.ValidTextures == 1 &&
                    check.Held(out int cached).Length == 1 && cached == 1 &&
                    ReferenceEquals(ModelCache.Source, source) && ReferenceEquals(TexRegistry.SessionSource, source),
                    "held resources escaped detached identity accounting");
        }
        finally
        {
            if (!texture.IsNull) TexRegistry.Release(texture);
            ModelCache.Release(model);
        }
        Require(check.ValidTextures == 0 && check.Held(out int remaining).Length == 0 && remaining == 0,
            "detached resource cleanup");
    }
}
