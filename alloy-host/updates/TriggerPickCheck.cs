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

        var ignored = new ulong[(SceneDb.Objects.High + 63) >> 6];
        Array.Fill(ignored, ulong.MaxValue);
        DbAnim.Settle();

        long Pick(Vector3 start, Vector3 end, uint[]? eligible, ulong? mask = Trigger)
        {
            var query = WorldPick.Create(scene, start, end, mask);
            if (eligible == null) query.IgnoreBits = ignored;
            else WorldPick.BindOwners(ref query, ignored, eligible);
            if (!HitTest.Cast(in query, out var hit)) return 0;
            float z = hit.Trigger == id ? .05f : .55f;
            if (hit.Kind != HitKind.Static || hit.Surface != HitQuery.TriggerSurface || !hit.Obj.IsNull ||
                hit.Face != -1 || hit.Part != -1 || hit.Trigger != id && hit.Trigger != upper ||
                Vector3.DistanceSquared(hit.Point, start with { Z = z }) > 1e-9f)
                throw new InvalidDataException($"Unexpected CX pick {hit.Trigger} at {hit.Point}.");
            return hit.Trigger;
        }

        // Unrestricted CX picks still hit the closer prism in either direction.
        long forward = Pick(a, b, null), reverse = Pick(b, a, null), masked = Pick(a, b, null, 0);
        Console.WriteLine($"CX original pick ignore=all down={forward} up={reverse} maskOff={masked} needDown={id} needUp={upper}");
        if (forward != upper || reverse != id || masked != 0)
            throw new InvalidDataException("Original trigger query behavior changed.");

        if (Pick(a, b, [id, upper]) != upper || Pick(b, a, [upper, id]) != id ||
            Pick(a, b, [id]) != id || Pick(b, a, [upper]) != upper ||
            Pick(a, b, []) != 0 || Pick(b, a, [uint.MaxValue]) != 0 ||
            Pick(a, b, [id], 0) != 0 || Pick(a, b, [upper], null) != 0 ||
            Pick(a, b, null) != upper || Pick(b, a, null) != id)
            throw new InvalidDataException("CX did not select the nearest eligible trigger.");

        if (!DbTriggers.RemoveStandalone(scene, upper) ||
            Pick(a, b, [upper]) != 0 || Pick(a, b, [upper, id]) != id ||
            Pick(a with { X = 48 }, b with { X = 48 }, [id]) != id ||
            Pick(a with { X = 47.99f }, b with { X = 47.99f }, [id]) != 0 ||
            Pick(a, b with { Z = .1f }, [id]) != 0 ||
            !DbTriggers.RemoveStandalone(scene, id) || Pick(a, b, [id]) != 0)
            throw new InvalidDataException("Trigger edge, segment length or withdrawal changed.");
        Console.WriteLine($"CX trigger pick id={id} overlap={upper} directions=both excluded=farther empty=miss " +
            "foreign=miss masked=miss sight=miss edge=hit short=miss outside=miss retired=quiet");
    }

    internal static void AfterPresentation(DbTriggers.Entry entry)
    {
        uint id = (uint)entry.Payload;
        var ignored = new ulong[(SceneDb.Objects.High + 63) >> 6];
        Array.Fill(ignored, ulong.MaxValue);
        DbAnim.Settle();
        var query = WorldPick.Create(entry.Scene, new(50.25f, 20.25f, 1), new(50.25f, 20.25f, .025f), Trigger);
        WorldPick.BindOwners(ref query, ignored, [id]);
        if (!HitTest.Cast(in query, out var hit) || hit.Trigger != id || hit.Surface != HitQuery.TriggerSurface)
            throw new InvalidDataException("CX did not pick the registered exit in the submitted world.");
        WorldPick.BindOwners(ref query, ignored, []);
        if (HitTest.Cast(in query, out _)) throw new InvalidDataException("Excluded trigger remained pickable.");
        Console.WriteLine($"CX trigger submitted pick id={id} surface={hit.Surface} excluded=miss");
    }
}
