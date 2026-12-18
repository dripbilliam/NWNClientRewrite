using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy.Db;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int Light(int generation, long id, int attached, double x, double y, double z,
                            double r, double g, double b)
    {
        try
        {
            if (attached is not (0 or 1)) throw new ArgumentOutOfRangeException(nameof(attached));
            CurrentArea(generation, id).Light((uint)id, attached != 0, new((float)x, (float)y, (float)z),
                new((float)r, (float)g, (float)b));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int Unlight(int generation, long id)
    {
        try { CurrentArea(generation, id).Unlight((uint)id); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int TileLights(int generation, int index, double r1, double g1, double b1,
                                 double r2, double g2, double b2)
    {
        try
        {
            RequireOwner();
            if (_area == null || generation != _area.Generation)
                throw new InvalidOperationException("No current area for the tile light palette.");
            _area.TileLights(index, new((float)r1, (float)g1, (float)b1), new((float)r2, (float)g2, (float)b2));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    private readonly Dictionary<uint, DbId> _lamps = new();
    internal int Lamps => _lamps.Count;

    internal void TileLights(int index, Vector3 first, Vector3 second)
    {
        if ((uint)index >= (uint)_cells || TileBuild.At(Scene, index % _width, index / _width) < 0 ||
            !float.IsFinite(first.LengthSquared()) || !float.IsFinite(second.LengthSquared()))
            throw new InvalidDataException($"Invalid palette for tile {index}.");
        TileBuild.SetTileLights(Scene, TileBuild.CellPos(index % _width, index / _width, 0), first, second);
    }

    private static int Root(DbId obj)
    {
        int first = SceneDb.ObjPartFirst[obj.Index], end = first + SceneDb.ObjPartCount[obj.Index];
        for (int part = first; part < end; ++part)
            if (SceneDb.PartParent[part] < 0 && SceneDb.PartObj[part] == obj) return part;
        throw new InvalidOperationException("Cannot find the Alloy model root.");
    }

    // Live placeable lights use the game's own separate FX model. Its light
    // node owns range, shadow request, priority and intensity. Only the colour
    // and offset come from the appearance and lightcolor table rows.
    internal void Light(uint id, bool attached, Vector3 position, Vector3 colour)
    {
        if (!float.IsFinite(position.LengthSquared()) || !float.IsFinite(colour.LengthSquared()))
            throw new InvalidDataException($"Invalid light for {id}.");
        DbId parent = default;
        if (attached && (!_props.TryGetValue(id, out parent) || !SceneDb.Objects.Valid(parent) || _unposed.Contains(parent)))
            throw new InvalidOperationException($"Missing root for light {id}.");

        const string name = "fx_placeable01";
        if (!_models.TryGetValue(name, out var model)) model = LoadModel(name);
        if (!_lamps.TryGetValue(id, out var obj))
        {
            obj = SceneDb.Objects.Alloc();
            if (obj.IsNull) throw new InvalidOperationException($"Alloy cannot allocate light {id}.");
            _lamps.Add(id, obj);
            int i = obj.Index;
            DbFeed.InitObject(i);
            SceneDb.ObjKindOf[i] = ObjKind.Model;
            SceneDb.ObjModel[i] = model;
            SceneDb.ObjScale[i] = 1f;
            SceneDb.ObjPos[i] = Vector3.Zero;
            SceneDb.ObjRot[i] = Quaternion.Identity;
            DbScene.JoinNew(Scene, obj);
            if (!PartTree.Build(obj, model))
                throw new InvalidOperationException($"Alloy cannot build {name}.");
            DbAnim.ObjectCreated(obj);
        }

        int o = obj.Index, root = Root(obj);
        SceneDb.SetAttachTo(o, parent);
        if (attached) SceneDb.SetAttachPart(o, Root(parent));
        else SceneDb.ObjAttachPart[o] = -1;
        SceneDb.ObjPos[o] = attached ? Vector3.Zero : position;
        SceneDb.PartPos[root] = model.Nodes[SceneDb.PartNode[root]].Position + (attached ? position : Vector3.Zero);
        SceneDb.Touch(obj, Dirty.Anim | Dirty.Xform);
        DbAnim.PoseWritten(obj);
        DbAnim.ComposeFor(obj);
        long applied = DbLightSet.Recoloured;
        DbLightSet.SetPartColour(obj, "AuroraLight01", colour);
        if (DbLightSet.Recoloured != applied + 1)
            throw new InvalidDataException($"Could not set the installed {name} light colour.");
    }

    internal void Unlight(uint id)
    {
        if (!_lamps.Remove(id, out var obj) || !SceneDb.Objects.Valid(obj))
            throw new InvalidDataException($"Missing Alloy light {id}.");
        SceneDb.SetAttachTo(obj.Index, default);
        FreeProp(obj);
    }

    private void ClearLights()
    {
        foreach (uint id in _lamps.Keys.ToArray()) Unlight(id);
    }
}
