#if NWNANALOG_STANDALONE
using System.Numerics;
using System.Runtime.InteropServices;

namespace CX.Alloy;

internal static unsafe partial class Beams
{
    internal static bool ProjectionDetached => _alpha == null;
}

// Inspect the actual frame arena before PostPresent. Use the live shader's
// reflection for field offsets. No staging or additional draw is requested.
public sealed unsafe partial class AlloyRenderer
{
    internal static float SubmittedShaftAlpha()
    {
        var p = _vkBeam.Prog ?? throw new InvalidDataException("Missing Vulkan beam program.");
        var members = VkMembers(p);
        int color = members.Single(m => m.Name == "uColor").Offset;
        int source = members.Single(m => m.Name == "uProjSrc").Offset;
        int clip = members.Single(m => m.Name == "uZClip").Offset;
        var bytes = _vkc.ArenaBytes[.._vkc.ArenaUsed];
        int align = _vkc.Align;
        if (align <= 0 || p.BlockBytes <= 0) throw new InvalidDataException("Invalid Vulkan arena.");
        int found = 0;
        float alpha = float.NaN;
        for (int at = 0; at <= bytes.Length - p.BlockBytes; at += align)
        {
            var block = bytes.Slice(at, p.BlockBytes);
            if (MemoryMarshal.Read<float>(block[clip..]) != -20f) continue;
            var src = MemoryMarshal.Read<Vector4>(block[source..]);
            var c = MemoryMarshal.Read<Vector4>(block[color..]);
            if (src.W != -1 || src.Z >= 0 || c.X != 1 || c.Y != 1 || c.Z != 1) continue;
            alpha = c.W;
            ++found;
        }
        if (found != 1)
            throw new InvalidDataException($"Expected one shaft block, found {found} in {bytes.Length} bytes, " +
                $"size={p.BlockBytes} align={align} clip={clip} source={source} color={color}");
        return alpha;
    }
}
#endif
