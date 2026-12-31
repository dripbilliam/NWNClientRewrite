using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int ReplaceActorTexture(int generation, long id, int index, byte* name)
    {
        try
        {
            var area = CurrentArea(generation, id);
            var obj = area.AnimationOwner((uint)id, index);
            using var change = WorkTrace.Begin("actor.texture.replace", entity: id, value: index);
            area.ReplaceWorldTexture(obj, Text(name));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int RestoreActorTexture(int generation, long id, int index, byte* bitmap, int isPlt)
    {
        try
        {
            var area = CurrentArea(generation, id);
            area.RestoreActorTexture((uint)id, index, Text(bitmap), Flag(isPlt));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int ProgrammedActorPart(int generation, long id, byte* name, double x, double y, double z)
    {
        try
        {
            CurrentArea(generation, id).ProgrammedActorPart((uint)id, Text(name), new((float)x, (float)y, (float)z));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    internal readonly ActorProgramTextures ProgramTextures = new();

    // A static Gob outlives its gameplay disclosure. Remember only which
    // disclosures owe CX a restore, never a texture, material or slot.
    private readonly HashSet<DbId> _staticProgramOwners = new();

    internal void ReplaceWorldTexture(DbId obj, string name)
    {
        if (ProgramTextures.Replace(obj, name) > 0 && SceneDb.HitObjStatic[obj.Index])
            _staticProgramOwners.Add(obj);
    }

    internal void RestoreActorTexture(uint id, int index, string bitmap, bool isPlt)
    {
        var obj = AnimationOwner(id, index, out var body);
        using var change = WorkTrace.Begin("actor.texture.restore", entity: id, value: index);
        RestoreWorldTexture(obj, bitmap, isPlt, body?.ItemPalettes?.GetValueOrDefault(obj));
    }

    internal void RestoreWorldTexture(DbId obj, string bitmap, bool isPlt, string? itemPalette = null)
    {
        ActorProgramTextures.Restore(obj, bitmap, isPlt, itemPalette);
        _staticProgramOwners.Remove(obj);
    }

    // ChunkModel keeps matching attachment points from the retiring body.
    // CX takes world positions and retains the replacement's own orientation.
    internal unsafe void ProgrammedActorPart(uint id, string name, Vector3 position)
    {
        var body = AdmittingActor(id);
        DbId root = body.Root;
        if (body.IsItem || body.Pieces.Count != 1 || body.AdmissionModel != -1 || _listeners.ContainsKey(root) ||
            !SceneDb.Scenes.Valid(Scene) || !SceneDb.Objects.Valid(root) || SceneDb.ObjScene[root.Index] != Scene ||
            SceneDb.ObjModel[root.Index] == null || SceneDb.ObjPartCount[root.Index] == 0 ||
            !string.Equals(SceneDb.ObjSeamModelName[root.Index], "c_dummy", StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException($"Actor {id} is not admitting the programmed replacement.");
        if (name.ToLowerInvariant() is not ("handconjure" or "headconjure" or "impact" or "rhand" or "lhand" or "head") ||
            !float.IsFinite(position.X) || !float.IsFinite(position.Y) || !float.IsFinite(position.Z))
            throw new InvalidDataException($"Invalid programmed actor hook {name} for {id}.");

        nint shell = Facade.ObjectShell(root);
        if (shell == 0 || Facade.ObjectId(shell) != root)
            throw new InvalidOperationException($"Missing programmed actor shell for {id}.");
        var get = (delegate* unmanaged<nint, nint, EVec*, EQuat*, int>)GobSlot(shell, 40);
        var set = (delegate* unmanaged<nint, nint, EVec, EQuat, int>)GobSlot(shell, 39);
        fixed (byte* hook = System.Text.Encoding.UTF8.GetBytes(name + "\0"))
        {
            EQuat rotation;
            if (get(shell, (nint)hook, null, &rotation) == 0) return; // Optional on c_dummy.
            if (set(shell, (nint)hook, EVec.From(position), rotation) == 0)
                throw new InvalidOperationException($"CX refused programmed actor hook {name} for {id}.");
        }
        DbAnim.ComposeFor(root);
    }
}
