using System;
using System.Diagnostics;
using System.Numerics;
using CX.Alloy.Db;
using CX.Framework;

namespace CX.Alloy;

public sealed unsafe partial class SceneInputs
{
    internal static void BindHostCubes(DbId camera)
    {
        _dbCamera = camera;
        BindLightCubes();
    }
}

public sealed unsafe partial class AlloyRenderer
{
    internal static void PoseHostCasters()
    {
        if (_inColourPass || !DbViewValid || !DbView.Perspective || OrderCount == 0)
            throw new InvalidOperationException("Alloy needs a populated world pass before colour recording.");
        PoseSkinned();
        PosedByShadow = true;
    }
}

public sealed unsafe partial class CasterPass
{
    // NWNAnalog owns the scene, camera and frame lifetime. Only DB mesh-arena triangles
    // can enter this path. The extender's VDO and primitive-table hooks remain unarmed.
    internal static class HostShadows
    {
        private static int _owner, _slots, _orderGen, _recorded, _queued, _bound, _pages, _locals;
        private static int _departing, _framesWithDepartures, _peakDeparting;
        private static int CurrentBound => _bound - _departing;
        private static long _dispatchStart, _drawStart;
        private static long _viewsRecorded, _dispatches, _drawCalls;
        private static int _framesAtBudget, _sunFrames, _sunViews;
        private static DbId _scene;
        private static bool _warming;

        internal static void Initialize(ExtenderLog log, int slots)
        {
            if (_armed || _scene != default || AlloyDevice.VulkanMade is not { Faults: 0 } || AlloyGate.Failed)
                throw new InvalidOperationException("Alloy shadows require an idle, healthy host Vulkan device.");
            if (_owner != 0 && _slots == slots)
            {
                RequireOwner();
                return;
            }
            if (!Shadows.Enabled.Boot || !Shadows.Casters.Boot || Shadows.Stage.Boot < 4 || !Shadows.Gather.V)
                throw new InvalidOperationException("Alloy's shadow pass or caster gather is disabled.");
            // CubePass holds back fade slots before ranking, even with no departing lights.
            int reserve = _fadeFrames > 0 ? _fadeSlots : 0;
            if (slots < 0 || slots > Math.Min(Shadows.Cubes.Boot, MaxCubes) - reserve)
                throw new ArgumentOutOfRangeException(nameof(slots), "Insufficient cube budget including the fade reserve.");
            _log = log;
            if (!SelfCheck(log)) throw new InvalidOperationException("Alloy caster self-check failed.");
            _mapSize = Shadows.Size.Boot;
            _cascades = Shadows.Cascades.Boot;
            _sunSplitCfg = Shadows.SunDyn.Boot;
            _cubeLights = slots == 0 ? 0 : slots + reserve;
            _cubeSize = Shadows.CubeSize.Boot;
            _cubeDynSize = Shadows.DynSize.Boot;
            _cubeDynPages = Math.Min(Shadows.DynCount.Boot, _cubeLights);
            _dynPageSlot = new int[Math.Max(1, _cubeDynPages)];
            _dynPageMask = new int[_dynPageSlot.Length];
            _dynPageValid = new bool[_dynPageSlot.Length];
            Array.Fill(_dynPageSlot, -1);
            Array.Fill(_dynPageOf, -1);
            CasterGather.Init(log);
            _slots = slots;
            _owner = Environment.CurrentManagedThreadId;
        }

        private static void RequireOwner()
        {
            if (_owner != Environment.CurrentManagedThreadId)
                throw new InvalidOperationException("Alloy shadows require the initializing render thread.");
        }

        // Called once after LatchFrameTarget. The ordinary VkRecordFrame appends the
        // uploads and runs VkFlush after the world records and bones have been uploaded.
        // GrassMask is the work queued this frame. CX can keep sampling a
        // previously recorded depth layer between grass-only refreshes.
        internal static int GrassMask { get; private set; }
        internal static int GrassSampled { get; private set; }
        internal static int GrassReuseFrames { get; private set; }

        internal static void ClearGrassReceipt()
        {
            GrassMask = GrassSampled = GrassReuseFrames = 0;
            AlloyRenderer.ClearHostGrassCast();
        }

