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
    }

    private static int _liveBefore, _particlesBefore, _lostBefore;

    // DbDrawView owns the simulation. Bind the client's clock for its whole
    // pass, including any collections between setup and the emitter walk.
    internal static void BeginHostStep(DbId scene, float delta)
    {
        // The first call after a reset must already belong to the window thread.
        if (!NWNAnalog.AlloyHost.WindowInputs.OwnsClock)
            throw new InvalidOperationException("Emitter step outside the frame clock thread.");
        CheckHostOwner();
        if (!float.IsFinite(delta) || delta < 0) throw new ArgumentOutOfRangeException(nameof(delta));
        if (!SceneDb.Scenes.Valid(scene) || !SceneDb.SceneIsWorld[scene.Index] ||
            (!_hostScene.IsNull && _hostScene != scene))
            throw new InvalidOperationException("Invalid or unretired Alloy emitter scene.");
        if (_hostScene.IsNull) CX.Framework.EngineLayout.RequireParticleLayout();
        BeginStandaloneStep(AlloyRenderer._log!, delta);
        if (_hostScene.IsNull)
        {
            _hostThread = Environment.CurrentManagedThreadId;
            _hostScene = scene;
            _hostMissingBase = AlloyRenderer.HostMissingParticleTextures;
        }

        // Upstream counters accumulate across views and diagnostics periods.
        _liveBefore = _emitters;
        _particlesBefore = _particles;
        _lostBefore = _capLost;
    }

    internal static void EndHostStep()
    {
        if (_hostThread != Environment.CurrentManagedThreadId || _hostScene.IsNull)
            throw new InvalidOperationException("Only the active scene thread can release the Alloy emitter clock.");
        EndStandaloneStep();
        _hostLive = _emitters - _liveBefore;
        _hostParticles = _particles - _particlesBefore;
        _hostLost += _capLost - _lostBefore;
    }

    internal static void HostReset()
    {
        CheckHostOwner();
        if (_hostScene.IsNull) return;
        // Drops particle pointers and atlas references before object retirement.
        ReleaseStandalone();
        if (_tabN != 0 || _tables.OrderN != 0 || cxrs_emitter_pool_tab_n(_emitterPool) != 0)
            throw new InvalidOperationException("Alloy retained simulation slots after particle reset.");
        _hostScene = default;
        _hostThread = _hostLive = _hostParticles = _hostLost = 0;
    }

    internal static void CheckBrazier()
    {
        string evidence = System.Text.Json.JsonSerializer.Serialize(HostStats);
        _log?.Info("Host particle check " + evidence);
        if (DbInputs.EmitterCount < 5 || _hostParticles <= 0 || AlloyRenderer.HostParticleGroups < 2 ||
            AlloyRenderer.HostMissingParticleTextures != _hostMissingBase)
            throw new InvalidOperationException("Brazier particles failed: " + evidence);
    }

    internal static bool ChunkQueueIdle => _chunks.PendingDestroy.Count == 0 &&
        !_chunks.Flushing && _chunks.DeferDepth == 0;
    internal static (int Spawned, int Refused) ChunkCounts => (_chunkSpawned, _chunkRefused);

    internal static int HostParticleCount => _hostParticles;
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
                enabled = Particles.VkOn, shadows = Particles.Shadows.V, simulation = Enabled.V,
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
