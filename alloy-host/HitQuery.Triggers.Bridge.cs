#if NWNANALOG_STANDALONE
namespace CX.Alloy.Db;

public partial struct HitQuery
{
    // Prisms have a payload but no object slot in IgnoreBits. Only a
    // standalone pick supplies a list. Null leaves all other casts alone.
    internal uint[]? StandaloneTriggerIds;

    internal readonly bool AdmitsStandaloneTrigger(long payload)
        => StandaloneTriggerIds is not { } ids ||
           (payload is > 0 and <= uint.MaxValue && ids.AsSpan().Contains((uint)payload));
}
#endif
