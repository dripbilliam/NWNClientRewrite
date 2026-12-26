#if NWNANALOG_STANDALONE
using System.Numerics;
using CX.Alloy.Db;
using CX.Framework;

namespace CX.Alloy;

// The original Install requires the game's WindManager hooks. Here scene
// animation and present supply those clock edges to CX's Tick and NewFrame.
internal static unsafe partial class AlloyWind
{
    internal static DbId StandaloneScene { get; private set; }

    internal static void AttachStandalone(ExtenderLog log, DbId scene, float* delta)
    {
        if (!Renderer.On || _armed || _origAdd != 0 || _origTimer != null || _dt != null ||
            !StandaloneScene.IsNull || !SceneDb.Scenes.Valid(scene) || DbScene.World() != scene ||
            !FrameDelta.Ready || delta == null || !float.IsFinite(*delta) || *delta < 0)
            throw new InvalidOperationException("CX wind needs one live standalone world and its frame clock.");
        ViewKnobs.Touch();
        if (!ViewKnobs.Wind.V) throw new InvalidOperationException("CX world wind is disabled.");
        Revoke();
        Fill(_fieldA);
        Fill(_fieldB);
        _log = log;
        _dt = delta;
        StandaloneScene = scene;
        _armed = true;
    }

    internal static void TuneStandalone(DbId scene, Vector3 wind, float maxYaw, float maxPitch)
    {
        if (scene.IsNull || scene != StandaloneScene || !SceneDb.Scenes.Valid(scene) ||
            scene != DbScene.World() || !float.IsFinite(wind.LengthSquared()) ||
            !float.IsFinite(maxYaw) || !float.IsFinite(maxPitch))
            throw new ArgumentException("Invalid standalone wind owner or tuning.");
        _base = wind;
        _maxYaw = maxYaw;
        _maxPitch = maxPitch;
    }

    internal static void ReleaseStandalone(DbId scene)
    {
        if (scene.IsNull || scene != StandaloneScene)
            throw new InvalidOperationException("Wrong standalone wind owner.");
        _armed = false;
        Revoke();
        _dt = null;
        _log = null;
        _base = default;
        _maxYaw = DefaultMaxYaw;
        _maxPitch = DefaultMaxPitch;
        _period = DefaultPeriod;
        StandaloneScene = default;
    }
}
#endif
