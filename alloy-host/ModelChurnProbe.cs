using System.Numerics;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

// Installed catalog check, before source detachment. SetSource(null) clears
// the entire table and could otherwise hide a held reference.
internal static class ModelChurnProbe
{
    private const int Swaps = 64;
    private const uint Sentinel = 30, Wearer = 31;
    private static readonly string[] Body =
        ["pmh0", "a_ba", "a_ba_non_combat", "a_ba_med_weap", "a_ba_custom", "a_ba_casts"];
    private static readonly string[][] Weapons =
    [
        ["wswls_b_011", "wswls_m_011", "wswls_t_011"],
        ["wspsc_b_011", "wspsc_m_011", "wspsc_t_011"]
    ];

    private static void Require(bool ok, string step)
    {
        if (!ok) throw new InvalidOperationException("Alloy installed model churn failed at " + step);
    }

    private static bool Empty() => ModelCache.Resident == 0 && SceneDb.Scenes.Live == 0 &&
        SceneDb.Cameras.Live == 0 && SceneDb.Tiles.Live == 0 && SceneDb.Objects.Live == 0 && SceneDb.Parts.Live == 0;

    // Identify placements through the scene rather than a second actor table.
    private static DbId Placement(DbId scene, ModelDef model, DbId except = default)
    {
        var members = DbScene.Members(scene);
        DbId found = default;
        for (int i = 0; i < members.Count; ++i)
        {
            DbId obj = members[i];
            if (obj == except || !SceneDb.Objects.Valid(obj) || !ReferenceEquals(SceneDb.ObjModel[obj.Index], model))
                continue;
            Require(found.IsNull, $"duplicate placement of {model.Name}");
            found = obj;
        }
        Require(!found.IsNull, $"missing placement of {model.Name}");
        return found;
    }

