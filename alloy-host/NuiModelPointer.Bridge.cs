#if NWNANALOG_STANDALONE
using CX.Alloy;

namespace CX.Services.Nui;

internal static unsafe partial class NuiModelView
{
    private sealed partial class ViewData
    {
        public Func<(int X, bool Down)>? WindowPointer;
    }

    // The application window already owns capture. Borrow the live input
    // only for the view CX selected, and only while its context is current.
    private static bool BindWindowPointer(ViewData view, nint context,
        Func<(int X, bool Down)>? read, out int x)
    {
        x = 0;
        if (view.WindowContext != context || !NuiFlush.OwnsStandalone(context) || read == null)
            return false;
        var press = read();
        if (!press.Down) return false;
        x = press.X;
        view.WindowPointer = read;
        return true;
    }

    private static (int X, bool Down) ReadWindowPointer(ViewData view)
    {
        try
        {
            if (!NuiFlush.OwnsStandalone(view.WindowContext) || view.WindowPointer is not { } read)
                throw new InvalidOperationException("The model lost its pointer owner.");
            return read();
        }
        catch
        {
            EndDrag(view);
            throw;
        }
    }
}
#endif
