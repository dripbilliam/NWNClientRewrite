using System.Text;
using System.Text.Json;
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

internal sealed class HoverItemCheck
{
    private readonly uint _id;
    private readonly string _name;
    private readonly int _stack;
    private readonly JsonElement _art;

    internal HoverItemCheck()
    {
        using var players = Read("NWNANALOG_SPELL_PLAYERS");
        using var strings = Read("NWNANALOG_SPELL_INPUTS");
        var actor = players.RootElement.EnumerateArray().Single(p => p.TryGetProperty("trade", out _));
        var data = actor.GetProperty("trade").GetProperty("inventory");
        var byId = strings.RootElement.GetProperty("bar").GetProperty("inventoryArt").EnumerateArray()
            .ToDictionary(a => a.GetProperty("id").GetUInt32());
        var row = data.GetProperty("items").EnumerateArray().First(r =>
            (IconKind)byId[r.GetProperty("id").GetUInt32()].GetProperty("kind").GetInt32() == IconKind.Plain);
        _id = row.GetProperty("id").GetUInt32();
        _art = byId[_id].Clone();
        _name = _art.GetProperty("title").GetString()!;
        _stack = InventoryBackpackCheck.ReadItem(row).StackSize;
        if (_name.Length == 0 || _stack < 1 || (_id & ImageNames.ServerIdBit) == 0)
            throw new InvalidDataException("Missing a disclosed player item.");
        static JsonDocument Read(string variable) =>
            JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable(variable)!));
    }

    private string Hex => (_id & ~ImageNames.ServerIdBit).ToString("x");

    private void Publish(PlayerItemIcons owner) =>
        owner.Set(_id, (IconKind)_art.GetProperty("kind").GetInt32(), _art.GetProperty("width").GetInt32(),
            _art.GetProperty("height").GetInt32(), _art.GetProperty("rotate").GetInt32() != 0,
            _art.GetProperty("names").Deserialize<string[]>()!, _art.GetProperty("rows").Deserialize<int[]>()!);

    private static void Declare(string policy)
    {
        if (!HotkeyServerLinkService.ReceiveStandalone(Encoding.UTF8.GetBytes("P6Gcard.third=" + policy)) ||
            CardRegistry.Find("third") == null)
            throw new InvalidDataException("CX refused the inventory card.");
    }

    // Exercise stock drawing without an item subject. The original game's item
    // reader requires an app manager even when looking up an absent item.
    internal void Control(nint context, Window window, Action hover, PlayerItemIcons retained)
    {
        Publish(retained);
        Declare($$"""{"delay":0,"fadein":0,"fadeout":0,"blocks":[{"type":"status","icon":"@item:{{Hex}}","px":32,"text":"Inspect"}]}""");
        Draw(window, hover, true);
        CardService.HideStandalone(context);
        if (!NuiHitTest.TryGet(out var hit) || !hit.Token().SequenceEqual("third"u8))
            throw new InvalidDataException("Missing original hover.");
        uint asked = 0;
        Declare($$"""{"item":"{{Hex}}","delay":0,"fadein":0,"fadeout":0,"blocks":[{"type":"text","text":"{item.name} {item.stack}"}]}""");
        var presenter = new CardPresenter { SubjectOf = id => { asked = id; return default; } };
        presenter.Update(true, in hit);
        if (!presenter.Prepare(TextRig.ViewportW, TextRig.ViewportH) || asked != (_id & ~ImageNames.ServerIdBit) ||
            ItemArtwork.FindStandaloneItem(asked) != null || ItemArtwork.FindStandaloneItem(_id) == null)
            throw new InvalidDataException($"Review subject key {_id:x}/{asked:x}.");
        Console.WriteLine($"CX card item before client={_id:x} requested={asked:x} name={_name.Length} stack={_stack} retained=6 raw=absent");
    }

    private void Draw(Window window, Action hover, bool visible)
    {
        var layer = UiHostService.Windows(window.DrawBand);
        int first = -1, last = -1;
        uint texture = 0;
        void Begin() => first = layer.VertN / VertexBatch.Floats;
        void End()
        {
            last = layer.VertN / VertexBatch.Floats;
            var source = ItemArtwork.FindStandaloneItem(_id) ?? throw new InvalidDataException("Shortcut lost the item.");
            TexRegistry.TryResident(source.Layers.Single(), out texture, out _);
        }
        var draw = window.DrawContent;
        window.DrawContent = (Action)Begin + draw + End;
        try
        {
            for (int frame = 0; frame < 90; frame++)
            {
                first = last = -1;
                hover();
                if (first < 0 || last <= first || texture == 0 || !TexRegistry.SamplersReady()) continue;
                var commands = layer.Cmds.AsSpan(0, layer.CmdN).ToArray()
                    .Where(c => c.First < last && c.First + c.Count > first).ToArray();
                var images = commands.Where(c => c.Kind == UiDrawKind.Icon && c.Tex == texture).Sum(c => c.Count);
                if (!commands.Any(c => c.Kind == UiDrawKind.Text)) continue;
                if (!visible && images != 0) throw new InvalidDataException("Retained artwork escaped into the withdrawn card.");
                if (images == (visible ? 6 : 0)) return;
            }
            throw new InvalidDataException($"Missing inventory card range={first}..{last} texture={texture}.");
        }
        finally { window.DrawContent = draw; }
    }
}
