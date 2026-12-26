using CX.Ui;
#if NWNANALOG_STANDALONE
using CX.Engine;
#else
using CX.Services.Quickbar;
#endif

namespace NWNAnalog.AlloyHost;

// The settings and debug windows publish the same ten field keys in slots 3..12.
internal sealed class WindowFieldKeys : ITextInputKeys
{
    public uint Backspace { get; }
    public uint Delete { get; }
    public uint Left { get; }
    public uint Right { get; }
    public uint Home { get; }
    public uint End { get; }
    public uint A { get; }
    public uint C { get; }
    public uint X { get; }
    public uint V { get; }
    public Func<string, bool> CopyText { get; }
    public Func<string?> PasteText { get; }

    internal WindowFieldKeys(ReadOnlySpan<uint> keys, Func<string, bool> copy, Func<string?> paste)
    {
        if (keys.Length != 10) throw new InvalidDataException("Missing single-line input keys.");
        for (int i = 0; i < keys.Length; i++)
            if (keys[i] == 0 || keys[..i].Contains(keys[i]))
                throw new InvalidDataException("Invalid or repeated single-line input key.");
        Backspace = keys[0];
        Delete = keys[1];
        Left = keys[2];
        Right = keys[3];
        Home = keys[4];
        End = keys[5];
        A = keys[6];
        C = keys[7];
        X = keys[8];
        V = keys[9];
        CopyText = copy;
        PasteText = paste;
    }

    internal static int Modifiers(bool shift, bool ctrl, bool alt)
#if NWNANALOG_STANDALONE
        => (shift ? SdlKeymod.Shift : 0) | (ctrl ? SdlKeymod.Ctrl : 0) | (alt ? SdlKeymod.LAlt : 0);
#else
        => QuickbarService.StandaloneModifiers(shift, ctrl, alt);
#endif

    internal static WindowFieldKeys Password(uint[] codes, string paste)
        => new(codes.AsSpan(3, 10), static _ => false, () => paste);
}