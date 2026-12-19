using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

// Installed catalog only. A partial grid avoids the residency check at
// LiveArea's final cell. Read the actual pre-upload arena, never a GPU image.
internal static class TileSeamProbe
{
    private readonly record struct Vertex(int Part, int Recipe, int Index, Vector3 Original,
        Vector3 Position, Vector3 Before, Vector3 After);

    private static void Require(bool condition, string step)
    {
        if (!condition) throw new InvalidOperationException($"Alloy tile seam failed at {step}.");
    }

    private static List<Vertex> Boundary(int tile, bool north)
    {
        var obj = SceneDb.TileObj[tile];
        int first = SceneDb.ObjPartFirst[obj.Index], count = SceneDb.ObjPartCount[obj.Index];
        var result = new List<Vertex>();
        for (int p = first; p < first + count; ++p)
        {
            int recipe = SceneDb.PartRecipe[p];
            if (recipe < 0 || !DrawRecipe.IsDynamic(recipe)) continue;
            var source = SceneDb.PartMeshDef[p] ?? SceneDb.PartModel[p]!.Nodes[SceneDb.PartNode[p]].Mesh!;
            var drawn = DrawRecipe.Mesh(recipe)!;
            int range = DrawRecipe.Range(recipe);
            Require(MeshArena.HostMeshSize(range, out int nv, out int ni, out _, out _, out _) &&
                nv == source.Positions.Length && ni == source.Indices.Length, "stitched mesh dimensions");
            var xyz = new float[3 * nv];
            var normals = new float[3 * nv];
            Require(MeshArena.HostMeshCopy(range, xyz, normals, new float[2 * nv], new uint[nv],
                new uint[nv], new ushort[ni], new float[6 * nv]), "CPU arena copy");
            var world = SceneDb.PartWorld[p];
            Require(Matrix4x4.Invert(world, out var inverse), "invertible placement");
            var normalMatrix = Matrix4x4.Transpose(inverse);
            Vector3 Normal(Vector3 n) => Vector3.Normalize(Vector3.TransformNormal(n, normalMatrix));
            for (int v = 0; v < nv; ++v)
            {
                int at = 3 * v;
                var local = new Vector3(xyz[at], xyz[at + 1], xyz[at + 2]);
                var n = new Vector3(normals[at], normals[at + 1], normals[at + 2]);
                Require(local == source.Positions[v] && Vector3.DistanceSquared(n, drawn.Normals[v]) < 1e-6f,
                    "stitched recipe and arena agree without moving vertices");
                var position = Vector3.Transform(local, world);
                if (MathF.Abs((north ? position.Y : position.X) - 10f) > .03f) continue;
                var original = source.Normals[v];
                if (Vector3.DistanceSquared(n, original) <= 1e-5f) continue;
                result.Add(new Vertex(p, recipe, v, original, position, Normal(original), Normal(n)));
            }
        }
        return result;
    }

    // Until the first fold a shared mesh can still have recipe -1. Include
    // those parts so a real, unchanged seam is distinct from missing geometry.
    private static (int part, int mesh, int recipe, uint gen)[] Recipes(int tile)
    {
        int o = SceneDb.TileObj[tile].Index;
        return Enumerable.Range(SceneDb.ObjPartFirst[o], SceneDb.ObjPartCount[o])
            .Where(p => SceneDb.PartEnabled[p] && !SceneDb.PartMerged[p] &&
                SceneDb.PartMeshDef[p] is { Render: true, Positions.Length: > 0 })
            .Select(p =>
            {
                int r = SceneDb.PartRecipe[p];
                return (p, SceneDb.PartMesh[p], r, r < 0 ? 0u : DrawRecipe.Gen(r));
            }).ToArray();
    }

    // Probe the stock projected-size selector with each installed range's own
    // radius. The catalog runs at default detail. The three views project to
    // diameters 1080, 270 and 54 pixels. No camera or submitted draw is implied.
    // When no level was kept, distinguish a lack of legal collapses from
    // a missing simplifier. Read the original range without changing its owner.
    private static void CheckFullDetail(string label, int range, int count)
    {
        Require(MeshArena.HostMeshSize(range, out int nv, out int ni, out _, out _, out _) && ni == count,
            $"{label} original range");
        var xyz = new float[3 * nv];
        var indices = new ushort[ni];
        Require(MeshArena.HostMeshCopy(range, xyz, new float[3 * nv], new float[2 * nv], new uint[nv],
            new uint[nv], indices, new float[6 * nv]), $"{label} original mesh");
        var pos = System.Runtime.InteropServices.MemoryMarshal.Cast<float, Vector3>(xyz.AsSpan());
        var target = new ushort[ni];
        int mid = MeshSimplify.Run(indices, pos, (int)(ni / 3 * MeshLod.Target1), MeshLod.Error1, target);
        int far = MeshSimplify.Run(indices, pos, (int)(ni / 3 * MeshLod.Target2), MeshLod.Error2, target);
        Console.WriteLine($"Alloy terrain {label} native simplifier. Input {ni} indices, raw L1/L2 {mid}/{far}, zero means no reduction.");
        Require((mid == 0 || mid > ni * (1f - MeshLod.MinSaving)) &&
                (far == 0 || far > ni * (1f - MeshLod.MinSaving)), $"{label} omitted a usable level");
    }

