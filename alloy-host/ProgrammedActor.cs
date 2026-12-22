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
            area.ReplaceActorTexture(obj, Text(name));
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
            var obj = area.AnimationOwner((uint)id, index);
            LiveArea.RestoreProgramTexture(obj, Text(bitmap), Flag(isPlt));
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
    // Only generation-checked Gob identities survive until the next
    // presentation. CX owns acquisition and can reject a texture later,
    // or restore/release the object before the worker finishes.
    private readonly HashSet<DbId> _pendingProgramTextures = new();

    internal void ReplaceActorTexture(DbId obj, string resref)
    {
        if (string.IsNullOrWhiteSpace(resref) || resref.AsSpan().IndexOfAny('.', '/', '\\') >= 0)
            throw new InvalidDataException("Invalid programmed texture.");
        // CX traverses the grafts of the original Gob itself. A material
        // may reserve slot zero, so only CX can decide which parts change.
        if (DbAnim.Grafted(obj.Index)) return;
        int count = ObjectTex.Replace(obj, null, resref);
        TexRegistry.CheckCatalogAccess();
        if (count > 0) _pendingProgramTextures.Add(obj);
    }

    internal static void RestoreProgramTexture(DbId obj, string appearance, bool plt)
    {
        if (plt && string.IsNullOrWhiteSpace(appearance))
            throw new InvalidDataException("Missing appearance palette.");
        // Restore resets to the mesh defaults. Replay the character's own
        // appearance inputs in admission order, including graft bitmaps.
        if (!DbAnim.Grafted(obj.Index)) ObjectTex.Restore(obj);
        if (appearance.Length != 0) ApplyBitmap(obj, appearance, plt);
        TexRegistry.CheckCatalogAccess();
    }

    private readonly struct ProgramTextureCheck : IPartSlots
    {
        public int At(int p, int slot)
        {
            int raw = SceneDb.PartTexId[p * PartSlots.Slots + slot];
            if (raw == 0) return 0;
            var tex = new TexId((uint)raw);
            if (TexRegistry.StateOf(tex) != TexState.Resident)
                throw new InvalidDataException($"CX programmed texture '{TexRegistry.ResrefOf(tex)}' is {TexRegistry.StateOf(tex)} on part {p}.");
            return 0;
        }

        public void Done(DbId obj, int changed) { }
    }

    private void CheckProgramTextures()
    {
        var check = default(ProgramTextureCheck);
        foreach (var obj in _pendingProgramTextures)
            PartSlots.ForEach(obj, 0, grafts: true, ref check);
        _pendingProgramTextures.Clear();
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
