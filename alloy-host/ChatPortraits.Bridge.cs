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
        TextRig.RecordingPortrait = this;
        try { _draw(); }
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
        _window.DrawContent = _draw;
        ReleaseImages();
    }
}
#endif