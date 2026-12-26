#if NWNANALOG_STANDALONE
using CX.Alloy;
using CX.Framework;

namespace CX.Services.Nui;

internal static unsafe partial class NuiModelView
{
    // Original-game initialization installs hooks and enables Prepare/Loaded.
    // A standalone owner supplies an actual viewport and uses CX's Frame and Show.
    internal static void InstallStandalone(ExtenderLog log, Func<string, int, int, IViewport?> open)
    {
        ArgumentNullException.ThrowIfNull(log);
        ArgumentNullException.ThrowIfNull(open);
        if (_openViewport != null || _s.Ready || !GuiPass.Capturing || _s.Views.Count != 0 ||
            !FrameRegistry.Global.Register(FramePhase.PrePresent, 1, Frame, "NuiModelView.frame", log))
            throw new InvalidOperationException("Cannot install CX model views.");
        _s.Log = log;
        _openViewport = open;
    }

    // A card can outlive its last Show by LingerMs. A retiring module cannot
    // lend its scenes or resource catalog to the next one, even during linger.
    internal static void ReleaseAreaViews()
    {
        if (_openViewport == null) return;
        for (int i = _s.Views.Count - 1; i >= 0; --i)
            if (_s.Views[i].Owned) Release(_s, _s.Views[i]);
    }

    internal static void ReleaseStandalone()
    {
        if (_openViewport == null) return;
        ReleaseAreaViews();
        if (_s.Views.Count != 0) throw new InvalidOperationException("Live CX window model views at shutdown.");
        lock (_s.Jobs)
        {
            // The last view has been released. Queued names have no consumer.
            _s.Jobs.Clear();
            _s.JobN = 0;
        }
        _s.CapSaid = false;
        _s.Log = null;
        _openViewport = null;
    }
}
#endif
