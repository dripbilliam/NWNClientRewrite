using CX.Alloy.Db;

namespace CX.Alloy;

// Read-only diagnostics for the existing live checks. SceneInputs owns the
// shadow slot, the current pose, pass order and binding the light cubes.
public sealed unsafe partial class CasterPass
{
    internal static partial class ShadowObservation
    {
        private static readonly IntPtr[] PreviousKeys = new IntPtr[MaxCubes];
        private static readonly float[] PreviousFade = new float[MaxCubes];
        private static int _slots, _before, _queued, _bound, _pages, _locals, _departing;
        private static int _framesWithDepartures, _peakDeparting, _framesAtBudget, _sunFrames, _periodResets;
        private static int CurrentBound => _bound - _departing;
        private static long _dispatchStart, _drawStart, _sunStart;
        private static long _viewsRecorded, _dispatches, _drawCalls, _sunViews;
        private static bool _active, _warming, _hadBounds;
        internal static int BoundsWaits { get; private set; }

        // CX keeps retired slots until a new collect. StageOne writes zero
        // indices for a retained entry marked off (CasterPass.Stage.cs).
        internal static bool ListedAndEnabled(int slot) => InList(slot) && !_liveOff[_liveIdx[slot]];

        internal static int Frame => _frameSeq;
        internal static bool HasCoverRead => _vk.CoverReadVp != default;
        internal static bool CoverPending => _vk.CoverWriting;

        internal static void BeginArea()
        {
            if (!_armed || _active || CubeCount != 0 || CascadeCount != 0)
                throw new InvalidOperationException("CX caster service is unavailable or retained a previous area.");
#if NWNANALOG_STANDALONE
            _slots = _cubeLights - Framework.RustHost.P18PassLightCasterDrainReserve(_fadeFrames, _fadeSlots, _cubeLights);
#else
            _slots = Math.Max(0, _cubeLights - (_fadeFrames > 0 ? _fadeSlots : 0));
#endif
            _active = true;
            _warming = true;
        }

        internal static void BeforeView()
        {
            _before = _frameSeq;
            // CX consumes the previous colour pass's bounds. By VerifyRecorded
            // this same view may already have published the next generation.
            _hadBounds = CasterGatherVk.BoundsStanding;
            _dispatchStart = CasterGather.LayerDispatches;
            _drawStart = _mdiCalls;
            _sunStart = _sunBakedViews + _sunDynBakedViews;
            _cubeKeyId.CopyTo(PreviousKeys, 0);
            _cubeFade.CopyTo(PreviousFade, 0);
        }

        private static void ObserveSubmission(DbId camera)
        {
            if (!_active || _frameSeq != unchecked(_before + 1) || SceneInputs.DbWorldCamera != camera ||
                !FrameInputs.HasCamera || !FrameInputs.HasFocus || AlloyRenderer.PosedByShadow || BakeStoodDown)
                throw new InvalidOperationException($"Invalid CX shadow slot: steps={_frameSeq - _before}, camera={SceneInputs.DbWorldCamera == camera}, " +
                    $"focus={FrameInputs.HasFocus}, posed={AlloyRenderer.PosedByShadow}, refused={BakeStoodDown}.");
            _queued = GatherActive ? LastViews : 0;
            GrassMask = 0;
            for (int k = 0; k < _vk.Baked; ++k)
                if (_qMap[k] is CasterMap.SunStatic or CasterMap.SunDyn && GrassField.CastsInto(_qLayer[k]))
                    GrassMask |= 1 << _qLayer[k];
            _locals = FrameInputs.LocalLightCount;
            _bound = _pages = _departing = 0;
            // BindLightCubes publishes one slot per row, including fading lights.
            // Several rows may refer to a single cube.
            int assigned = 0;
            ulong seen = 0;
            for (int i = 0; i < FrameInputs.LightCount; ++i)
            {
                int slot = FrameInputs.AreaLightSlot[i];
                if (slot == -1) continue;
                if (!CubesFresh || (uint)slot >= (uint)CubeCount || slot >= _cubeLights ||
                    FrameInputs.AreaLightId[i] == 0 || CubeLightId[slot] != FrameInputs.AreaLightId[i])
                    throw new InvalidOperationException("CX assigned a stale local shadow map.");
                ++assigned;
                ulong bit = 1UL << slot;
                if ((seen & bit) != 0) continue;
                seen |= bit;
                ++_bound;
                if (PreviousKeys[slot] == CubeLightId[slot] && _cubeFade[slot] < PreviousFade[slot]) ++_departing;
                if (CubeDynPage[slot] > 0) ++_pages;
            }
            if (assigned != FrameInputs.LightsWithCube)
                throw new InvalidOperationException("CX shadow bindings disagree with the published light count.");
        }

        internal static int GrassMask { get; private set; }
        internal static int GrassSampled { get; private set; }
        internal static int GrassReuseFrames { get; private set; }

        internal static void ClearGrassReceipt()
        {
            GrassMask = GrassSampled = GrassReuseFrames = 0;
        }

