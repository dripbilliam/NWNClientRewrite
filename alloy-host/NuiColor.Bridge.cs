#if NWNANALOG_STANDALONE
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Text;
using CX.Engine;
using CX.Framework;
using CX.Services.Nui;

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

    [DllImport("cxrs")] private static extern byte cxrs_nui_color_attach(nint ctx, nint slot,
        nint hooks, Inputs* fields, delegate* unmanaged[Cdecl]<byte, int*, byte> codepoint);
    [DllImport("cxrs")] internal static extern byte cxrs_nui_color_detach(nint ctx);

    private static HookService? _hooks;
    private static nint _owner;

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    private static byte Codepoint(byte b, int* point)
    {
        if (StandaloneCodepage.Active == null) return 0;
        *point = Native.Codepoint(b);
        return 1;
    }

    internal static void Attach(in NuklearContext.Inputs input, ExtenderLog log)
    {
        if (_hooks != null) throw new InvalidOperationException("Duplicate NUI text owner.");
        _ = (NuiKnobs.Enabled, NuiKnobs.ColorTokens);
        var fields = Read(input, out _);
        var hooks = new HookService(log);
        bool bound = false;
        try
        {
            if (cxrs_nui_color_attach(input.Context, input.ContextSlot, hooks.RustHandle, &fields, &Codepoint) != 1)
                throw new InvalidOperationException("CX rejected the native NUI text operations.");
            bound = true;
            if (RustHost.HooksCommit(hooks.RustHandle) != 0)
                throw new InvalidOperationException("CX could not install the NUI text hooks.");
        }
        catch
        {
            hooks.Dispose();
            if (bound) Release(input.Context);
            throw;
        }
        _owner = input.Context;
        _hooks = hooks;
    }

    internal static void Detach(nint ctx)
    {
        if (_hooks == null || ctx != _owner) throw new InvalidOperationException("Stale NUI text owner.");
        _hooks.Dispose();
        Release(ctx);
        _hooks = null;
        _owner = 0;
    }

    private static void Release(nint ctx)
    {
        if (cxrs_nui_color_detach(ctx) != 1) throw new InvalidOperationException("CX rejected NUI text release.");
    }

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
