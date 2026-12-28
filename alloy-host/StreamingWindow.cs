using CX.Framework;
using CX.Services.Perf;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    private static Window? _streamingWindow;

    internal static Window InstallStreamingBar(ExtenderLog log)
    {
        if (_streamingWindow != null) throw new InvalidOperationException("Duplicate CX streaming bar.");
        int before = UiHost.Windows.Count;
        try
        {
            new StreamingBarService().Initialize(log, null!);
            if (UiHost.Windows.Count != before + 1 || UiHost.Windows[before] is not { Focusable: false } bar ||
                bar.DrawContent?.Method.DeclaringType != typeof(StreamingBarService))
                throw new InvalidOperationException("CX did not register its streaming bar.");
            return _streamingWindow = bar;
        }
        catch
        {
            if (UiHost.Windows.Count > before && UiHost.Windows[before] is { } added &&
                added.DrawContent?.Method.DeclaringType == typeof(StreamingBarService)) UiHost.Unregister(added);
            throw;
        }
    }

    internal static void ReleaseStreamingBar()
    {
        if (_streamingWindow is not { } bar) return;
        UiHost.Unregister(bar);
        _streamingWindow = null;
    }
}
