using System.Runtime.InteropServices;
using System.Text.Json;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Nui;
using NWNAnalog.AlloyHost;
using Image = CX.Services.Nui.NuiModelView.StandaloneImage;

namespace NWNAnalog.Upgrade;

internal static unsafe class StandinWindowCheck
{
    private const string Portrait = """
        {"root":{"type":"image","value":"@model:art","cx":{"model":{
          "standin":"po_crimprpht_h","standinrect":{"bind":"region"}}}}}
        """;
    private const string Replacement = """
        {"root":{"type":"image","value":"@model:art","cx":{"model":{
          "standin":"ir_attack","size":"256x384"}}}}
        """;
    private const string LitModel = """
        {"root":{"type":"image","value":"@model:art","cx":{"model":{
          "target":"model:plc_x0_jar","light":"server","lightcolor":"#000000",
          "lightambient":{"bind":"ambient"},"bg":"#000000ff"}}}}
        """;
    private const string Top = "0,0,256,400";

    internal static void Run(ExtenderLog log, nint ctx, Func<uint, byte[]> present)
    {
        if (!NuiFlush.OwnsStandalone(ctx) || ServerPolicy.HasPrefix("model.art."))
            throw new InvalidOperationException("Expected a bound window without prior artwork.");

        using var window = Open(201, Portrait);
        SetRegion(window, Top);
        using var image = Load(window);
        CheckPortrait(image.PendingStandin);
        uint first = Wait(image, 400);
        byte[] original = Read(first);
        log.Info($"Stand-in texture {first} matched all {256 * 400} decoded portrait pixels before upload.");
        SetRegion(window, "0,64,256,400");
        byte[] shifted = Refresh();
        RequireChange(original, shifted);
        SetRegion(window, Top);
        if (!Refresh().AsSpan().SequenceEqual(original))
            throw new InvalidDataException("Restoring the original portrait crop changed its pixels.");

        // A different declaration adds a lit model to the same widget. CX must
        // replace the artwork and restore it after the declaration is retired.
        using (var model = Open(204, LitModel))
        {
            var slot = NuiModelDoll.OfTexture(first)!;
            model.Update("ambient", JsonSerializer.SerializeToElement("#ff0000"));
            model.Tick();
            for (int i = 0; i < 60 && !slot.Rendered; ++i) present(0);
            if (!slot.Rendered || slot.Doll.Mounted == null || !slot.Light.Server ||
                slot.Light.Ambient != System.Numerics.Vector3.UnitX || GuiPassVk.HasStandin(first) ||
                image.Resolve(out _, out _) != first)
                throw new InvalidDataException("CX did not replace the stand-in with its lit model.");
            byte[] red = Read(first);
            RequireChange(original, red);
            model.Update("ambient", JsonSerializer.SerializeToElement("#00ff00"));
            model.Tick();
            byte[] green = Read(first);
            if (slot.Light.Ambient != System.Numerics.Vector3.UnitY ||
                NuiModelDoll.OfTexture(first) != slot || GuiPassVk.HasStandin(first))
                throw new InvalidDataException("CX model light changed texture owner.");
            RequireChange(red, green);
        }
        if (!Refresh().AsSpan().SequenceEqual(original))
            throw new InvalidDataException("Withdrawing the lit model did not restore its window's original crop.");
        Console.WriteLine("CX portrait to lit model red to green to exact crop on one texture.");

        using (var replacement = Open(202, Replacement))
        {
            replacement.Tick();
            if (ServerPolicy.Str("model.art.standin", "") != "ir_attack" || image.Resolve(out _, out _) != 0)
                throw new InvalidDataException("The superseded portrait was still visible.");
            using var icon = Load(replacement);
            if (icon.PendingStandin.Length != 256 * 384 || !icon.PendingStandin.ContainsAnyExcept(0u))
                throw new InvalidDataException("Missing scaled replacement icon.");
            uint second = Wait(icon, 384);
            if (second == first || Ready(image, 400) != first)
                throw new InvalidDataException("The replacement changed the original window's identity.");
            RequireChange(original, Read(first));
            RequireChange(original, Read(second));
            Retire(icon, second);
            if (Ready(image, 400) != first) throw new InvalidDataException("Closing the icon released a sibling.");
        }

        // Closing the last writer withdraws its declaration. An earlier writer does not resume.
        if (image.Resolve(out _, out _) != 0) throw new InvalidDataException("Stale icon before the frame.");
        present(0);
        if (ServerPolicy.TryGet("model.art.standin", out _) || image.Resolve(out _, out _) != 0)
            throw new InvalidDataException("Withdrawn artwork survived the frame.");
        using (var again = Open(203, Portrait))
        {
            SetRegion(again, Top);
            if (!Refresh().AsSpan().SequenceEqual(original))
                throw new InvalidDataException("Resupplied portrait differs from its initial window.");
            Retire(image, first);
        }
        window.Dispose();
        if (ServerPolicy.HasPrefix("model.art.")) throw new InvalidDataException("Retained portrait policy.");
        Console.WriteLine("CX window portrait=po_crimprpht_h crop=256x400 shifted=changed restored=exact replacement=ir_attack owners=2 withdrawn=released resupply=exact");

        ServerNuiWindow Open(int serial, string json) => new(ctx, serial, serial, "art" + serial, json,
            (body, _) => throw new InvalidDataException("Unexpected portrait event " + body));

        byte[] Refresh()
        {
            if (Wait(image, 400) != first) throw new InvalidDataException("Changed portrait texture identity.");
            return Read(first);
        }

        uint Wait(Image owner, int height)
        {
            if (owner.Resolve(out _, out _) != 0) throw new InvalidDataException("Premature stand-in publication.");
            for (int i = 0; i < 60; ++i)
            {
                present(0);
                if (owner.Resolve(out _, out _) != 0) return Ready(owner, height);
            }
            throw new InvalidDataException("No uploaded window artwork. " + GuiPassVk.Stats());
        }

        byte[] Read(uint texture)
        {
            var rgb = present(texture);
            if (rgb.Length != 64 * 64 * 3 || !rgb.AsSpan().ContainsAnyExcept(rgb[0]))
                throw new InvalidDataException("Empty stand-in window readback.");
            return rgb.ToArray();
        }
    }

