using System.Numerics;
using CX.Alloy.Db;
using CX.Alloy.Mdl;

namespace NWNAnalog.AlloyHost;

// The catalog supplies authored .lod bytes. Observe the exact alternate
// records and part ranges that CX's animation and drawing code consume.
internal static class AuthoredLodCheck
{
    private const string Name = "auditlod", Primary = "auditlod0", Near = "auditlod1", Far = "auditlod2";

    private static void Require(bool ok, string issue)
    {
        if (!ok) throw new InvalidOperationException("Alloy authored LOD check failed. " + issue);
    }

    private static DbId Find(LiveArea area, string primary, DbId except = default)
    {
        var members = DbScene.Members(area.Scene);
        for (int i = 0; i < members.Count; ++i)
            if (members[i] != except && SceneDb.ObjModel[members[i].Index]?.Name == primary) return members[i];
        throw new InvalidOperationException($"No {primary} object in the CX scene.");
    }

    private static void Inspect(DbId obj, params string[] names)
    {
        Require(SceneDb.Objects.Valid(obj), $"Missing {names[0]} object.");
        int o = obj.Index, first = SceneDb.ObjPartFirst[o], count = SceneDb.ObjPartCount[o];
        ModelDef?[] models = [SceneDb.ObjModel[o], SceneDb.ObjSeamLodModel1[o], SceneDb.ObjSeamLodModel2[o]];
        Require(SceneDb.ObjLodShown[o] == 0 && SceneDb.ObjSeamLodDist1[o] == (names.Length > 1 ? 6.5f : 99999f) &&
                SceneDb.ObjSeamLodDist2[o] == (names.Length > 1 ? 23f : 99999f), $"Distances on {names[0]}.");
        int offset = 0;
        for (int level = 0; level < models.Length; ++level)
        {
            var model = models[level];
            if (level >= names.Length) { Require(model == null, $"Unexpected level {level} on {names[0]}."); continue; }
            Require(model != null && model.Name == names[level] && ReferenceEquals(model, ModelCache.FindModel(names[level])),
                $"Expected {names[level]} at level {level}.");
            int tag = names.Length == 1 ? 0 : level + 1;
            for (int node = 0; node < model!.Nodes.Length; ++node, ++offset)
            {
                int p = first + offset;
                Require(offset < count && SceneDb.PartObj[p] == obj && ReferenceEquals(SceneDb.PartModel[p], model) &&
                        SceneDb.PartLodTree[p] == tag && SceneDb.PartRefObj[p].IsNull,
                    $"Unexpected tree or reference child at {model.Name} part {node}.");
            }
        }
        Require(offset == count, $"{names[0]} has {count} parts, expected {offset}.");
    }

