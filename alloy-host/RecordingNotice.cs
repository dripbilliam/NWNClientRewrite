using CX.Framework;
using CX.Services.Chat.Core;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

// NWNAnalog owns the area-load recorder. Its notice has no input or saved
// window state. CX includes it in the same popup list as other readouts.
internal sealed partial class RecordingNotice : IDisposable
{
    internal const string Message = "RECORDING AREA LOADS · Quit through Main Menu when finished";
    private readonly Window _window;
    private VertexBatch? _batch;
    private GlyphAtlas? _face;
    private int _width;
    private float _top;
    internal int Vertices { get; private set; }

    internal RecordingNotice()
    {
        _window = new Window(0, 0, 0, 0)
        {
            Focusable = false, HitTestOverride = static (_, _) => false, DrawOver = Draw
        };
    }

    private void Draw()
    {
        Vertices = 0;
        if (!TextRig.Ready || TextRig.Atlas is not { } face || TextRig.ViewportW <= 12) return;
        var batch = Layout(face, TextRig.ViewportW, GameGate.InModule);
        var layer = UiHostService.Windows(UiLayer.Popup);
        int before = layer.VertN;
        TextRig.DrawBatch(batch.AsSpan(), batch.VertexCount);
        Vertices = (layer.VertN - before) / VertexBatch.Floats;
    }

    // Rebuild on the actual CX font or viewport changing. The glyph positions
    // and atlas coordinates belong to this sheet, never a previous UI scale.
    private VertexBatch Layout(GlyphAtlas face, int width, bool inModule)
    {
        // Keep the startup progress bar and any scaled menu audio notice clear.
        float top = inModule ? 40 : Math.Max(80, 32 + face.LineHeight);
        if (_batch != null && _face == face && _width == width && _top == top) return _batch;
        var batch = _batch ??= new VertexBatch(face.SolidU, face.SolidV);
        batch.Reset(face.SolidU, face.SolidV);
        batch.Outline = 2f;
        float y = top + face.Ascent;
        foreach (string line in TextWrapper.Wrap(Message, Math.Max(1, width - 24), face.AdvanceOfCached))
        {
            UiText.Draw(batch, face, line, 12, y, 0xffff00, width);
            y += face.LineHeight;
        }
        _face = face;
        _width = width;
        _top = top;
        return batch;
    }

    public void Dispose() => UiHost.Unregister(_window);
}
