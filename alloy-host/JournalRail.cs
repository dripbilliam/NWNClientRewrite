using System.Numerics;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using CX.Alloy.Db;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int JournalSpan(int generation, int view, int page, double time, float* result)
    {
        try
        {
            if (result == null) throw new ArgumentNullException(nameof(result));
            *result = JournalArea(generation, view).BeginJournalScroll(page, (float)time);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int JournalScroll(int generation, int view, int page, double time, double offset, byte* up, byte* down)
    {
        try
        {
            JournalArea(generation, view).SetJournalScroll(page, (float)time, (float)offset, Text(up), Text(down));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    // The rail belongs to the fixed page in the journal scene, outside the
    // clipped camera used for the scrolling quest and message rows.
    private readonly SheetRail _journalRail = new();

    private void RequireJournalRail(int page)
    {
        if (!_journalPlaced || page != _journalPage || page is not (0 or 1 or 3) ||
            !SceneDb.Objects.Valid(_journalBody) || SceneDb.ObjScene[_journalBody.Index] != _journalScene ||
            SceneDb.ObjAttachTo[_journalBody.Index] != _journalPanel ||
            SceneDb.ObjAttachPart[_journalBody.Index] != DbAnim.PartByName(_journalPanel, "pages"))
            throw new InvalidOperationException("Missing or detached journal quest page.");
    }

    internal float BeginJournalScroll(int page, float time)
    {
        RequireJournalRail(page);
        return _journalRail.Begin(_journalScene, _journalBody, time);
    }

    internal void SetJournalScroll(int page, float time, float offset, string up, string down)
    {
        RequireJournalRail(page);
        _journalRail.Set(time, offset, up, down);
    }

    private Vector4 JournalRailBounds(int index)
    {
        RequireJournalRail(_journalPage);
        if (index is < 1 or > 6) throw new ArgumentOutOfRangeException(nameof(index));
        Vector4 rect = _journalRail.Bounds(_journalBody, index - 1);
        rect.X -= _journalExtent.X;
        rect.Y -= _journalExtent.Y;
        return rect;
    }

    private int JournalRailPick(DbId hit, int part)
    {
        int slot = _journalRail.Pick(hit, part);
        if (slot < 0) return -1;
        RequireJournalRail(_journalPage);
        return 18 + slot;
    }
}
