using System.Text.Json;
using CX.Alloy;
using CX.Framework;
using CX.Services.Nui;
using CX.Services.Radial;
using NWNAnalog.AlloyHost;
using Image = CX.Services.Nui.NuiItemIcons.StandaloneImage;

namespace NWNAnalog.Upgrade;

// The installed item producer supplies the actual five-field response.
// Fail if CX requests a different appearance or loses any per-part dye.
internal sealed class WindowLookCheck
{
    private readonly JsonElement _data = LiveArea.CheckAppearanceData();
    private bool _testing, _invalid;
    internal int Makes { get; private set; }
    internal string Absent => $"@look:{_data.GetProperty("look_default").GetProperty("base").GetInt32():x4}000003e7" +
        new string('0', 72) + "010203040506";

    private static NuiItemIcons.IconSource Read(JsonElement input) =>
        new((IconKind)input.GetProperty("kind").GetInt32(), input.GetProperty("width").GetInt32(),
            input.GetProperty("height").GetInt32(), input.GetProperty("names").Deserialize<string[]>()!,
            input.GetProperty("rows").Deserialize<int[]>()!);

    internal NuiItemIcons.IconSource? Make(int id, byte gender, byte effect, ReadOnlySpan<ushort> parts,
        ReadOnlySpan<byte> colors, ReadOnlySpan<byte> channels)
    {
        Makes++;
        if (!_testing || effect != 0 || parts.Length != 19 || colors.Length != 6 || channels.Length != 114)
            throw new InvalidDataException("Unexpected look callback.");
        if (id == _data.GetProperty("look_default").GetProperty("base").GetInt32() && parts[0] == 999)
            return null;
        if (id == 17 && gender == 0 && parts[0] == 1 && !parts[1..].ContainsAnyExcept((ushort)0) &&
            colors.SequenceEqual(new byte[] { 1, 2, 3, 4, 5, 6 }) && !channels.ContainsAnyExcept(byte.MaxValue))
        {
            var helm = Read(_data.GetProperty("look_helm"));
            return _invalid ? new(helm.Kind, helm.Width, helm.Height, helm.Names, [0]) : helm;
        }
        var chest = _data.GetProperty("armor");
        if (id != chest.GetProperty("base").GetInt32() || gender != 'M' ||
            !parts.SequenceEqual(chest.GetProperty("parts").Deserialize<ushort[]>()) ||
            !colors.SequenceEqual(Bytes(chest, "colors")))
            throw new InvalidDataException("Changed appearance fields.");
        if (!channels.ContainsAnyExcept(byte.MaxValue)) return Read(chest.GetProperty("installed"));
        var expected = Bytes(chest, "channels");
        expected[8 * 6] = 33;
        expected[15 * 6] = 17;
        expected[14 * 6] = 29;
        if (!channels.SequenceEqual(expected)) throw new InvalidDataException("Changed per-part channels.");
        return Read(chest.GetProperty("tinted"));
    }

    private static byte[] Bytes(JsonElement obj, string key) =>
        obj.GetProperty(key).EnumerateArray().Select(v => v.GetByte()).ToArray();

    internal static void Gates(nint context, string helmet, bool looks)
    {
        List<int> item = [], look = [];
        void Check(int i, int l)
        {
            if (!item.SequenceEqual([i]) || !look.SequenceEqual([l]))
                throw new InvalidDataException($"Unexpected NUI image announcements item={string.Join(',', item)} look={string.Join(',', look)}.");
            item.Clear();
            look.Clear();
        }
        try
        {
            Capabilities.Advertise((name, value) =>
            {
                if (name == "cx_cap_itemicon") item.Add(value);
                if (name == "cx_cap_lookicon") look.Add(value);
            });
            if (!looks)
            {
                if (look.Count != 0 || NuiItemIcons.LoadStandalone(context, helmet, null) != null)
                    throw new InvalidDataException("Partial owner claimed appearance support.");
                if (!item.SequenceEqual([1])) throw new InvalidDataException("Missing item-only registration.");
                item.Clear();
            }
            else Check(1, 1);
            foreach (var setting in new[] { NuiKnobs.ItemIcons, NuiKnobs.Enabled })
            {
                try
                {
                    if (!setting.Enforce("0")) throw new InvalidDataException("Image setting refused.");
                    Check(0, 0);
                    if (NuiItemIcons.LoadStandalone(context, helmet, null) != null)
                        throw new InvalidDataException("Disabled owner returned a look.");
                }
                finally { setting.Release(); }
                Check(1, looks ? 1 : 0);
            }
        }
        finally { Capabilities.DisconnectStandalone(); }
    }

