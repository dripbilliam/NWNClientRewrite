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

    private bool _disclosed;
    private int _subjects, _images;

    internal PanelSubject Subject(uint id)
    {
        if (id != _id) throw new InvalidDataException($"Wrong card subject {id:x}.");
        _subjects++;
        return _disclosed ? new(_name, _stack.ToString(System.Globalization.CultureInfo.InvariantCulture)) : default;
    }

    internal bool Item(uint id)
    {
        if (id != _id) throw new InvalidDataException($"Wrong card artwork {id:x}.");
        _images++;
        return _disclosed;
    }

    internal void Run(Window window, Action hover, PlayerItemIcons retained)
    {
        if (_subjects != 0 || _images != 0) throw new InvalidDataException("Non-item card requested an inventory record.");
        Publish(retained);
        var source = ItemArtwork.ForHandle((nint)_id) ?? throw new InvalidDataException("Missing retained artwork.");
        try
        {
            ItemArtwork.WithCardItems(_ => throw new IOException("Disconnected card provider."),
                () => _ = ItemArtwork.ForHandle((nint)_id));
            throw new InvalidDataException("Lost disclosure error.");
        }
        catch (IOException) { }
        Outside();

        string declaration = $$"""{"item":"{{Hex}}","delay":0,"fadein":0,"fadeout":0,"blocks":[{"type":"status","icon":"@item:{{Hex}}","px":32,"text":"Inspect {item.name} {item.stack}"}]}""";
        _disclosed = true;
        Declare(declaration);
        Draw(window, hover, true);
        int admitted = Text();
        if (_subjects == 0 || _images == 0) throw new InvalidDataException("Card did not read the disclosed inputs.");
        int images = _images;
        _disclosed = false;
        Draw(window, hover, false);
        if (_images == images) throw new InvalidDataException("CX did not recheck the retained image.");
        Outside();

        // Subject lookup belongs to the CX layout rebuild, while a card's
        // item image is read on every draw. Reissue the server declaration.
        int before = _subjects;
        Declare(declaration);
        Draw(window, hover, false);
        int empty = Text();
        if (empty <= 0 || empty >= admitted || _subjects == before)
            throw new InvalidDataException($"Missing subject withdrawal {admitted} -> {empty}.");
        _disclosed = true;
        Declare(declaration);
        Draw(window, hover, true);
        if (Text() != admitted) throw new InvalidDataException("Card did not recover the item subject.");
        Outside();
        Console.WriteLine($"CX card item id={_id:x} text={admitted},{empty},{Text()} image=6,0,6 retained=live error=clean");

        int Text() => CardRegistry.Find("third")!.Views!.Single().Text.VertexCount;
        void Outside()
        {
            if (!ReferenceEquals(source, ItemArtwork.ForHandle((nint)_id)))
                throw new InvalidDataException("A card invalidated the shortcut's artwork.");
        }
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
