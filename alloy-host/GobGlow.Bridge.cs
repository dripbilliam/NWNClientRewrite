#if NWNANALOG_STANDALONE
using CX.Alloy.Db;
using CX.Framework;

namespace CX.Alloy;

internal static unsafe partial class GobGlow
{
    internal static DbId StandaloneScene { get; private set; }

    internal static void AttachStandalone(ExtenderLog log, DbId scene, float* amp, float* freq,
                                          float* intensity, float* size, float* deltaT)
    {
        if (!StandaloneScene.IsNull || !_s.Off || !SceneDb.Scenes.Valid(scene) || scene != DbScene.World())
            throw new InvalidOperationException("GobGlow requires one live standalone world.");
        if (amp == null || freq == null || intensity == null || size == null || deltaT == null ||
            !FrameDelta.Ready || !float.IsFinite(*deltaT) || *deltaT < 0f)
            throw new ArgumentException("Incomplete standalone glow inputs.");
        Attach(log, amp, freq, intensity, size, deltaT);
        StandaloneScene = scene;
    }

    internal static void ReleaseStandalone(DbId scene)
    {
        if (scene.IsNull || scene != StandaloneScene)
            throw new InvalidOperationException("Wrong standalone glow owner.");
        GobGlowState s = _s;
        if (!s.Tex.IsNull) TexRegistry.Release(s.Tex);
        s.Tex = default;
        s.TexName = "";
        s.Off = true;
        s.Amp = s.Freq = s.Intensity = s.Size = s.DeltaT = null;
        s.Phase = s.Pulse = s.AlphaScale = 0f;
        s.Quads = s.Dropped = 0;
        s.Log = null;
        StandaloneScene = default;
    }
}
#endif
