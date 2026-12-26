using System.Numerics;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // Pass the attachment name to CX. Its native slot resolves the part,
    // applies attachment flags and inherits the owner's scene.
    private static unsafe void AttachLight(nint shell, nint owner, ReadOnlySpan<byte> name)
    {
        var attach = (delegate* unmanaged<nint, nint, nint, int, nint>)GobSlot(shell, 20);
        fixed (byte* part = name)
            if (attach(shell, owner, (nint)part, 0) != shell)
                throw new InvalidDataException("CX refused the light attachment.");
    }

    private static int Root(DbId obj)
    {
        int part = ObjectSlots.PartByName(obj, "root");
        if (part < 0) throw new InvalidOperationException("Cannot find the CX model root.");
        return part;
    }

    // The session supplies the installed effect name, owner, offset and table colour.
    // CX's object factory builds the real model and retains its authored light node.
    internal static unsafe DbId CreateLamp(delegate* unmanaged<nint, nint, nint, nint> create,
                                          DbId scene, nint world, DbId parent, Vector3 position, Vector3 colour)
    {
        if (create == null) throw new InvalidOperationException("Missing CX object factory.");
        nint shell;
        fixed (byte* name = "fx_placeable01\0"u8) shell = create((nint)name, 0, 0);
        var obj = Facade.ObjectId(shell);
        if (!SceneDb.Objects.Valid(obj)) throw new InvalidDataException("Missing CX placeable lamp.");
        try
        {
            ApplyLight(scene, world, obj, parent, position, colour);
            return obj;
        }
        catch
        {
            ObjectSlots.DestroyRecord(obj);
            throw;
        }
    }

    internal static unsafe void ApplyLight(DbId scene, nint world, DbId obj, DbId parent,
                                           Vector3 position, Vector3 colour)
    {
        nint shell = Facade.ObjectShell(obj);
        if (shell == 0 || Facade.ObjectId(shell) != obj || !SceneDb.Scenes.Valid(scene) ||
            Facade.SceneId(world) != scene || (!parent.IsNull &&
                (!SceneDb.Objects.Valid(parent) || SceneDb.ObjScene[parent.Index] != scene)))
            throw new InvalidOperationException("Invalid CX lamp owner.");

        int root = Root(obj);
        var model = SceneDb.ObjModel[obj.Index] ?? throw new InvalidDataException("Missing CX lamp model.");
        var local = model.Nodes[SceneDb.PartNode[root]].Position;
        if (parent.IsNull)
        {
            if (!SceneDb.ObjAttachTo[obj.Index].IsNull) ObjectSlots.Detach(obj);
            if (SceneDb.ObjScene[obj.Index] != scene || Facade.SceneWord(shell) != world) ObjectSlots.JoinScene(obj, shell, scene, world);
            Facade.SetXform(obj, shell, position, Quaternion.Identity);
        }
        else
        {
            nint owner = PlacementShell(scene, parent);
            if (Facade.ObjectId(owner) != parent || Facade.SceneWord(owner) != world)
                throw new InvalidOperationException("Stale CX lamp parent.");
            if (SceneDb.ObjAttachTo[obj.Index] != parent)
                AttachLight(shell, owner, "root\0"u8);
            local += position;
        }
        if (SceneDb.ObjScene[obj.Index] != scene || Facade.SceneWord(shell) != world)
            throw new InvalidOperationException("CX rejected the lamp scene.");
        var set = (delegate* unmanaged<nint, nint, EVec, EQuat, int>)GobSlot(shell, 41);
        if (set(shell, 0, EVec.From(local), EQuat.From(SceneDb.PartRot[root])) == 0)
            throw new InvalidOperationException("CX rejected the lamp offset.");
        DbAnim.ComposeFor(obj);
        long applied = DbLightSet.Recoloured;
        fixed (byte* part = "AuroraLight01\0"u8)
            ((delegate* unmanaged<nint, nint, EVec, void>)GobSlot(shell, 66))(shell, (nint)part, EVec.From(colour));
        if (DbLightSet.Recoloured != applied + 1)
            throw new InvalidDataException($"Could not set the installed {model.Name} light colour.");
    }
}
