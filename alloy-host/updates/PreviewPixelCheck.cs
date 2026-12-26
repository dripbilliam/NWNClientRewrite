using System.IO;
using System.Numerics;
using CX.Alloy;
using CX.Framework;
using CX.Graphics;
using CX.Services.Nui;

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

    // Queue before PrePresent. CX partitions this raw layer after the model
    // view, so the screen samples the texture that CX draws in this frame.
    internal static void Queue(uint tex)
    {
        if (tex == 0 || NuiModelDoll.OfTexture(tex) is not { TargetW: Size, TargetH: Size })
            throw new InvalidDataException($"Expected a live {Size}x{Size} CX model texture, got {tex}.");
        var (x, y) = SampleOrigin();
        if (!GuiPass.Capturing || GuiCapture.LayerN != 0 || GuiCapture.DrawN != 0 ||
            !GuiCapture.BeginRawLayer(x, y, Size, Size, x, y, Size, Size))
            throw new InvalidDataException("Expected an empty CX GUI for the model sample.");

        float* quad = stackalloc float[]
        {
            -1, -1, 0, 0, 0,    1, -1, 0, 1, 0,    1,  1, 0, 1, 1,
            -1, -1, 0, 0, 0,    1,  1, 0, 1, 1,   -1,  1, 0, 0, 1
        };
        GuiCapture.Raw((byte*)quad, GuiCapture.TextVertexStride, GuiStream.FmtPos | GuiStream.FmtUv0,
            null, 6, 0, EngineTokens.TRIANGLES, Matrix4x4.Identity, unchecked((int)tex),
            AlloyRenderer.GlOne, AlloyRenderer.GlZero);
        if (GuiCapture.LayerN != 1 || GuiCapture.DrawN != 1)
            throw new InvalidDataException("CX refused the preview sampling quad.");
    }

    // Read once after PrePresent and before Present. ReadScreen returns packed RGB.
    internal static (int Ink, int Red, int Green) Read(ExtenderLog log)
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
