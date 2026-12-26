using System.Numerics;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using NWNAnalog.AlloyHost;

namespace CX.Alloy;

internal static class BeamSessionCheck
{
    // The installed ruin model authors a beaming mesh (sunlight01). Place
    // it beside the grass tile so it cannot replace the terrain underfoot.
    internal static DbId Place(DbId scene, nint world)
    {
        nint shell = ObjectFns.CreateForCheck("trm02_s10_02");
        DbId obj = Facade.ObjectId(shell);
        if (!SceneDb.Objects.Valid(obj)) throw new InvalidDataException("Missing installed shaft model.");
        try
        {
            ObjectSlots.JoinScene(obj, shell, scene, world);
            LiveArea.PoseRoot(obj, new Vector3(15, 5, 0), Quaternion.Identity);
            return obj;
        }
        catch
        {
            ObjectSlots.DestroyRecord(obj);
            throw;
        }
    }

    // Read the counter delta before PostPresent rolls the reporting period.
    // Inspect the actual submitted part only after its presentation succeeded.
    internal static bool Observe(ref DbId obj, int staged, ref int phase, bool withdraw)
    {
        if (phase == 3)
        {
            if (!obj.IsNull || staged != 0 || !Beams.CheckEmpty || !Effects.Beams.V)
                throw new InvalidDataException("Withdrawn shaft still captured or staged.");
            Console.WriteLine("CX light shaft withdrawal verified");
            return true;
        }
        int first = SceneDb.ObjPartFirst[obj.Index], count = SceneDb.ObjPartCount[obj.Index];
        int part = Enumerable.Range(first, count).Single(DbInputs.IsBeam);
        int range = DrawRecipe.Range(SceneDb.PartRecipe[part]);
        bool enabled = phase != 1;
        Console.WriteLine($"CX light shaft {SceneDb.ObjModel[obj.Index]?.Name} part={part} range={range} " +
            $"sun={FrameInputs.HasSun} enabled={Effects.Beams.V} staged={staged} {Beams.Stats()}");
        if (range < 0 || !FrameInputs.HasSun || !SceneDb.PartEnabled[part] ||
            Effects.Beams.V != enabled || staged != (enabled ? 1 : 0) ||
            (enabled && Beams.VkBeam(0) != (part, range)))
            throw new InvalidDataException("Incorrect shaft submission for the installed model.");
        ++phase;
        if (phase < 3)
        {
            Effects.Beams.Set(phase == 2);
            return false;
        }
        Console.WriteLine("CX light shaft toggle verified");
        if (!withdraw) return true;
        ObjectSlots.DestroyRecord(obj);
        obj = default;
        return false;
    }

    internal static void Retired()
    {
        if (!Beams.CheckRetired) throw new InvalidDataException("Shaft capture survived module departure.");
        Console.WriteLine("CX light shaft module release verified");
    }
}

// Read-only observations in the isolated test assembly.
internal static partial class Beams
{
    internal static int CheckStaged => _drawn;
    internal static bool CheckEmpty => _count == 0;
    internal static bool CheckRetired => CheckEmpty && _dbGen == -1 && _dbScene == 0;
}
