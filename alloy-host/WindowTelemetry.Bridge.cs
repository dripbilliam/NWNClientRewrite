#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;

namespace CX.Graphics.Rhi;

internal sealed unsafe partial class VkBackend
{
    // The renderer can submit a held list before present, and a resize may
    // still be using the previous chain. Both facts belong to the device.
    [StructLayout(LayoutKind.Sequential)]
    internal struct WindowFacts
    {
        internal uint Held, Width, Height;
    }

    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_vk_window_facts(nint device, WindowFacts* output);

    internal WindowFacts ReadWindowFacts()
    {
        WindowFacts facts = default;
        if (_dev == 0 || cxrs_vk_window_facts(_dev, &facts) != 0)
            throw new InvalidOperationException("CX refused Vulkan window diagnostics.");
        return facts;
    }

    internal bool HostFrameHeld => ReadWindowFacts().Held != 0;
}
#endif
