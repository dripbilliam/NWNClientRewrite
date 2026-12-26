using System.Runtime.InteropServices;
using System.Text;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Services.Anim;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
#if NWNANALOG_STANDALONE
    public static int ActorFootstepWithSurfaces(int generation, long id, int own, int appearance, int size,
        int soft, int skip, int surface, nint materialAt, nint rowAt, nint receiver, nint context)
#else
    public static int ActorFootstep(int generation, long id, int own, int appearance, int size,
        int soft, int skip, int surface, nint receiver, nint context)
#endif
    {
        try
        {
            if (receiver == 0 || context == 0) throw new ArgumentException("Missing footstep sound owner.");
#if NWNANALOG_STANDALONE
            if (materialAt == 0 || rowAt == 0) throw new ArgumentException("Missing footstep terrain owner.");
#endif
            CurrentArea(generation, id).ActorFootstep((uint)id, own, appearance, size, Flag(soft), Flag(skip), surface,
#if NWNANALOG_STANDALONE
                at =>
                {
                    var query = (delegate* unmanaged<nint, long, float, float, int*, int>)materialAt;
                    int result = -1;
                    if (query(context, id, at.X, at.Y, &result) != 1 || result < 0)
                        throw new InvalidOperationException($"Footstep terrain query failed for actor {id}.");
                    return result;
                },
                row => StepSurfaceRow(rowAt, context, id, row),
#endif
                (row, group, column) =>
                {
                    var play = (delegate* unmanaged<nint, long, int, int, byte*, int, int>)receiver;
                    fixed (byte* name = Encoding.ASCII.GetBytes(column + "\0"))
                        return play(context, id, row, group, name, surface) switch
                        {
                            0 => false, 1 => true,
                            _ => throw new InvalidOperationException($"Footstep sound receiver failed for actor {id}.")
                        };
                });
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    private readonly (int Prints, int Splashes, int Wet, int Snow, int Sheltered) _initialSteps = Weather.StepCounts;
    private int _contacts, _unvoiced;
    private uint? _stepBody;
    private bool? _stepOpen;

    // Unvoiced locomotion has a contact callback of its own. It is not a
    // clip event and must not fire a combat or animation notification.
    unsafe void IStandalonePoseSource.Footfall(DbId root)
    {
        if (!_listeners.TryGetValue(root, out var owner) || owner.Model != 0 ||
            !_poseOwners.TryGetValue(root, out var body) || body.Root != root || body.AdmissionOpen) return;
        var send = (delegate* unmanaged<long, long, long, int, byte*, int>)owner.Receiver;
        if (send(Generation, owner.Id, owner.Serial, 0, null) != 1)
            throw new InvalidOperationException($"Actor {owner.Id} rejected CX foot contact.");
        ++_unvoiced;
    }

    internal void ActorFootstep(uint id, int own, int appearance, int size, bool soft, bool skip, int surface,
#if NWNANALOG_STANDALONE
                              Func<System.Numerics.Vector3, int> materialAt, Func<int, string[]> rowAt,
#endif
                              Weather.PlayStep play)
    {
        Body body = BodyOf(id);
        DbId root = body.Root;
        if (body.AdmissionOpen || !_poseOwners.ContainsKey(root) ||
            !_listeners.TryGetValue(root, out var owner) || owner.Id != id ||
#if NWNANALOG_STANDALONE
            !PoseInputs.Live(root))
#else
            PoseService.StandaloneObject((nint)root.Value) != root)
#endif
            throw new InvalidOperationException($"No live footstep owner for actor {id}.");
        _stepOpen = Weather.StandaloneFootstep(root, id, own, appearance, size, soft, skip,
                                             _playerId == id, surface,
#if NWNANALOG_STANDALONE
                                             new Weather.StepGround(materialAt, rowAt),
#endif
                                             play);
        _stepBody = id;
        ++_contacts;
    }
}
