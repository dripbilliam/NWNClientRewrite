using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    private static DbId _lastCheckedGlow;
    private static int _rejectedGlowOwners;

    private static void AttachGlow(LiveArea area)
    {
        WindowInputs.AttachGlow(_log!, area.Scene, area.RequireSceneFacade());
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
    public static int Highlight(int generation, long id, int enabled, Vector3* colours,
                                int* active, int* glow, int* member)
    {
        try
        {
            if (enabled is not (0 or 1) || member == null ||
                (enabled == 1 && (colours == null || active == null || glow == null)))
                throw new ArgumentException("Invalid CX highlight inputs.");
            int count = enabled * 5;
            *member = CurrentArea(generation, id).Highlight((uint)id, new ReadOnlySpan<Vector3>(colours, count),
                new ReadOnlySpan<int>(active, count), new ReadOnlySpan<int>(glow, count)) ? 1 : 0;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    internal bool Highlight(uint id, ReadOnlySpan<Vector3> colours, ReadOnlySpan<int> active, ReadOnlySpan<int> glow)
    {
        if (!_props.TryGetValue(id, out var root) && _actors.TryGetValue(id, out var actor) && actor.Posed)
            root = actor.Root;
        if (_unposed.Contains(root))
            throw new InvalidOperationException($"Unposed Alloy highlight owner {id} in area {Generation}.");
        return PublishHighlight(Scene, root, colours, active, glow);
    }

    private void ClearHighlight(DbId root) => WithdrawHighlight(Scene, root);
}
