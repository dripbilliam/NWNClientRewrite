using CX.Alloy;
using CX.Framework;
using CX.Services.Nui;
using CX.Services.Radial;
using NWNAnalog.AlloyHost;
using Image = CX.Services.Nui.NuiItemIcons.StandaloneImage;

namespace NWNAnalog.Upgrade;

internal sealed class WindowItemArtworkCheck
{
    // The ownership check compares these markers with CX's rejection log.
    // Drain the original writer and keep the entire sequence on stderr.
    internal static void Mark(string line)
    {
        ExtenderLog.FlushNow();
        Console.Error.WriteLine(line);
    }

    private uint _disclosed;

    internal bool Disclosed(uint id) => id != 0 && id == _disclosed;

    internal unsafe byte[] Run(nint context, Func<uint, byte[]> present, WindowLookCheck looks, string helmet,
        Action<Action<bool>> checkHeld)
    {
        using var window = new ServerNuiWindow(context, 205, 205, "itemart",
            """{"root":{"type":"image","value":"@item:2a?1"}}""",
            (body, _) => throw new InvalidDataException("Unexpected item event " + body));
        window.Tick();
        string key = window.Root.GetProperty("value").GetString()!;
        if (window.Headless || !NuiFlush.OwnsStandalone(context) || !ImageNames.TryItem(key, out uint id) || id != 42)
            throw new InvalidDataException("Missing server window or CX item ID.");
        uint item = id | ImageNames.ServerIdBit;
        var owners = new HashSet<PlayerItemIcons>();
        using var player = new PlayerItemIcons(owners);
        using var shortcut = new PlayerItemIcons(owners);
        byte[] plain;
        Image? held = null;
        try
        {
            using var malformed = NuiItemIcons.LoadStandalone(context, "@item:?", null);
            if (malformed != null) throw new InvalidDataException("CX accepted an invalid item key.");
            try
            {
                using var foreign = NuiItemIcons.LoadStandalone(0, key, null);
                if (foreign != null) throw new InvalidDataException("An unbound window acquired artwork.");
            }
            catch (InvalidOperationException) { }

            // A shortcut can retain artwork after the server stops disclosing the item.
            Helm(shortcut);
            var empty = Show(false, 1, 1);
            Helm(player);
            _disclosed = item;
            var helm = Show(true, 64, 64);
            var source = held!.Source ?? throw new InvalidDataException("Missing helm icon source.");
            var frame = IconFrames.Of(0, source);
            IconFrames.Size(0, 32f, source.Width, source.Height, out float sw, out float sh);
            if (!frame.Known || IconFrames.Of(0).Known || AurTex.Ready)
                throw new InvalidDataException("Unexpected original held-icon inputs.");
            Mark($"CX held size original source={frame.Cw}x{frame.Ch} pointer=unknown cells={source.Width}x{source.Height} size={sw}x{sh}");
            Changed(empty, helm, "installed helm");
            if (NuiModelView.HasWindowImages(context) || !NuiItemIcons.HasWindowImages(context))
                throw new InvalidDataException("Expected an item-only owner.");
            try
            {
                NuiFlush.UnbindStandalone(context);
                throw new InvalidDataException("Released the context with a held item image.");
            }
            catch (InvalidOperationException e) when (e.Message == "A live window image still owns this context.") { }
            Retained(helm);
            shortcut.Remove(item);
            Retained(helm);

            try
            {
                player.Set(item, IconKind.Layered, 2, 2, true, ["ihelm_001"], [0]);
                throw new InvalidDataException("Accepted an incomplete helm palette.");
            }
            catch (ArgumentException) { }
            Retained(helm);
            looks.Run(context, helmet, present, player, item, key,
                () => checkHeld(visible => _disclosed = visible ? item : 0));
            string originalName = held!.Name;
            player.Set(item, IconKind.Layered, 2, 2, true, ["ihelm_001"],
                [36,284,784,789,1038,1042,1296,1303,1543,1544]);
            var dye = Show(true, 64, 64);
            if (held!.Name == originalName) throw new InvalidDataException("Dye retained the original CX image name.");
            Changed(empty, dye, "dyed helm");
            Changed(helm, dye, "palette replacement");

            player.Set(item, IconKind.Composite, 1, 4, true,
                ["iwswls_b_011", "iwswls_m_011", "iwswls_t_011"], []);
            var sword = Show(true, 0, 0);
            Changed(empty, sword, "three-layer sword");
            Changed(dye, sword, "helm to sword");

            player.Set(item, IconKind.Plain, 1, 1, true, ["is_light"], []);
            plain = Show(true, 32, 32, plain: true);
            Changed(empty, plain, "plain catalog icon");
            Changed(sword, plain, "sword to plain icon");
            Retained(plain);
            // Isolation control. ResolveTid calls the original function unconditionally.
            int naked = CX.Ui.TextRig.ResolveSized("is_light", out int tw, out int th);
            bool original = CX.Ui.TextRig._aurGet != null;
            Mark($"CX window name before engine={AurTex.Ready} get={original} size={tw}x{th} resolved={naked} held={held!.Resolve(out int iw, out int ih) != 0} item={iw}x{ih}");
            if (original || AurTex.Ready || naked != 0 || tw != 0 || th != 0 || iw != 32 || ih != 32)
                throw new InvalidDataException("Review original texture control.");

            _disclosed = 0;
            if (!Show(false, 1, 1).AsSpan().SequenceEqual(empty))
                throw new InvalidDataException("The window still shows a withdrawn item.");
            player.Remove(item);
            _disclosed = item;
            Retained(empty);
            Helm(player);
            if (!Show(true, 64, 64).AsSpan().SequenceEqual(helm))
                throw new InvalidDataException("Same-ID readmission changed the original helm.");
            player.Remove(item);
            if (!Show(false, 1, 1).AsSpan().SequenceEqual(empty))
                throw new InvalidDataException("The last artwork owner left a visible image.");
        }
        finally
        {
            _disclosed = 0;
            Retire(held);
        }
        shortcut.Dispose();
        player.Dispose();
        if (owners.Count != 0 || NuiItemIcons.HasWindowImages(context) || ItemArtwork.Standalone) throw new InvalidDataException("The icon publishers survived release.");
        Mark("CX window artwork helm=64x64 dye=changed sword=3 plain=is_light owners=2 blocked=empty withdrawn=empty same-id=exact retired=clean");
        return plain;

        void Helm(PlayerItemIcons owner) => owner.Set(item, IconKind.Layered, 2, 2, true, ["ihelm_001"],
            [0,256,770,771,1028,1029,1286,1287,1536,1536]);

        // Match the widget's acquisition order. Keep the previous texture until
        // CX has accepted its replacement and release only the window's own hold.
        byte[] Show(bool known, int width, int height, bool plain = false)
        {
            var prior = held;
            held = NuiItemIcons.LoadStandalone(context, key, prior)
                ?? throw new InvalidDataException("CX refused the server item image.");
            if (ReferenceEquals(prior, held)) throw new InvalidDataException("CX retained a superseded item image.");
            Retire(prior);
            if (held.Known != known || (!known && held.Name != "cxnoitem") ||
                (held.Texture == 0) != plain || (plain && held.Name != "is_light"))
                throw new InvalidDataException($"Unexpected item image {held.Name} owned={held.Texture}.");

            for (int frame = 0; frame <= 90; ++frame)
            {
                uint texture = unchecked((uint)held.Resolve(out int w, out int h));
                if (texture != 0 && VkTextures.Resident(texture))
                {
                    if ((width == 0 ? w <= 1 || h <= 1 : w != width || h != height) ||
                        (!plain && held.Texture != texture))
                        throw new InvalidDataException($"Wrong item texture or size {held.Name} {texture} {w}x{h}.");
                    byte[] pixels = present(texture);
                    if (pixels.Length != 64 * 64 * 3) throw new InvalidDataException("Incomplete item readback.");
                    return pixels.ToArray();
                }
                if (frame < 90) present(0);
            }
            throw new InvalidDataException($"No resident texture for {held.Name}.");
        }

        void Retained(byte[] expected)
        {
            var current = NuiItemIcons.LoadStandalone(context, key, held);
            if (current == null || !ReferenceEquals(current, held))
            {
                current?.Dispose();
                throw new InvalidDataException("An unchanged item lost its window image.");
            }
            uint texture = unchecked((uint)current.Resolve(out _, out _));
            if (texture == 0 || !present(texture).AsSpan().SequenceEqual(expected))
                throw new InvalidDataException("An unchanged item lost its pixels.");
        }
    }

    private static void Retire(Image? image)
    {
        if (image == null) return;
        uint texture = image.Texture;
        image.Dispose();
        try
        {
            image.Resolve(out _, out _);
            throw new InvalidDataException("A retired item image was still readable.");
        }
        catch (ObjectDisposedException) { }
        if (texture != 0 && VkTextures.Has(texture))
            throw new InvalidDataException("A retired item retained its generated texture.");
    }

    private static void Changed(byte[] before, byte[] after, string step)
    {
        int changed = 0;
        for (int i = 0; i < before.Length; ++i)
            if (Math.Abs(before[i] - after[i]) > 8) ++changed;
        if (changed < 128) throw new InvalidDataException($"Missing visible change for {step} ({changed} channels).");
    }
}
