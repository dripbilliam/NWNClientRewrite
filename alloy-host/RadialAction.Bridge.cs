#if NWNANALOG_STANDALONE
namespace CX.Services.Radial
{
    // The row is CX's own slot. The backend supplies the associated entry
    // or creator callback for the lifetime of the disclosure.
    internal sealed record RadialAction(RadialSlot Row, string Handler, Action? Activate, Func<RadialAction[]>? Children)
    {
        internal int Index => Row.Index;
    }
}
#endif