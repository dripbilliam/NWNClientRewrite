using CX.Alloy.Db;
using CX.Framework;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

// The explanation and startup notice share the menu page's popup window.
// CX owns the tooltip timing, chrome, type and placement.
internal sealed class PreMainHint : IDisposable
{
    internal readonly Tooltip Tip = new();
#if NWNANALOG_STANDALONE
    internal readonly ThemedSkin Chrome = new();
#endif
    private readonly bool _multiplayer;
    private readonly Func<bool> _requested;
    private readonly Window _window;
    private VertexBatch? _batch;
    internal int HintVertices { get; private set; }
    internal int NoticeVertices { get; private set; }

    internal PreMainHint(SessionCatalog catalog, bool multiplayer, Func<bool> requested)
    {
        _multiplayer = multiplayer;
        _requested = requested;
#if NWNANALOG_STANDALONE
        Chrome.Raw.BindCatalog(catalog);
#endif
        _window = new Window(0, 0, 0, 0)
        {
            Focusable = false, HitTestOverride = static (_, _) => false, DrawOver = DrawHint
        };
    }

    internal string StartupNotice { get; set; } = "";

    private void DrawHint()
    {
        HintVertices = NoticeVertices = 0;
        bool active = _multiplayer ? !GameGate.AtMainMenu && !GameGate.InModule : GameGate.AtMainMenu;
        if (!_requested() || !active || KnobPanelService.IsOpen)
        {
            Tip.Cut();
            return;
        }
        if (TextRig.Atlas is not { } face || !TextRig.Ready) return;
        var batch = _batch ??= new VertexBatch(face.SolidU, face.SolidV);
        batch.Reset(face.SolidU, face.SolidV);
        // A missing button sound is nonfatal. The menu stays interactive.
        if (StartupNotice.Length > 0)
            UiText.Draw(batch, face, StartupNotice, 24, 24 + face.Ascent, PanelChrome.Tx,
                Math.Max(1, TextRig.ViewportW - 48));
        int noticeVertices = batch.VertexCount;
#if NWNANALOG_STANDALONE
        var skin = Chrome.Begin(KnobGroup.Log);
        Tip.DrawThemed(batch, face, skin, TextRig.ViewportW, TextRig.ViewportH);
        skin?.Flush();
#else
        Tip.Draw(batch, face, face.Ascent, PanelChrome.C(PanelChrome.ListBg), PanelChrome.Tx,
            TextRig.ViewportW, TextRig.ViewportH);
#endif
        int vertices = batch.VertexCount;
        if (vertices == 0) return;
        var layer = UiHostService.Windows(UiLayer.Popup);
        int before = layer.VertN;
        TextRig.DrawBatch(batch.AsSpan(), vertices);
        // A startup message shares this batch, even during the tooltip dwell.
        if (layer.VertN - before != vertices * VertexBatch.Floats) return;
        NoticeVertices = noticeVertices;
        HintVertices = vertices - noticeVertices;
    }

    public void Dispose()
    {
        Tip.Cut();
        UiHost.Unregister(_window);
#if NWNANALOG_STANDALONE
        Chrome.Raw.ReleaseStandalone();
#endif
        _batch = null;
    }
}
