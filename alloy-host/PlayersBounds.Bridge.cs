using System.Numerics;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using CX.Alloy.Db;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PvpRowBoxes(int generation, int view, int controls, Vector4* output)
    {
        try
        {
            if (output == null) throw new ArgumentNullException(nameof(output));
            PvpArea(generation, view).CopyPvpRowBoxes(new Span<Vector4>(output, controls));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    private Vector4 PvpLocalBox(Vector4 box)
    {
        box.X -= _pvpExtent.X;
        box.Y -= _pvpExtent.Y;
        return box;
    }

    private Vector4 PvpControlBox(int index)
    {
        var row = _pvpRows[index / 2];
        int o = ((index & 1) == 0 ? row.Button : row.Attitude).Index;
        Vector4 box = SheetBox(SceneDb.HitObjBMin[o], SceneDb.HitObjBMax[o]);
        box.Y -= _pvpRowTop;
        return box;
    }

    internal void CopyPvpRowBoxes(Span<Vector4> boxes)
    {
        RequirePvpRows();
        if (boxes.Length != checked(2 * _pvpRows.Count))
            throw new InvalidOperationException("Stale player-list control count.");
        // No UI callbacks or model writes between the sync and the last read.
        // The next update, individual queries and picks still read live CX state.
        HitFeed.Sync();
        for (int i = 0; i < boxes.Length; ++i)
            boxes[i] = PvpLocalBox(PvpControlBox(i));
    }
}
