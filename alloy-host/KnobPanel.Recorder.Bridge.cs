#if NWNANALOG_STANDALONE
using CX.Alloy;

namespace CX.Ui;

public static unsafe partial class TextRig
{
    internal static bool RecordingInto(UiDrawList layer) => ReferenceEquals(_record.Into, layer);
}

public sealed unsafe partial class KnobPanelService
{
    // The existing diagnostics consume a count of floats across all batches,
    // including any body or artwork batches flushed inside KnobPanel.Emit.
    internal static int StandaloneVertices { get; private set; }

    private readonly struct SettingsRecording : IDisposable
    {
        private readonly UiDrawList? _layer;
        private readonly int _start;

        internal SettingsRecording(Window? window)
        {
            StandaloneVertices = 0;
            if (window == null || !Renderer.OnVulkan || !GuiPass.Capturing) return;
            var layer = UiHostService.Windows(window.DrawBand);
            if (!TextRig.RecordingInto(layer)) return;
            _layer = layer;
            _start = layer.VertN;
        }

        internal bool Active => _layer != null;

        public void Dispose()
        {
            if (_layer != null) StandaloneVertices = _layer.VertN - _start;
        }
    }
}
#endif