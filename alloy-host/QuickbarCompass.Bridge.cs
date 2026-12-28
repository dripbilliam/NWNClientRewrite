#if NWNANALOG_STANDALONE
namespace CX.Services.Quickbar;

public sealed unsafe partial class QuickbarService
{
    // The HUD publishes before UiHost draws. Stock and hidden bars may have
    // no registered CX bar window. Read the same applied result in all modes.
    internal static bool StandaloneCompass()
    {
        if (StandaloneInput == null) throw new InvalidOperationException("No standalone quickbar.");
        ApplyCompass();
        return _compassApplied;
    }
}
#endif