        internal static void Record(DbId scene, DbId camera, Vector3 focus, bool sunShadows)
        {
            RequireOwner();
            if (_armed || AlloyGate.Failed || AlloyDevice.VulkanMade is not { Faults: 0 }
                || !SceneDb.Scenes.Valid(scene) || !SceneDb.SceneIsWorld[scene.Index]
                || !SceneDb.Cameras.Valid(camera) || SceneDb.CamScene[camera.Index] != scene
                || AlloyRenderer.DbPassScene != scene || !FrameInputs.HasCamera
                || !float.IsFinite(focus.X) || !float.IsFinite(focus.Y) || !float.IsFinite(focus.Z)
                || (_scene != default && (_scene != scene || _recorded == AlloyRenderer.FrameSeq))
                || _vk.Queued != 0 || !Shadows.Gather.V)
                throw new InvalidOperationException("Invalid Alloy shadow frame, camera, area or pending submission.");

            try
            {
                _warming = _scene == default;
                _scene = scene;
                _recorded = AlloyRenderer.FrameSeq;
                if (_warming || _orderGen != AlloyRenderer.DbSetGen)
                {
                    for (int i = 0; i < AlloyRenderer.OrderCount; ++i)
                    {
                        int slot = AlloyRenderer.OrderSlot(i);
                        if (!AlloyRenderer.DbSlot(slot) || !AlloyRenderer.IsArenaVao(AlloyRenderer.CasterVaoId(slot)))
                            throw new NotSupportedException($"Non-arena world slot {slot} cannot cast in the Alloy host.");
                    }
                    _orderGen = AlloyRenderer.DbSetGen;
                }

                long start = Stopwatch.GetTimestamp();
                ++_frameSeq;
                LastViews = _queued = _bound = _departing = _pages = 0;
                _locals = FrameInputs.LocalLightCount;
                _dispatchStart = CasterGather.LayerDispatches;
                _drawStart = _mdiCalls;
                FrameInputs.Focus = focus;
                FrameInputs.HasFocus = true;
                AlloyRenderer.PoseHostCasters();
                OwnedTextures.DropDeadHandles();
                CasterGatherVk.Stand();
                _gStaged = _sunRan = _sunScanned = _cubeRan = _cubeScanned = false;
                _qN = CascadeCount = CubeCount = 0;
                Array.Clear(SunDynMask);
                if (!VkBegin(_log!) || !VkArmed)
                    throw new InvalidOperationException("Alloy refused the Vulkan caster programs or gather.");
                ReceiverFrame();

                // Bounds are the previous colour build's. Never consume another area's
                // generation on rejoin, even if its buffer still exists on the device.
                bool sun = sunShadows && FrameInputs.HasSun && !FrameInputs.Interior && FrameInputs.HasAreaDiffuse
                    && MathF.Max(FrameInputs.AreaDiffuse.X, MathF.Max(FrameInputs.AreaDiffuse.Y, FrameInputs.AreaDiffuse.Z)) > SunDarkBelow;
                if (sun && _was.SunDark) _invalidate = true;
                _was.SunDark = !sun;
                bool local = _cubeLights > 0 && _locals > 0;
                // CubePass keeps a departing light bound while its raw slot fade
                // decreases. The receiver's CubeFade also varies with distance.
                Span<float> previousFade = stackalloc float[_cubeLights];
                Span<IntPtr> previousKey = stackalloc IntPtr[_cubeLights];
                _cubeFade.AsSpan(0, _cubeLights).CopyTo(previousFade);
                _cubeKeyId.AsSpan(0, _cubeLights).CopyTo(previousKey);
                if (!_warming && (local || sun))
                {
                    if (!CasterGatherVk.BoundsStanding)
                        throw new InvalidOperationException("The previous Alloy colour pass published no caster bounds.");
                    bool contiguous = _liveEpoch == AlloyRenderer.RecordEpoch && _collectedAt == _frameSeq - 1;
                    if (!contiguous || !(_liveGen == AlloyRenderer.CasterGen ? Refresh() : TryIncrementalAdmit()))
                        Collect();
                    _frameInvalidate = _invalidate || !_rebake;
                    _gStaged = GatherStage();
                    if (!_gStaged || (_gDrawN > 0 && !CasterGatherVk.Active))
                        throw new InvalidOperationException("Alloy failed to stage the world casters.");
                    for (int g = 0; g < _gGroups; ++g)
                    {
                        int format = _gVao[g] - AlloyRenderer.DbVaoBase;
                        if ((uint)format >= MeshArena.Formats)
                            throw new NotSupportedException($"Alloy caster batch {g} is outside the mesh arena.");
                        // VkDrawLayered skips a refused pipeline. Surface that refusal before queueing.
                        var program = StageOf(g) == 1 ? _vk.Mask : _vk.Plain;
                        if (program == null || VkCastPipeline(program, format, clamp: false).IsNull)
                            throw new InvalidOperationException($"Alloy refused caster pipeline for batch {g}.");
                    }
                    // Follow the original pass order. Both light types share the
                    // staged caster records, pose and frame invalidation state.
                    foreach ((PassId id, Bracket bracket) in FrameGraph.Passes)
                    {
                        if (bracket != Bracket.Shadow) continue;
                        if (id == PassId.SunCascades && sun)
                        {
                            int before = LastViews;
                            SunPass(focus);
                            _sunViews += LastViews - before;
                        }
                        if (id == PassId.LocalLightCubes && local) CubePass(focus);
                    }
                    if ((local && (!_cubeRan || !_cubeScanned)) || BakeStoodDown)
                        throw new InvalidOperationException("Incomplete Alloy point-light shadow scan.");
                    if (sun && (!_sunRan || !_sunScanned || CascadeCount != _cascades))
                        throw new InvalidOperationException($"Incomplete Alloy sun shadow scan ({CascadeCount}/{_cascades}).");
                }

                if (!FlushLayered()) throw new InvalidOperationException("Alloy refused the layered caster queue.");
                GrassMask = _vk.GrassStatic | _vk.GrassDyn;
                _queued = _vk.Queued;
                _invalidate = !(_sunRan || _cubeRan);
                if (!_invalidate) _rxPending = false;
                SceneInputs.BindHostCubes(camera);
                ulong seen = 0;
                for (int i = 0; i < FrameInputs.LightCount; ++i)
                {
                    int slot = FrameInputs.AreaLightSlot[i];
                    if (slot < 0) continue;
                    if (slot >= _cubeLights || VkCubeMap.IsNull || CubeLightId[slot] != FrameInputs.AreaLightId[i])
                        throw new InvalidOperationException("Alloy assigned a stale local-light shadow map.");
                    ulong bit = 1UL << slot;
                    if ((seen & bit) != 0) continue;
                    seen |= bit;
                    ++_bound;
                    // A new light can take a fading slot with a lower initial strength.
                    if (previousKey[slot] == CubeLightId[slot] && _cubeFade[slot] < previousFade[slot])
                        ++_departing;
                    if (CubeDynPage[slot] > 0) ++_pages;
                }
                LastShadowMs = (float)Stopwatch.GetElapsedTime(start).TotalMilliseconds;
                _viewSum += LastViews;
            }
            catch
            {
                ReleaseArea();
                throw;
            }
        }

