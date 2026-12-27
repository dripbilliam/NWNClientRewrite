#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using CX.Engine;
using CX.Framework;
using CX.Services.Dialog;

namespace NWNAnalog.AlloyHost;

// The dispatch and both managed callbacks are synchronous. Only lend CX
// the message bytes and their native ExoStringRec headers during the call.
internal static unsafe class DialogMessages
{
    internal static void Entry(uint owner, uint speaker, byte[] text)
    {
        fixed (byte* p = text)
        {
            ExoStringRec record = new() { Buf = p, Len = (uint)text.Length };
            RustHost.DialogDispatchShowEntry(0, (nint)(&record), owner, speaker);
            DialogService.ReceiveStockEntry(in record, owner, speaker);
        }
    }

    internal static void Replies(byte[][] lines, ReadOnlySpan<uint> ids, int old, uint page, int more)
    {
        if (lines.Length != ids.Length || (uint)old > (uint)ids.Length || more is not (0 or 1))
            throw new ArgumentException("Invalid dialog page.");
        var records = new ExoStringRec[lines.Length];
        var pins = new GCHandle[lines.Length];
        try
        {
            for (int i = 0; i < lines.Length; ++i)
            {
                var line = lines[i] ?? throw new ArgumentException("Missing dialog line.");
                pins[i] = GCHandle.Alloc(line, GCHandleType.Pinned);
                records[i] = new() { Buf = (byte*)pins[i].AddrOfPinnedObject(), Len = (uint)line.Length };
            }
            fixed (ExoStringRec* rows = records)
            fixed (uint* indices = ids)
            {
                RustHost.DialogDispatchShowReplies(0, lines.Length, (nint)rows, (nint)indices, old, page, more);
                DialogService.ReceiveStockReplies(lines.Length, (nint)rows, (nint)indices, old, page, more);
            }
        }
        finally
        {
            foreach (var pin in pins) if (pin.IsAllocated) pin.Free();
        }
    }
}
#endif