        internal static void VerifyRecorded(DbId camera)
        {
            ObserveSubmission(camera);
            // OnPassSlot runs Lifecycle after BeforeView. A zero period count
            // means CX cleared all three totals before recording this view.
            // The scene can have changed since the previous period began.
            if (_frames == 0)
            {
                _dispatchStart = _drawStart = _sunStart = 0;
                ++_periodResets;
            }
            // A cold device can bind CullPassVk on one view and publish on the
            // next. Only accept CX's empty submission while those bounds are
            // absent. A partial bake or a later loss of bounds remains an error.
            // SunPass counts a static attempt before RenderView tests staging.
            // LastViews and the device's baked views count actual submissions.
            long sunAttempts = _sunBakedViews + _sunDynBakedViews - _sunStart;
            bool waiting = _warming && !_hadBounds && BoundsWaits < 2 && VkArmed && LastViews == 0 &&
                !_gStaged && !GatherActive && _gGroups > 0 && _gN > 0 && _gDrawN == 0 &&
                CascadeCount == 0 && CubeCount == 0 && _bound == 0 && _queued == 0 &&
                CasterGather.LayerDispatches == _dispatchStart && _mdiCalls == _drawStart &&
                sunAttempts == (_sunRan ? 1 : 0);
            if (!_active || _vk.Queued != 0
                || (_sunRan && !waiting && (!CascadesFresh || CascadeCount != _cascades))
                || _queued != _vk.Baked || BakeStoodDown || (_pages > 0 && VkCubeDynMap.IsNull)
                || CasterGather.LayerDispatches < _dispatchStart || _mdiCalls < _drawStart
                || _sunBakedViews + _sunDynBakedViews < _sunStart
                || (_queued > 0 && CasterGather.LayerDispatches == _dispatchStart))
                throw new InvalidOperationException($"Incomplete CX caster submission: queued={_queued}, baked={_vk.Baked}, " +
                    $"remaining={_vk.Queued}, dispatches={CasterGather.LayerDispatches - _dispatchStart}, " +
                    $"sun={_sunRan}/{CascadesFresh}/{CascadeCount}, pages={_pages}, refused={BakeStoodDown}, " +
                    $"bounds={_hadBounds}/{CasterGatherVk.BoundsStanding}, waits={BoundsWaits}, staged={_gStaged}/{_gDrawN}/{_gN}, " +
                    $"warming={_warming}, armed={VkArmed}, views={LastViews}, active={GatherActive}, groups={_gGroups}, " +
                    $"cubes={CubeCount}/{CubesFresh}/{_bound}, draws={_mdiCalls - _drawStart}, sunAttempts={sunAttempts}.");
            if (waiting) ++BoundsWaits;
            else _sunViews += sunAttempts;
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
            _warming = waiting;
            if (_departing > 0)
            {
                ++_framesWithDepartures;
                _peakDeparting = Math.Max(_peakDeparting, _departing);
            }
        }

        // CX retains staging buffers on the device. Its release marker also
        // distinguishes a dropped list from a valid empty gather.
        private static bool AreaStaged => _active && _liveGen != -1 && _gStaged;

        internal static object Stats(bool profile) => new
        {
            requested = _slots, warming = _warming, boundsWaits = BoundsWaits, localLights = _locals, boundMaps = _bound,
            currentBound = CurrentBound, departing = _departing, fadeReserve = _cubeLights - _slots,
            framesWithDepartures = _framesWithDepartures, peakDeparting = _peakDeparting,
            cascades = CascadesFresh ? CascadeCount : 0, sunFrames = _sunFrames, sunViews = _sunViews,
            movingPages = _pages, casters = _gStaged ? _liveCount : 0,
            gatherActive = AreaStaged && CasterGatherVk.Active, staged = AreaStaged ? _gDrawN : 0,
            dispatches = !_active ? 0 : CasterGather.LayerDispatches - _dispatchStart,
            indirectCalls = !_active ? 0 : _mdiCalls - _drawStart,
            queuedViews = _queued, bakedViews = !_active ? 0 : _vk.Baked,
            areaViews = _viewsRecorded, areaDispatches = _dispatches, areaDrawCalls = _drawCalls, periodResets = _periodResets,
            framesAtBudget = _framesAtBudget, cpuMs = profile ? LastShadowMs : (float?)null
        };

        internal static void EndArea()
        {
            if (_liveGen != -1 || _liveCount != 0 || CubeCount != 0 || CascadeCount != 0 ||
                _vk.Queued != 0 || AlloyRenderer.PosedByShadow)
                throw new InvalidOperationException("CX retained a caster list or shadow views after module exit.");
            ClearGrassReceipt();
            _active = _warming = _hadBounds = false;
            BoundsWaits = 0;
            _locals = _queued = _bound = _departing = _pages = 0;
            _framesWithDepartures = _peakDeparting = _framesAtBudget = _sunFrames = _periodResets = 0;
            _sunViews = _viewsRecorded = _dispatches = _drawCalls = 0;
        }
    }
}
