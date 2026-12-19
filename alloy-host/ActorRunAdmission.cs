using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Services.Anim;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int SeedActorRun(int generation, long id, int model, int queueIndex, byte* clip,
                                   double speed, int flags, double time, double weight, double transition)
    {
        try
        {
            CurrentArea(generation, id).SeedActorRun((uint)id, model, queueIndex, Text(clip),
                (float)speed, flags, (float)time, (float)weight, (float)transition);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int SealActor(int generation, long id)
    {
        try { CurrentArea(generation, id).SealActor((uint)id); return 0; }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    private Body AdmittingActor(uint id)
    {
        var body = BodyOf(id);
        if (!body.AdmissionOpen || !body.Posed)
            throw new InvalidOperationException($"Actor {id} animation admission is closed.");
        return body;
    }

    // Approved one-time exception for an already active run. CX creates the
    // queue through PlayAnimation. The producer then names those same runs
    // oldest first, with index zero denoting the newest run, as in DbAnim.
    internal void SeedActorRun(uint id, int model, int queueIndex, string clip, float speed,
                               int flags, float time, float weight, float transition)
    {
        var body = AdmittingActor(id);
        if ((uint)model >= (uint)body.Pieces.Count || queueIndex < 0 || !float.IsFinite(speed) ||
            !float.IsFinite(time) || !float.IsFinite(weight) || weight < 0 || weight > 1 ||
            !float.IsFinite(transition) || transition < 0)
            throw new InvalidDataException($"Invalid initial animation on actor {id}.");
        DbId obj = body.Pieces[model];
        int count = DbAnim.RunCount(obj);
        if (model != body.AdmissionModel || queueIndex != body.NextSeed || queueIndex >= count ||
            (body.CollectingRuns && queueIndex != count - 1))
            throw new InvalidDataException($"Incorrect initial queue order for actor {id} model {model}.");
        var run = new RunRef(DbAnim.RunSlot(obj, queueIndex));
        if (run.IsNull || !string.Equals(run.Clip?.Name, clip, StringComparison.OrdinalIgnoreCase)
            || run.Flags != (uint)flags || run.Rate != speed)
            throw new InvalidDataException($"Unexpected initial run on actor {id} model {model} slot {queueIndex}.");
        // Preserve the exact end offsets used by forward and reverse clips.
        run.Time = time;
        run.Blend = weight;
        run.BlendTime = transition;
        body.CollectingRuns = false;
        body.NextSeed = queueIndex - 1;
    }

    internal void SealActor(uint id)
    {
        var body = AdmittingActor(id);
        if (body.NextSeed >= 0)
            throw new InvalidDataException($"Incomplete initial animation queue on actor {id}.");
        if (!body.IsItem) PublishPoseOwner(id, body);
        body.AdmissionOpen = false;
        // The incoming runs already describe this tick. Let CX evaluate
        // their pose and attachments without consuming another interval.
        foreach (var piece in body.Pieces)
            if (DbAnim.RunCount(piece) > 0) DbAnim.AnimateObject(piece, 0f);
        _incompleteActors.Remove(id);
    }
}