        // Call immediately after successful VkRecordFrame, before presenting the frame.
        internal static void VerifyRecorded()
        {
            RequireOwner();
            if (_scene == default || _recorded != AlloyRenderer.FrameSeq || _vk.Queued != 0
                || (_sunRan && (!CascadesFresh || CascadeCount != _cascades))
                || _queued != _vk.Baked || BakeStoodDown || (_pages > 0 && VkCubeDynMap.IsNull)
                || (_queued > 0 && CasterGather.LayerDispatches == _dispatchStart))
                throw new InvalidOperationException("Alloy did not record all requested shadow views.");
            _viewsRecorded += _vk.Baked;
            _dispatches += CasterGather.LayerDispatches - _dispatchStart;
            _drawCalls += _mdiCalls - _drawStart;
            int previous = GrassSampled;
            GrassSampled = 0;
            if (_sunRan && CascadesFresh)
            {
                ++_sunFrames;
                for (int i = 0; i < CascadeCount; ++i)
                {
                    int bit = 1 << i;
                    if (((GrassMask | previous) & bit) == 0 || !GrassField.CastsInto(i) || !_sunBaked[i]) continue;
                    if (_sunKeyCombined[i] || (SunDynMask[i] > 0 && _sunDynValid[i] &&
                        !_vk.SunDyn.IsNull && _sunDynVp[i] == _sunKeyVp[i]))
                        GrassSampled |= bit;
                }
                if (GrassMask == 0 && GrassSampled != 0) ++GrassReuseFrames;
            }
            if (!_warming && _slots > 0 && CurrentBound == _slots) ++_framesAtBudget;
            if (_departing > 0)
            {
                ++_framesWithDepartures;
                _peakDeparting = Math.Max(_peakDeparting, _departing);
            }
        }

        internal static object Stats => new
        {
            requested = _slots, warming = _warming, localLights = _locals, boundMaps = _bound,
            currentBound = CurrentBound, departing = _departing, fadeReserve = _cubeLights - _slots,
            framesWithDepartures = _framesWithDepartures, peakDeparting = _peakDeparting,
            cascades = CascadesFresh ? CascadeCount : 0, sunFrames = _sunFrames, sunViews = _sunViews,
            movingPages = _pages, casters = _gStaged ? _liveCount : 0,
            gatherActive = _gStaged && CasterGatherVk.Active, staged = _gStaged ? _gDrawN : 0,
            dispatches = _scene == default ? 0 : CasterGather.LayerDispatches - _dispatchStart,
            indirectCalls = _scene == default ? 0 : _mdiCalls - _drawStart,
            queuedViews = _queued, bakedViews = _scene == default ? 0 : _vk.Baked,
            areaViews = _viewsRecorded, areaDispatches = _dispatches, areaDrawCalls = _drawCalls,
            framesAtBudget = _framesAtBudget, cpuMs = LastShadowMs
        };

        internal static void ReleaseArea()
        {
            if (_owner == 0 || _scene == default) return;
            RequireOwner();
            Release("NWNAnalog area retired");
            CasterGatherVk.Stand();
            _vk.Cmds?.Reset();
            _vk.Queued = _qN = _queued = _bound = _pages = _locals = LastViews = 0;
            _departing = _framesWithDepartures = _peakDeparting = 0;
            ClearGrassReceipt();
            LastShadowMs = 0;
            _warming = _gStaged = AlloyRenderer.PosedByShadow = false;
            _viewsRecorded = _dispatches = _drawCalls = _framesAtBudget = _sunFrames = _sunViews = 0;
            _scene = default;
            _collectedAt = -1;
            Array.Clear(_dynPageValid);
            FrameInputs.HasFocus = false;
            SceneInputs.BindHostCubes(default);
        }
    }
}
