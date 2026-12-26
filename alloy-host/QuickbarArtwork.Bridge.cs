#if NWNANALOG_STANDALONE
using CX.Alloy.Db;
using CX.Services.Radial;
using CX.Ui;

namespace CX.Services.Quickbar;

// A button and a drag can show the same name. Each holds its own CX reference
// until replacement or withdrawal. Only the registry owns the Vulkan texture.
internal sealed class QuickbarArtwork : IDisposable
{
    private static QuickbarArtwork? _active;
    private readonly TexRegistry.ITextureFiles _files;
    private readonly TexId[] _buttons = new TexId[QuickbarNative.Buttons + 1];

    internal QuickbarArtwork()
    {
        _files = TexRegistry.TextureFiles ?? throw new InvalidOperationException("No quickbar catalog.");
        if (_active != null) throw new InvalidOperationException("Previous quickbar artwork still active.");
        _active = this;
    }

    private void CheckOwner()
    {
        if (_active != this || !ReferenceEquals(_files, TexRegistry.TextureFiles))
            throw new InvalidOperationException("Stale quickbar artwork.");
    }

    internal TexId Set(int button, string? name)
    {
        CheckOwner();
        if ((uint)button >= _buttons.Length) throw new ArgumentOutOfRangeException(nameof(button));
        TexId next = default;
        if (!string.IsNullOrEmpty(name))
        {
            if (name.Length > RadialIcons.ResRefLen || name.Contains('\0') || !System.Text.Ascii.IsValid(name))
                throw new ArgumentException("Invalid quickbar icon name.", nameof(name));
            next = ItemArtwork.AcquireIcon(name, TexKind.Plain);
            try { TexRegistry.CheckCatalogAccess(); }
            catch { TexRegistry.Release(next); throw; }
        }
        TexId old = _buttons[button];
        _buttons[button] = next;
        if (!old.IsNull) TexRegistry.Release(old);
        return next;
    }

    internal static int Resolve(string name)
    {
        if (string.IsNullOrEmpty(name)) return 0;
        var view = _active ?? throw new InvalidOperationException("No active quickbar artwork.");
        view.CheckOwner();
        foreach (TexId id in view._buttons)
            if (!id.IsNull && string.Equals(TexRegistry.ResrefOf(id), name, StringComparison.OrdinalIgnoreCase))
                return TextRig.ResolveSized(id, out _, out _);
        throw new InvalidOperationException($"No active quickbar icon {name}.");
    }

    public void Dispose()
    {
        if (_active != this) return;
        CheckOwner();
        foreach (TexId id in _buttons) if (!id.IsNull) TexRegistry.Release(id);
        Array.Clear(_buttons);
        _active = null;
    }
}
#endif