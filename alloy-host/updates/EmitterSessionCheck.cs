using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static unsafe class EmitterSessionCheck
{
    // The normal record fold publishes emitter membership at draw time.
    internal static void Check(DbId obj)
    {
        int count = 0;
        foreach (int part in DbInputs.EmitterParts)
            if (SceneDb.PartObj[part] == obj) count++;
        Console.WriteLine($"CX emitter brazier={count} clock={FrameDelta.Delta(0)} armed={EmitterSim.Armed} " +
            $"missing={EmitterSim.Missing} particles={Particles.VkOn}");
        if (count < 5) throw new InvalidDataException("Missing installed brazier emitters.");
    }

    internal static DbId Place(SeamRegistry registry, DbId scene, nint world)
    {
        var create = (delegate* unmanaged<nint, nint, nint, nint>)registry.Replacements
            .Single(r => r.Symbol == SymbolMap.NewCAurObject).Handler;
        nint shell;
        fixed (byte* model = "plc_i05\0"u8) shell = create((nint)model, 0, 0);
        var obj = Facade.ObjectId(shell);
        if (!SceneDb.Objects.Valid(obj)) throw new InvalidDataException("Missing installed brazier.");
        try
        {
            ObjectSlots.JoinScene(obj, shell, scene, world);
            LiveArea.PoseRoot(obj, new Vector3(5.5f, 5, 0), Quaternion.Identity);
            return obj;
        }
        catch
        {
            ObjectSlots.DestroyRecord(obj);
            throw;
        }
    }
}
