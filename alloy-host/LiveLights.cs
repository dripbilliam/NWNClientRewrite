using System.Numerics;
using System.Reflection;
using CX.Alloy;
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
}

internal sealed partial class LiveArea
{
    private readonly Dictionary<uint, DbId> _lamps = new();
    internal int Lamps => _lamps.Count;

    // Live-check observation only. Use the same CX lookup as SceneFeed.LightingAt
    // for both part and Lit identities. Never walk or re-evaluate light inputs.
    private static class LightCheck
    {
        internal static readonly Func<nint, DbId> Owner = typeof(SceneFeed)
            .GetMethod("LightOwner", BindingFlags.Static | BindingFlags.NonPublic, [typeof(nint)])
            ?.CreateDelegate<Func<nint, DbId>>() ?? throw new MissingMethodException(nameof(SceneFeed), "LightOwner");
    }

    internal object LocalLightOwners()
    {
        var placed = new HashSet<DbId>();
        var player = new List<object>();
        int invalid = 0;
        for (int i = 0; i < FrameInputs.LocalLightCount; ++i)
        {
            var owner = LightCheck.Owner(FrameInputs.LocalLightId[i]);
            if (FrameInputs.LightScene != Scene.Value || !SceneDb.Objects.Valid(owner) ||
                SceneDb.ObjScene[owner.Index] != Scene) { ++invalid; continue; }
            if (_lamps.ContainsValue(owner))
            {
                if (!placed.Add(owner)) ++invalid;
            }
            else if (_actors.TryGetValue(ControlledId, out var actor) &&
                     _viewLights.Values.FirstOrDefault(light => light.Object == owner) is var view &&
                     view.Object == owner && view.Parent == actor.Root)
                player.Add(new { program = view.Program, model = SceneDb.ObjModel[owner.Index]?.Name });
            else ++invalid;
        }
        return new { placed = placed.Count, player, invalid };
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

        if (_lamps.TryGetValue(id, out var obj))
        {
            if (!SceneDb.Objects.Valid(obj))
                throw new InvalidOperationException($"Stale Alloy light {id}.");
            ApplyLight(obj, parent, position, colour);
            return;
        }

        const string name = "fx_placeable01";
        obj = AllocateModelObject(name);
        try
        {
            int i = obj.Index;
            SceneDb.ObjScale[i] = 1f;
            SceneDb.ObjPos[i] = Vector3.Zero;
            SceneDb.ObjRot[i] = Quaternion.Identity;
            DbScene.JoinNew(Scene, obj);
            BuildObjectTree(obj);
            ApplyLight(obj, parent, position, colour);
            _lamps.Add(id, obj);
        }
        catch
        {
            DestroyModelObject(obj);
            throw;
        }
    }

    private static void ApplyLight(DbId obj, DbId parent, Vector3 position, Vector3 colour)
    {
        int o = obj.Index, root = Root(obj);
        var model = SceneDb.ObjModel[o] ?? throw new InvalidOperationException("Missing Alloy light model.");
        bool attached = !parent.IsNull;
        SceneDb.SetAttachTo(o, parent);
        SceneDb.SetAttachPart(o, attached ? Root(parent) : -1);
        SceneDb.ObjPos[o] = attached ? Vector3.Zero : position;
        SceneDb.PartPos[root] = model.Nodes[SceneDb.PartNode[root]].Position + (attached ? position : Vector3.Zero);
        SceneDb.Touch(obj, Dirty.Anim | Dirty.Xform);
        DbAnim.PoseWritten(obj);
        DbAnim.ComposeFor(obj);
        long applied = DbLightSet.Recoloured;
        DbLightSet.SetPartColour(obj, "AuroraLight01", colour);
        if (DbLightSet.Recoloured != applied + 1)
            throw new InvalidDataException($"Could not set the installed {model.Name} light colour.");
    }

    internal void Unlight(uint id)
    {
        if (!_lamps.Remove(id, out var obj) || !SceneDb.Objects.Valid(obj))
            throw new InvalidDataException($"Missing Alloy light {id}.");
        DestroyModelObject(obj);
    }

    private void ClearLights()
    {
        foreach (uint id in _lamps.Keys.ToArray()) Unlight(id);
    }
}