    private static void CheckLevels(string label, params int[] tiles)
    {
        Require(MeshLod.On, "CX automatic mesh detail disabled in isolated catalog");
        int eligible = 0, maxTriangles = 0, selectors = 0;
        int firstRuns = 0, secondRuns = 0, indices0 = 0, indices1 = 0, indices2 = 0;
        var ranges = tiles.SelectMany(Recipes)
            .Select(r => r.recipe >= 0 ? DrawRecipe.Range(r.recipe) : r.mesh)
            .Where(range => range >= 0).Distinct().ToArray();
        foreach (int range in ranges)
        {
            Require(MeshArena.Runs(range, 0, out int bv, out nint off0, out int n0, out int baseLevel)
                && baseLevel == 0 && n0 > 0 && n0 % 3 == 0, $"{label} base index run");
            Require(MeshArena.Levels(range, out nint off1, out int n1, out nint off2, out int n2),
                $"{label} published arena levels");
            int triangles = n0 / 3;
            maxTriangles = Math.Max(maxTriangles, triangles);
            if (triangles >= MeshLod.MinTris)
            {
                eligible++;
                if (n1 == 0 && n2 == 0) CheckFullDetail(label, range, n0);
            }
            else Require(n1 == 0 && n2 == 0, $"{label} small mesh kept its base run");
            if (n1 > 0) firstRuns++;
            if (n2 > 0) secondRuns++;
            indices0 += n0;
            indices1 += n1;
            indices2 += n2;
            Require(MeshArena.Bounds(range, out _, out _, out _, out float radius) &&
                float.IsFinite(radius), $"{label} arena bounds");
            if (radius <= 0) continue;
            int near = MeshLod.Level(radius, radius, 540f);
            int middle = MeshLod.Level(radius, radius * 4f, 540f);
            int far = MeshLod.Level(radius, radius * 20f, 540f);
            Require(near == 0 && middle == 1 && far == 2, $"{label} projected level requests");
            ++selectors;
            // The non-charted batch path substitutes only nonzero requests.
            void Resolve(int request, int expected, nint offset, int count)
            {
                int vertex = bv, indices = n0, served = 0;
                nint start = off0;
                Require(AlloyRenderer.ArenaLevelRuns(range, request, ref start, ref vertex, ref indices, ref served)
                    && served == expected && indices == count && start == offset && vertex == bv,
                    $"{label} requested L{request}, expected L{expected} with {count} indices");
            }
            Resolve(middle, n1 > 0 ? 1 : 0, n1 > 0 ? off1 : off0, n1 > 0 ? n1 : n0);
            if (n2 > 0) Resolve(far, 2, off2, n2);
            else Resolve(far, n1 > 0 ? 1 : 0, n1 > 0 ? off1 : off0, n1 > 0 ? n1 : n0);
        }
        Require(selectors > 0, $"{label} installed range with nonzero bounds");
        Console.WriteLine($"Alloy terrain {label} CPU LOD requests 0/1/2 verified on {selectors} ranges. " +
            $"Maximum {maxTriangles} triangles, {eligible} meet the {MeshLod.MinTris} minimum, " +
            $"synchronous cuts {SelfCheckGuard.Enabled}. Available L0/L1/L2 runs {ranges.Length}/{firstRuns}/{secondRuns}, " +
            $"indices {indices0}/{indices1}/{indices2}. No draw submitted.");
    }

