using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    internal static void MissingViewClip(string model, string clip) =>
        _log?.Info($"CX view light {model} has no animation '{clip}'. No run started.");

    [UnmanagedCallersOnly]
    public static int ViewLight(int generation, long id, int effect, int program, byte* model, byte* clip,
        double speed, byte* anchor, byte* head, double forward, double up, int attached)
    {
        try
        {
            CurrentArea(generation, id).ViewLight((uint)id, effect, program, Text(model), Text(clip),
                (float)speed, Text(anchor), Text(head), new(0, (float)forward, (float)up), Flag(attached));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int RemoveViewLight(int generation, int effect)
    {
        try { CurrentArea(generation, 0).RemoveViewLight(effect); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int FocusLighting(int generation, long controlled, int effect, Vector3* color)
    {
        try
        {
            if (color == null) throw new ArgumentNullException(nameof(color));
            *color = CurrentArea(generation, controlled).FocusLighting((uint)controlled, effect);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int BlindLights(int generation, int effect)
    {
        try { CurrentArea(generation, 0).SelectViewLight(effect); return 0; }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    // A procedural light belongs to a particular received effect, including
    // when several instances of the same program are on the same target.
    private readonly Dictionary<int, (DbId Object, int Program, DbId Parent)> _viewLights = new();

    internal void ViewLight(uint id, int effect, int program, string model, string clip, float speed,
        string anchor, string head, Vector3 offset, bool attached)
    {
        if (effect <= 0 || (uint)program >= ushort.MaxValue || string.IsNullOrWhiteSpace(model) ||
            string.IsNullOrWhiteSpace(clip) || !float.IsFinite(speed) || !float.IsFinite(offset.LengthSquared()))
            throw new InvalidDataException($"Invalid selected-view program {program} on {id}.");
        var parent = AnimationOwner(id, 0);
        if (_viewLights.TryGetValue(effect, out var current))
        {
            if (!SceneDb.Objects.Valid(current.Object) || current.Parent != parent)
                throw new InvalidOperationException($"Stale parent for view effect {effect}.");
            SyncViewLight(current.Object, parent, Scene, anchor, head, offset, attached);
            if (current.Program != program)
            {
                // Type 4 to type 4 keeps the original procedural object.
                PlayViewClip(current.Object, clip, speed);
                _viewLights[effect] = (current.Object, program, parent);
            }
            return;
        }

        // An actor replacement can retire an already detached effect.
        if (!attached) return;
        var obj = AllocateModelObject(model);
        try
        {
            int o = obj.Index;
            SceneDb.ObjScale[o] = 1f;
            SceneDb.ObjPos[o] = Vector3.Zero;
            SceneDb.ObjRot[o] = Quaternion.Identity;
            BuildObjectTree(obj);
            AttachViewLight(obj, parent, Scene, anchor, head, offset);
            PlayViewClip(obj, clip, speed);
            _viewLights.Add(effect, (obj, program, parent));
        }
        catch
        {
            DestroyModelObject(obj);
            throw;
        }
    }

    // Type 4 owns a light object independently of whether its program
    // resolves a run. Leave the object and CX queue intact on a clip miss.
    private static bool PlayViewClip(DbId obj, string clip, float speed)
    {
        if (!SceneDb.Objects.Valid(obj) || SceneDb.ObjModel[obj.Index] is not { } model || string.IsNullOrWhiteSpace(clip))
            throw new InvalidDataException("Invalid CX view light or animation name.");
        if (RequestAnimation(obj, clip, speed, 3, 0)) return true;
        if (DbAnim.GetAnimation(obj, clip, out _, out float length) != 0 || length != -1f)
            throw new InvalidOperationException($"Alloy rejected '{clip}' on {model.Name}.");
        LiveClient.MissingViewClip(model.Name, clip);
        return false;
    }

    private static void SyncViewLight(DbId rider, DbId parent, DbId scene, string anchor, string head,
        Vector3 offset, bool attached)
    {
        if (!SceneDb.Objects.Valid(rider)) throw new InvalidOperationException("Stale view light.");
        bool joined = SceneDb.ObjScene[rider.Index] == scene;
        if (attached && !joined) AttachViewLight(rider, parent, scene, anchor, head, offset);
        if (!attached && joined)
        {
            ObjectSlots.Detach(rider);
            ObjectSlots.JoinScene(rider, Facade.ObjectShell(rider), default, 0);
        }
    }

    private static void AttachViewLight(DbId rider, DbId parent, DbId scene, string anchor, string head, Vector3 offset)
    {
        int at = ObjectSlots.PartByName(parent, anchor);
        if (at < 0) throw new InvalidDataException($"View effect {rider.Value} requires {anchor} on {parent.Value}.");
        // NWN type 4 starts from its target's local head socket. CX owns
        // the part transforms, attachment, clip and light controllers.
        int source = ObjectSlots.PartByName(parent, head), root = Root(rider);
        SceneDb.PartPos[root] = offset + (source >= 0 ? SceneDb.PartPos[source] : Vector3.Zero);
        SceneDb.PartRot[root] = source >= 0 ? SceneDb.PartRot[source] : Quaternion.Identity;
        SceneDb.Touch(rider, Dirty.Anim | Dirty.Xform);
        DbAnim.PoseWritten(rider);
        ObjectSlots.AttachAt(rider, Facade.ObjectShell(rider), parent, at, ObjectSlots.Mode(0));
        if (SceneDb.ObjScene[rider.Index] != scene)
            throw new InvalidOperationException($"Unattached view effect {rider.Value} on {parent.Value}.");
    }

    // CNWCArea asks about the last submitted world. CX owns both the focus
    // and the complete light list, including the active vision effect.
    internal Vector3 FocusLighting(uint controlled, int effect)
    {
        if (controlled != ControlledId || FrameInputs.LightScene != Scene.Value)
            throw new InvalidOperationException("Focus lighting belongs to a different player or scene.");
        DbId exclude = default;
        if (effect != 0)
        {
            if (!_viewLights.TryGetValue(effect, out var view) || !_actors.TryGetValue(controlled, out var actor) ||
                view.Parent != actor.Root || !SceneDb.Objects.Valid(view.Parent) || !SceneDb.Objects.Valid(view.Object) ||
                SceneDb.ObjScene[view.Object.Index] != Scene || SceneDb.ObjAttachTo[view.Object.Index] != view.Parent)
                throw new InvalidOperationException($"No active vision light for effect {effect} on {controlled}.");
            exclude = view.Object;
        }
        return SceneFeed.LightingAt(Scene, exclude);
    }

    internal void SelectViewLight(int effect)
    {
        DbId owner = default;
        if (effect != 0)
        {
            if (!_viewLights.TryGetValue(effect, out var active) || !SceneDb.Objects.Valid(active.Object) ||
                SceneDb.ObjScene[active.Object.Index] != Scene)
                throw new InvalidDataException($"No current CX view light for effect {effect}.");
            owner = active.Object;
        }
        if (SceneDb.BlindLights != owner) SceneDb.BlindLights = owner;
    }

    internal void RemoveViewLight(int effect)
    {
        // The target can retire before the effect list receives the removal.
        if (!_viewLights.Remove(effect, out var light)) return;
        if (SceneDb.BlindLights == light.Object) SceneDb.BlindLights = default;
        DestroyModelObject(light.Object);
    }

    private void ClearViewLights(DbId parent = default)
    {
        foreach (var (effect, light) in _viewLights)
            if (parent.IsNull || light.Parent == parent)
                RemoveViewLight(effect);
    }
}
