using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Services.Nameplate;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    // A pending model and a model without the optional hook are different
    // inputs. Neither can inherit a point from an earlier tenant of the ID.
    [UnmanagedCallersOnly]
    public static int NameplateHook(int generation, long id, int kind, Vector3* point)
    {
        try
        {
            if (point == null) throw new ArgumentNullException(nameof(point));
            var area = CurrentArea(generation, id);
            if (!area.TryNameplateHook((uint)id, kind, out var rest)) return 2;
            if (!rest.HasValue) return 3;
            *point = rest.Value;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    // The engine reads a fixed height in the main model's rest pose. Ask CX
    // for that node in its original model, even after flattening or animation.
    internal bool TryNameplateHook(uint id, int kind, out Vector3? rest)
    {
        rest = null;
        DbId root;
        if (kind == NameplateNative.TypeCreature)
        {
            if (!_actors.TryGetValue(id, out var actor) || actor.IsItem || actor.AdmissionOpen || !actor.Posed)
                return false;
            root = actor.Root;
        }
        else if (kind == NameplateNative.TypePlaceable)
        {
            if (!_props.TryGetValue(id, out root) || !_placeables.Contains(root) || _unposed.Contains(root))
                return false;
        }
        else throw new ArgumentOutOfRangeException(nameof(kind));

        if (!SceneDb.Objects.Valid(root) || SceneDb.ObjScene[root.Index] != Scene ||
            SceneDb.ObjModel[root.Index] is not { } model)
            throw new InvalidDataException($"Stale CX nameplate model for {id}.");
        string hook = kind == NameplateNative.TypeCreature ? "HeadConjure" :
            (model.Name.Length > 4 ? model.Name[4..] : "") + "_head_hit";
        int node = model.Find(hook);
        if (node < 0) return true;
        Vector3 point = DbAnim.RestWorld(model, node).Translation;
        if (!float.IsFinite(point.LengthSquared()))
            throw new InvalidDataException($"Invalid {hook} rest position on {model.Name}.");
        rest = point;
        return true;
    }
}
