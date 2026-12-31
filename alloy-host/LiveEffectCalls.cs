using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Alloy.Mdl;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int EffectPrefetch(int generation, byte* model)
    {
        try
        {
            CurrentArea(generation, 0);
            string name = Text(model);
            using var prefetch = WorkTrace.Begin("resource.model.prefetch", resource: name);
            ModelCache.Prefetch(name);
            return 0;
        }
        catch (Exception e) { return Fail(e); }
    }

    [UnmanagedCallersOnly]
    public static int EffectModel(int generation, int serial, byte* model)
    {
        try { CurrentArea(generation, 0).EffectModel(serial, Text(model)); return 0; }
        catch (Exception e) { return Fail(e); }
    }

    [UnmanagedCallersOnly]
    public static int EffectCurves(int generation, int serial, byte* declaration, nint owner,
        delegate* unmanaged<nint, int, float*, int> sample, delegate* unmanaged<nint, int> release)
    {
        try
        {
            var area = CurrentArea(generation, 0);
            if (declaration == null || VisualXform.Size != 640 || sample == null || release == null)
                throw new InvalidDataException("Invalid effect transform inputs.");
            area.BindEffectCurves(serial, (nint)declaration, new NuiCurveOwner(owner, sample, release));
            return 0;
        }
        catch (Exception e) { return Fail(e); }
    }

    [UnmanagedCallersOnly]
    public static int EffectPose(int generation, int serial, double x, double y, double z,
        double w, double qx, double qy, double qz, double scale, int visible, long parent, int piece,
        int parentEffect, byte* part, int mode)
    {
        try
        {
            CurrentArea(generation, parent).EffectPose(serial, new((float)x, (float)y, (float)z),
                new((float)qx, (float)qy, (float)qz, (float)w), (float)scale, Flag(visible), (uint)parent,
                piece, parentEffect, Text(part), mode);
            return 0;
        }
        catch (Exception e) { return Fail(e); }
    }

    [UnmanagedCallersOnly]
    public static int EffectReference(int generation, int serial, long parent, int piece, int parentEffect, byte* part)
    {
        try
        {
            CurrentArea(generation, parent).EffectReference(serial, (uint)parent, piece, parentEffect, Text(part));
            return 0;
        }
        catch (Exception e) { return Fail(e); }
    }

    [UnmanagedCallersOnly]
    public static int EffectPlay(int generation, int serial, byte* clip, double speed, int flags, double time)
    {
        try
        {
            var area = CurrentArea(generation, 0);
            var obj = area.EffectObject(serial);
            if (!LiveArea.RequestEffectAnimation(obj, clip, (float)speed, flags, (float)time))
                LiveArea.PlaybackMiss(obj, Text(clip), flags);
            return 0;
        }
        catch (Exception e) { return Fail(e); }
    }

    [UnmanagedCallersOnly]
    public static int EffectInfo(int generation, int serial, byte* clip, float* info)
    {
        try
        {
            if (info == null) throw new ArgumentNullException(nameof(info));
            DbAnim.GetAnimation(CurrentArea(generation, 0).EffectObject(serial), Text(clip), out info[0], out info[1]);
            return 0;
        }
        catch (Exception e) { return Fail(e); }
    }

    [UnmanagedCallersOnly]
    public static int EffectAdvance(int generation, int serial, double seconds)
    {
        try
        {
            if (!float.IsFinite((float)seconds) || seconds < 0) throw new ArgumentOutOfRangeException(nameof(seconds));
            DbAnim.AnimateObject(CurrentArea(generation, 0).EffectObject(serial), (float)seconds);
            return 0;
        }
        catch (Exception e) { return Fail(e); }
    }

    [UnmanagedCallersOnly]
    public static int EffectPart(int generation, int serial, byte* part, int world, float* pose)
    {
        try
        {
            if (pose == null || part == null) throw new ArgumentNullException();
            var obj = CurrentArea(generation, 0).EffectObject(serial);
            return LiveArea.ReadEffectPart(obj, (nint)part, Flag(world), pose);
        }
        catch (Exception e) { return Fail(e); }
    }

    [UnmanagedCallersOnly]
    public static int EffectSetPart(int generation, int serial, byte* part,
        double x, double y, double z, double w, double qx, double qy, double qz, int resetWorld)
    {
        try
        {
            if (part == null) throw new ArgumentNullException(nameof(part));
            var obj = CurrentArea(generation, 0).EffectObject(serial);
            LiveArea.WriteEffectPart(obj, (nint)part, new((float)x, (float)y, (float)z),
                new((float)qx, (float)qy, (float)qz, (float)w), Flag(resetWorld));
            return 0;
        }
        catch (Exception e) { return Fail(e); }
    }

    [UnmanagedCallersOnly]
    public static int EquipmentColour(int generation, long id, int piece, double r, double g, double b)
    {
        try
        {
            Vector3 rgb = new((float)r, (float)g, (float)b);
            if (piece <= 0 || !float.IsFinite(rgb.LengthSquared()))
                throw new InvalidDataException("Invalid held model colour.");
            var obj = CurrentArea(generation, id).AnimationOwner((uint)id, piece);
            nint shell = Facade.ObjectShell(obj);
            ObjectSlots.Shift(obj, shell, shell, rgb, SceneDb.ObjTint[obj.Index].W, false, false, 0);
            return 0;
        }
        catch (Exception e) { return Fail(e); }
    }

    // NWN's existing equipment owner selects its active colour scope.
    [UnmanagedCallersOnly]
    public static int EffectColour(int generation, int serial, int scope, double r, double g, double b)
    {
        try
        {
            var obj = CurrentArea(generation, 0).EffectObject(serial);
            Vector3 rgb = new((float)r, (float)g, (float)b);
            if (scope is < -1 or > 4 || !float.IsFinite(rgb.LengthSquared()))
                throw new InvalidDataException("Invalid weapon effect colour.");
            var shell = Facade.ObjectShell(obj);
            ObjectSlots.Shift(obj, shell, shell, scope < 0 ? Vector3.One : rgb, 1, false, true, 0);
            return 0;
        }
        catch (Exception e) { return Fail(e); }
    }

    [UnmanagedCallersOnly]
    public static int EffectResetTextures(int generation, byte* resource)
    {
        try
        {
            CurrentArea(generation, 0);
            string name = Text(resource);
            if (string.IsNullOrWhiteSpace(name)) throw new InvalidDataException("Missing texture name.");
            using var reset = WorkTrace.Begin("resource.texture.reset", resource: name);
            OwnedTextures.InvalidateWarm([name]);
#if NWNANALOG_STANDALONE
            AreaLightInputs.ResetTexture(name);
#else
            TexRegistry.QueueResetMany([name]);
#endif
            TexLoad.InvalidateLoose();
            return 0;
        }
        catch (Exception e) { return Fail(e); }
    }

    // A cast may retire its own model when donefade fires. Drain after CX's
    // animation walk, never from inside the Gob listener.
    [UnmanagedCallersOnly]
    internal static void EffectEvent(nint self, nint name, nint data)
    {
        if (_area is not { } area || name == 0) return;
        try
        {
            if (string.Equals(Marshal.PtrToStringUTF8(name), "donefade", StringComparison.OrdinalIgnoreCase))
                area.EffectDoneFade(self);
        }
        catch (Exception e) { area.EventFailure ??= e; }
    }

    [UnmanagedCallersOnly]
    public static int EffectFades(int generation, int* serial)
    {
        try
        {
            if (serial == null) throw new ArgumentNullException(nameof(serial));
            *serial = CurrentArea(generation, 0).NextEffectFade();
            return 0;
        }
        catch (Exception e) { return Fail(e); }
    }
}

