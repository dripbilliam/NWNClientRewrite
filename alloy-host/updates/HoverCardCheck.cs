using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Cards;
using CX.Services.Hotkeys;
using CX.Services.Nui;
using CX.Services.Panels;
using CX.Services.Radial;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class HoverCardCheck
{
    private static ReadOnlySpan<byte> Declaration =>
        """P6Gcard.third={"width":260,"delay":0,"fadein":0,"fadeout":0,"blocks":[{"type":"status","icon":"is_light","px":32,"text":"Light"}],"images":[{"src":"po_crimprpht_h","at":"tr","w":32,"h":50,"crop":[0,0,1,0.78125]}]}"""u8;

    internal static void Run(ExtenderLog log, nint context, Action hover, string helmet, WindowLookCheck inputs)
    {
        var previous = UiHost.Windows.ToArray();
        var cards = NuiKnobs.Cards.Changed;
        var enabled = NuiKnobs.Enabled.Changed;
        if (!NuiFlush.OwnsStandalone(context) || !NuiHitTest.Armed ||
            !NuiHitTest.TryGet(out var hit) || !hit.Token().SequenceEqual("third"u8) ||
            !NuiKnobs.Cards.V || ItemArtwork.Standalone)
            throw new InvalidDataException("Missing child hit or stale hover card owner.");

        for (int visit = 0; visit < 2; visit++)
        {
            Rebound();
            var sent = new List<int>();
            var models = new List<int>();
            var item = new HoverItemCheck();
            PlayerItemIcons? publisher = null;
            HotkeyServerLinkService.StartStandalone(log, (_, _) => throw new InvalidDataException("Unexpected card event."));
            try
            {
                TextRig.BeginBatch();
                bool baked;
                try { CardService.StartStandalone(context, log, item.Subject, item.Item); }
                finally { baked = TextRig.EndBatch(); }
                if (!baked || !UiHost.Windows.SequenceEqual(previous) || CardService.Context != context)
                    throw new InvalidDataException("Unexpected hidden card startup.");
                Reject(() => CardService.StartStandalone(context, log, item.Subject, item.Item));
                Reject(() => CardService.ShowStandalone(0));
                Reject(() => CardService.ShowStandalone(context));
                Reject(() => NuiFlush.UnbindStandalone(context));
                HotkeyHandshakeService.AcceptStandalone((name, value) =>
                {
                    if (name == "cx_cap_card") sent.Add(value);
                    if (name == "cx_cap_modelview") models.Add(value);
                }, (_, _) => { });
                Check(10);
                Send("P6Gnui.cards=0"u8, 0);
                Send("P6Gnui.cards="u8, 10);
                Send("P6Gnui.enabled=0"u8, 0, 0);
                Send("P6Gnui.enabled="u8, 10);
                Declare();
                publisher = new PlayerItemIcons([]);
                CardService.ShowStandalone(context);
                CardService.ShowStandalone(context);
                var window = UiHost.Windows.Except(previous).Single();
                if (window.Layer != UiLayer.AboveNui || window.Focusable)
                    throw new InvalidDataException("Incorrect hover window.");
                Draw(context, window, hover);
                Send("P6Gnui.cards=0"u8, 0);
                hover();
                if (CardService.SuppressesNuiTooltip || ServerWindowTextures.HasWindowImages(context))
                    throw new InvalidDataException("Disabled card retained images or covered a tooltip.");
                Send("P6Gnui.cards="u8, 10);
                Draw(context, window, hover);
                CardService.HideStandalone(context);
                if (!UiHost.Windows.SequenceEqual(previous) || CardRegistry.Count != 1 ||
                    ServerWindowTextures.HasWindowImages(context))
                    throw new InvalidDataException("Suspended card lost policy or retained artwork.");
                CardService.ShowStandalone(context);
                window = UiHost.Windows.Except(previous).Single();
                Draw(context, window, hover);
                if (!HotkeyServerLinkService.ReceiveStandalone("P6Gcard.third={"u8) ||
                    CardRegistry.Count != 0 || CardService.SuppressesNuiTooltip)
                    throw new InvalidDataException("Malformed card retained its old declaration.");
                hover();
                if (ServerWindowTextures.HasWindowImages(context))
                    throw new InvalidDataException("Refused card retained artwork.");
                Declare();
                Draw(context, window, hover);
                item.Run(window, hover, publisher);
                HoverModelCheck.Run(context, window, hover);
                if (!sent.SequenceEqual([10, 10]) || !models.SequenceEqual([0, 9]))
                    throw new InvalidDataException($"Model setting sent cards={string.Join(',', sent)} models={string.Join(',', models)}.");
                sent.Clear();
                models.Clear();
                Send("P6Gnui.itemicons=0"u8, 10);
                HoverLookCheck.Run(context, window, helmet, inputs, hover);
                Send("P6Gnui.itemicons="u8, 10);
                Console.WriteLine($"CX card model login={visit} modelview=9 master=once setting=once itemicons=independent");
            }
            finally
            {
                try { HotkeyHandshakeService.StopStandalone(); }
                finally
                {
                    try { if (CardService.Context == context) CardService.StopStandalone(context); }
                    finally
                    {
                        publisher?.Dispose();
                        HotkeyServerLinkService.StopStandalone();
                    }
                }
            }
            Reject(() => CardService.ShowStandalone(context));
            Capabilities.Refresh();
            if (sent.Count != 0 || models.Count != 0 || !UiHost.Windows.SequenceEqual(previous) || cards != NuiKnobs.Cards.Changed ||
                enabled != NuiKnobs.Enabled.Changed || ServerWindowTextures.HasWindowImages(context))
                throw new InvalidDataException("A retired card retained its sender, popup, listeners or artwork.");
            Rebound();

            void Check(int value, int model = 9)
            {
                if (!models.SequenceEqual([model]))
                    throw new InvalidDataException($"Model admission {visit} expected {model} and received {string.Join(',', models)}.");
                models.Clear();
                if (!sent.SequenceEqual([value]))
                    throw new InvalidDataException($"Card admission {visit} expected {value} and received {string.Join(',', sent)}.");
                sent.Clear();
            }

            void Send(ReadOnlySpan<byte> input, int value, int model = 9)
            {
                if (!HotkeyServerLinkService.ReceiveStandalone(input)) throw new InvalidDataException("Card setting refused.");
                Check(value, model);
            }
        }
        Console.WriteLine("CX card popup hit=third version=10 accepted=2 setting=once master=once full=is_light crop=po_crimprpht_h text=live malformed=dropped suspension=retained retired=clean");
    }

    private static void Declare()
    {
        if (!HotkeyServerLinkService.ReceiveStandalone(Declaration) || CardRegistry.Find("third") == null)
            throw new InvalidDataException("CX refused the installed card declaration.");
    }

    private static void Draw(nint context, Window window, Action hover)
    {
        var layer = UiHostService.Windows(window.DrawBand);
        int start = -1, finish = -1, full = 0, crop = 0;
        using var observer = new ServerWindowTextures();
        void Begin() => start = layer.VertN / VertexBatch.Floats;
        void End()
        {
            finish = layer.VertN / VertexBatch.Floats;
            full = observer.Use(context, "is_light", out _, out _);
            crop = observer.Use(context, "po_crimprpht_h", out _, out _);
            observer.Sweep();
        }
        var draw = window.DrawContent;
        window.DrawContent = (Action)Begin + draw + End;
        try
        {
            for (int frame = 0; frame < 90; frame++)
            {
                start = finish = -1;
                hover();
                if (start < 0 || finish <= start || full == 0 || crop == 0 || !TexRegistry.SamplersReady()) continue;
                var commands = layer.Cmds.AsSpan(0, layer.CmdN).ToArray()
                    .Where(c => c.First < finish && c.First + c.Count > start).ToArray();
                bool Icon(int id) => commands.Count(c => c.Kind == UiDrawKind.Icon && c.Tex == (uint)id && c.Count == 6) == 1;
                if (!Icon(full) || !Icon(crop)) continue;
                var views = CardRegistry.Find("third")?.Views;
                if (full == crop || views?.Length != 1 || views[0].Icons.Count != 2 ||
                    !commands.Any(c => c.Kind == UiDrawKind.Text) || !CardService.SuppressesNuiTooltip ||
                    !NuiHitTest.TryGet(out var hit) || !hit.Token().SequenceEqual("third"u8))
                    throw new InvalidDataException("Card lost its hit, tooltip priority, text or images.");
                return;
            }
            throw new InvalidDataException($"Missing card draw range={start}..{finish} full={full} crop={crop} suppression={CardService.SuppressesNuiTooltip}.");
        }
        finally { window.DrawContent = draw; }
    }

    private static void Reject(Action action)
    {
        try { action(); }
        catch (InvalidOperationException) { return; }
        throw new InvalidDataException("Accepted a missing, duplicate or stale card owner.");
    }

    internal static void Rebound()
    {
        if (!NuiHitTest.Armed || CardService.Context != 0 || CardRegistry.Count != 0 || CardLooks.StandaloneCount != 0 || PanelFonts.Count != 0 ||
            CardService.SuppressesNuiTooltip || Capabilities.Collect(Product.Version).Any(p => p.Name == "cx_cap_card"))
            throw new InvalidDataException("Unexpected card capability or policy without a window service.");
    }
}
