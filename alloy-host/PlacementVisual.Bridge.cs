using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int PlacementVisual(int generation, long id, int kind, byte* declaration, nint owner,
        delegate* unmanaged<nint, int, float*, int> sample, delegate* unmanaged<nint, int> release)
    {
        try
        {
            var area = CurrentArea(generation, id);
            if (kind is not (9 or 10) || declaration == null || VisualXform.Size != 640 || sample == null || release == null)
                throw new InvalidDataException("Invalid placement visual inputs.");
            area.BindPlacementVisual((uint)id, kind, (nint)declaration, new NuiCurveOwner(owner, sample, release));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int PlaceablePoint(int generation, long id, double height, Vector3* point)
    {
        try
        {
            if (point == null || !float.IsFinite((float)height))
                throw new ArgumentException("Invalid placeable point.");
            var area = CurrentArea(generation, id);
            if (!area.TryPlacedWorld((uint)id, out var world)) return 2;
            if (DbAnim.ScaleOf(world) == 0) return 3;
            var anchor = Vector3.Transform(new Vector3(0, 0, (float)height), world);
            if (!float.IsFinite(anchor.LengthSquared())) throw new InvalidDataException("Invalid CX placeable point.");
            *point = anchor;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    private readonly Dictionary<DbId, NuiCurveOwner> _placementVisuals = [];

    // Keep the raw node for DoorFade and gameplay. Slot 28 marks the object
    // for CX's adjusted compose even when only the declaration changed.
    internal unsafe void BindPlacementVisual(uint id, int kind, nint declaration, NuiCurveOwner curves)
    {
        if (!_props.TryGetValue(id, out var obj) || !SceneDb.Objects.Valid(obj) || SceneDb.HitObjStatic[obj.Index])
            throw new InvalidDataException($"Missing dynamic placement {id}.");
        nint shell = Facade.ObjectShell(obj);
        if (shell == 0 || Facade.ObjectId(shell) != obj ||
            ((delegate* unmanaged<nint, int>)GobSlot(shell, 33))(shell) != kind)
            throw new InvalidDataException($"Invalid placement owner {id} for kind {kind}.");

        if (_placementVisuals.Remove(obj, out var old)) old.Dispose();
        _placementVisuals.Add(obj, curves);
        // The caller transfers its reference only on success.
        try { curves.Bind(shell, declaration); }
        catch { _placementVisuals.Remove(obj); throw; }
    }

    // Read CX's composed root for the gameplay popup and camera attachment.
    internal bool TryPlacedWorld(uint id, out Matrix4x4 world)
    {
        world = default;
        if (!_props.TryGetValue(id, out var obj) || _unposed.Contains(obj)) return false;
        if (!SceneDb.Objects.Valid(obj) || SceneDb.ObjScene[obj.Index] != Scene || !IsPlaceable(obj))
            throw new InvalidDataException($"Stale or invalid placeable {id}.");
        world = DbAnim.ObjectWorld(obj);
        if (_placementVisuals.TryGetValue(obj, out var curves)) curves.RequireValid();
        return true;
    }
}
