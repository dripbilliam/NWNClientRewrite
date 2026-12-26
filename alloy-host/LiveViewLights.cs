using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    internal static void MissingViewClip(string model, string clip) =>
        _log?.Info($"CX view light {model} has no animation '{clip}'. No run started.");

    [UnmanagedCallersOnly]
    public static int ViewLightFromSource(int generation, long id, int effect, int program, byte* model, byte* clip,
        double speed, byte* anchor, byte* head, double forward, double up, int attached, nint runtime,
        delegate* unmanaged<nint, int, byte*, nint*, int> acquire,
        delegate* unmanaged<nint, int, float*, int> sample, delegate* unmanaged<nint, int> release)
    {
        try
        {
            CurrentArea(generation, id).ViewLight((uint)id, effect, program, Text(model), Text(clip),
                (float)speed, Text(anchor), Text(head), new(0, (float)forward, (float)up), Flag(attached),
                runtime, acquire, sample, release);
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
    public static int FocusLighting(int generation, long controlled, int effect, Vector3* color)
    {
        try
        {
            if (color == null) throw new ArgumentNullException(nameof(color));
            *color = CurrentArea(generation, controlled).FocusLighting((uint)controlled, effect);
            return 0;
        }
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

    internal unsafe void ViewLight(uint id, int effect, int program, string model, string clip, float speed,
        string anchor, string head, Vector3 offset, bool attached, nint runtime,
        delegate* unmanaged<nint, int, byte*, nint*, int> acquire,
        delegate* unmanaged<nint, int, float*, int> sample, delegate* unmanaged<nint, int> release)
    {
        if (effect <= 0 || (uint)program >= ushort.MaxValue || string.IsNullOrWhiteSpace(model) ||
            string.IsNullOrWhiteSpace(clip) || !float.IsFinite(speed) || !float.IsFinite(offset.LengthSquared()))
            throw new InvalidDataException($"Invalid selected-view program {program} on {id}.");
        var parent = AnimationOwner(id, 0);
        if (_viewLights.TryGetValue(effect, out var current))
        {
            if (!SceneDb.Objects.Valid(current.Object) || current.Parent != parent)
                throw new InvalidOperationException($"Stale parent for view effect {effect}.");
            if (_effectCurves.TryGetValue(current.Object, out var active)) active.RequireValid();
            SyncViewLight(current.Object, parent, Scene, anchor, head, offset, attached);
            if (current.Program != program)
            {
                // Type 4 to type 4 keeps the original procedural object.
                PlayViewClip(current.Object, clip, speed);
                active?.RequireValid();
                _viewLights[effect] = (current.Object, program, parent);
            }
            return;
        }

        // An actor replacement can retire an already detached effect.
        if (!attached) return;
        var obj = CreateViewLight(LiveClient.NewAurObject, model, parent, Scene, anchor, head, offset);
        try
        {
            // A detached light keeps this shell. Copy the physical transform
            // only on admission, before CX starts the light's animation.
            if (runtime == 0 || acquire == null || sample == null || release == null || VisualXform.Size != 640)
                throw new InvalidDataException("Missing live effect source.");
            byte* data = stackalloc byte[640];
            nint source = 0;
            int received = acquire(runtime, effect, data, &source);
            if (received == 1 && source != 0)
            {
                var curves = new NuiCurveOwner(source, sample, release);
                try { BindEffectCurves(obj, (nint)data, curves); }
                catch { curves.Dispose(); throw; }
            }
            else if (received != 0 || source != 0)
                throw new InvalidDataException($"Invalid light transform for physical effect {effect}.");
            PlayViewClip(obj, clip, speed);
            if (_effectCurves.TryGetValue(obj, out var installed)) installed.RequireValid();
            _viewLights.Add(effect, (obj, program, parent));
        }
        catch
        {
            try { StopEffect(obj); }
            finally { DestroyModelObject(obj); }
            throw;
        }
    }

    // Type 4 owns a light object independently of whether its program
    // resolves a run. Leave the object and CX queue intact on a clip miss.
    private static bool PlayViewClip(DbId obj, string clip, float speed)
    {
        if (!SceneDb.Objects.Valid(obj) || SceneDb.ObjModel[obj.Index] is not { } model || string.IsNullOrWhiteSpace(clip))
            throw new InvalidDataException("Invalid CX view light or animation name.");
        if (RequestEffectAnimation(obj, clip, speed, 3, 0)) return true;
        if (DbAnim.GetAnimation(obj, clip, out _, out float length) != 0 || length != -1f)
            throw new InvalidOperationException($"Alloy rejected '{clip}' on {model.Name}.");
        LiveClient.MissingViewClip(model.Name, clip);
        return false;
    }

    // CNWCArea asks about the last submitted world. CX owns both the focus
    // and the complete light list, including the active vision effect.
    internal Vector3 FocusLighting(uint controlled, int effect)
    {
        if (controlled != ControlledId || FrameInputs.LightScene != Scene.Value)
            throw new InvalidOperationException("Focus lighting belongs to a different player or scene.");
        DbId exclude = default;
        if (effect != 0)
        {
            if (!_viewLights.TryGetValue(effect, out var view) || !_actors.TryGetValue(controlled, out var actor) ||
                view.Parent != actor.Root || !SceneDb.Objects.Valid(view.Parent) || !SceneDb.Objects.Valid(view.Object) ||
                SceneDb.ObjScene[view.Object.Index] != Scene || SceneDb.ObjAttachTo[view.Object.Index] != view.Parent)
                throw new InvalidOperationException($"No active vision light for effect {effect} on {controlled}.");
            exclude = view.Object;
        }
        return SceneFeed.LightingAt(Scene, exclude);
    }

    internal void SelectViewLight(int effect)
    {
        DbId owner = default;
        if (effect != 0)
        {
            if (!_viewLights.TryGetValue(effect, out var active) || !SceneDb.Objects.Valid(active.Object) ||
                SceneDb.ObjScene[active.Object.Index] != Scene || SceneDb.ObjAttachTo[active.Object.Index] != active.Parent)
                throw new InvalidDataException($"No current CX view light for effect {effect}.");
            owner = active.Object;
        }
        SetVisionSelection(Scene, owner);
    }

    internal void RemoveViewLight(int effect)
    {
        // The target can retire before the effect list receives the removal.
        if (!_viewLights.TryGetValue(effect, out var light)) return;
        ReleaseVisionSelection(Scene, light.Object);
        StopEffect(light.Object);
        DestroyModelObject(light.Object);
        _viewLights.Remove(effect);
    }

    private void ClearViewLights(DbId parent = default)
    {
        foreach (var (effect, light) in _viewLights)
            if (parent.IsNull || light.Parent == parent)
                RemoveViewLight(effect);
    }
}
