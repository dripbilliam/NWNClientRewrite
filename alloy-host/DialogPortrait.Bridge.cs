#if NWNANALOG_STANDALONE
using System.Text;
using CX.Alloy.Db;

namespace CX.Ui;

public static unsafe partial class TextRig
{
    [ThreadStatic] internal static PortraitCatalog? RecordingPortrait;
}

// CX supplies the exact names it wants to sample, including any size variants.
// Keep the registry references across asynchronous uploads and page changes.
internal abstract class PortraitCatalog
{
    private readonly TexRegistry.ITextureFiles _files = TexRegistry.TextureFiles ??
        throw new InvalidOperationException("No portrait catalog.");
    protected readonly Dictionary<string, TexId> Images = new(StringComparer.OrdinalIgnoreCase);
    internal TexId Held(string name) => Images.GetValueOrDefault(name);
    protected abstract void Requested(string name);

    protected void ReleaseImages()
    {
        foreach (var id in Images.Values) TexRegistry.Release(id);
        Images.Clear();
    }

    internal int Read(ReadOnlySpan<byte> key)
    {
        if (TextRig.RecordingPortrait != this || !ReferenceEquals(_files, TexRegistry.TextureFiles))
            throw new InvalidOperationException("Retired portrait catalog.");
        string name = Encoding.ASCII.GetString(key);
        Requested(name);
        if (!Images.TryGetValue(name, out var id))
        {
            id = TexRegistry.Acquire(name, TexKind.Plain);
            try
            {
                TexRegistry.CheckCatalogAccess();
                if (id.IsNull) return 0;
                Images.Add(name, id);
            }
            catch { if (!id.IsNull) TexRegistry.Release(id); throw; }
        }
        return TexRegistry.Final(id) ? 0 : TextRig.ResolveSized(id, out _, out _);
    }
}

internal sealed class DialogPortrait : PortraitCatalog
{
    private string? _speakerImage;

    internal void SetImage(string? image)
    {
        if (string.Equals(image, _speakerImage, StringComparison.OrdinalIgnoreCase)) return;
        ReleaseImages();
        _speakerImage = image;
    }

    protected override void Requested(string name)
    {
        if (string.IsNullOrEmpty(_speakerImage)) throw new InvalidOperationException("Retired dialog portrait.");
    }
}
#endif