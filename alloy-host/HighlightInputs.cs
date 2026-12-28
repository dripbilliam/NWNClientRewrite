using System.Numerics;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using Claims = CX.Alloy.Highlight;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // The engine's five CNWCAnimBase channels arrive together. ClaimDecision
    // owns priority and whether this refresh touches the scene at all.
    internal static bool PublishHighlight(DbId scene, DbId root, ReadOnlySpan<Vector3> colours,
                                         ReadOnlySpan<int> active, ReadOnlySpan<int> glow)
    {
        if (!SceneDb.Scenes.Valid(scene) || !SceneDb.Objects.Valid(root) || SceneDb.ObjScene[root.Index] != scene)
            throw new InvalidOperationException("Missing or stale highlight placement.");
        if (active.Length is not (0 or 5) || glow.Length != active.Length || colours.Length != active.Length ||
            active.ContainsAnyExcept(0, 1) || glow.ContainsAnyExcept(0, 1))
            throw new ArgumentException("Invalid CX highlight channels.");
        foreach (var rgb in colours)
            if (!float.IsFinite(rgb.X) || !float.IsFinite(rgb.Y) || !float.IsFinite(rgb.Z))
                throw new ArgumentException("Invalid CX highlight colour.");

        if (Claims.ClaimDecision(active, glow, Claims.HlChannels, out int win, out bool claim))
        {
            if (win < 0) WithdrawHighlight(scene, root);
            else
            {
                // Static placements borrow the same shell as camera follow.
                Claims.SetClaim(PlacementShell(scene, root), claim);
                DbScene.AddHighlight(scene, root, colours[win]);
            }
        }
        return SceneDb.SceneHighlights[scene.Index]?.IndexOf(root) >= 0;
    }

    private static void WithdrawHighlight(DbId scene, DbId root)
    {
        nint shell = Facade.ObjectShell(root);
        if (shell != 0) Claims.SetClaim(shell, false);
        DbScene.RemoveHighlight(scene, root);
    }
}
