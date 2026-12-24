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
            claims = CX.Alloy.Highlight.ClaimCount, outline = Renderer.OutlineHighlight,
            axis = staged.IsEmpty ? 0f : staged[0].AxisU.Length(),
            resident = image != 0 && VkTextures.Resident(image),
            rejectedOwners = scene.IsNull ? 0 : _rejectedGlowOwners
        };
    }

    // The isolated DensePerf probe exercises both styles on an unchanged
    // hover. Ordinary object updates never select a rendering preference.
    [UnmanagedCallersOnly]
    public static int CheckHighlightStyle(int generation, int outline)
    {
        try
        {
            RequireOwner();
            if (_area?.Generation != generation)
                throw new InvalidOperationException("Stale highlight check.");
            Renderer.Highlight.Set(InputBit(outline) ? "outline" : "glow");
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int Highlight(int generation, long id, int enabled, double red, double green, double blue,
                                int* active, int* glow)
    {
        try
        {
            if (enabled is not (0 or 1) ||
                (enabled == 1 && (active == null || glow == null)))
                throw new ArgumentException("Invalid CX highlight inputs.");
            CurrentArea(generation, id).Highlight((uint)id, enabled != 0, new((float)red, (float)green, (float)blue),
                new ReadOnlySpan<int>(active, enabled * 5), new ReadOnlySpan<int>(glow, enabled * 5));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    internal void Highlight(uint id, bool enabled, Vector3 colour,
                            ReadOnlySpan<int> active, ReadOnlySpan<int> glow)
    {
        if (!_props.TryGetValue(id, out var root) && _actors.TryGetValue(id, out var actor) && actor.Posed)
            root = actor.Root;
        if (!SceneDb.Objects.Valid(root) || SceneDb.ObjScene[root.Index] != Scene ||
            _unposed.Contains(root) || !float.IsFinite(colour.LengthSquared()))
            throw new InvalidOperationException($"Invalid Alloy highlight owner {id} in area {Generation}.");
        if (!enabled)
        {
            ClearHighlight(root);
            return;
        }
        if (active.Length != 5 || glow.Length != 5 || active.ContainsAnyExcept(0, 1) || glow.ContainsAnyExcept(0, 1))
            throw new ArgumentException("Invalid CX highlight channels.");
        // The real record may be a scale-one terrain placement with no shell yet.
        // CX keys a claim by the same shell used for camera follow and removal.
        nint shell = RequirePlacementShell(root, id);
        if (CX.Alloy.Highlight.ClaimDecision(active, glow, CX.Alloy.Highlight.HlChannels, out _, out bool claim))
            CX.Alloy.Highlight.SetClaim(shell, claim);
        DbScene.AddHighlight(Scene, root, colour);
    }

    private void ClearHighlight(DbId root)
    {
        nint shell = Facade.ObjectShell(root);
        if (shell != 0) CX.Alloy.Highlight.SetClaim(shell, false);
        DbScene.RemoveHighlight(Scene, root);
    }
}
