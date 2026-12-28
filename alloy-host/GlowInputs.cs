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

    internal static void AttachGlow(ExtenderLog log, DbId scene, nint world)
    {
        if (world == 0 || !SceneDb.Scenes.Valid(scene) || SceneDb.SceneFacade[scene.Index] != world ||
            scene != DbScene.World() || !GobGlow.StandaloneScene.IsNull)
            throw new InvalidOperationException("Invalid or duplicate glow binding.");
        fixed (byte* name = "fxpa_dot02\0"u8)
            ((delegate* unmanaged<nint, byte*, void>)SceneSlots.Table[38])(world, name);
        if (SceneFeed.HighlightTexture(scene) != "fxpa_dot02")
            throw new InvalidOperationException("CX refused the area's highlight texture.");
        BindGlow(log, scene);
    }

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

    internal static void ReleaseGlow(DbId scene)
    {
        if (!GobGlow.StandaloneScene.IsNull) GobGlow.ReleaseStandalone(scene);
        if (GobGlow.TexName(out _, out string held) != 0 || held.Length != 0)
            throw new InvalidOperationException("CX retained the outgoing scene's glow texture.");
    }
}
