using System.IO;
using CX.Alloy;
using CX.Framework;
using CX.Graphics;

namespace NWNAnalog.Upgrade;

internal static unsafe class PreviewPixelCheck
{
    private const int Size = 64;

    private static (int X, int Y) SampleOrigin()
    {
        if (!GuiPass.Screen(out int width, out int height) || width < Size || height < Size)
            throw new InvalidDataException("Missing screen for the CX model preview.");
        return ((width - Size) / 2, (height - Size) / 2);
    }

    // Read once after PrePresent and before Present. ReadScreen returns packed RGB.
    internal static (int Ink, int Red, int Green) Read(ExtenderLog log, byte[]? capture = null)
    {
        var (x, y) = SampleOrigin();
        if (GuiCapture.LayerN != 0 || GuiCapture.DrawN != 0 ||
            AlloyDevice.VulkanMade is not { Faults: 0, HostFrameHeld: true } vk)
            throw new InvalidDataException("Missing CX GUI submission for the model sample.");
        byte* rgb = stackalloc byte[Size * Size * 3];
        string? error = NullGl.ReadScreen(vk, log, x, y, Size, Size, rgb);
        if (error != null) throw new InvalidDataException(error);
        if (vk.HostFrameHeld || vk.ScreenNow.IsNull || vk.Faults != 0)
            throw new InvalidDataException("CX preview readback failed to leave a presentable screen.");

        if (capture != null)
        {
            if (capture.Length != Size * Size * 3) throw new ArgumentException(nameof(capture));
            new ReadOnlySpan<byte>(rgb, capture.Length).CopyTo(capture);
        }

        // Ignore near-black samples and small channel differences on neutral edges.
        const int tolerance = 8;
        int ink = 0, red = 0, green = 0;
        for (int i = 0; i < Size * Size * 3; i += 3)
        {
            int r = rgb[i], g = rgb[i + 1], b = rgb[i + 2];
            if (r <= tolerance && g <= tolerance && b <= tolerance) continue;
            ink++;
            if (r > g + tolerance) red++;
            if (g > r + tolerance) green++;
        }
        return (ink, red, green);
    }
}
