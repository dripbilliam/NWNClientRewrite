using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    private static LiveArea CurrentArea(int generation, long id)
    {
        RequireOwner();
        if (_area is not { Ready: true } area || area.Generation != generation)
            throw new InvalidOperationException($"Object {id} targets an inactive area {generation}.");
        if ((ulong)id > uint.MaxValue)
            throw new ArgumentOutOfRangeException(nameof(id));
        return area;
    }

    [UnmanagedCallersOnly]
    public static int Place(int generation, long id, byte* resref, int kind)
    {
        try
        {
            CurrentArea(generation, id).Place((uint)id, Text(resref), kind);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int Pose(int generation, long id, double x, double y, double z,
                           double qx, double qy, double qz, double qw, double scale)
    {
        try
        {
            CurrentArea(generation, id).Pose((uint)id, new Vector3((float)x, (float)y, (float)z),
                new Quaternion((float)qx, (float)qy, (float)qz, (float)qw), (float)scale);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int Remove(int generation, long id)
    {
        try
        {
            CurrentArea(generation, id).Remove((uint)id);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    // Only the server ID to Alloy object identity survives publication. The
    // transform, model, parts, lights and render records live in Alloy itself.
    private readonly Dictionary<uint, DbId> _props = new();
    private readonly HashSet<DbId> _unposed = new();
    internal int PropCount => _props.Count;

    internal void Place(uint id, string resref, int kind)
    {
        if (kind is not (9 or 10) || string.IsNullOrWhiteSpace(resref) || _props.ContainsKey(id) || _actors.ContainsKey(id))
            throw new InvalidDataException($"Invalid or duplicate placement {id}, type {kind}, model '{resref}'.");
        using var placement = WorkTrace.Begin("render.prop.place", entity: id, value: kind);
        var obj = NewModelObject(resref);
        try
        {
#if NWNANALOG_STANDALONE
            SetPlacementKind(obj, kind);
#else
            if (kind == 9) _placeables.Add(obj);
#endif
            _unposed.Add(obj);
            _props.Add(id, obj);
        }
        catch
        {
            FreeProp(obj);
            throw;
        }
    }

    internal void Pose(uint id, Vector3 position, Quaternion rotation, float scale)
    {
        if (!_props.TryGetValue(id, out var obj) || !SceneDb.Objects.Valid(obj))
            throw new InvalidDataException($"Pose for missing Alloy object {id}.");
        if (SceneDb.HitObjStatic[obj.Index])
            throw new InvalidDataException($"Area scenery {id} cannot receive a dynamic pose.");
        bool initial = _unposed.Contains(obj);
        try
        {
            if (!float.IsFinite(position.LengthSquared()) || !float.IsFinite(rotation.LengthSquared()) ||
                rotation.LengthSquared() < 1e-8f || !float.IsFinite(scale) || scale <= 0)
                throw new InvalidDataException($"Invalid world pose for object {id}.");
            int o = obj.Index;
            var turn = Quaternion.Normalize(rotation);
            if (!initial && SceneDb.ObjPos[o] == position && SceneDb.ObjRot[o] == turn &&
                SceneDb.ObjScale[o] == scale)
            {
                if (_placementVisuals.ContainsKey(obj)) DbAnim.ComposeFor(obj);
                return;
            }
            nint shell = Facade.ObjectShell(obj);
            if (shell == 0) throw new InvalidOperationException($"Lost CX placement {id}.");
            if ((initial || SceneDb.ObjScale[o] != scale) && ObjectSlots.ApplyScale(obj, shell, scale, 0) == 0)
                throw new InvalidDataException($"CX refused the scale of placement {id}.");
            Facade.SetXform(obj, shell, position, turn);
            if (initial) ObjectSlots.JoinScene(obj, shell, Scene, SceneDb.SceneFacade[Scene.Index]);
            DbAnim.ComposeFor(obj);
            if (initial) _unposed.Remove(obj);
        }
        catch when (initial)
        {
            _props.Remove(id);
            FreeProp(obj);
            throw;
        }
    }

    internal void PrepareProps()
    {
        if (_unposed.Count != 0)
            throw new InvalidOperationException($"Missing initial pose for {_unposed.Count} Alloy objects.");
    }

    // Diagnostic only. Count actual mesh arena ranges attached to live object
    // parts, including off-camera geometry. This is not a visibility estimate.
    internal int ResidentPropParts()
    {
        int count = 0;
        foreach (var obj in _props.Values)
        {
            if (!SceneDb.Objects.Valid(obj) || SceneDb.ObjScene[obj.Index] != Scene) continue;
            int first = SceneDb.ObjPartFirst[obj.Index], end = first + SceneDb.ObjPartCount[obj.Index];
            for (int p = first; p < end; p++)
            {
                int recipe = SceneDb.PartRecipe[p], slot = SceneDb.PartSlot[p];
                if (recipe >= 0 && AlloyRenderer.DbSlot(slot) && AlloyRenderer._oDbPart[slot] == p &&
                    MeshArena.Draw(DrawRecipe.Range(recipe), 0, out _, out _, out int indices, out _) && indices > 0)
                    count++;
            }
        }
        return count;
    }

    internal void Remove(uint id)
    {
        if (!_props.TryGetValue(id, out var obj) || !SceneDb.Objects.Valid(obj))
            throw new InvalidDataException($"Removal for missing Alloy object {id}.");
        if (_lamps.TryGetValue(id, out var lamp) && SceneDb.Objects.Valid(lamp) && SceneDb.ObjAttachTo[lamp.Index] == obj)
            throw new InvalidOperationException($"Detach the light before removing Alloy object {id}.");
        using var removal = WorkTrace.Begin("render.prop.withdraw", entity: id, value: obj.Value);
        ClearHighlight(obj);
        // A gameplay instance can be withdrawn or replaced while the
        // terrain cell keeps its original ClientArea placement.
        if (SceneDb.HitObjStatic[obj.Index])
        {
            if (_staticProgramOwners.Contains(obj)) RestoreWorldTexture(obj, "", false);
            ReleaseEffectAnchor(obj);
            return;
        }
        _props.Remove(id);
        FreeProp(obj);
    }

    private void FreeProp(DbId obj)
    {
        ReleaseEffectAnchor(obj);
        if (_followTarget == obj) ReleaseCameraFollow();
        _unposed.Remove(obj);
        if (_placementVisuals.Remove(obj, out var curves)) curves.Dispose();
        ClearViewLights(obj);
#if !NWNANALOG_STANDALONE
        _placeables.Remove(obj);
#endif
        DbAnim.RemoveAddInAnimations(obj);
        DestroyModelObject(obj);
    }

    private void ClearProps()
    {
        foreach (var (id, obj) in _props)
        {
            using var removal = WorkTrace.Begin("render.prop.clear", entity: id, value: obj.Value);
            if (!SceneDb.HitObjStatic[obj.Index]) FreeProp(obj);
            else
            {
                // The scene owns the placement, but the extra animation
                // source must be released while its Gob is still valid.
                DbAnim.RemoveAddInAnimations(obj);
#if !NWNANALOG_STANDALONE
                _placeables.Remove(obj);
#endif
            }
        }
        if (_placementVisuals.Count != 0)
            throw new InvalidOperationException("Visual curve owners survived placement retirement.");
        _staticProgramOwners.Clear();
        _props.Clear();
    }
}
