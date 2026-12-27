#if NWNANALOG_STANDALONE
using CX.Services.Inventory;

namespace CX.Services.Radial;

public readonly partial record struct RadialSlot
{
    // Null is an original-game member function, empty is a creator without an entry.
    internal string? EntryName { get; init; }
}

internal static unsafe partial class RadialPins
{
    private static bool HasEntry(in RadialSlot s) =>
        s.EntryName == null ? s.Fn != 0 : s.EntryName.Length != 0;
}

internal static unsafe partial class SelfActions
{
    private static string? StandaloneKey(string name)
    {
        if (MenuSelfInput.Current == null) return null;
        foreach (Handler handler in Table)
            if (name == (handler.Spell ? "spell:" : "creature:") + handler.Key)
                return Prefix + handler.Key;
        return null;
    }
}

// A single live menu borrows the controlled actor. The menu target can
// be a different object. Only its owning connection may withdraw the input.
internal sealed class MenuSelfInput : IDisposable
{
    internal static MenuSelfInput? Current { get; private set; }
    private readonly uint _actor;
    private readonly Func<uint, string, long, bool, bool> _action;

    internal MenuSelfInput(uint actor, Func<uint, string, long, bool, bool> action)
    {
        ArgumentNullException.ThrowIfNull(action);
        if (actor is 0 or InventoryModel.Invalid) throw new ArgumentOutOfRangeException(nameof(actor));
        if (Current != null || SelfActions.Ready) throw new InvalidOperationException("CX self action source in use.");
        _actor = actor;
        _action = action;
        Current = this;
    }

    internal bool Request(string key, long param, bool activate) =>
        Current == this && _action(_actor, key, param, activate);

    public void Dispose()
    {
        if (Current == this) Current = null;
    }
}
#endif