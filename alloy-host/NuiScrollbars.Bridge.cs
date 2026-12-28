#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;

namespace NWNAnalog.AlloyHost;

internal static unsafe class NuiScrollbarsInput
{
    [StructLayout(LayoutKind.Sequential)]
    internal struct Inputs
    {
        internal nint Behavior, Draw;
        internal int Down, Clicked, ClickedPos, Delta, Wheel, Size;
    }

    [DllImport(NuklearContext.Library, CallingConvention = CallingConvention.Cdecl)]
    internal static extern Inputs* nwn_nui_scroll_inputs(nuint size);

    internal static Inputs Read()
    {
        var fields = nwn_nui_scroll_inputs((nuint)sizeof(Inputs));
        if (fields == null || fields->Behavior == 0 || fields->Draw == 0 || fields->Behavior == fields->Draw)
            throw new InvalidDataException("Missing native scrollbar entry points.");
        return *fields;
    }
}
#endif
