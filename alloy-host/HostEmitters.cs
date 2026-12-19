using CX.Alloy.Db;

namespace CX.Alloy;

internal static unsafe partial class EmitterSim
{
    private static DbId _hostScene;
    private static int _hostThread, _hostLive, _hostParticles, _hostLost;
    private static long _hostMissingBase;

    private static void CheckHostOwner()
    {
        if (_hostThread != 0 && _hostThread != Environment.CurrentManagedThreadId)
            throw new InvalidOperationException("Alloy particles must run on the scene thread.");
        if (Armed || _dt != null)
            throw new InvalidOperationException("The Alloy emitter clock is already bound.");
    }

    private static readonly float[] HostDelta = GC.AllocateArray<float>(1, pinned: true);
    private static int _liveBefore, _particlesBefore, _lostBefore;

    // DbDrawView owns the simulation. Bind the client's clock for its whole
    // pass, including any collections between setup and the emitter walk.
    internal static void BeginHostStep(DbId scene, float delta)
    {
        CheckHostOwner();
        if (!float.IsFinite(delta) || delta < 0) throw new ArgumentOutOfRangeException(nameof(delta));
        if (!SceneDb.Scenes.Valid(scene) || (!_hostScene.IsNull && _hostScene != scene))
            throw new InvalidOperationException("Invalid or unretired Alloy emitter scene.");
        if (_hostScene.IsNull)
        {
            CX.Framework.EngineLayout.RequireParticleLayout();
            _hostThread = Environment.CurrentManagedThreadId;
            _hostScene = scene;
            _hostMissingBase = AlloyRenderer.HostMissingParticleTextures;
            _log = AlloyRenderer._log;
        }

        // Upstream counters accumulate across views and diagnostics periods.
        _liveBefore = _emitters;
        _particlesBefore = _particles;
        _lostBefore = _capLost;
        HostDelta[0] = delta;
        fixed (float* clock = HostDelta) _dt = clock;
        Armed = true;
    }

    internal static void EndHostStep()
    {
        if (_hostThread != Environment.CurrentManagedThreadId || _hostScene.IsNull)
            throw new InvalidOperationException("Only the active scene thread can release the Alloy emitter clock.");
        bool bound;
        fixed (float* clock = HostDelta) bound = Armed && _dt == clock;
        Armed = false;
        _dt = null;
        HostDelta[0] = 0f;
        if (!bound)
            throw new InvalidOperationException("The Alloy emitter clock was missing or changed during the world pass.");
        _hostLive = _emitters - _liveBefore;
        _hostParticles = _particles - _particlesBefore;
        _hostLost += _capLost - _lostBefore;
    }

    internal static void HostReset()
    {
        CheckHostOwner();
        if (_hostScene.IsNull) return;
        // Drops particle pointers and atlas references before object retirement.
        Reset();
        if (_tabN != 0 || _tables.OrderN != 0 || cxrs_emitter_pool_tab_n(_emitterPool) != 0)
            throw new InvalidOperationException("Alloy retained simulation slots after particle reset.");
        _hostScene = default;
        _hostThread = _hostLive = _hostParticles = _hostLost = 0;
        _log = null;
    }

    internal static void CheckBrazier()
    {
        string evidence = System.Text.Json.JsonSerializer.Serialize(HostStats);
        _log?.Info("Host particle check " + evidence);
        if (DbInputs.EmitterCount < 5 || _hostParticles <= 0 || AlloyRenderer.HostParticleGroups < 2 ||
            AlloyRenderer.HostMissingParticleTextures != _hostMissingBase)
            throw new InvalidOperationException("Brazier particles failed: " + evidence);
    }

    internal static object HostStats
    {
        get
        {
            CheckHostOwner();
            bool active = !_hostScene.IsNull;
            int groups = active ? AlloyRenderer.HostParticleGroups : 0;
            int additive = 0, blended = 0;
            for (int i = 0; i < groups; i++)
            {
                var group = Particles.VkGroupAt(i);
                if (group.Cls == Particles.VkAdd) additive += group.Parts;
                if (group.Cls == Particles.VkBlend) blended += group.Parts;
            }
            return new
            {
                emitters = DbInputs.EmitterCount, visible = active ? _inView : 0,
                liveEmitters = _hostLive, particles = _hostParticles,
                gpuGroups = groups, gpuParticles = groups > 0 ? Particles.VkRecords.Length : 0,
                additive, blended, lostBirths = _hostLost,
                missingTextures = active ? AlloyRenderer.HostMissingParticleTextures - _hostMissingBase : 0
            };
        }
    }
}

public sealed unsafe partial class AlloyRenderer
{
    // A frame without particles leaves the preceding upload in memory.
    internal static int HostParticleGroups => _vkPart.DrewSeq == FrameSeq - 1 ? _vkPart.DrewGroups : 0;
    internal static long HostMissingParticleTextures => _vkPart.NoTex;
}
