using System.Numerics;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;
using NWNAnalog.AlloyHost;

namespace CX.Alloy;

internal static unsafe class EmitterSessionCheck
{
    private static void Reject(Action action)
    {
        try { action(); }
        catch (InvalidOperationException) { return; }
        throw new InvalidDataException("Emitter clock accepted an invalid owner or lifetime.");
    }

    internal static void Scope(DbId scene, DbId panel)
    {
        Task.Run(() => Reject(() => EmitterSim.BeginHostStep(scene, .016f))).GetAwaiter().GetResult();
        Reject(() => EmitterSim.BeginHostStep(panel, .016f));
        Reject(() => EmitterSim.BeginHostStep(scene, .125f));
        if (EmitterSim.Armed) throw new InvalidDataException("Invalid request took the emitter clock.");
        EmitterSim.BeginHostStep(scene, .016f);
        try
        {
            Reject(() => EmitterSim.BeginHostStep(scene, .016f));
            Reject(EmitterSim.HostReset);
            Reject(WindowInputs.DetachClock);
            Task.Run(() => Reject(EmitterSim.EndHostStep)).GetAwaiter().GetResult();
            if (!EmitterSim.Armed) throw new InvalidDataException("Owner lost the emitter clock.");
        }
        finally { EmitterSim.EndHostStep(); }
        Reject(EmitterSim.EndHostStep);
        Console.WriteLine("CX emitter clock scope verified including first owner");
    }

    // Check the actual pass output after presentation. Leave simulation enabled
    // when the user switches drawing off, then require a fresh upload on return.
    internal static bool Observe(DbId obj, ref int phase)
    {
        if (phase == 3)
        {
            if (EmitterSim.Armed || AlloyRenderer.HostParticleGroups != 0 || !EmitterSim.CheckBrazierSource(obj))
                throw new InvalidDataException("Preview replayed an old group or released the active brazier.");
            Console.WriteLine("CX emitter live preview verified");
            phase++;
            return true;
        }
        bool visible = phase != 1;
        Console.WriteLine($"CX emitter submitted {System.Text.Json.JsonSerializer.Serialize(EmitterSim.HostStats)}");
        if (EmitterSim.Armed || EmitterSim.HostParticleCount <= 0 || !EmitterSim.Enabled.V ||
            Particles.VkOn != visible || !EmitterSim.CheckBrazierSource(obj))
            throw new InvalidDataException("Missing native simulation, texture or retained emitter clock.");
        if (visible)
        {
            EmitterSim.CheckBrazier();
            int additive = 0, blended = 0;
            for (int i = 0; i < AlloyRenderer.HostParticleGroups; ++i)
            {
                var group = Particles.VkGroupAt(i);
                if (group.Tex == 0 || group.Parts <= 0)
                    throw new InvalidDataException("Untextured or empty particle group.");
                if (group.Cls == Particles.VkAdd) additive += group.Parts;
                if (group.Cls == Particles.VkBlend) blended += group.Parts;
            }
            if (additive == 0 || blended == 0 || Particles.VkRecords.Length < additive + blended)
                throw new InvalidDataException("Missing native particle layers.");
        }
        else if (AlloyRenderer.HostParticleGroups != 0)
            throw new InvalidDataException("A disabled particle layer still drew.");
        if (phase == 2)
        {
            Console.WriteLine("CX emitter draw toggle and atlas lifetime verified");
            phase++;
            return false;
        }
        phase++;
        Particles.Enabled.Set(phase != 1);
        return false;
    }

    internal static void Release(DbId obj)
    {
        EmitterSim.HostReset();
        if (EmitterSim.Armed || EmitterSim.HostParticleCount != 0 ||
            !EmitterSim.ChunkQueueIdle || !Particles.CapturesReleased)
            throw new InvalidDataException("Particle state survived the world.");
        if (!obj.IsNull) ObjectSlots.DestroyRecord(obj);
        Console.WriteLine("CX emitter area release verified");
    }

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

// Read-only observations compiled into this check alone.
internal static unsafe partial class EmitterSim
{
    internal static int ObservedFrame => _frame;

    internal static bool CheckBrazierSource(DbId obj)
    {
        int live = 0;
        for (int i = 0; i < _tabN; ++i)
        {
            ref var slot = ref _tab[i];
            if (slot.Part < 0 || slot.Live <= 0 || SceneDb.PartObj[slot.Part] != obj) continue;
            var tex = new TexId(slot.Tex);
            if (!TexRegistry.Valid(tex) || !TexRegistry.Resident(tex)) return false;
            live += slot.Live;
        }
        return live > 0;
    }
}

internal static unsafe partial class Particles
{
    internal static bool CapturesReleased => _st.TabN == 0 && _st.OrderN == 0 && _st.DrawN == 0;
}
