using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Cards;
using CX.Services.Nui;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class HoverCardCheck
{
    private static bool Control => Environment.GetEnvironmentVariable("NWNANALOG_CHECK_CARD_CONTROL") == "1";
    private static Window? _removed;

    // Original Initialize has process-wide registrations and no release API.
    // Run this observation only in a disposable installed session.
    internal static void Original(ExtenderLog log, HookService hooks, nint context, Action hover)
    {
        if (!Control) return;
        var previous = UiHost.Windows.ToArray();
        var cards = NuiKnobs.Cards.Changed;
        var enabled = NuiKnobs.Enabled.Changed;
        if (!NuiFlush.OwnsStandalone(context) || !NuiHitTest.Armed ||
            !NuiHitTest.TryGet(out var hit) || !hit.Token().SequenceEqual("third"u8) ||
            !NuiKnobs.Cards.V || Capabilities.Collect(Product.Version).Any(p => p.Name == "cx_cap_card"))
            throw new InvalidDataException("Unexpected original card owner.");

        using var icon = new ServerWindowTextures();
        for (int frame = 0; frame < 90; frame++)
        {
            var tid = icon.Use(context, "is_light", out int width, out int height);
            icon.Sweep();
            if (tid != 0 && width == 32 && height == 32 && TexRegistry.SamplersReady()) break;
            if (frame == 89) throw new InvalidDataException("No installed icon for card trial.");
            hover();
        }

        TextRig.BeginBatch();
        bool baked;
        try { new CardService().Initialize(log, hooks); }
        finally { baked = TextRig.EndBatch(); }
        var window = UiHost.Windows.Except(previous).Single();
        try
        {
            if (!baked || window.Layer != UiLayer.AboveNui || window.Focusable ||
                !Capabilities.Collect(Product.Version).Contains(("cx_cap_card", 10)))
                throw new InvalidDataException("Unexpected original card startup.");
            const string style = """cardstyle={"delay":0,"fadein":0,"fadeout":0}""";
            const string declaration = """card.third={"images":[{"src":"is_light","w":32,"h":32},{"src":"is_light","w":16,"h":32,"crop":[0,0,0.5,1]}],"blocks":[{"type":"text","text":"Inspect"}]}""";
            if (ServerPolicy.Apply(style + "\n" + declaration) != 2)
                throw new InvalidDataException("CX refused the card declaration.");
            var layer = UiHostService.Windows(window.DrawBand);
            int start = -1, finish = -1;
            void Begin() => start = layer.VertN / VertexBatch.Floats;
            void End() => finish = layer.VertN / VertexBatch.Floats;
            var draw = window.DrawContent;
            window.DrawContent = (Action)Begin + draw + End;
            try { hover(); hover(); }
            finally { window.DrawContent = draw; }
            var views = CardRegistry.Find("third")?.Views;
            var commands = layer.Cmds.AsSpan(0, layer.CmdN).ToArray()
                .Where(c => c.First < finish && c.First + c.Count > start).ToArray();
            if (start < 0 || finish <= start || views?.Length != 1 || views[0].Icons.Count != 2 ||
                !commands.Any(c => c.Kind == UiDrawKind.Text) || commands.Any(c => c.Kind == UiDrawKind.Icon) ||
                !NuiHitTest.TryGet(out hit) || !hit.Token().SequenceEqual("third"u8) || AurTex.Ready)
                throw new InvalidDataException($"Review card hit third, views={views?.Length} icons={views?.FirstOrDefault()?.Icons.Count} draws={string.Join(',', commands.Select(c => c.Kind))} range={start}..{finish} aur={AurTex.Ready}.");
            Console.WriteLine("CX card original hit=third version=10 icon=32x32 declared=2 text=live drawn=0 aur=absent");
        }
        finally
        {
            UiHost.Unregister(window);
            _removed = window;
        }
        if (!UiHost.Windows.SequenceEqual(previous) || cards == NuiKnobs.Cards.Changed ||
            enabled == NuiKnobs.Enabled.Changed || CardRegistry.Count != 1)
            throw new InvalidDataException("Review card retirement after unregister.");
        CardRegistry.Release("");
        CardRegistry.SetStyle("", "");
    }

    internal static void Rebound()
    {
        if (!Control) return;
        if (_removed == null || UiHost.Windows.Contains(_removed) || !NuiHitTest.Armed ||
            !Capabilities.Collect(Product.Version).Contains(("cx_cap_card", 10)))
            throw new InvalidDataException("Review card availability after reconnect.");
        Console.WriteLine("CX card original rebound=armed attached=False retained=10 listeners=retained");
    }
}
