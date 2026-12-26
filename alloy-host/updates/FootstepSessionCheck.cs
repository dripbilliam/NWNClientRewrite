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

    internal static Action Run(SessionCatalog source, ExtenderLog log, HookService hooks, SeamRegistry registry,
                             DbId scene, nint world, bool snow)
    {
        string Table(string name) => Encoding.Latin1.GetString(source.Read(name, 2017)
            ?? throw new InvalidDataException($"Missing installed {name}.2da."));
        var actor = CreaturePrefetch.Parse2da(Table("appearance"), ["FootstepType", "SizeCategory"])
            .Single(r => r.Row == 16).Values;
        int type = int.Parse(actor[0]), size = int.Parse(actor[1]);
        string sounds = Table("footstepsounds");
        // The fixture uses the base install. Gameplay supplies the active
        // table's ordered cells directly, even for nonnumeric row labels.
        var installed = CreaturePrefetch.Parse2da(Table("surfacemat"), ["Label", "Name", "Sound"]);
        if (installed.Where((r, i) => r.Row != i).Any()) throw new InvalidDataException("Expected stock surface rows.");
        // Exercise a module remap of an installed definition, without
        // changing the active catalog or the measured grass run.
        var remap = installed[19].Values;
        var fromTable = Weather.ClassifySurfaceText(remap[0], remap[1], remap[2]);
        var direct = Weather.SurfacePrintKind(3);
        if (direct == fromTable) throw new InvalidDataException("No distinct surface control.");
        int samples = 0;
        int Underfoot(Vector3 foot)
        {
            samples++;
            return Ground(scene, foot).Surface;
        }
        var ground = new Weather.StepGround(Underfoot, row => installed[row].Values);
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
            if (Weather.StandaloneFootstep(body, body.Value, -1, type, size, false, false, true, surface, ground, Resolve) != true)
                throw new InvalidDataException("Unexpected shelter on the open grass tile.");
            deliveries++;
        }
        PoseSessionCheck.RunContacts(log, hooks, registry, scene, world, Land);
        var after = Weather.StepCounts;
        if (samples == 0) throw new InvalidDataException("No native per-foot queries.");
        Console.WriteLine($"CX pose per-foot queries={samples}");
        int wet = after.Wet - before.Wet, cold = after.Snow - before.Snow, prints = after.Prints - before.Prints;
        Console.WriteLine($"CX pose contacts={deliveries} resolved={requests} wet={wet} snow={cold} prints={prints}");
        if (deliveries < 2 || requests != deliveries || wet != (snow ? 0 : deliveries) ||
            cold != (snow ? deliveries : 0) || (snow && prints == 0) || after.Sheltered != before.Sheltered)
            throw new InvalidDataException("CX foot contacts did not reach the installed world.");
        try
        {
            Weather.StandaloneFootstep(last, last.Value, -1, type, size, false, false, true, -1, ground, Resolve);
            throw new InvalidDataException("Retired contact accepted.");
        }
        catch (InvalidOperationException) when (!PoseInputs.Live(last) && !SceneDb.Objects.Valid(last)) { }
        if (requests != deliveries || Weather.StepCounts != after)
            throw new InvalidDataException("Retired contact produced output.");

        // The control probes also call StepDown. Keep them on a separate
        // creature after the measured marks and next splash submission.
        void Probe(DbId body)
        {
            int surface = Ground(scene, SceneDb.ObjWorld[body.Index].Translation).Surface;
            var saved = Weather.StepCounts;
            bool Reject(int row, byte group, string column) =>
                throw new InvalidDataException("Unexpected voice request for a skipped or unset step.");
            int materialCalls = 0;
            int CustomFloor(Vector3 foot)
            {
                materialCalls++;
                int row = Ground(scene, foot).Surface;
                if (row != surface || Weather.SurfacePrintKind(row) != fromTable)
                    throw new InvalidDataException("Lost the active custom surface row.");
                if (snow) throw new IOException("Withdrawn surface test.");
                return row;
            }
            int marks = Weather.StepCounts.Prints;
            try
            {
                Weather.StandaloneFootstep(body, body.Value, -1, type, size, false, true, true, surface,
                    new Weather.StepGround(CustomFloor, row => row == 3 ? remap : installed[row].Values), Reject);
                if (snow || Weather.StepCounts.Prints <= marks)
                    throw new InvalidDataException("Missing remapped footprint or failed query.");
            }
            catch (IOException e) when (snow && e.Message == "Withdrawn surface test.") { }
            if (materialCalls == 0 || Weather.SurfacePrintKind(surface) != direct)
                throw new InvalidDataException("Borrowed per-foot surface was absent or escaped the callback.");
            Console.WriteLine($"CX pose custom surface={fromTable} released={direct} failed={snow} lookups={materialCalls}");
            Weather.StandaloneFootstep(body, body.Value, -1, type, size, false, true, true, surface, ground, Reject);
            Weather.StandaloneFootstep(body, body.Value, -1, -1, size, false, false, true, surface, ground, Reject);
            int attempts = 0;
            bool Missing(int row, byte group, string column)
            {
                if (row != type || group != 17 || (attempts++ == 0) != (column.Length > 0))
                    throw new InvalidDataException("Incorrect ordinary sound handoff.");
                return column.Length == 0;
            }
            Weather.StandaloneFootstep(body, body.Value, -1, type, size, false, false, true, surface, ground, Missing);
            var current = Weather.StepCounts;
            if (attempts != 2 || saved.Wet != current.Wet || saved.Snow != current.Snow)
                throw new InvalidDataException("Missing voice was counted as a weather sound.");
            Console.WriteLine("CX pose voice skip, unset and unavailable weather sound verified.");
        }
        return () =>
        {
            bool tested = false;
            PoseSessionCheck.RunContacts(log, hooks, registry, scene, world, body =>
            {
                if (tested) return;
                Probe(body);
                tested = true;
            });
            if (!tested) throw new InvalidDataException("No separate contact for the negative checks.");
        };
    }

    internal static void Presented(bool snow)
    {
        int splashes = Weather.StepCounts.Splashes;
        Console.WriteLine($"CX pose splash submission={splashes} snow={snow}");
        if ((splashes > 0) == snow) throw new InvalidDataException("Incorrect weather foot splash submission.");
    }
}
