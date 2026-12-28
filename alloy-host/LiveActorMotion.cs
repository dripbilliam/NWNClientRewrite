using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Anim;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int ActorMotion(int generation, long id, int appearance, int animation,
        double walkRate, double runRate, int waypointCount, int driving, int pathFromServer,
        double specialWalk, double speedFactor, int stepMs, double desiredX, double desiredY, int correctionMs)
    {
        try
        {
            CurrentArea(generation, id).Motion((uint)id, appearance, animation,
                (float)walkRate, (float)runRate, waypointCount, Flag(driving), Flag(pathFromServer),
                (float)specialWalk, (float)speedFactor, stepMs, (float)desiredX, (float)desiredY, correctionMs);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea : IStandalonePoseSource
{
    private readonly Dictionary<DbId, Body> _poseOwners = new();
    private uint? _playerId;
    private bool _poseStarted;
    internal int PoseOwners => _poseOwners.Count;

    DbId IStandalonePoseSource.Scene => Scene;

    DbId IStandalonePoseSource.Player =>
        _playerId is uint id && _actors.TryGetValue(id, out var body) && _poseOwners.ContainsKey(body.Root)
            ? body.Root : default;

    bool IStandalonePoseSource.TryActor(DbId obj, out StandalonePoseActor actor)
    {
        if (_poseOwners.TryGetValue(obj, out var body))
        {
            actor = body.Motion;
            return true;
        }
        actor = default;
        return false;
    }

#if NWNANALOG_STANDALONE
    int IStandalonePoseSource.CreatureCount => ActorCount;
#else
    private readonly HashSet<DbId> _placeables = new();
    private bool IsPlaceable(DbId obj) => _placeables.Contains(obj);
    bool IStandalonePoseSource.IsPlaceable(DbId obj) => IsPlaceable(obj) && !_unposed.Contains(obj);
#endif

    internal void StartPoses(ExtenderLog log)
    {
#if NWNANALOG_STANDALONE
        PoseInputs.Attach(log, CX.Alloy.AlloyRenderer.PoseHooks, this);
#else
        PoseService.InitializeStandalone(log, this);
#endif
        _poseStarted = true;
    }

    internal void SetPlayer(long controlled)
    {
        if (controlled < -1 || controlled > uint.MaxValue)
            throw new ArgumentOutOfRangeException(nameof(controlled));
        _playerId = controlled < 0 ? null : (uint)controlled;
    }

    internal void Motion(uint id, int appearance, int animation, float walkRate, float runRate,
                         int waypointCount, bool driving, bool pathFromServer, float specialWalk,
                         float speedFactor, int stepMs, float desiredX, float desiredY, int correctionMs)
    {
        var body = BodyOf(id);
        if (body.IsItem || !body.Posed || appearance < 0 || waypointCount < 0 || stepMs < 0 || correctionMs < 0 ||
            !float.IsFinite(desiredX * desiredX + desiredY * desiredY) ||
            !float.IsFinite(walkRate) || !float.IsFinite(runRate) ||
            !float.IsFinite(specialWalk) || !float.IsFinite(speedFactor))
            throw new InvalidDataException($"Invalid motion inputs for Alloy actor {id}.");
        // Keep raw movement data. The CX service selects the gait, rate and stance.
        body.Motion = new StandalonePoseActor(body.Root, appearance, animation, walkRate, runRate,
            waypointCount, driving, pathFromServer, specialWalk, speedFactor, (uint)stepMs,
            desiredX, desiredY, (uint)correctionMs);
    }

    private void PublishPoseOwner(uint id, Body body)
    {
        if (!_poseStarted || body.Motion.Owner != body.Root)
            throw new InvalidOperationException($"Missing pose inputs for Alloy actor {id}.");
        foreach (var piece in body.Pieces) _poseOwners.Add(piece, body);
    }

    private void RetirePoseOwner(Body body)
    {
        foreach (var piece in body.Pieces)
        {
            if (!_poseOwners.Remove(piece)) continue;
#if NWNANALOG_STANDALONE
            PoseInputs.Retire(piece);
#else
            PoseService.RetireStandalone(piece);
#endif
        }
    }

    private void EndPoses()
    {
        if (!_poseStarted) return;
        _poseStarted = false;
#if NWNANALOG_STANDALONE
        PoseInputs.Release(this);
#else
        PoseService.ReleaseStandalone();
#endif
        _poseOwners.Clear();
        _playerId = null;
    }
}
