using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    private static LiveArea DmCreatorArea(int generation, int? view = null)
    {
        RequireOwner();
        if (_ui == 0 || _area is not { } area || area.Generation != generation)
            throw new InvalidOperationException("Stale DM Creator area.");
        if (view.HasValue) area.RequireDmCreator(view.Value);
        return area;
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int DmCreatorOpen(int generation, int view, long owner)
    {
        try { DmCreatorArea(generation).OpenDmCreator(view, owner); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int DmCreatorWindow(int generation, int view, int x, int y, int pressed, int hover, int enabled, int height)
    {
        try { DmCreatorArea(generation, view).PlaceDmCreator(x, y, pressed, hover, InputBit(enabled), height); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int DmCreatorBounds(int generation, int view, int slot, float* rect)
    {
        try
        {
            if (rect == null) throw new ArgumentNullException(nameof(rect));
            DmCreatorArea(generation, view).DmCreatorBounds(slot).CopyTo(new Span<float>(rect, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int DmCreatorPick(int generation, int view, int x, int y, int* hit)
    {
        try
        {
            if (hit == null) throw new ArgumentNullException(nameof(hit));
            var area = DmCreatorArea(generation, view);
            *hit = area.CameraPresented && _window?.Aligned == true ? area.PickDmCreator(x, y) : -1;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int DmCreatorRef(int generation, int view, int slot, int* result)
    {
        try
        {
            if (result == null) throw new ArgumentNullException(nameof(result));
            *result = DmCreatorArea(generation, view).DmCreatorRef(slot);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int DmCreatorLabel(int generation, int view, int slot, byte* caption)
    {
        try { DmCreatorArea(generation, view).SetDmCreatorLabel(slot, Text(caption)); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int DmCreatorLine(int generation, int view, int index, byte* caption)
    {
        try { DmCreatorArea(generation, view).AddDmCreatorLine(index, Text(caption)); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int DmCreatorSelect(int generation, int view, int count, int selected, int hovered)
    {
        try { DmCreatorArea(generation, view).SelectDmCreatorLine(count, selected, hovered); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int DmCreatorSpan(int generation, int view, double time, float* result)
    {
        try
        {
            if (result == null) throw new ArgumentNullException(nameof(result));
            *result = DmCreatorArea(generation, view).BeginDmCreatorScroll((float)time);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int DmCreatorScroll(int generation, int view, double time, double offset, byte* up, byte* down)
    {
        try
        {
            DmCreatorArea(generation, view).SetDmCreatorScroll((float)time, (float)offset, Text(up), Text(down));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int DmCreatorMetrics(int generation, int view, int top, float* metrics)
    {
        try
        {
            if (metrics == null) throw new ArgumentNullException(nameof(metrics));
            DmCreatorArea(generation, view).DmCreatorMetrics(top).CopyTo(new Span<float>(metrics, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int DmCreatorClose(int generation, int view)
    {
        try { DmCreatorArea(generation, view).ReleaseDmCreator(); return 0; }
        catch (Exception error) { return Fail(error); }
    }
}