    private static void SetRegion(ServerNuiWindow document, string region)
    {
        document.Update("region", JsonSerializer.SerializeToElement(region));
        document.Tick();
        if (document.Headless || !document.HasPolicyBind("region") ||
            ServerPolicy.Str("model.art.standin", "") != "po_crimprpht_h" ||
            ServerPolicy.Str("model.art.standinrect", "") != region)
            throw new InvalidDataException("Missing CX portrait or bound crop.");
    }

    private static Image Load(ServerNuiWindow window) =>
        Image.Load(window.Context, window.Root.GetProperty("value").GetString()!, null)
            ?? throw new InvalidDataException("Missing CX window artwork owner.");

    private static uint Ready(Image image, int height)
    {
        uint tex = unchecked((uint)image.Resolve(out int w, out int h));
        if (tex == 0 || w != 256 || h != height || !image.PendingStandin.IsEmpty ||
            NuiModelDoll.OfTexture(tex) is not { Claimed: true, Rendered: false } || !GuiPassVk.HasStandin(tex))
            throw new InvalidDataException($"Wrong stand-in owner, upload or dimensions {tex} {w}x{h}.");
        return tex;
    }

    private static void Retire(Image image, uint tex)
    {
        image.Dispose();
        if (image.Resolve(out _, out _) != 0 || NuiModelDoll.OfTexture(tex) != null || GuiPassVk.HasStandin(tex))
            throw new InvalidDataException("Released model image retained its stand-in.");
    }

    private static void RequireChange(byte[] first, byte[] next)
    {
        int changed = 0;
        for (int i = 0; i < first.Length; ++i)
            if (Math.Abs(first[i] - next[i]) > 8) ++changed;
        if (changed < 128) throw new InvalidDataException("The window still shows the old portrait.");
    }

    private static void CheckPortrait(ReadOnlySpan<uint> pending)
    {
        var bytes = TexRegistry.ReadResourceBytes("po_crimprpht_h", 3, out _)
            ?? throw new InvalidDataException("Missing installed portrait.");
        if (RasterReader.ParseTga(bytes, out var t, out _) != RasterReader.Verdict.Pixels ||
            t.Type != 10 || t.W != 256 || t.H != 512 || t.Px is not (3 or 4))
            throw new InvalidDataException("Unexpected installed portrait format.");
        var pixels = new byte[t.Bytes];
        if (!RasterReader.DecodeTga(bytes, t, pixels)) throw new InvalidDataException("CX portrait decode failed.");
        var layer = new uint[t.W * t.H];
        var rgba = MemoryMarshal.AsBytes(layer.AsSpan());
        rgba.Fill(255);
        for (int i = 0; i < layer.Length; ++i) pixels.AsSpan(i * t.Px, t.Px).CopyTo(rgba[(4 * i)..]);
        var canvas = new uint[layer.Length];
        RustHost.NuiItemIconsBlend(layer, canvas, layer.Length);
        if (!pending.SequenceEqual(StandinRect.Parse(Top).Cut(canvas, t.W, t.H)) || !pending.ContainsAnyExcept(0u))
            throw new InvalidDataException("Pending window pixels differ from CX's installed portrait crop.");
    }
}
