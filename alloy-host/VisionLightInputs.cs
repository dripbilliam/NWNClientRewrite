using System.Numerics;
using System.Text;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Services.Nui;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    internal static unsafe DbId CreateViewLight(delegate* unmanaged<nint, nint, nint, nint> create, string name,
        DbId parent, DbId scene, string anchor, string head, Vector3 offset)
    {
        if (create == null || string.IsNullOrWhiteSpace(name) || name.Contains('\0'))
            throw new InvalidDataException("Missing CX vision model or factory.");
        nint shell;
        fixed (byte* model = Encoding.UTF8.GetBytes(name + "\0")) shell = create((nint)model, 0, 0);
        var obj = Facade.ObjectId(shell);
        if (!SceneDb.Objects.Valid(obj)) throw new InvalidDataException($"Missing CX vision model {name}.");
        try
        {
            SyncViewLight(obj, parent, scene, anchor, head, offset, true);
            return obj;
        }
        catch
        {
            ObjectSlots.DestroyRecord(obj);
            throw;
        }
    }

    // Apply the new attachment states only after the incoming rider loaded.
    // Both the active world and the installed check use the viewport's scene.
    private static void AdmitListedLight(DbId model, DbId scene,
        List<(ushort Row, int Scope, DbId Rider, NuiSourceLight Input)> lights,
        ushort row, int scope, DbId rider, NuiSourceLight input, ReadOnlySpan<byte> attached)
    {
        for (int i = 0; i < lights.Count; i++)
        {
            var item = lights[i];
            SyncPreviewLight(item.Rider, model, scene, item.Input, attached[i] != 0);
        }
        lights.Add((row, scope, rider, input));
    }

#if NWNANALOG_STANDALONE
    // Use the slot that CX retained. The current physical ID can change
    // even though CX correctly kept the same model, clip and transform.
    private static void RetainPreviewLight(DbId model, DbId scene, Dictionary<int, (int Physical, DbId Rider)> lights,
        int index, NuiSourceEffect source)
    {
        if (source.Light is not { } light || !lights.TryGetValue(index, out var current)) return;
        SyncPreviewLight(current.Rider, model, scene, light, light.Attached);
        if (source.Id != current.Physical) lights[index] = (source.Id, current.Rider);
    }
#endif

    internal static void SyncPreviewLight(DbId rider, DbId parent, DbId scene,
        NuiSourceLight light, bool attached) =>
        SyncViewLight(rider, parent, scene, light.Anchor, light.Head, new(0, light.Forward, light.Up), attached);

    internal static unsafe void SyncViewLight(DbId rider, DbId parent, DbId scene, string anchor, string head,
                                             Vector3 offset, bool attached)
    {
        nint shell = Facade.ObjectShell(rider);
        if (!SceneDb.Scenes.Valid(scene) || shell == 0 || Facade.ObjectId(shell) != rider)
            throw new InvalidOperationException("Stale CX vision effect.");
        bool joined = SceneDb.ObjScene[rider.Index] == scene;
        if (!attached)
        {
            if (!joined) return;
            ReleaseVisionSelection(scene, rider);
            ObjectSlots.Detach(rider);
            ObjectSlots.JoinScene(rider, shell, default, 0);
            return;
        }
        if (!SceneDb.Objects.Valid(parent) || SceneDb.ObjScene[parent.Index] != scene)
            throw new InvalidOperationException("Stale CX vision parent.");
        if (joined && SceneDb.ObjAttachTo[rider.Index] == parent) return;
        if (!SceneDb.ObjScene[rider.Index].IsNull && !joined)
            throw new InvalidOperationException("Unexpected CX vision scene.");
        if (anchor.Contains('\0') || head.Contains('\0'))
            throw new InvalidDataException("Invalid vision attachment name.");
        // Type 4 takes its offset from the target's head socket in local space.
        // The real CX parent and child own the attachment and pose.
        nint owner = PlacementShell(scene, parent);
        if (Facade.ObjectId(owner) != parent) throw new InvalidOperationException("Invalid CX vision parent shell.");
        Vector3 position = offset;
        var rotation = EQuat.Identity;
        var get = (delegate* unmanaged<nint, nint, EVec*, EQuat*, int>)GobSlot(owner, 42);
        EVec socket;
        fixed (byte* name = Encoding.UTF8.GetBytes(head + "\0"))
            if (get(owner, (nint)name, &socket, &rotation) != 0) position += socket.V;
        var set = (delegate* unmanaged<nint, nint, EVec, EQuat, int>)GobSlot(shell, 41);
        if (set(shell, 0, EVec.From(position), rotation) == 0)
            throw new InvalidDataException("CX refused the vision effect pose.");
        AttachLight(shell, owner, Encoding.UTF8.GetBytes(anchor + "\0"));
        if (SceneDb.ObjScene[rider.Index] != scene || SceneDb.ObjAttachTo[rider.Index] != parent)
            throw new InvalidOperationException($"Unattached view effect {rider.Value} on {parent.Value}.");
    }

    internal static unsafe void SetPreviewIllumination(DbId model, Vector3 rgb)
    {
        nint shell = Facade.ObjectShell(model);
        ((delegate* unmanaged<nint, EVec, int, void>)GobSlot(shell, 49))(shell, EVec.From(rgb), 1);
    }

    internal static unsafe void SetPreviewTint(DbId model, Vector3 tint, float alpha)
    {
        nint shell = Facade.ObjectShell(model);
        ((delegate* unmanaged<nint, EVec, float, int, void>)GobSlot(shell, 48))(shell, EVec.From(tint), alpha, 1);
    }

    internal static unsafe void SetVisionSelection(DbId scene, DbId owner)
    {
        // The scene is still live while its actors retire during area teardown.
        if (!SceneDb.Scenes.Valid(scene)) throw new InvalidOperationException("Stale CX vision scene.");
        nint world = SceneDb.SceneFacade[scene.Index];
        nint shell = owner.IsNull ? 0 : Facade.ObjectShell(owner);
        if (world == 0 || Facade.SceneId(world) != scene || (!owner.IsNull &&
            (shell == 0 || Facade.ObjectId(shell) != owner || SceneDb.ObjScene[owner.Index] != scene ||
             !SceneDb.Objects.Valid(SceneDb.ObjAttachTo[owner.Index]) ||
             SceneDb.ObjScene[SceneDb.ObjAttachTo[owner.Index].Index] != scene)))
            throw new InvalidOperationException("Invalid CX vision selection.");
        ((delegate* unmanaged<nint, nint, void>)SceneSlots.Table[28])(world, shell);
        if (SceneFeed.BlindLights != owner) throw new InvalidOperationException("CX rejected the vision selection.");
    }

    internal static void ReleaseVisionSelection(DbId scene, DbId owner)
    {
        if (!owner.IsNull && SceneFeed.BlindLights == owner) SetVisionSelection(scene, default);
    }
}
