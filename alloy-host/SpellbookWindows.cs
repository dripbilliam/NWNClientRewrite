#if NWNANALOG_STANDALONE
using CX.Framework;
using CX.Services.Spellbook;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

// Key lookup requires the same synchronized player and view as the spell data.
// Keep the callbacks alive until CX has closed the windows for that player.
internal sealed class SpellbookWindows(SpellbookInput player, SpellbookWindowInput window,
    Func<KnobPanel.WindowKeys> bindKeys) : IDisposable
{
    internal bool Installed { get; private set; }

    internal void Activate(ExtenderLog log, HookService hooks)
    {
        if (Installed) return;
        SpellbookService.RequirePointerBinding();
        KnobPanelService.StandaloneKeys(bindKeys());
        try
        {
            SpellbookService.InstallStandalone(log, hooks, player, window);
            Installed = true;
        }
        catch
        {
            KnobPanelService.StandaloneKeys(null);
            throw;
        }
    }

    public void Dispose()
    {
        if (!Installed) return;
        Installed = false;
        try { KnobPanelService.StandaloneKeys(null); }
        finally { SpellbookService.ReleaseStandalone(player); }
    }
}
#endif
