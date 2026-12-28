#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using CX.Services.CombatText;
using CX.Services.Nameplate;

namespace CX.Framework;

public static unsafe partial class RustHost
{
    [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_window_floaty_choose_admit_slot(
        byte* used, PlateIdentity* ids, byte* kinds, long* seqs, int* stacks, nuint len,
        PlateIdentity* target, byte kind, int maxPerTarget, RustFloatyAdmitDecision* decision);

    internal static RustFloatyAdmitDecision FloatyChooseAdmitSlot(
        ReadOnlySpan<byte> used, ReadOnlySpan<PlateIdentity> ids, ReadOnlySpan<byte> kinds,
        ReadOnlySpan<long> seqs, ReadOnlySpan<int> stacks,
        PlateIdentity target, byte kind, int maxPerTarget)
    {
        const int count = FloatyTable.MaxSlots;
        if (used.Length != count || ids.Length != count || kinds.Length != count ||
            seqs.Length != count || stacks.Length != count || sizeof(PlateIdentity) != 32)
            throw new InvalidDataException("Unexpected CX combat slot layout.");
        RustFloatyAdmitDecision result = default;
        fixed (byte* occupied = used, classes = kinds)
        fixed (PlateIdentity* keys = ids)
        fixed (long* order = seqs)
        fixed (int* rows = stacks)
        {
            if (cxrs_window_floaty_choose_admit_slot(occupied, keys, classes, order, rows, count,
                &target, kind, maxPerTarget, &result) == 0)
                throw new InvalidOperationException("CX declined combat target inputs.");
        }
        return result;
    }
}
#endif