internal sealed partial class LiveArea
{
    private readonly Dictionary<DbId, (int Serial, nint Handle)> _effectListeners = [];
    private readonly Queue<DbId> _effectFades = [];
    private readonly Dictionary<DbId, NuiCurveOwner> _effectCurves = [];
    internal int EffectCount => _effectModels.Count;
    internal int VisibleEffectCount => _effectModels.Values.Count(obj => SceneDb.ObjScene[obj.Index] == Scene);
    internal int EffectListenerCount => _effectListeners.Count;
    internal int EffectCurveCount => _effectCurves.Count;

    internal void BindEffectCurves(int serial, nint declaration, NuiCurveOwner curves) =>
        BindEffectCurves(EffectObject(serial), declaration, curves);

    private void BindEffectCurves(DbId obj, nint declaration, NuiCurveOwner curves)
    {
        _effectCurves.Add(obj, curves);
        try { curves.Bind(Facade.ObjectShell(obj), declaration); }
        catch { _effectCurves.Remove(obj); throw; }
    }

    private unsafe void ListenEffect(int serial, DbId obj)
    {
        nint shell = Facade.ObjectShell(obj);
        var register = (delegate* unmanaged<nint, nint, nint, nint, nint>)GobSlot(shell, 11);
        nint cb = (nint)(delegate* unmanaged<nint, nint, nint, void>)&LiveClient.EffectEvent;
        nint handle = register(shell, cb, 0, 0);
        if (handle == 0) throw new InvalidOperationException("CX refused an effect listener.");
        _effectListeners.Add(obj, (serial, handle));
    }

