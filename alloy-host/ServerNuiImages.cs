using System.Runtime.InteropServices;
using System.Text.Json;
using CX.Services.Radial;
using CX.Ui;
using static NWNAnalog.AlloyHost.Nuklear;

namespace NWNAnalog.AlloyHost;

internal sealed unsafe partial class ServerNuiBody
{
    // A single resref may occur in multiple rows and subimages of this window.
    // Retain the reference through the flush, never a texture ID across frames.
    private readonly HashSet<string> _heldImages = new(StringComparer.OrdinalIgnoreCase);
    private readonly HashSet<string> _frameImages = new(StringComparer.OrdinalIgnoreCase);
    internal int HeldImages => _heldImages.Count;

    internal void SweepImages()
    {
        _heldImages.RemoveWhere(name =>
        {
            if (_frameImages.Contains(name)) return false;
            TextRig.DropStandaloneIcon(name);
            return true;
        });
        _frameImages.Clear();
    }

    internal void ReleaseImages()
    {
        _frameImages.Clear();
        SweepImages();
    }

    private NativeImage InstalledImage(string name, JsonElement region, int index)
    {
        if (name.StartsWith('@'))
            throw new NotSupportedException("Special NUI images require the CX item or model service.");
        if (!UiHostService.StandaloneActive || !RadialIcons.Standalone)
            throw new InvalidOperationException("Server NUI images require the active CX icon catalog.");

        if (_heldImages.Add(name))
        {
            try { TextRig.HoldStandaloneIcon(name); }
            catch { _heldImages.Remove(name); throw; }
        }
        _frameImages.Add(name);
        float w = Dimension(region, "w", 0, index), h = Dimension(region, "h", 0, index);
        if (w <= 0 || h <= 0)
        {
            int id = TextRig.ResolveTid(name);
            return id == 0 ? default : nk_image_id(id);
        }

        // The server supplies pixel coordinates. Keep the native uint16 fields
        // in range before the C cast, leaving subimage UVs to Nuklear.
        static ushort Pixel(float value) => unchecked((ushort)(int)(value % 65536f));
        var rect = new Bounds
        {
            X = Pixel(Dimension(region, "x", 0, index)),
            Y = Pixel(Dimension(region, "y", 0, index)),
            W = Pixel(w), H = Pixel(h)
        };
        int tid = TextRig.ResolveSized(name, out int width, out int height);
        if (tid == 0) return default;
        return nk_subimage_id(tid, checked((ushort)width), checked((ushort)height), rect);
    }

    private void Image(nint ctx, JsonElement element, string type, string id, int index, bool enabled, string image)
    {
        bool absent = image is "" or "****";
        var data = absent ? default : InstalledImage(image, At(element, "image_region", index), index);
        // Loading is a CX catalog state. Never enqueue texture 0.
        if (!absent && data.Handle == 0) { nk_spacer(ctx); return; }
        if (type == "image")
        {
            if (absent) nk_spacer(ctx);
            else nk_image(ctx, data);
            return;
        }

        int clicked = absent ? nk_button_label(ctx, "") : nk_button_image(ctx, data);
        if (clicked != 0 && enabled && id.Length != 0)
            _window.Event("click", id, index);
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct NativeImage
    {
        public nint Handle;
        public ushort Width, Height;
        public fixed ushort Region[4];
    }

    [DllImport(NuklearContext.Library)] private static extern NativeImage nk_image_id(int id);
    [DllImport(NuklearContext.Library)] private static extern NativeImage nk_subimage_id(int id, ushort w, ushort h, Bounds region);
    [DllImport(NuklearContext.Library)] private static extern void nk_image(nint ctx, NativeImage image);
    [DllImport(NuklearContext.Library)] private static extern int nk_button_image(nint ctx, NativeImage image);
}
