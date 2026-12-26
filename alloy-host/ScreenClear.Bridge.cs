#if NWNANALOG_STANDALONE
using System.Numerics;

namespace CX.Alloy;

// The standalone window has no original RenderInterface hook. Supply its
// actual input to CX, which owns both the Rust latch and the managed color.
internal static unsafe partial class ScreenOwner
{
    internal static void SupplyClearColor(Vector3 colour)
    {
        RiSetClearColorFn set = &OnSetClearColor;
        set(colour.X, colour.Y, colour.Z, 1f);
    }
}
#endif
