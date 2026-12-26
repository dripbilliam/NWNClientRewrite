using System.Runtime.InteropServices;
using CX.Alloy;

namespace NWNAnalog.AlloyHost;

internal sealed unsafe partial class NuklearContext
{
    [StructLayout(LayoutKind.Sequential)]
    internal struct Inputs
    {
        internal nint Context, Commands, NullTexture, Convert, Clear;
        internal nint ContextSlot, WidgetSpace, Hovered;
    }

    [DllImport(Library)] private static extern nint nwn_nui_bake(byte* bytes, int len, float height,
        out nint rgba, out int width, out int rows);
    [DllImport(Library)] private static extern int nwn_nui_attach(nint owner, uint name, out Inputs inputs, nuint bytes);
    [DllImport(Library)] private static extern void nwn_nui_release(nint owner);
    [DllImport(Library)] private static extern nuint nwn_nui_queued(nint owner);
    [DllImport(Library)] private static extern nint nwn_nui_widget_layout(nuint count);

    private static byte[] EmbeddedFont()
    {
        using var ttf = typeof(NuklearContext).Assembly.GetManifestResourceStream("DejaVuSans")
            ?? throw new InvalidDataException("The NUI font is missing.");
        byte[] font = new byte[checked((int)ttf.Length)];
        ttf.ReadExactly(font);
        return font;
    }

    // CPU input check only. Use real baked glyph metrics and inspect the
    // Nuklear command queue before clearing it. Never register a GPU source.
    internal static void CheckLocalInput(Action<nint, Action<bool>> run)
    {
        byte[] font = EmbeddedFont();
        nint owner;
        fixed (byte* data = font)
            owner = nwn_nui_bake(data, font.Length, 16, out _, out _, out _);
        if (owner == 0) throw new InvalidOperationException("Nuklear font bake failed.");
        try
        {
            if (nwn_nui_attach(owner, VkTextures.NewName(), out var input, (nuint)sizeof(Inputs)) == 0 ||
                input.Context == 0 || input.Clear == 0)
                throw new InvalidOperationException("Nuklear context creation failed.");
            run(input.Context, populated =>
            {
                if ((nwn_nui_queued(owner) != 0) != populated)
                    throw new InvalidOperationException("Unexpected local window command queue.");
                ((delegate* unmanaged[Cdecl]<nint, void>)input.Clear)(input.Context);
            });
        }
        finally { nwn_nui_release(owner); }
    }
}