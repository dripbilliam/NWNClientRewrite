using System.Numerics;
using CX.Alloy.Db;

namespace CX.Services.Nameplate;

// The numeric ID may have been disclosed again since the lock-channel write.
internal static class TargetDisclosure
{
    internal static PlateObject? Borrow(PlateInput? input, uint id, long native, long known, PlateIdentity? metadata)
    {
        if (input == null || native <= 0 || known <= 0 || metadata is not { } ready ||
            !ready.Matches(id, native, known) || ready.Area != input.Area ||
            ready.Resolve(input) is not { Retired: false } obj) return null;
        return obj;
    }
}

#if NWNANALOG_STANDALONE

// Borrowed for one area. The game retains the disclosed objects and updates
// their positions, feedback flags and anchors before the UnderGui draw.
internal sealed class PlateInput
{
    internal DbId Camera;
    internal uint Area;
    internal int FeedbackWord;
    internal bool Cutscene, OptionsOpen;
    internal long TextRevision;
    internal string?[]? DamageWords;
    internal readonly Dictionary<uint, PlateObject> Objects = new();
}

internal sealed class PlateObject
{
    internal uint Id, Area;
    internal long NativeLifetime, KnownLifetime;
    internal byte Type, Attitude;
    internal bool Visible, Plated, Retired;
    internal Vector3 Position;
    internal Vector3? Anchor;
    internal string Name = "", First = "", Last = "", OverrideName = "", Portrait = "", OverrideText = "";
    internal int Damage = -1, OverrideMode;

    internal PlateIdentity Identity => new(Id, Type, Area, NativeLifetime, KnownLifetime);
}

// A queued line and a published Tell hit both outlive their source call.
// Neither may resolve to another tenant of a reused object number.
internal readonly record struct PlateIdentity(uint Id, byte Type, uint Area, long NativeLifetime, long KnownLifetime)
{
    internal bool Matches(uint id, long nativeLifetime, long knownLifetime)
        => Id == id && NativeLifetime == nativeLifetime && KnownLifetime == knownLifetime;

    internal PlateObject? Resolve(PlateInput input)
        => input.Objects.TryGetValue(Id, out var obj) && obj.Identity == this ? obj : null;
}
#endif