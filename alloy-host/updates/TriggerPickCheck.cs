using System.Numerics;
using System.Text.Json;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static unsafe class TriggerPickCheck
{
    private const ulong Trigger = 1UL << HitQuery.TriggerSurface;

    internal static void Run(string path, ExtenderLog log)
    {
        using var owner = new RendererSession(log);
        if (!RustHost.StartWindowTriggers(owner.Hooks))
            throw new InvalidDataException("Native trigger registry unavailable.");
        var registry = new SeamRegistry { Owner = nameof(SceneProvider) };
        new SceneProvider().Register(registry);
        if (Facade.Built || registry.Refusals.Count != 0 || Facade.Build(registry, log, census: false) < 0)
            throw new InvalidDataException("Missing scene records for picking.");
        try
        {
            using var data = JsonDocument.Parse(File.ReadAllBytes(path));
            foreach (string area in new[] { "dense_a", "dense_b" })
            {
                DbId scene = DbScene.Create("sceneWorldNWNAnalog");
                nint world = Facade.Mint(FacadeKind.Scene, scene);
                try
                {
                    if (world == 0) throw new InvalidDataException("No CX world for picks.");
                    ((delegate* unmanaged<nint, int, int, int, byte, float, void>)SceneSlots.Table[6])(
                        world, 8, 8, TileBuild.EngineRing, 1, TileBuild.TileSize);
                    if (DbScene.World() != scene) throw new InvalidDataException("Unregistered pick scene.");
                    Check(scene, data.RootElement.GetProperty(area));
                }
                finally
                {
                    if (world != 0) Facade.Retire(world);
                    DbScene.Destroy(scene);
                }
                if (DbTriggers.Count != 0 || SceneDb.Scenes.Valid(scene))
                    throw new InvalidDataException("Stale pick scene or trigger.");
            }
        }
        finally
        {
            Facade.DropTables();
            SeamShell.DropAll();
        }
    }

    private static void Check(DbId scene, JsonElement input)
    {
        uint id = input.GetProperty("initial")[0].GetUInt32();
        var polygon = input.GetProperty("prism");
        var points = polygon.GetProperty("points").EnumerateArray()
            .Select(p => new Vector3(p[0].GetSingle(), p[1].GetSingle(), p[2].GetSingle())).ToArray();
        var indices = polygon.GetProperty("indices").EnumerateArray().Select(i => i.GetInt32()).ToArray();
        // Same controlled overlap as transition_inputs_check.gd.
        uint upper = id + 0x10000;
        Vector3 a = new(50.25f, 20.25f, 1), b = new(50.25f, 20.25f, .025f);
        if (!DbTriggers.AddStandalone(scene, id, points, indices))
            throw new InvalidDataException("Missing installed trigger.");
        for (int i = 0; i < points.Length; ++i) points[i].Z += .5f;
        if (!DbTriggers.AddStandalone(scene, upper, points, indices))
            throw new InvalidDataException("Missing controlled overlap.");

        long Pick(Vector3 start, Vector3 end, ulong mask)
        {
            var query = WorldPick.Create(scene, start, end, mask);
            var ignored = new ulong[(SceneDb.Objects.High + 63) >> 6];
            Array.Fill(ignored, ulong.MaxValue);
            query.IgnoreBits = ignored;
            DbAnim.Settle();
            return HitTest.Cast(in query, out var hit) ? hit.Trigger : 0;
        }

        long forward = Pick(a, b, Trigger), reverse = Pick(b, a, Trigger), masked = Pick(a, b, 0);
        Console.WriteLine($"CX original pick ignore=all down={forward} up={reverse} maskOff={masked} needDown={id} needUp={upper}");
        if (forward != upper || reverse != id || masked != 0)
            throw new InvalidDataException("Original trigger query behavior changed.");
    }
}
