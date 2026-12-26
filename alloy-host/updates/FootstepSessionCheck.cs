using System.Numerics;
using System.Text;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Services.Anim;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class FootstepSessionCheck
{
    // This scene has one installed, single-layer AABB. Verify the actual face,
    // not the ground plane, a fixed material or a walkability assumption.
    internal static HitResult Ground(DbId scene, Vector3 at)
    {
        var q = HitQuery.Ray(scene, at + 8 * Vector3.UnitZ, at - 8 * Vector3.UnitZ);
        q.Objects = false;
        q.Ground = false;
        if (!HitTest.Cast(in q, out var hit) || hit.Kind != HitKind.Static || hit.Part < 0 || hit.Face < 0 ||
            !SceneDb.Objects.Valid(hit.Obj) || SceneDb.ObjScene[hit.Obj.Index] != scene ||
            SceneDb.PartKindOf[hit.Part] != PartKind.Aabb ||
            SceneDb.PartMeshDef[hit.Part]!.Faces[hit.Face].Surface != hit.Surface)
            throw new InvalidDataException($"No installed surface at {at}.");
        return hit;
    }

    internal static void Run(SessionCatalog source, ExtenderLog log, HookService hooks, SeamRegistry registry,
                             DbId scene, nint world, bool snow)
    {
        string Table(string name) => Encoding.Latin1.GetString(source.Read(name, 2017)
            ?? throw new InvalidDataException($"Missing installed {name}.2da."));
        var actor = CreaturePrefetch.Parse2da(Table("appearance"), ["FootstepType", "SizeCategory"])
            .Single(r => r.Row == 16).Values;
        int type = int.Parse(actor[0]), size = int.Parse(actor[1]);
        string sounds = Table("footstepsounds");
        int requests = 0, deliveries = 0;
        DbId last = default;
        var before = Weather.StepCounts;
        bool Resolve(int row, byte group, string column)
        {
            if (row != type || group != 17 || column.Length == 0 ||
                !column.StartsWith(snow ? "Snow" : "Puddles", StringComparison.Ordinal))
                throw new InvalidDataException($"Unexpected weather sound {row}/{group}/{column}.");
            string res = CreaturePrefetch.Parse2da(sounds, [column]).Single(r => r.Row == row).Values[0];
            if (string.IsNullOrEmpty(res) || source.Read(res.ToLowerInvariant(), 4) is not { Length: > 16 })
                throw new InvalidDataException($"Unresolved sound {row}/{column}/{res}.");
            requests++;
            return true;
        }
        void Land(DbId body)
        {
            var pos = SceneDb.ObjWorld[body.Index].Translation;
            var floor = Ground(scene, pos);
            int surface = floor.Surface;
            Console.WriteLine($"CX pose terrain at={pos} hit={floor.Point} surface={surface} open={CasterPass.CoverOpen(pos)} " +
                $"wet={Weather.WetShown} snow={Weather.SnowShown}");
            if (surface != 3 || Vector3.Distance(pos, floor.Point) > .001f)
                throw new InvalidDataException("Actor is off the installed walkmesh.");
            last = body;
            if (Weather.StandaloneFootstep(body, body.Value, -1, type, size, false, false, true, surface, Resolve) != true)
                throw new InvalidDataException("Unexpected shelter on the open grass tile.");
            if (deliveries++ == 0)
            {
                // Exercise suppressed audio and an unavailable weather voice on
                // this same landing. Only a successful weather request counts.
                var saved = Weather.StepCounts;
                bool Reject(int row, byte group, string column) =>
                    throw new InvalidDataException("Unexpected voice request for a skipped or unset step.");
                Weather.StandaloneFootstep(body, body.Value, -1, type, size, false, true, true, surface, Reject);
                Weather.StandaloneFootstep(body, body.Value, -1, -1, size, false, false, true, surface, Reject);
                int attempts = 0;
                bool Missing(int row, byte group, string column)
                {
                    if (row != type || group != 17 || (attempts++ == 0) != (column.Length > 0))
                        throw new InvalidDataException("Incorrect ordinary sound handoff.");
                    return column.Length == 0;
                }
                Weather.StandaloneFootstep(body, body.Value, -1, type, size, false, false, true, surface, Missing);
                var current = Weather.StepCounts;
                if (attempts != 2 || saved.Wet != current.Wet || saved.Snow != current.Snow)
                    throw new InvalidDataException("Missing voice was counted as a weather sound.");
                Console.WriteLine("CX pose voice skip, unset and unavailable weather sound verified.");
            }
        }
        PoseSessionCheck.RunContacts(log, hooks, registry, scene, world, Land);
        var after = Weather.StepCounts;
        int wet = after.Wet - before.Wet, cold = after.Snow - before.Snow, prints = after.Prints - before.Prints;
        Console.WriteLine($"CX pose contacts={deliveries} resolved={requests} wet={wet} snow={cold} prints={prints}");
        if (deliveries < 2 || requests != deliveries || wet != (snow ? 0 : deliveries) ||
            cold != (snow ? deliveries : 0) || (snow && prints == 0) || after.Sheltered != before.Sheltered)
            throw new InvalidDataException("CX foot contacts did not reach the installed world.");
        try
        {
            Weather.StandaloneFootstep(last, last.Value, -1, type, size, false, false, true, -1, Resolve);
            throw new InvalidDataException("Retired contact accepted.");
        }
        catch (InvalidOperationException) when (!PoseInputs.Live(last) && !SceneDb.Objects.Valid(last)) { }
        if (requests != deliveries || Weather.StepCounts != after)
            throw new InvalidDataException("Retired contact produced output.");
    }

    internal static void Presented(bool snow)
    {
        int splashes = Weather.StepCounts.Splashes;
        Console.WriteLine($"CX pose splash submission={splashes} snow={snow}");
        if ((splashes > 0) == snow) throw new InvalidDataException("Incorrect weather foot splash submission.");
    }
}
