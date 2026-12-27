using System.Runtime.InteropServices;
using CX.Framework;
using CX.Services.Radial;
#if !NWNANALOG_STANDALONE
using Slot = CX.Services.Radial.RadialService.StandaloneItemSlot;
#else
using Slot = CX.Services.Radial.RadialAction;
#endif

namespace NWNAnalog.AlloyHost;

internal unsafe class MenuActionSource
{
    internal readonly long Source;
    internal int Selection;
    private readonly delegate* unmanaged<long, int, nint,
        delegate* unmanaged<nint, int, byte*, byte*, byte*, int, byte*, long, int, int, int, int, int, int, int>, int> _slots;

    internal MenuActionSource(long source, delegate* unmanaged<long, int, nint,
        delegate* unmanaged<nint, int, byte*, byte*, byte*, int, byte*, long, int, int, int, int, int, int, int>, int> slots)
    {
        Source = source;
        _slots = slots;
    }

#if NWNANALOG_STANDALONE
    private MenuSelfInput? _player;
#endif
    private delegate* unmanaged<long, uint, byte*, long, int, int, int, int, int, int, int> _self;

    internal void BindSelf(uint actor, delegate* unmanaged<long, uint, byte*, long, int, int, int, int, int, int, int> callback)
    {
        if (callback == null) throw new ArgumentNullException(nameof(callback));
        if (_self != null) throw new InvalidOperationException("Duplicate self action binding.");
#if NWNANALOG_STANDALONE
        _player = new MenuSelfInput(actor, SelfAction);
#else
        SelfActions.BindStandalone(actor, SelfAction);
#endif
        _self = callback;
    }

    internal void UnbindSelf()
    {
        if (_self == null) return;
        _self = null;
#if NWNANALOG_STANDALONE
        _player?.Dispose();
        _player = null;
#else
        SelfActions.UnbindStandalone();
#endif
    }

    private bool SelfAction(uint actor, string key, long param, bool activate)
    {
        if (_self == null) throw new ObjectDisposedException(nameof(MenuActionSource));
        ushort spell = 0;
        byte cls = 0, domain = 0, meta = 0;
        bool spontaneous = false;
        if (key is "cast" or "sla")
            RustHost.SpellUnpackId(param, out spell, out cls, out domain, out meta, out spontaneous);
        fixed (byte* name = System.Text.Encoding.UTF8.GetBytes(key + "\0"))
        {
            int accepted = _self(Source, actor, name, param, spell, cls, domain, meta, spontaneous ? 1 : 0, activate ? 1 : 0);
            if ((uint)accepted > 1) throw new InvalidOperationException("Lost the live self-action source.");
            if (activate && accepted == 1) Selection = -2; // Dispatch after CX releases the held menu.
            return accepted == 1;
        }
    }

    // Borrow each list only during CX's request. The gameplay owner retains
    // the actual actions until dismissal, including children used by pins.
    private sealed class Read(MenuActionSource menu)
    {
        internal readonly MenuActionSource Menu = menu;
        internal readonly List<Slot> Rows = new();
    }

    internal Slot[] Slots(int parent)
    {
        var read = new Read(this);
        var handle = GCHandle.Alloc(read);
        try
        {
            int count = _slots(Source, parent, GCHandle.ToIntPtr(handle), &Add);
            if (count < 0 || count != read.Rows.Count)
                throw new InvalidDataException($"Invalid CX action slot source for {Source}, parent {parent}.");
            return read.Rows.ToArray();
        }
        finally { handle.Free(); }
    }

    [UnmanagedCallersOnly]
    private static int Add(nint state, int slot, byte* label, byte* icon, byte* count, int disabled,
                           byte* handler, long param, int child, int action, int cls, int domain, int meta, int spontaneous)
    {
        try
        {
            var read = (Read)GCHandle.FromIntPtr(state).Target!;
            if ((uint)slot >= RadialTree.SlotCount || action <= 0 || read.Rows.Any(s => s.Index == slot)) return -1;
            var menu = read.Menu;
            string method = Marshal.PtrToStringUTF8((nint)handler)!;
            if (method is "spell:cast" or "spell:sla")
                param = RustHost.SpellPackId(checked((ushort)param), checked((byte)cls), checked((byte)domain), checked((byte)meta), spontaneous != 0);
            string caption = Marshal.PtrToStringUTF8((nint)label)!;
            string image = Marshal.PtrToStringUTF8((nint)icon)!;
            string uses = Marshal.PtrToStringUTF8((nint)count)!;
#if NWNANALOG_STANDALONE
            var row = new RadialSlot(slot, child != 0 ? SlotKind.Creator : SlotKind.Entry, caption, image, uses,
                disabled != 0, param, default, default, default, default);
            read.Rows.Add(new Slot(row, method,
#else
            read.Rows.Add(new Slot(slot, caption, image, uses, disabled != 0, method, param,
#endif
                child != 0 ? null : () => menu.Selection = action,
                child != 0 ? () => menu.Slots(action) : null));
            return 0;
        }
        catch { return -1; } // No managed exception crosses the native callback.
    }
}