    internal static void Check(SessionCatalog source)
    {
        Require(ModelCache.Resident == 0 && SceneDb.Scenes.Live == 0 && DbAnim.LodEnabled &&
                source.HasFixture(Name, 2078) && !source.HasFixture(Name, 2002), "Expected an isolated .lod-only name.");
        long over = ModelCache.OverReleases;
        var seen = new HashSet<ModelDef>();
        void Owners(string name, int expected)
        {
            var model = ModelCache.FindModel(name);
            if (model == null && expected == 0) return;
            Require(model != null && ModelCache.RefsOf(model) == expected, $"Expected {expected} owners for {name}.");
            seen.Add(model!);
        }
        void Shared(int count)
        {
            Owners(Primary, count); Owners(Near, count); Owners(Far, count);
            Require(ModelCache.FindModel("auditlodextra") == null, "An alternate spawned its own reference.");
        }
        using (var area = new LiveArea(source, 19, 1, 1, 1f))
        {
            int baseline = SceneDb.Objects.Live;
            void Place(uint id, string name)
            {
                area.Place(id, name, 9);
                area.Pose(id, Vector3.UnitX * id, Quaternion.Identity, 1);
            }
            Place(1, Name);
            var left = Find(area, Primary);
            Inspect(left, Primary, Near, Far);
            Place(2, Name);
            var right = Find(area, Primary, left);
            Inspect(right, Primary, Near, Far);
            Shared(2);
            area.Remove(1);
            Inspect(right, Primary, Near, Far);
            Shared(1);

            // CX keeps the authored distances and promotes the last usable
            // level if the middle one is absent. Neither case loses the peer.
            foreach (var (name, remaining) in new[] { ("auditlodmiss", Far), ("auditlodbad", Near) })
            {
                Place(1, name);
                Inspect(Find(area, Primary, right), Primary, remaining);
                Owners(Primary, 2);
                Owners(Near, remaining == Near ? 2 : 1);
                Owners(Far, remaining == Far ? 2 : 1);
                area.Remove(1);
                area.PrepareProps();
                Require(area.PropCount == 1 && SceneDb.Objects.Live == baseline + 1, $"Retirement of {name}.");
                Inspect(right, Primary, Near, Far);
                Shared(1);
            }
            Place(1, "auditlodone");
            Inspect(Find(area, Primary, right), Primary);
            Owners(Primary, 2); Owners(Near, 1); Owners(Far, 1);
            area.Remove(1);
            area.Remove(2);
            Shared(0);

            // The requested name differs from its primary. Its reference
            // resolves through the same companion back to the owning model.
            try
            {
                Place(1, "auditlodloop");
                throw new InvalidOperationException("Accepted a cycle through the selected LOD primary.");
            }
            catch (InvalidDataException error) when (error.Message.Contains("cyclic", StringComparison.OrdinalIgnoreCase))
            {
                area.PrepareProps();
                Require(area.PropCount == 0 && SceneDb.Objects.Live == baseline && SceneDb.Parts.Live == 0,
                    "The cyclic LOD owner left a partial placement.");
                Owners("auditlodback", 0);
                Shared(0);
            }

            area.Actor(3);
            area.Piece(3, "auditbase", "", 1, false, "", false, "", -1, false);
            area.Piece(3, Name, "grip", 1, false, "", false, "", 0, true);
            try
            {
                area.Piece(3, Name, "grip", 1, false, "", false, "", 0, true);
                throw new InvalidOperationException("Accepted the same LOD graft twice at grip.");
            }
            catch (InvalidDataException error) when (error.Message.Contains("duplicate", StringComparison.OrdinalIgnoreCase))
            {
                Require(area.ActorPieces == 2 && SceneDb.Objects.Live == baseline + 2, "Duplicate graft altered the actor.");
                Shared(1);
            }
            area.ActorPose(3, Vector3.Zero, 0, 1, 1);
            var graft = Find(area, Primary);
            Require(DbAnim.Grafted(graft.Index), "Expected an equipped alternate tree.");
            Inspect(graft, Primary, Near, Far);
            Place(4, "auditlodhost");
            int socket = DbAnim.PartByName(Find(area, "auditlodhost"), "socket");
            Require(socket >= 0 && SceneDb.PartRefObj[socket] != graft, "Missing independent reference slot.");
            Inspect(SceneDb.PartRefObj[socket], Primary, Near, Far);
            Shared(2);
            area.RemoveActor(3);
            Shared(1);

            if (source.HasFixture("plc_x0_jar", 2002))
            {
                Place(5, "auditlodjar");
                Inspect(Find(area, "plc_x0_jar"), "plc_x0_jar", "plc_x0pot", "plc_x0_pot");
                foreach (string name in new[] { "plc_x0_jar", "plc_x0pot", "plc_x0_pot" }) Owners(name, 1);
            }
        }
        Require(SceneDb.Scenes.Live == 0 && SceneDb.Objects.Live == 0 && SceneDb.Parts.Live == 0 &&
                seen.All(m => ModelCache.RefsOf(m) == 0), "Alternate owners survived area retirement.");
        DbFeed.ModuleEdge(null);
        MeshArena.FrameEdgeForCheck();
        Require(ReferenceEquals(ModelCache.Source, source) && ModelCache.Resident == 0 &&
                ModelCache.OverReleases == over && seen.All(m => !ModelCache.Holds(m)), "Catalog retirement.");
        Console.WriteLine("Alloy authored LOD verified. Level 0 selection, shared tiers, missing and unreadable alternates, grafts, references and rollback.");
    }
}
