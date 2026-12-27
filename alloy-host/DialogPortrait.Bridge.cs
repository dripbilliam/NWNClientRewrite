#if NWNANALOG_STANDALONE
using System.Text;
using CX.Alloy.Db;

namespace CX.Ui;

public static unsafe partial class TextRig
{
    [ThreadStatic] internal static DialogPortrait? RecordingPortrait;
}

// CX supplies the exact names it wants to sample, including any size variants.
// Keep the registry references across asynchronous uploads and page changes.
internal sealed class DialogPortrait
{
    private readonly TexRegistry.ITextureFiles _files = TexRegistry.TextureFiles ??
        throw new InvalidOperationException("No dialog catalog.");
    private readonly Dictionary<string, TexId> _held = new(StringComparer.OrdinalIgnoreCase);
    private string? _speakerImage;

    internal TexId Held(string name) => _held.GetValueOrDefault(name);

    internal void SetImage(string? image)
    {
        if (string.Equals(image, _speakerImage, StringComparison.OrdinalIgnoreCase)) return;
        foreach (var id in _held.Values) TexRegistry.Release(id);
        _held.Clear();
        _speakerImage = image;
    }

    internal int Read(ReadOnlySpan<byte> key)
    {
        if (TextRig.RecordingPortrait != this || !ReferenceEquals(_files, TexRegistry.TextureFiles) ||
            string.IsNullOrEmpty(_speakerImage))
            throw new InvalidOperationException("Retired dialog portrait.");
        string name = Encoding.ASCII.GetString(key);
        if (!_held.TryGetValue(name, out var id))
        {
            id = TexRegistry.Acquire(name, TexKind.Plain);
            try
            {
                TexRegistry.CheckCatalogAccess();
                if (id.IsNull) return 0;
                _held.Add(name, id);
            }
            catch { if (!id.IsNull) TexRegistry.Release(id); throw; }
        }
        return TexRegistry.Final(id) ? 0 : TextRig.ResolveSized(id, out _, out _);
    }
}
#endif