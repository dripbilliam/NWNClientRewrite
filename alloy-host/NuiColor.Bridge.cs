#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using System.Text;
using CX.Engine;

namespace NWNAnalog.AlloyHost;

internal static unsafe class NuiColorInput
{
    [StructLayout(LayoutKind.Sequential)]
    internal struct Inputs
    {
        internal nint Width, AddText, Edit, Block, Clear;
    }

    [DllImport(NuklearContext.Library)] private static extern Inputs* nwn_nui_color_inputs(nuint size);
    [DllImport(NuklearContext.Library)] private static extern nint nwn_nui_font(nint ctx);
    [DllImport(NuklearContext.Library)] private static extern void nwn_nui_text(nint ctx, byte* text, nint length);

    internal static void Text(nint ctx, string text)
    {
        var bytes = Encoding.UTF8.GetBytes(text + "\0");
        fixed (byte* p = bytes) nwn_nui_text(ctx, p, bytes.Length - 1);
    }

    internal static Inputs Read(in NuklearContext.Inputs source, out NkUserFont font)
    {
        var fields = nwn_nui_color_inputs((nuint)sizeof(Inputs));
        if (fields == null || fields->Width == 0 || fields->AddText == 0 || fields->Edit == 0 ||
            fields->Block == 0 || fields->Clear != source.Clear || source.Context == 0 ||
            source.ContextSlot == 0 || *(nint*)source.ContextSlot != source.Context)
            throw new InvalidDataException("Missing live Nuklear text operations.");
        font = new NkUserFont(nwn_nui_font(source.Context));
        if (font.IsNull || font.Width != fields->Width || font.UserData == 0 || font.Height <= 0)
            throw new InvalidDataException("Unexpected Nuklear font layout.");
        return *fields;
    }
}
#endif
