using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal static unsafe partial class WindowInputs
{
    // LoadArea's four Scene settings have process lifetime. DeltaT is the
    // same pinned input as FrameDelta, written once by Publish per request.
    private static readonly float[] HighlightSettings = GC.AllocateArray<float>(4, pinned: true);

    internal static void BindGlow(ExtenderLog log, DbId scene)
    {
        if (_seconds == null) throw new InvalidOperationException("No presentation clock for scene highlights.");
        HighlightSettings[0] = 0.5f; // amplitude
        HighlightSettings[1] = 1f;   // frequency
        HighlightSettings[2] = 0.3f; // intensity
        HighlightSettings[3] = 2.5f; // size
        fixed (float* input = HighlightSettings, seconds = _seconds)
            GobGlow.AttachStandalone(log, scene, input, input + 1, input + 2, input + 3, seconds);
    }
}

public static unsafe partial class LiveClient
{
    private static DbId _lastCheckedGlow;
    private static int _rejectedGlowOwners;

    private static void AttachGlow(LiveArea area)
    {
        fixed (byte* name = "fxpa_dot02\0"u8)
            ((delegate* unmanaged<nint, byte*, void>)SceneSlots.Table[38])(area.RequireSceneFacade(), name);
        if (SceneFeed.HighlightTexture(area.Scene) != "fxpa_dot02")
            throw new InvalidOperationException("CX refused the area's highlight texture.");
        WindowInputs.BindGlow(_log!, area.Scene);
        _rejectedGlowOwners = 0;
        if (Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_FUNCTIONAL_CHECK") != "1") return;

        // Exercise the live owner, then the retired generation on travel and reconnect.
        try { WindowInputs.BindGlow(_log!, area.Scene); }
        catch (InvalidOperationException) { _rejectedGlowOwners++; }
        try { GobGlow.ReleaseStandalone(_lastCheckedGlow); }
        catch (InvalidOperationException) { _rejectedGlowOwners++; }
        if (_rejectedGlowOwners != 2 || GobGlow.StandaloneScene != area.Scene)
            throw new InvalidOperationException("CX accepted a duplicate or stale glow owner.");
        _lastCheckedGlow = area.Scene;
    }

    private static object GlowStats()
    {
        DbId scene = GobGlow.StandaloneScene;
        int roots = SceneFeed.HighlightCount(scene);
        // StageGlowVk exits without staging when there are no roots.
        ReadOnlySpan<GlowRec> staged = roots == 0 ? default : GobGlow.Staged();
        uint image = GobGlow.TexName(out _, out string texture);
        return new
        {
            scene = scene.Value, roots, quads = staged.Length, texture,
            axis = staged.IsEmpty ? 0f : staged[0].AxisU.Length(),
            resident = image != 0 && VkTextures.Resident(image),
            rejectedOwners = scene.IsNull ? 0 : _rejectedGlowOwners
        };
    }

    [UnmanagedCallersOnly]
    public static int Highlight(int generation, long id, int enabled, double red, double green, double blue)
    {
        try
        {
            if (enabled is not (0 or 1)) throw new ArgumentOutOfRangeException(nameof(enabled));
            CurrentArea(generation, id).Highlight((uint)id, enabled != 0, new((float)red, (float)green, (float)blue));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    internal void Highlight(uint id, bool enabled, Vector3 colour)
    {
        if (!_props.TryGetValue(id, out var root) && _actors.TryGetValue(id, out var actor) && actor.Posed)
            root = actor.Root;
        if (!SceneDb.Objects.Valid(root) || SceneDb.ObjScene[root.Index] != Scene ||
            _unposed.Contains(root) || !float.IsFinite(colour.LengthSquared()))
            throw new InvalidOperationException($"Invalid Alloy highlight owner {id} in area {Generation}.");
        if (enabled) DbScene.AddHighlight(Scene, root, colour);
        else DbScene.RemoveHighlight(Scene, root);
    }
}
