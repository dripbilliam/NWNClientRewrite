using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    private static unsafe DbId PartyControl(string name, DbId scene, DbId parent = default, string? hook = null)
    {
        nint shell;
        byte[] key = System.Text.Encoding.UTF8.GetBytes(name + "\0");
        fixed (byte* model = key) shell = LiveClient.NewAurObject((nint)model, 0, 0);
        if (shell == 0) throw new InvalidDataException($"CX refused party control {name}.");
        var obj = Facade.ObjectId(shell);
        if (!SceneDb.Objects.Valid(obj)) throw new InvalidDataException($"Invalid CX control {name}.");
        try
        {
            if (SceneDb.ObjModel[obj.Index] == null || SceneDb.ObjPartCount[obj.Index] == 0)
                throw new InvalidDataException($"Missing party model or parts for {name}.");
            SceneDb.ObjFlags[obj.Index] |= ObjFlag.Gui;
            if (parent.IsNull)
                ObjectSlots.JoinScene(obj, shell, scene, SceneDb.SceneFacade[scene.Index]);
            else
            {
                int part = DbAnim.PartByName(parent, hook!);
                if (part < 0) throw new InvalidDataException($"Missing party anchor {hook}.");
                ObjectSlots.AttachAt(obj, shell, parent, part, ObjectSlots.Mode(0));
            }
            if (SceneDb.ObjScene[obj.Index] != scene)
                throw new InvalidDataException($"Party control {name} joined the wrong scene.");
            DbAnim.ComposeFor(obj);
            return obj;
        }
        catch
        {
            DestroyModelObject(obj);
            throw;
        }
    }

    private static Vector3 PanelHook(DbId model, string name)
    {
        int part = DbAnim.PartByName(model, name);
        if (part < 0) throw new InvalidDataException($"Missing native party hook {name}.");
        return SceneDb.PartWorld[part].Translation;
    }

    private static int SheetPart(DbId obj, string name)
    {
        int part = DbAnim.PartByName(obj, name);
        if (part < 0 || SceneDb.PartObj[part] != obj)
            throw new InvalidDataException($"Missing character sheet part {name}.");
        return part;
    }

    private static string SheetImage(int part) => SceneDb.PartTexId[part * 4] == 0
        ? "" : TexRegistry.ResrefOf(SceneDb.PartTex(part, 0));

    // Gob::SetPartPosition takes a world position. CX moves the authored hook
    // and composes the control, including any children attached to the hook.
    private static unsafe void SetSheetHookY(DbId obj, string hook, float y)
    {
        Vector3 at = PanelHook(obj, hook);
        at.Y = y;
        nint shell = Facade.ObjectShell(obj);
        var set = (delegate* unmanaged<nint, nint, EVec, EQuat, int>)GobSlot(shell, 39);
        fixed (byte* name = System.Text.Encoding.UTF8.GetBytes(hook + "\0"))
            if (set(shell, (nint)name, EVec.From(at), EQuat.Identity) == 0)
                throw new InvalidOperationException($"CX refused character sheet hook {hook}.");
        DbAnim.ComposeFor(obj);
    }
}