#if NWNANALOG_STANDALONE
using CX.Services.Chat.Core;
using CX.Services.Nameplate;

namespace CX.Services.CombatText;

public sealed partial class FloatyTable
{
    public sealed partial class Slot { internal PlateIdentity? Identity; }
    // This private managed queue never crosses the ABI. Only its individual
    // PlateIdentity values are lent to Rust.
    [System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Auto)]
    private partial struct Pending { internal PlateIdentity? Identity; }
    private readonly PlateIdentity[] _admitTargets = new PlateIdentity[MaxSlots];

    internal int PendingCount { get { lock (_lock) return (_head + Ring - _tail) % Ring; } }
    internal long Expired { get; private set; }

    partial void BindTarget(ref Pending p) => p.Identity = CombatTextService.CaptureTarget(this, p.Id);

    // The catalog lifetime probe exercises the same enqueue with explicit keys.
    internal bool Note(uint id, FloatyKind kind, ColorRun[] runs, float r, float g, float b, PlateIdentity identity)
    {
        if (identity.Id != id || identity.NativeLifetime <= 0 || identity.KnownLifetime <= 0)
            throw new InvalidDataException("Invalid combat disclosure.");
        var p = Record(id, kind, runs, r, g, b);
        p.Identity = identity;
        return Enqueue(p);
    }

    partial void Clearing()
    {
        Array.Clear(_ring);
        Array.Clear(_admitTargets);
    }

    partial void Expiring(Slot s)
    {
        if (s.Identity.HasValue) ++Expired;
    }

    static partial void Releasing(Slot s) => s.Identity = null;

    // Borrow the IDs CX still needs in the next input frame, including
    // targets that have no plate of their own.
    internal uint[] StandaloneIds()
    {
        HashSet<uint> ids = [];
        for (int i = 0; i < _liveCount; ++i) ids.Add(_live[i].Id);
        lock (_lock)
            for (int i = _tail; i != _head; i = (i + 1) % Ring)
                ids.Add(_ring[i].Id);
        return ids.ToArray();
    }

    // The area supplies withdrawals between draws. Compact only the withdrawn
    // lifetime out of the CX ring and its already ordered live view.
    internal int WithdrawStandalone(uint id, long native, long known)
    {
        int removed = 0;
        lock (_lock)
        {
            int next = _tail;
            for (int read = _tail; read != _head; read = (read + 1) % Ring)
            {
                if (_ring[read].Identity?.Matches(id, native, known) == true)
                {
                    ++removed;
                    _ring[read] = default;
                    continue;
                }
                if (next != read)
                {
                    _ring[next] = _ring[read];
                    _ring[read] = default;
                }
                next = (next + 1) % Ring;
            }
            _head = next;
        }

        int count = 0;
        for (int i = 0; i < _liveCount; ++i)
        {
            Slot slot = _live[i];
            if (slot.Identity?.Matches(id, native, known) == true)
            {
                Retire(slot);
                ++removed;
            }
            else _live[count++] = slot;
        }
        Array.Clear(_live, count, _liveCount - count);
        _liveCount = count;
        return removed;
    }
}
#endif
