using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int DoorVisual(int generation, long id, byte* declaration, nint owner,
        delegate* unmanaged<nint, int, float*, int> sample, delegate* unmanaged<nint, int> release)
    {
        try
        {
            var area = CurrentArea(generation, id);
            if (declaration == null || VisualXform.Size != 640 || sample == null || release == null)
                throw new InvalidDataException("Invalid door visual inputs.");
            area.BindDoorVisual((uint)id, (nint)declaration, new NuiCurveOwner(owner, sample, release));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    private readonly Dictionary<DbId, NuiCurveOwner> _doorVisuals = [];

    // Keep the raw node for DoorFade. Slot 28 marks the object for CX's own
    // adjusted compose, including when only the channel declaration changed.
    internal unsafe void BindDoorVisual(uint id, nint declaration, NuiCurveOwner curves)
    {
        if (!_props.TryGetValue(id, out var door) || !SceneDb.Objects.Valid(door) || SceneDb.HitObjStatic[door.Index])
            throw new InvalidDataException($"Missing dynamic door {id}.");
        nint shell = Facade.ObjectShell(door);
        if (shell == 0 || Facade.ObjectId(shell) != door ||
            ((delegate* unmanaged<nint, int>)GobSlot(shell, 33))(shell) != 10)
            throw new InvalidDataException($"Invalid door owner {id}.");

        if (_doorVisuals.Remove(door, out var old)) old.Dispose();
        _doorVisuals.Add(door, curves);
        // The caller transfers its reference only on success.
        try { curves.Bind(shell, declaration); }
        catch { _doorVisuals.Remove(door); throw; }
    }
}
