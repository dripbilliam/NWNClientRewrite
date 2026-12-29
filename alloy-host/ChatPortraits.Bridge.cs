#if NWNANALOG_STANDALONE
using CX.Alloy.Db;
using CX.Ui;

namespace CX.Services.Chat;

// One lease per CX draw band. The two bands can record different speakers.
// Keep the exact keys CX sampled until it stops requesting them or the area ends.
internal sealed class ChatPortraits : PortraitCatalog, IDisposable
{
    private readonly Window _window;
    private readonly Action _draw;
    private readonly HashSet<string> _sampled = new(StringComparer.OrdinalIgnoreCase);

    // The live report runs after CX has batched all windows on the layer.
    // A command can span two windows, so use vertex offsets.
    private int _frame, _first, _end;

    internal bool TryGetRange(UiLayer layer, out int first, out int end)
    {
        first = _first;
        end = _end;
        // A loading panel can reset the stream without running DrawFrame.
        return first < end && _frame == UiHost.DrawFrameNo && _window.DrawBand == layer &&
            end <= UiHostService.Windows(layer).VertN / VertexBatch.Floats;
    }

    internal ChatPortraits(Window window)
    {
        _window = window;
        _draw = window.DrawContent ?? throw new InvalidOperationException("No chat recorder.");
        window.DrawContent = Record;
    }

    protected override void Requested(string name) => _sampled.Add(name);

    private void Record()
    {
        if (TextRig.RecordingPortrait != null) throw new InvalidOperationException("Nested portrait draw.");
        _first = _end = 0;
        var stream = UiHostService.Windows(_window.DrawBand);
        int first = stream.VertN / VertexBatch.Floats;
        TextRig.RecordingPortrait = this;
        try
        {
            _draw();
            _first = first;
            _end = stream.VertN / VertexBatch.Floats;
            _frame = UiHost.DrawFrameNo;
        }
        finally
        {
            TextRig.RecordingPortrait = null;
            // Dictionary.Remove is safe during enumeration on the target runtime.
            foreach (var (name, id) in Images)
            {
                if (_sampled.Contains(name)) continue;
                Images.Remove(name);
                TexRegistry.Release(id);
            }
            _sampled.Clear();
        }
    }

    public void Dispose()
    {
        _frame = _first = _end = 0;
        _window.DrawContent = _draw;
        ReleaseImages();
    }
}
#endif