    private static void CheckPair(SessionCatalog source, int generation, float step, bool north,
        string first, int heightA, int turnA, string second, int heightB, int turnB, bool unchanged = false)
    {
        using var area = new LiveArea(source, generation, north ? 1 : 3, north ? 3 : 1, step);
        area.Tile(0, first, heightA, turnA, Vector3.Zero, Vector3.Zero, "", 0, 0, 0);
        area.Tile(1, second, heightB, turnB, Vector3.Zero, Vector3.Zero, "", 0, 0, 0);
        int a = TileBuild.At(area.Scene, 0, 0);
        int b = TileBuild.At(area.Scene, north ? 0 : 1, north ? 1 : 0);
        Require(a >= 0 && b >= 0 && SceneDb.TilePos[a] == new Vector3(5, 5, step * heightA) &&
            SceneDb.TilePos[b] == new Vector3(north ? 5 : 15, north ? 15 : 5, step * heightB) &&
            SceneDb.TileOrient[a] == turnA && SceneDb.TileOrient[b] == turnB, "rotated and raised cells");
        var originalA = Recipes(a);
        var originalB = Recipes(b);
        TileBuild.StitchDue();
        var left = Boundary(a, north);
        var right = Boundary(b, north);
        int matches = 0;
        foreach (var x in left)
        foreach (var y in right)
        {
            if (Vector3.DistanceSquared(x.Position, y.Position) > .02f * .02f ||
                Vector3.Dot(x.Before, y.Before) is < .5f or >= .9999f ||
                !(Vector3.Dot(x.After, y.After) > .9999f)) continue;
            ++matches;
        }
        Console.WriteLine($"Alloy seam {first}/{second} changed boundary vertices {left.Count}/{right.Count}, agreeing pairs {matches}.");
        if (unchanged)
            Require(originalA.Length > 0 && originalB.Length > 0 &&
                originalA.SequenceEqual(Recipes(a)) && originalB.SequenceEqual(Recipes(b)) &&
                left.Count == 0 && right.Count == 0, $"{first}/{second} retained both original mesh and recipe sets");
        else
            Require(matches > 0, $"{first}/{second} joined mismatched source normals");
        CheckLevels($"{first}/{second}", a, b);
        TileBuild.StitchDue();
        foreach (var v in left.Concat(right))
            Require(SceneDb.PartRecipe[v.Part] == v.Recipe && DrawRecipe.Held(v.Recipe), "idle recipe stability");

        area.DeleteTile(1);
        TileBuild.StitchDue();
        Require(!SceneDb.Tiles.LiveAt(b) && SceneDb.Tiles.LiveAt(a), "independent deletion");
        foreach (var v in left)
        {
            int shared = SceneDb.PartRecipe[v.Part];
            Require(shared >= 0 && !DrawRecipe.IsDynamic(shared) &&
                DrawRecipe.Mesh(shared)!.Normals[v.Index] == v.Original, "neighbor returned to original normals");
        }
        foreach (var v in left.Concat(right))
            Require(!DrawRecipe.Held(v.Recipe), "stitched recipe retirement");
    }

    internal static void Check(SessionCatalog source)
    {
        Require(SceneDb.Scenes.Live == 0 && SceneDb.Tiles.Live == 0, "catalog isolation");
        var over = ModelCache.OverReleases;
        // TTR01 matching grass cliff and adjoining stream bends. The chapter
        // one TCN01 pair crosses elevations on the shared north/south edge.
        CheckPair(source, 411, 5, false, "ttr01_a02_01", 1, 1, "ttr01_a04_01", 1, 0);
        CheckPair(source, 412, 5, false, "ttr01_g01_01", 1, 2, "ttr01_g01_01", 1, 3);
        CheckPair(source, 413, 4, true, "tcn01_o12_01", 0, 1, "tcn01_v01_01", 1, 2, unchanged: true);
        // Chapter 2 east_road. The north cell is one TTR01 height step above the south.
        CheckPair(source, 414, 5, true, "ttr01_h17_01", 2, 1, "ttr01_a02_01", 3, 1, unchanged: true);
        // The Chapter pairs all fall below the stock minimum. Include installed
        // building, oasis and desert rock meshes large enough to try both cuts.
        int next = 415;
        foreach (string model in new[] { "tno01_m73_01", "ttd01_v02_01", "ttd01_c05_01" })
        {
            using var area = new LiveArea(source, next++, 2, 1, 5);
            area.Tile(0, model, 0, 0, Vector3.Zero, Vector3.Zero, "", 0, 0, 0);
            CheckLevels(model, TileBuild.At(area.Scene, 0, 0));
        }
        Require(SceneDb.Scenes.Live == 0 && SceneDb.Tiles.Live == 0 && SceneDb.Parts.Live == 0 &&
            SceneDb.Objects.Live == 0 && SceneDb.Lights.Live == 0 && SceneDb.Cameras.Live == 0, "area retirement");
        DbFeed.ModuleEdge(null);
        MeshArena.FrameEdgeForCheck();
        Require(ModelCache.Resident == 0 && ModelCache.OverReleases == over, "model retirement");
        Console.WriteLine("Alloy tile seams verified. Installed rotated and raised cells, CPU arena normals and deletion.");
    }
}
