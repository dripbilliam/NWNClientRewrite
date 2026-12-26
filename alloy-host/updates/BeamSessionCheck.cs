using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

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

    internal static void Observe(DbId obj)
    {
        int first = SceneDb.ObjPartFirst[obj.Index], count = SceneDb.ObjPartCount[obj.Index];
        int part = Enumerable.Range(first, count).Single(DbInputs.IsBeam);
        int range = DrawRecipe.Range(SceneDb.PartRecipe[part]);
        Console.WriteLine($"CX light shaft {SceneDb.ObjModel[obj.Index]?.Name} part={part} range={range} " +
            $"sun={FrameInputs.HasSun} enabled={Effects.Beams.V} {Beams.Stats()}");
        if (range < 0 || !FrameInputs.HasSun || !Effects.Beams.V || !SceneDb.PartEnabled[part])
            throw new InvalidDataException("Missing authored shaft inputs.");
    }
}