    internal static void Check(SessionCatalog source)
    {
        Require(Empty() && ReferenceEquals(ModelCache.Source, source) && ReferenceEquals(TexRegistry.SessionSource, source),
            "empty database with the installed source");
        var hashes = new Dictionary<string, ulong>(StringComparer.OrdinalIgnoreCase);
        foreach (string name in Body.Concat(Weapons.SelectMany(set => set)))
        {
            var bytes = source.ReadFixture(name, 2002) ?? throw new InvalidDataException($"Missing {name}.mdl.");
            hashes.Add(name, MdlParser.ContentHash(bytes));
        }
        ModelDef Cached(string name)
        {
            var def = ModelCache.FindModel(name) ?? throw new InvalidOperationException($"CX did not hold {name}.");
            Require(def.ContentHash == hashes[name], $"{name} winning bytes");
            return def;
        }

        MeshArena.FrameEdgeForCheck();
        long holders = MeshArena.Holders;
        int meshes = MeshArena.MeshCount, reads = source.ModelReads;
        long parsed = ModelCache.Parsed, evictions = ModelCache.Evictions, cycles = ModelCache.Cycles;
        long over = ModelCache.OverReleases, missing = ModelCache.MissingSupers, recovered = ModelCache.Recovered;
        var chain = new List<ModelDef>();
        var previous = new Dictionary<string, ModelDef>();
        int peakModels = 0, peakRefs = 0;

        void CheckChain(int actors)
        {
            for (int i = 0; i < chain.Count; ++i)
            {
                var def = chain[i];
                Require(ReferenceEquals(Cached(Body[i]), def) && ModelCache.RefsOf(def) == (i == 0 ? actors : 1),
                    $"{Body[i]} has {ModelCache.RefsOf(def)} owners with {actors} actors");
            }
        }

        using (var area = new LiveArea(source, 3, 1, 1, 1f))
        {
            area.Actor(Sentinel);
            area.Piece(Sentinel, Body[0], "", 1f, false, "", false, "", -1, false);
            area.ActorPose(Sentinel, Vector3.Zero, 0, 1, 1);
            for (ModelDef? def = Cached(Body[0]); def != null; def = def.Super)
            {
                Require(chain.Count < Body.Length && ReferenceEquals(Cached(Body[chain.Count]), def),
                    $"supermodel link to {def.Name}");
                chain.Add(def);
            }
            Require(chain.Count == Body.Length && ModelCache.Resident == chain.Count, "complete PMH0 chain");
            DbId sentinel = Placement(area.Scene, chain[0]);
            CheckChain(1);

            // First outfit plus 64 changes. Keep the other actor and its
            // entire inherited animation chain live under eviction pressure.
            for (int cycle = 0; cycle <= Swaps; ++cycle)
            {
                var names = Weapons[cycle % Weapons.Length];
                area.Actor(Wearer);
                area.Piece(Wearer, Body[0], "", 1f, false, "", false, "", -1, false);
                foreach (string name in names) area.Piece(Wearer, name, "rhand", 1f, false, "", false, "", 0, false);
                area.ActorPose(Wearer, Vector3.UnitX, 0, 1, 1);
                var root = Placement(area.Scene, chain[0], sentinel);
                int hand = DbAnim.PartByName(root, "rhand");
                Require(hand >= 0 && area.ActorCount == 2 && area.ActorPieces == 5, $"outfit {cycle}");
                CheckChain(2);
                var parts = new List<DbId> { root };
                foreach (string name in names)
                {
                    var def = Cached(name);
                    var piece = Placement(area.Scene, def);
                    Require(SceneDb.ObjAttachTo[piece.Index] == root && SceneDb.ObjAttachPart[piece.Index] == hand &&
                            ModelCache.RefsOf(def) == 1 && def.Super == null, $"{name} right-hand owner");
                    if (previous.TryGetValue(name, out var old))
                        Require(!ReferenceEquals(def, old) && !ModelCache.Holds(old), $"{name} fresh identity");
                    previous[name] = def;
                    parts.Add(piece);
                }
                Require(ModelCache.Resident == chain.Count + names.Length && !ModelCache.EvictLeastRecent(),
                    $"only active models resident at {cycle}");
                peakModels = Math.Max(peakModels, ModelCache.Resident);
                peakRefs = Math.Max(peakRefs, chain.Sum(ModelCache.RefsOf) + names.Sum(n => ModelCache.RefsOf(previous[n])));

                area.RemoveActor(Wearer);
                Require(parts.All(obj => !SceneDb.Objects.Valid(obj)) && Placement(area.Scene, chain[0]) == sentinel &&
                        area.ActorCount == 1 && area.ActorPieces == 1, $"retired outfit {cycle}");
                CheckChain(1);
                foreach (string name in names) Require(ModelCache.Idle(previous[name]), $"{name} idle");
                foreach (string _ in names) Require(ModelCache.EvictLeastRecent(), $"idle eviction at {cycle}");
                foreach (string name in names)
                    Require(!ModelCache.Holds(previous[name]) && ModelCache.FindModel(name) == null, $"{name} evicted");
                Require(ModelCache.Resident == chain.Count, $"bounded resident set at {cycle}");
                MeshArena.FrameEdgeForCheck();
            }
        }

        CheckChain(0);
        Require(SceneDb.Objects.Live == 0 && SceneDb.Parts.Live == 0 && ModelCache.Resident == chain.Count,
            "only the idle PMH0 and its supermodels remain");
        long edge = ModelCache.Evictions;
        Console.WriteLine("Alloy PMH0 before module edge " +
            string.Join(" -> ", chain.Select(def => $"{def.Name}({ModelCache.RefsOf(def)})")));
        DbFeed.ModuleEdge(new ExtenderLog { Tap = Console.WriteLine });
        MeshArena.FrameEdgeForCheck();
        Require(ReferenceEquals(ModelCache.Source, source) && Empty() && chain.All(def => !ModelCache.Holds(def)) &&
                ModelCache.Evictions - edge == chain.Count, "recursive supermodel retirement before source detach");
        int expected = chain.Count + (Swaps + 1) * Weapons[0].Length;
        Require(source.ModelReads - reads == expected && ModelCache.Parsed - parsed == expected &&
                ModelCache.Evictions - evictions == expected, $"expected {expected} of each, saw {source.ModelReads - reads} reads, " +
                $"{ModelCache.Parsed - parsed} parses and {ModelCache.Evictions - evictions} evictions");
        Require(ModelCache.OverReleases == over && ModelCache.Cycles == cycles && ModelCache.MissingSupers == missing &&
                ModelCache.Recovered == recovered && MeshArena.Holders == holders && MeshArena.MeshCount == meshes,
            "cache and arena counters");
        Console.WriteLine($"Alloy model churn verified. {Swaps} swaps, peak {peakModels} models, {peakRefs} references, " +
            $"{expected} reads, parses and evictions, {ModelCache.Evictions - edge} at the final edge, no holders.");
    }
}