    private unsafe void StopEffect(DbId obj)
    {
        if (_effectCurves.Remove(obj, out var curves)) curves.Dispose();
        if (!_effectListeners.Remove(obj, out var listener)) return;
        nint shell = Facade.ObjectShell(obj);
        ((delegate* unmanaged<nint, nint, void>)GobSlot(shell, 83))(shell, listener.Handle);
        if (_effectListeners.Count == 0) _effectFades.Clear();
    }

    internal void EffectDoneFade(nint shell)
    {
        var obj = Facade.ObjectId(shell);
        if (_effectListeners.ContainsKey(obj) && Facade.ObjectShell(obj) == shell) _effectFades.Enqueue(obj);
    }

    internal int NextEffectFade()
    {
        foreach (var curves in _effectCurves.Values) curves.RequireValid();
        while (_effectFades.TryDequeue(out var obj))
            if (_effectListeners.TryGetValue(obj, out var listener)) return listener.Serial;
        return 0;
    }

    internal static unsafe int ReadEffectPart(DbId obj, nint part, bool world, float* pose)
    {
        nint shell = Facade.ObjectShell(obj);
        var get = (delegate* unmanaged<nint, nint, EVec*, EQuat*, int>)GobSlot(shell, world ? 40 : 42);
        EVec v;
        EQuat q;
        if (get(shell, part, &v, &q) == 0) return 2;
        pose[0] = v.X; pose[1] = v.Y; pose[2] = v.Z;
        pose[3] = q.W; pose[4] = q.X; pose[5] = q.Y; pose[6] = q.Z;
        return 0;
    }

    internal static unsafe void WriteEffectPart(DbId obj, nint part, Vector3 point, Quaternion rotation, bool resetWorld)
    {
        nint shell = Facade.ObjectShell(obj);
        if (resetWorld)
        {
            var get = (delegate* unmanaged<nint, nint, EVec*, EQuat*, int>)GobSlot(shell, 40);
            EVec position;
            if (get(shell, part, &position, null) == 0) throw new InvalidDataException("Missing world effect part.");
            point = position.V;
            rotation = Quaternion.Identity;
        }
        if (!float.IsFinite(point.LengthSquared()) || !float.IsFinite(rotation.LengthSquared()) || rotation.LengthSquared() == 0)
            throw new InvalidDataException("Invalid effect part pose.");
        var set = (delegate* unmanaged<nint, nint, EVec, EQuat, int>)GobSlot(shell, resetWorld ? 39 : 41);
        if (set(shell, part, EVec.From(point), EQuat.From(rotation)) == 0)
            throw new InvalidDataException("CX refused an effect part pose.");
    }
}
