namespace CX.Alloy;

// Read-only Vulkan counters from the live world pass.
public sealed unsafe partial class AlloyRenderer
{
    internal static long HostDraws => _vkc.Drawn;
    internal static long HostSkipped => _vkc.Skipped;
}
