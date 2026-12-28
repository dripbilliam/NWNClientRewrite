using System.Text;
using CX.Alloy;
using CX.Framework;
using CX.Services.Cards;
using CX.Services.Hotkeys;
using CX.Services.Nui;
using CX.Services.Radial;
using CX.Ui;

namespace NWNAnalog.Upgrade;

internal static class HoverLookCheck
{
    private static void Declare(string key, string look)
    {
        string policy = $$"""P6Gcard.{{key}}={"delay":0,"fadein":0,"fadeout":0,"blocks":[{"type":"status","icon":"{{look}}","px":40,"text":"Inspect"}]}""";
        if (!HotkeyServerLinkService.ReceiveStandalone(Encoding.UTF8.GetBytes(policy)) || CardRegistry.Find(key) == null)
            throw new InvalidDataException("Missing card look policy.");
    }

    // Only malformed input reaches the old native mint. A valid key would
    // dereference the original executable's rules before checking the row.
    internal static void Control(nint context, string helmet, Action hover)
    {
        if (Environment.GetEnvironmentVariable("NWNANALOG_CHECK_CARD_LOOK") != "1") return;
        const string bad = "@look:12";
        Declare("third", bad);
        hover();
        hover();
        if (CardRegistry.Find("third")?.Views?.Single().Icons.Single().Look != bad ||
            CardLooks.Item(bad) != 0 || !CardService.SuppressesNuiTooltip)
            throw new InvalidDataException("Malformed input did not reach the CX card.");
        CardService.HideStandalone(context);
        Declare("third", helmet);
        using var image = NuiItemIcons.LoadStandalone(context, helmet, null)
            ?? throw new InvalidDataException("Missing installed look.");
        if (image.Source is not { Kind: IconKind.Layered, Width: 2, Height: 2 } source ||
            image.Texture == 0 || !VkTextures.Resident(image.Texture) || CardLooks.Item(helmet) != 0 ||
            !NuiHitTest.TryGet(out var hit))
            throw new InvalidDataException("Missing CX window artwork.");
        var presenter = new CardPresenter();
        presenter.Update(true, in hit);
        if (!presenter.Prepare(TextRig.ViewportW, TextRig.ViewportH) ||
            presenter.Views?.Single().Icons.Single().Look != helmet)
            throw new InvalidDataException("The presenter lost the declared appearance.");
        Console.WriteLine($"CX card look before source={source.Names.Single()} cells=2x2 deferred=live image=resident item=none malformed=empty");
    }
}
