#if NWNANALOG_STANDALONE
using CX.Services.Inventory;

namespace CX.Services.Radial;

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