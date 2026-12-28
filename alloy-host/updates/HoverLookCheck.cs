using System.Text;
using CX.Alloy;
using CX.Alloy.Db;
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

    internal static void Run(nint context, Window window, string helmet, WindowLookCheck inputs, Action hover)
    {
        if (NuiKnobs.ItemIcons.V || NuiItemIcons.HasWindowImages(context) || CardLooks.StandaloneCount != 0)
            throw new InvalidDataException("Unexpected NUI image dependency.");
        int calls = inputs.Makes;
        Declare("third", "@look:12");
        hover();
        if (CardLooks.StandaloneCount != 1 || CardService.StandaloneRead.Images != 0 || inputs.Makes != calls)
            throw new InvalidDataException("Malformed look reached the factory.");
        Declare("third", "@look:ffff" + helmet[10..]);
        hover();
        if (CardLooks.StandaloneCount != 1 || CardService.StandaloneRead.Images != 0 || inputs.Makes != calls)
            throw new InvalidDataException("Unknown appearance row reached the factory.");
        Declare("third", inputs.Absent);
        hover();
        hover();
        if (CardLooks.StandaloneCount != 1 || CardLooks.StandaloneSource(inputs.Absent) != null ||
            inputs.Makes != ++calls || CardService.StandaloneRead.Images != 0)
            throw new InvalidDataException("Failed mint was retried or drew an image.");

        Declare("third", helmet);
        Declare("also", helmet);
        Draw(window);
        var first = CardLooks.StandaloneSource(helmet);
        if (first == null || inputs.Makes != ++calls || CardLooks.StandaloneCount != 1)
            throw new InvalidDataException("Duplicated a shared look.");
        Drop("also");
        Draw(window);
        if (!ReferenceEquals(first, CardLooks.StandaloneSource(helmet)) || inputs.Makes != calls)
            throw new InvalidDataException("A remaining declaration lost its look.");
        int generation = CardRegistry.Gen;
        CardService.HideStandalone(context);
        if (CardLooks.StandaloneCount != 0 || CardService.StandaloneRead.Attached || CardRegistry.Gen != generation)
            throw new InvalidDataException("Stale look after suspension.");
        var previous = UiHost.Windows.ToArray();
        CardService.ShowStandalone(context);
        window = UiHost.Windows.Except(previous).Single();
        Draw(window);
        if (ReferenceEquals(first, CardLooks.StandaloneSource(helmet)) || inputs.Makes != ++calls ||
            CardRegistry.Gen != generation)
            throw new InvalidDataException("Lost look recovery under unchanged policy.");
        Drop("third");
        hover();
        if (CardLooks.StandaloneCount != 0 || CardService.StandaloneRead.Images != 0 || CardService.SuppressesNuiTooltip)
            throw new InvalidDataException("Look survived the last release.");
        Declare("third", helmet);
        Draw(window);
        if (inputs.Makes != ++calls || NuiItemIcons.HasWindowImages(context))
            throw new InvalidDataException("Readmission acquired a NUI raster.");
        Console.WriteLine("CX card look source=ihelm_001 cells=2x2 plt=6 shared=1 failed=once withdrawn=0 reminted=live raster=none");

        static void Drop(string key)
        {
            if (!HotkeyServerLinkService.ReceiveStandalone(Encoding.UTF8.GetBytes("P6Gcard." + key + "=")) ||
                CardRegistry.Find(key) != null)
                throw new InvalidDataException("Card key was not released.");
        }

        void Draw(Window surface)
        {
            var layer = UiHostService.Windows(surface.DrawBand);
            int first = -1, last = -1;
            uint texture = 0;
            void Begin() => first = layer.VertN / VertexBatch.Floats;
            void End()
            {
                last = layer.VertN / VertexBatch.Floats;
                if (CardLooks.StandaloneSource(helmet) is { } src)
                    TexRegistry.TryResident(src.Layers.Single(), out texture, out _);
            }
            var draw = surface.DrawContent;
            surface.DrawContent = (Action)Begin + draw + End;
            try
            {
                for (int frame = 0; frame < 90; frame++)
                {
                    first = last = -1;
                    texture = 0;
                    hover();
                    if (first < 0 || last <= first || texture == 0 || !TexRegistry.SamplersReady()) continue;
                    var commands = layer.Cmds.AsSpan(0, layer.CmdN).ToArray()
                        .Where(c => c.First < last && c.First + c.Count > first).ToArray();
                    var icon = commands.SingleOrDefault(c => c.Kind == UiDrawKind.IconPlt && c.Tex == texture);
                    if (icon.Count == 0) continue;
                    var src = CardLooks.StandaloneSource(helmet)!;
                    var check = CardService.StandaloneRead;
                    if (src.Kind != IconKind.Layered || src.Width != 2 || src.Height != 2 || src.Names.Single() != "ihelm_001" ||
                        icon.Count != 6 || icon.Pal == 0 || !layer.Rows.AsSpan(icon.RowsAt, src.Rows.Length).SequenceEqual(src.Rows) ||
                        check.Key != "third" || check.Images != 6 * VertexBatch.Floats || check.Floats <= check.Images ||
                        !commands.Any(c => c.Kind == UiDrawKind.Text) || !CardService.SuppressesNuiTooltip)
                        throw new InvalidDataException("Incorrect installed appearance layer or palette.");
                    return;
                }
                throw new InvalidDataException($"Missing card PLT range={first}..{last} texture={texture}.");
            }
            finally { surface.DrawContent = draw; }
        }
    }
}
