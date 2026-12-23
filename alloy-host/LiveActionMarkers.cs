using System.Numerics;
using System.Runtime.InteropServices;
using System.Text;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int ActionMarker(int generation, long serial, byte* model, long target, double x, double y, double z)
    {
        try
        {
            CurrentArea(generation, target).ActionMarker(serial, Text(model), (uint)target,
                new Vector3((float)x, (float)y, (float)z));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    // Widget serials start at zero. The local destination marker has its own
    // lifetime (-1). Neither a widget nor its artwork is a pickable game ID.
    private const uint GroundMarker = 0x7f000000;
    private readonly Dictionary<long, (DbId Object, DbId Parent, string Model)> _actionMarkers = [];

    private void RemoveActionMarker(long serial)
    {
        if (_actionMarkers.Remove(serial, out var prior)) DestroyModelObject(prior.Object);
    }

    private void ClearActionMarkers(DbId parent = default)
    {
        if (_actionMarkers.Count == 0) return;
        foreach (var (serial, marker) in _actionMarkers)
            if (parent.IsNull || marker.Parent == parent) RemoveActionMarker(serial);
    }

    internal unsafe void ActionMarker(long serial, string model, uint target, Vector3 point)
    {
        if (serial < -1 || !float.IsFinite(point.LengthSquared()))
            throw new InvalidDataException("Invalid action marker input.");
        if (model.Length == 0) { RemoveActionMarker(serial); return; }
        DbId owner = default;
        int root = -1;
        if (target != GroundMarker)
        {
            owner = AnimationOwner(target, 0, out var actor);
            if (serial < 0 || actor == null || actor.IsItem || actor.AdmissionOpen ||
                SceneDb.ObjScene[owner.Index] != Scene || SceneDb.ObjPartCount[owner.Index] <= 0)
                throw new InvalidDataException("Missing action marker owner.");
            root = SceneDb.ObjPartFirst[owner.Index];
        }

        if (_actionMarkers.TryGetValue(serial, out var prior) && prior.Model == model && prior.Parent == owner)
        {
            // A new walk click replays the same physical model, even at the
            // same destination. Repositioning a queue widget preserves its run.
            if (owner.IsNull)
            {
                Facade.SetXform(prior.Object, Facade.ObjectShell(prior.Object), point, Quaternion.Identity);
                if (serial == -1) StartMarker(prior.Object);
                DbAnim.ComposeFor(prior.Object);
            }
            return;
        }

        nint shell;
        fixed (byte* name = Encoding.UTF8.GetBytes(model + "\0")) shell = LiveClient.NewAurObject((nint)name, 0, 0);
        if (shell == 0) throw new InvalidDataException($"CX refused action marker {model}.mdl.");
        DbId obj = Facade.ObjectId(shell);
        if (!SceneDb.Objects.Valid(obj)) throw new InvalidDataException($"Missing CX action marker {model}.mdl.");
        try
        {
            if (owner.IsNull)
            {
                Facade.SetXform(obj, shell, point, Quaternion.Identity);
                ObjectSlots.JoinScene(obj, shell, Scene, RequireSceneFacade());
            }
            else ObjectSlots.AttachAt(obj, shell, owner, root, ObjectSlots.Mode(0));
            if (SceneDb.ObjScene[obj.Index] != Scene)
                throw new InvalidDataException($"Unattached CX action marker {model}.mdl.");
            StartMarker(obj);
            DbAnim.ComposeFor(obj);
            RemoveActionMarker(serial);
            _actionMarkers.Add(serial, (obj, owner, model));
        }
        catch
        {
            DestroyModelObject(obj);
            throw;
        }
    }

    private static void StartMarker(DbId obj)
    {
        // Custom artwork can also be a static model without a default clip.
        var active = DbAnim.GetAnimation(obj, "default", out _, out float length);
        if (length < 0) return;
        if (active != 0) PlayAnimation(obj, "", 1, 0, 0);
        PlayAnimation(obj, "default", 1, 0, 0);
    }
}
