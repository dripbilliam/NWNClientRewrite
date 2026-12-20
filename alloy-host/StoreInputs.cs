using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    private static LiveArea StoreArea(int generation, int? view = null)
    {
        RequireOwner();
        if (_ui == 0 || _area is not { } area || area.Generation != generation)
            throw new InvalidOperationException("Stale merchant area.");
        if (view.HasValue) area.RequireStore(view.Value);
        return area;
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int StoreOpen(int generation, int view, long owner, int serial, int tab, int page, int pages)
    {
        try { StoreArea(generation).OpenStore(view, owner, serial, tab, page, pages); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int StoreLabel(int generation, int view, int slot, byte* label)
    {
        try { StoreArea(generation, view).SetStoreLabel(slot, Text(label)); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int StoreItem(int generation, int view, int slot, long item, int x, int y, int width, int height, int stack,
        byte* model, byte** names, int count, int* rows, int rowCount, int kind, int rotate)
    {
        try
        {
            if (count is < 1 or > 6 || names == null || rowCount != 0 && (rows == null || rowCount != count * PltColors.Layers))
                throw new InvalidDataException("Invalid merchant item texture layers.");
            string[] layers = new string[count];
            for (int i = 0; i < count; ++i) layers[i] = Text(names[i]);
            StoreArea(generation, view).SetStoreItem(slot, item, x, y, width, height, stack, Text(model), layers,
                new ReadOnlySpan<int>(rows, rowCount), (CX.Services.Radial.IconKind)kind, InputBit(rotate));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int StoreWindow(int generation, int view, int x, int y, int pressed, int hover, int flags, int confirmX, int confirmY)
    {
        try { StoreArea(generation, view).PlaceStore(x, y, pressed, hover, flags, confirmX, confirmY); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int StoreDrag(int generation, int view, int slot, int x, int y, int width, int height)
    {
        try { StoreArea(generation, view).MoveStoreDrag(slot, x, y, width, height); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int StoreBounds(int generation, int view, int slot, float* result)
    {
        try
        {
            if (result == null) throw new ArgumentNullException(nameof(result));
            StoreArea(generation, view).StoreBounds(slot).CopyTo(new Span<float>(result, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int StorePick(int generation, int view, int x, int y, int* result)
    {
        try
        {
            if (result == null) throw new ArgumentNullException(nameof(result));
            var area = StoreArea(generation, view);
            *result = area.CameraPresented && _window?.Aligned == true ? area.PickStore(x, y) : -1;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int StoreMetrics(int generation, int view, int top, float* result)
    {
        try
        {
            if (result == null) throw new ArgumentNullException(nameof(result));
            StoreArea(generation, view).ScrollStore(top).CopyTo(new Span<float>(result, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int StoreSpan(int generation, int view, double time, float* result)
    {
        try
        {
            if (result == null) throw new ArgumentNullException(nameof(result));
            *result = StoreArea(generation, view).BeginStoreScroll((float)time);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int StoreScroll(int generation, int view, double time, double offset, byte* up, byte* down)
    {
        try
        {
            StoreArea(generation, view).SetStoreScroll((float)time, (float)offset, Text(up), Text(down));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int StoreClose(int generation, int view)
    {
        try { StoreArea(generation, view).ReleaseStore(); return 0; }
        catch (Exception error) { return Fail(error); }
    }
}
