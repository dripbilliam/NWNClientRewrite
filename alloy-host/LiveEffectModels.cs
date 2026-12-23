using System.Numerics;
using System.Text;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // An effect may have several models, each with its own native lifetime.
    private readonly Dictionary<int, DbId> _effectModels = [];

    internal DbId EffectObject(int serial)
    {
        if (!_effectModels.TryGetValue(serial, out var obj) || !SceneDb.Objects.Valid(obj) ||
            Facade.ObjectShell(obj) == 0 || SceneDb.ObjModel[obj.Index] == null ||
            (!SceneDb.ObjScene[obj.Index].IsNull && SceneDb.ObjScene[obj.Index] != Scene))
            throw new InvalidDataException($"Missing or stale CX effect model {serial}.");
        return obj;
    }

    internal unsafe void EffectModel(int serial, string model)
    {
        if (serial <= 0) throw new ArgumentOutOfRangeException(nameof(serial));
        if (model.Length == 0)
        {
            if (!_effectModels.ContainsKey(serial)) return;
            DbId prior = EffectObject(serial);
            ReleaseEffectAnchor(prior);
            StopEffect(prior);
            _effectModels.Remove(serial);
            DestroyModelObject(prior);
            return;
        }
        if (_effectModels.ContainsKey(serial) || string.IsNullOrWhiteSpace(model) ||
            model.AsSpan().IndexOfAny('.', '/', '\\') >= 0 || model.Contains('\0'))
            throw new InvalidDataException($"Invalid or duplicate effect model {serial} ({model}).");
        nint shell;
        fixed (byte* key = Encoding.UTF8.GetBytes(model + "\0")) shell = LiveClient.NewAurObject((nint)key, 0, 0);
        if (shell == 0) throw new InvalidDataException($"CX refused effect {model}.mdl.");
        DbId obj = Facade.ObjectId(shell);
        if (!SceneDb.Objects.Valid(obj)) throw new InvalidDataException($"Invalid CX effect {model}.mdl.");
        try
        {
            RequireActorModel(obj);
            ListenEffect(serial, obj);
            _effectModels.Add(serial, obj);
        }
        catch
        {
            StopEffect(obj);
            DestroyModelObject(obj);
            throw;
        }
    }

    private (DbId Owner, int Part) EffectAnchor(uint parent, int piece, int parentEffect, string part)
    {
        if (parentEffect < 0 || (parentEffect != 0 && parent != GroundMarker) ||
            (parent == GroundMarker && piece != 0) || part.Contains('\0'))
            throw new InvalidDataException("Invalid CX effect anchor.");
        DbId owner;
        if (parentEffect != 0) owner = EffectObject(parentEffect);
        else if (parent == GroundMarker)
        {
            if (part.Length != 0) throw new InvalidDataException("An unbound effect cannot name an anchor.");
            return (default, -1);
        }
        else
        {
            owner = AnimationOwner(parent, piece, out var actor);
            if (actor is { AdmissionOpen: true } || SceneDb.ObjScene[owner.Index] != Scene)
                throw new InvalidDataException($"Unplaced effect owner {parent}:{piece}.");
            if (actor == null) RequirePlacementShell(owner, parent);
        }
        int at = ObjectSlots.PartByName(owner, part);
        if (at < 0 || !SceneDb.Parts.LiveAt(at) || Facade.ObjectShell(owner) == 0 ||
            (piece != 0 && SceneDb.PartObj[at] != owner))
            throw new InvalidDataException($"Missing effect anchor '{part}' on {owner.Value}.");
        return (owner, at);
    }

    internal void EffectPose(int serial, Vector3 position, Quaternion rotation, float scale, bool visible,
        uint parent, int piece, int parentEffect, string part, int mode)
    {
        DbId obj = EffectObject(serial);
        if (mode is not (0 or 3) || !float.IsFinite(position.LengthSquared()) ||
            !float.IsFinite(rotation.LengthSquared()) || rotation.LengthSquared() < 1e-8f ||
            !float.IsFinite(scale) || scale <= 0)
            throw new InvalidDataException($"Invalid CX effect pose {serial}.");
        if (!visible) { HideEffect(obj); return; }
        var (owner, at) = EffectAnchor(parent, piece, parentEffect, part);
        for (DbId up = owner; !up.IsNull; up = SceneDb.ObjAttachTo[up.Index])
            if (up == obj || !SceneDb.Objects.Valid(up))
                throw new InvalidDataException($"Cyclic or stale CX effect anchor {serial}.");

        nint shell = Facade.ObjectShell(obj);
        int i = obj.Index;
        if (SceneDb.ObjScale[i] != scale && ObjectSlots.ApplyScale(obj, shell, scale, 0) == 0)
            throw new InvalidDataException($"CX refused scale for effect {serial}.");
        if (owner.IsNull)
        {
            if (!SceneDb.ObjAttachTo[i].IsNull) ObjectSlots.Detach(obj);
            Facade.SetXform(obj, shell, position, Quaternion.Normalize(rotation));
            if (SceneDb.ObjScene[i] != Scene) ObjectSlots.JoinScene(obj, shell, Scene, RequireSceneFacade());
        }
        else
        {
            if (SceneDb.ObjAttachTo[i] != owner || SceneDb.ObjAttachPart[i] != at || SceneDb.ObjAttachMode[i] != mode)
                ObjectSlots.AttachAt(obj, shell, owner, at, ObjectSlots.Mode(mode));
            // No-orientation riders take their own rotation after the initial snap.
            if (mode == 3) Facade.SetXform(obj, shell, SceneDb.ObjPos[i], Quaternion.Normalize(rotation));
        }
        if (SceneDb.ObjScene[i] != (owner.IsNull ? Scene : SceneDb.ObjScene[owner.Index]))
            throw new InvalidOperationException($"CX did not place effect {serial}.");
        DbAnim.ComposeFor(obj);
    }

    internal void EffectReference(int serial, uint parent, int piece, int parentEffect, string part)
    {
        DbId obj = EffectObject(serial);
        var (owner, _) = EffectAnchor(parent, piece, parentEffect, part);
        ReattachEffect(obj, owner, part);
    }

    private static unsafe void ReattachEffect(DbId obj, DbId owner, string part)
    {
        nint shell = Facade.ObjectShell(obj);
        var reattach = (delegate* unmanaged<nint, nint, nint, void>)GobSlot(shell, 43);
        fixed (byte* name = Encoding.UTF8.GetBytes(part + "\0"))
            reattach(shell, owner.IsNull ? 0 : Facade.ObjectShell(owner), (nint)name);
        DbAnim.ComposeFor(obj);
    }

    private static void HideEffect(DbId obj)
    {
        if (!SceneDb.ObjAttachTo[obj.Index].IsNull) ObjectSlots.Detach(obj);
        ObjectSlots.JoinScene(obj, Facade.ObjectShell(obj), default, 0);
    }

    // The rider is independently owned. Its own children move with it. A beam's
    // reference instance belongs to the beam even when it rides another target.
    private void ReleaseEffectAnchor(DbId parent)
    {
        if (_effectModels.Count == 0 || SceneDb.FirstRider(parent.Index) == 0) return;
        foreach (var obj in _effectModels.Values)
        {
            if (obj == parent) continue;
            if (SceneDb.ObjAttachTo[obj.Index] == parent) HideEffect(obj);
            foreach (var child in SceneDb.Pieces(obj))
            {
                if (SceneDb.ObjAttachTo[child.Index] != parent) continue;
                ReattachEffect(obj, default, "");
                break;
            }
        }
    }

    private void ClearEffectModels()
    {
        foreach (int serial in _effectModels.Keys) EffectModel(serial, "");
    }
}
