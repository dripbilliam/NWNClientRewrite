using System.Runtime.InteropServices;
using System.Text.Json;
using CX.Services.Radial;
using CX.Services.Nui;
using CX.Framework;
using CX.Alloy.Db;
using CX.Ui;
using static NWNAnalog.AlloyHost.Nuklear;

namespace NWNAnalog.AlloyHost;

internal sealed unsafe partial class ServerNuiBody
{
    // A single resref may occur in multiple rows and subimages of this window.
    // Retain the reference through the flush, never a texture ID across frames.
    private readonly HashSet<string> _heldImages = new(StringComparer.OrdinalIgnoreCase);
    private readonly HashSet<string> _frameImages = new(StringComparer.OrdinalIgnoreCase);
    private readonly HashSet<string> _frameItems = new(StringComparer.Ordinal);
    private readonly Dictionary<string, NuiItemIcons.StandaloneImage> _itemImages = new(StringComparer.Ordinal);
    private readonly Dictionary<string, NuiModelView.StandaloneImage> _modelImages = new(StringComparer.Ordinal);
    internal int HeldImages => _heldImages.Count + _itemImages.Count + _modelImages.Count;
    internal Action<string, int, int>? InspectItem;

    internal void SweepImages()
    {
        _heldImages.RemoveWhere(name =>
        {
            if (_frameImages.Contains(name)) return false;
            TextRig.DropStandaloneIcon(name);
            return true;
        });
        foreach (var (name, image) in _itemImages)
        {
            if (_frameItems.Contains(name)) continue;
            image.Dispose();
            _itemImages.Remove(name);
        }
        foreach (var (name, image) in _modelImages)
        {
            if (_frameItems.Contains(name)) continue;
            image.Dispose();
            _modelImages.Remove(name);
        }
        _frameImages.Clear();
        _frameItems.Clear();
    }

    internal void ReleaseModels()
    {
        foreach (var image in _modelImages.Values) image.Dispose();
        _modelImages.Clear();
    }

    internal void ReleaseImages()
    {
        _frameImages.Clear();
        _frameItems.Clear();
        SweepImages();
    }

    private NativeImage InstalledImage(string name, JsonElement region, int index)
    {
        if (name.StartsWith('@') && !name.StartsWith(ImageNames.Item, StringComparison.Ordinal) &&
            !name.StartsWith(ImageNames.Look, StringComparison.Ordinal) && !name.StartsWith(ImageNames.Model, StringComparison.Ordinal))
            throw new NotSupportedException("Unsupported server NUI image type.");
        if (!UiHostService.StandaloneActive || !RadialIcons.Standalone)
            throw new InvalidOperationException("Server NUI images require the active CX icon catalog.");

        float w = Dimension(region, "w", 0, index), h = Dimension(region, "h", 0, index);
        int tid, width, height;
        if (name.StartsWith(ImageNames.Model, StringComparison.Ordinal))
        {
            _modelImages.TryGetValue(name, out var held);
            var image = NuiModelView.StandaloneImage.Load(_window.Context, name, held);
            if (image == null) return default;
            if (!ReferenceEquals(held, image))
            {
                _modelImages[name] = image;
                held?.Dispose();
            }
            _frameItems.Add(name);
            tid = image.Resolve(out width, out height);
        }
        else if (name.StartsWith('@'))
        {
            _itemImages.TryGetValue(name, out var held);
            var image = NuiItemIcons.LoadStandalone(_window.Context, name, held);
            if (image == null) return default;
            if (!ReferenceEquals(held, image))
            {
                _itemImages[name] = image;
                held?.Dispose();
            }
            _frameItems.Add(name);
            tid = image.Resolve(out width, out height);
        }
        else
        {
            if (_heldImages.Add(name))
            {
                try { TextRig.HoldStandaloneIcon(name); }
                catch { _heldImages.Remove(name); throw; }
            }
            _frameImages.Add(name);
            tid = TextRig.ResolveSized(name, out width, out height);
        }
        // Reacquiring an idle catalog slot can expose the old name while
        // CX queues a replacement sampler. Keep the hold, but submit only
        // after the same registry check that admits a world frame.
        if (tid == 0 || !TexRegistry.OwnersReady()) return default;
        if (w <= 0 || h <= 0) return nk_image_id(tid);

        // The server supplies pixel coordinates. Keep the native uint16 fields
        // in range before the C cast, leaving subimage UVs to Nuklear.
        static ushort Pixel(float value) => unchecked((ushort)(int)(value % 65536f));
        var rect = new Bounds
        {
            X = Pixel(Dimension(region, "x", 0, index)),
            Y = Pixel(Dimension(region, "y", 0, index)),
            W = Pixel(w), H = Pixel(h)
        };
        return nk_subimage_id(tid, checked((ushort)width), checked((ushort)height), rect);
    }

    private void Image(nint ctx, JsonElement element, string type, string id, int index, bool enabled, string image)
    {
        bool absent = image is "" or "****";
        var data = absent ? default : InstalledImage(image, At(element, "image_region", index), index);
        // Loading is a CX catalog state. Never enqueue texture 0.
        if (type == "image")
        {
            if (data.Handle == 0) nk_spacer(ctx);
            else
            {
                nk_image(ctx, data);
                if (InspectItem != null && (id is "item_pic" or "look_pic") && _itemImages.TryGetValue(image, out var item) &&
                    item.Known && item.Resolve(out int width, out int height) == data.Handle)
                    InspectItem(image, width, height);
                if (InspectItem != null && (id is "model_pic" or "model_missing" or "model_portrait" or "model_sword" or "model_missing_sword" or "model_helm" or "model_equipped" or "model_hound") && _modelImages.TryGetValue(image, out var model) &&
                    model.Resolve(out width, out height) == data.Handle)
                    InspectItem(image, width, height);
            }
            return;
        }

        // Keep the actual button usable if its artwork is disabled or loading.
        int clicked = data.Handle == 0 ? nk_button_label(ctx, "") : nk_button_image(ctx, data);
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