    internal void WithInputs(Action check)
    {
        if (_testing) throw new InvalidOperationException("Nested appearance fixture.");
        _testing = true;
        try { check(); }
        finally { _testing = false; }
    }

    internal void Run(nint context, string helmet, Func<uint, byte[]> present, PlayerItemIcons player, uint item, string key,
        Action checkHeld)
    {
        Image Load(string name, Image? held = null) => NuiItemIcons.LoadStandalone(context, name, held)
            ?? throw new InvalidDataException("No appearance image for " + name);
        byte[] Pixels(Image image)
        {
            for (int tick = 0; tick < 90; ++tick)
            {
                uint texture = unchecked((uint)image.Resolve(out int w, out int h));
                if (texture != 0 && w > 1 && h > 1 && VkTextures.Resident(texture))
                    return present(texture).ToArray();
                present(0);
            }
            throw new InvalidDataException("No appearance texture for " + image.Name);
        }
        WithInputs(() =>
        {
            foreach (var bad in new[] { helmet + "F", helmet + "\0", "@look:12", helmet.Replace('1', '\u0131'),
                         "@look:ffff" + helmet[10..] })
                if (NuiItemIcons.LoadStandalone(context, bad, null) != null)
                    throw new InvalidDataException("Invalid literal appearance accepted.");
            _invalid = true;
            try { using var invalid = Load(helmet); throw new InvalidDataException("Incomplete input palette accepted."); }
            catch (ArgumentException) { }
            finally { _invalid = false; }
            using var literal = Load(helmet);
            if (!ReferenceEquals(literal, Load(helmet, literal))) throw new InvalidDataException("Look cache miss.");
            var src = Read(_data.GetProperty("look_helm"));
            player.Set(item, src.Kind, src.Width, src.Height, true, src.Names, src.Rows);
            checkHeld();
            using var other = Load(key, literal);
            if (ReferenceEquals(literal, other) || !literal.Known || !Pixels(literal).SequenceEqual(Pixels(other)))
                throw new InvalidDataException("Window look differs from the same player item.");

            var chest = _data.GetProperty("armor");
            string raw = $"@look:{chest.GetProperty("base").GetInt32():x4}4d00" +
                string.Concat(chest.GetProperty("parts").EnumerateArray().Select(p => p.GetInt32().ToString("x4"))) +
                Convert.ToHexString(Bytes(chest, "colors"));
            byte[] channels = Bytes(chest, "channels");
            channels[8 * 6] = 33;
            channels[15 * 6] = 17;
            channels[14 * 6] = 29;
            using var plain = Load(raw, literal);
            using var tinted = Load(raw + Convert.ToHexString(channels), plain);
            if (!plain.Known || !tinted.Known || plain.Name == tinted.Name || Pixels(plain).SequenceEqual(Pixels(tinted)))
                throw new InvalidDataException("Changed per-part appearance lost its dyes.");

            var missing = _data.GetProperty("look_default");
            string absent = Absent;
            using var fallback = Load(absent);
            using var unknown = Load("@item:ff", fallback);
            if (fallback.Known || fallback.Name != missing.GetProperty("name").GetString() || Pixels(fallback).Length == 0 ||
                !ReferenceEquals(fallback, Load(absent, fallback)) || unknown.Name != "cxnoitem")
                throw new InvalidDataException("Unexpected default icon or unknown item image.");
            Console.WriteLine("CX icon look helmet=identical armor=dyed default=installed malformed=refused palette=recovered reuse=exact");
        });
    }
}