using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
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
            bool joined = SceneDb.ObjScene[current.Object.Index] == Scene;
            if (attached && !joined) Attach(current.Object);
            if (!attached && joined)
            {
                ObjectSlots.Detach(current.Object);
                ObjectSlots.JoinScene(current.Object, Facade.ObjectShell(current.Object), default, 0);
            }
            if (current.Program != program)
            {
                // Type 4 to type 4 keeps the original procedural object.
                PlayAnimation(current.Object, clip, speed, 3, 0);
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
            Attach(obj);
            PlayAnimation(obj, clip, speed, 3, 0);
            _viewLights.Add(effect, (obj, program, parent));
        }
        catch
        {
            DestroyModelObject(obj);
            throw;
        }

        void Attach(DbId rider) => AttachViewLight(rider, parent, Scene, anchor, head, offset);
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
