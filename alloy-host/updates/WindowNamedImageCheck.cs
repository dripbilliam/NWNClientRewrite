using CX.Alloy;
using CX.Alloy.Db;
using CX.Services.Nui;
using CX.Services.Radial;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class WindowNamedImageCheck
{
    internal static void Run(nint context, Func<uint, Nuklear.NativeImage?, byte[]> draw, byte[] expected)
    {
        if (ItemArtwork.Standalone || NuiItemIcons.HasWindowImages(context) || NuiModelView.HasWindowImages(context))
            throw new InvalidDataException("Named artwork must work without item or model owners.");
        using var root = Window(206);
        using var toolbar = Window(207);
        using var first = new ServerWindowTextures();
        using var second = new ServerWindowTextures();
        string key = root.Root.GetProperty("value").GetString()!;
        string sibling = toolbar.Root.GetProperty("value").GetString()!;

        try
        {
            first.Use(0, key, out _, out _);
            throw new InvalidDataException("Artwork acquired without a window.");
        }
        catch (InvalidOperationException) { }
        foreach (string invalid in new[] { "", "a\0b", "no_é", "resref_0123456789" })
        {
            try
            {
                first.Use(context, invalid, out _, out _);
                throw new InvalidDataException("Invalid name accepted.");
            }
            catch (ArgumentException) { }
        }
        if (first.Count != 0) throw new InvalidDataException("An invalid image leaked.");

        int texture = 0;
        for (int frame = 0; frame <= 90; ++frame)
        {
            texture = first.Use(context, key, out int width, out int height);
            first.Sweep();
            if (texture != 0 && TexRegistry.SamplersReady())
            {
                if (width != 32 || height != 32) throw new InvalidDataException("Wrong server image size.");
                break;
            }
            draw(0, null);
        }
        if (texture == 0 || !TexRegistry.SamplersReady()) throw new InvalidDataException("Window image never arrived.");
        for (int i = 0; i < 12; ++i)
            if (second.Use(context, i % 2 == 0 ? sibling : sibling.ToUpperInvariant(), out _, out _) != texture)
                throw new InvalidDataException("The toolbar did not share the installed texture.");
        second.Sweep();
        if (first.Count != 1 || second.Count != 1 || !ServerWindowTextures.HasWindowImages(context))
            throw new InvalidDataException("Expected one reference per server window.");
        CheckPixels(32, true);
        CheckPixels(16, false);
        CheckPixels(32, true);
        try
        {
            NuiFlush.UnbindStandalone(context);
            throw new InvalidDataException("Detached a live server texture.");
        }
        catch (InvalidOperationException e) when (e.Message == "A live window image still owns this context.") { }

        bool refused = false;
        for (int i = 0; i < 90 && !refused; ++i)
        {
            try
            {
                if (second.Use(context, "missing_iv_39", out _, out _) != 0)
                    throw new InvalidDataException("Missing server texture became visible.");
            }
            catch (InvalidOperationException e) when (e.Message.Contains("missing_iv_39") ||
                e.Message == "Lost CX window texture.") { refused = true; }
            if (!refused) draw(0, null);
        }
        if (!refused || second.Count != 1) throw new InvalidDataException("Failed replacement kept its hold.");
        second.Dispose();
        try
        {
            second.ResolveHeld(sibling, out _, out _);
            throw new InvalidDataException("A released window could still resolve the shared image.");
        }
        catch (InvalidOperationException) { }
        if (first.ResolveHeld(key, out _, out _) != texture || !ServerWindowTextures.HasWindowImages(context))
            throw new InvalidDataException("Sibling close released the other window.");
        CheckPixels(32, true);
        first.Sweep();
        if (first.Count != 0 || ServerWindowTextures.HasWindowImages(context))
            throw new InvalidDataException("An unused reference survived the last flush.");
        Console.WriteLine("CX window named=is_light size=32x32 windows=2 toolbar=12 crop=changed restored=exact missing=rejected detach=rejected retired=clean");

        void CheckPixels(int width, bool same)
        {
            int active = first.Use(context, key, out int w, out int h);
            first.Sweep();
            if (active == 0 || !TexRegistry.SamplersReady() || w != 32 || h != 32)
                throw new InvalidDataException("Missing current window image.");
            texture = active;
            var region = ServerWindowTextures.Region(texture, w, h, 0, 0, width, h);
            var pixels = draw(unchecked((uint)texture), region);
            if (pixels.Length != expected.Length || pixels.AsSpan().SequenceEqual(expected) != same)
                throw new InvalidDataException($"Incorrect {width}x32 server region.");
        }

        ServerNuiWindow Window(int id)
        {
            var window = new ServerNuiWindow(context, id, id, "icon" + id,
                """{"root":{"type":"image","value":"is_light"}}""",
                (body, _) => throw new InvalidDataException("Unexpected server image event " + body));
            window.Tick();
            return window;
        }
    }
}