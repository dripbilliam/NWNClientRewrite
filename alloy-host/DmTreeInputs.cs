using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    private static LiveArea DmTreeArea(int generation)
    {
        RequireOwner();
        if (_ui == 0 || _area is not { } area || area.Generation != generation)
            throw new InvalidOperationException("Stale DM tree area.");
        return area;
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int DmTreeOpen(int generation, int view, long owner, int chooser)
    {
        try { DmTreeArea(generation).OpenDmTree(view, owner, InputBit(chooser)); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int DmTreeWindow(int generation, int view, int x, int y, int pressed, int hover, int enabled, int height, int order)
    {
        try { DmTreeArea(generation).RequireDmTree(view).Place(x, y, pressed, hover, InputBit(enabled), height, order); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int DmTreeBounds(int generation, int view, int slot, float* rect)
    {
        try
        {
            if (rect == null) throw new ArgumentNullException(nameof(rect));
            DmTreeArea(generation).RequireDmTree(view).Bounds(slot).CopyTo(new Span<float>(rect, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int DmTreePick(int generation, int view, int x, int y, int* hit)
    {
        try
        {
            if (hit == null) throw new ArgumentNullException(nameof(hit));
            var area = DmTreeArea(generation);
            var panel = area.RequireDmTree(view);
            *hit = area.CameraPresented && _window?.Aligned == true ? panel.Pick(x, y) : -1;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int DmTreeRef(int generation, int view, int slot, int* result)
    {
        try
        {
            if (result == null) throw new ArgumentNullException(nameof(result));
            *result = DmTreeArea(generation).RequireDmTree(view).Ref(slot);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int DmTreeLabel(int generation, int view, int slot, byte* caption)
    {
        try { DmTreeArea(generation).RequireDmTree(view).SetLabel(slot, Text(caption)); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int DmTreeLine(int generation, int view, int index, byte* caption)
    {
        try { DmTreeArea(generation).RequireDmTree(view).AddLine(index, Text(caption)); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int DmTreeSelect(int generation, int view, int count, int selected, int hovered)
    {
        try { DmTreeArea(generation).RequireDmTree(view).SelectLine(count, selected, hovered); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int DmTreeSpan(int generation, int view, double time, float* result)
    {
        try
        {
            if (result == null) throw new ArgumentNullException(nameof(result));
            *result = DmTreeArea(generation).RequireDmTree(view).BeginScroll((float)time);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int DmTreeScroll(int generation, int view, double time, double offset, byte* up, byte* down)
    {
        try
        {
            DmTreeArea(generation).RequireDmTree(view).SetScroll((float)time, (float)offset, Text(up), Text(down));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int DmTreeMetrics(int generation, int view, int top, float* metrics)
    {
        try
        {
            if (metrics == null) throw new ArgumentNullException(nameof(metrics));
            DmTreeArea(generation).RequireDmTree(view).Metrics(top).CopyTo(new Span<float>(metrics, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int DmTreeClose(int generation, int view)
    {
        try { DmTreeArea(generation).RequireDmTree(view).Release(); return 0; }
        catch (Exception error) { return Fail(error); }
    }
}
