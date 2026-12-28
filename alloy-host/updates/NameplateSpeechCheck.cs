using System.Text;
using System.Text.Json;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Nameplate;
using CX.Ui;

namespace NWNAnalog.Upgrade;

internal static class NameplateSpeechCheck
{
    private sealed record Source(uint Id, byte ObjectType, uint AreaId, long NativeLifetime, long KnownLifetime)
    {
        internal PlateObject Disclose() => new()
        {
            Id = Id, Type = ObjectType, Area = AreaId,
            NativeLifetime = NativeLifetime, KnownLifetime = KnownLifetime
        };
    }

    private sealed record Receipt(int Channel, long Age, float Forced, float PerChar, Source Source, int Serial, byte[] Raw);

    internal static void Run(ExtenderLog log, DbId camera, Action present)
    {
        if (Environment.GetEnvironmentVariable("NWNANALOG_PLATE_RECEIPTS") is not { Length: > 0 } path) return;
        var lines = JsonSerializer.Deserialize<Receipt[]>(File.ReadAllBytes(path), JsonSerializerOptions.Web)!;
        var tell = lines.Single(l => l.Channel == 4 && l.Serial == 13);
        var quick = lines.Single(l => l.Channel == -1 && l.Serial == 1);
        if (lines.Length != 77 || !tell.Raw.Contains((byte)0x80) || !tell.Raw.Contains((byte)0xe9) ||
            quick.Forced != 1 || quick.Source == tell.Source || quick.Source.AreaId != tell.Source.AreaId ||
            lines.Any(l => l.Source != (l.Channel < 0 ? quick.Source : tell.Source) ||
                l.Age < 0 || l.Source.NativeLifetime < 1 || l.Source.KnownLifetime < 1))
            throw new InvalidDataException("Unexpected received speech identities or bytes.");
        var input = new PlateInput { Camera = camera, Area = tell.Source.AreaId };
        foreach (var source in new[] { tell.Source, quick.Source })
            input.Objects.Add(source.Id, source.Disclose());
        NameplateWindowCheck.Inactive();
        NameplateService.InstallStandalone(log, input);
        try
        {
            present();
            CheckOriginal(input, tell, quick);
            CheckDelivery(input, lines, tell, quick, present);
        }
        finally { NameplateService.ReleaseStandalone(); }
        NameplateWindowCheck.Inactive();
    }

    private static void CheckDelivery(PlateInput input, Receipt[] lines, Receipt tell, Receipt quick, Action present)
    {
        var plain = lines.Single(l => l.Serial == 19);
        var shortLine = lines.Single(l => l.Serial == 44);
        var later = lines.Single(l => l.Serial == 60);
        var self = lines.Single(l => l.Channel == -1 && l.Serial == 3);
        var expected = RustHost.NameplateChannelStyle(true, NameplateKnobs.ChannelStyle.V, tell.Channel);
        var style = NameplateService.ObservedStyle(tell.Channel);
        if (style != (expected.Rgb, expected.Alpha, expected.Shear) || RustHost.NameplateChatHooked() ||
            !plain.Raw.SequenceEqual(shortLine.Raw) || plain.PerChar != 1 || shortLine.PerChar != .75f)
            throw new InvalidDataException("Unexpected native channel or sender timing inputs.");

        static long Send(Receipt r)
        {
            long start = Environment.TickCount64;
            NameplateService.BubbleStandalone(r.Source.Id, r.Raw, r.Channel, r.PerChar, r.Forced, r.Age);
            return start;
        }

        static PlateTable.BubbleLine Read(Receipt r, long start)
        {
            var e = NameplateService.ObservedPlate(r.Source.Id);
            if (e is not { Alive: true, TopLine: >= 0 })
                throw new InvalidDataException($"CX did not retain speech {r.Channel}/{r.Serial}.");
            var top = e.Lines[e.TopLine];
            if (top.Channel != r.Channel || top.PostedMs < start - r.Age ||
                top.PostedMs > Environment.TickCount64 - r.Age ||
                top.HoldSec + top.FadeSec != NameplateNative.Decay(r.Raw.Length, r.PerChar, r.Forced))
                throw new InvalidDataException($"CX speech clock or channel {r.Channel}/{r.Serial}.");
            return top;
        }

        static void Speakers(params uint[] ids)
        {
            if (!NameplateService.StandaloneSpeakers().Order().SequenceEqual(ids.Order()))
                throw new InvalidDataException("Unexpected CX speech membership.");
        }

        Send(lines.Single(l => l.Serial == 22 && l.Channel == 15));
        Send(lines.Single(l => l.Serial == 48 && l.Channel == 12));
        present();
        if (NameplateService.StandaloneIds().Length != 0)
            throw new InvalidDataException("Non-bubbling channel reached the table.");
        var t = Send(tell);
        var q = Send(quick);
        NameplateService.AreaHighlight(true);
        present();
        Speakers(tell.Source.Id, quick.Source.Id);
        var tellLine = Read(tell, t);
        var peerLine = Read(quick, q);
        string displayed = Native.EngineText(Encoding.Latin1.GetString(tell.Raw));
        if (!tellLine.Runes.SequenceEqual(displayed.EnumerateRunes()) || !displayed.Contains("€é"))
            throw new InvalidDataException("CX did not decode the received Tell through the installed code page.");
        if (!peerLine.Runes.Select(r => r.Value).SequenceEqual(quick.Raw.Select(b => (int)b)) ||
            peerLine.HoldSec + peerLine.FadeSec != 1)
            throw new InvalidDataException("CX changed the SSF prefix or duration.");

        Send(plain);
        NameplateService.AreaHighlight(false);
        var after = Send(later);
        present();
        Speakers(later.Source.Id);
        Read(later, after);
        if (NameplateService.ObservedPlate(later.Source.Id)?.LineCount != 1)
            throw new InvalidDataException("CX retained pre-release lines.");
        long first = Send(plain);
        present();
        var a = Read(plain, first);
        float normal = a.HoldSec + a.FadeSec;
        long second = Send(shortLine);
        present();
        var b = Read(shortLine, second);
        float shorter = b.HoldSec + b.FadeSec;
        if (normal != 12 || shorter >= normal)
            throw new InvalidDataException("Unexpected native timing on the shared TLK line.");

        long local = Send(self);
        Send(shortLine with { Raw = [] });
        present();
        Speakers(self.Source.Id);
        var colored = Read(self, local);
        if (colored.Runes.Count == 0 || colored.Runes.Count >= self.Raw.Length ||
            colored.Colours[0] != 0x8f7fff || colored.Runes[0].Value == '<')
            throw new InvalidDataException("CX did not consume the Quick Chat color run.");
        NameplateService.AreaHighlight(false);
        Send(quick with { Age = 2000 });
        present();
        Speakers();

        Send(tell);
        Send(quick);
        var source = tell.Source;
        NameplateService.WithdrawStandalone(source.Id, source.NativeLifetime, source.KnownLifetime);
        input.Objects.Remove(source.Id);
        present();
        Speakers(quick.Source.Id);
        try
        {
            Send(tell);
            throw new InvalidDataException("Undisclosed speaker was admitted.");
        }
        catch (InvalidOperationException e) when (e.Message == "Nameplate event outside the current disclosure.") { }
        Console.WriteLine($"CX speech delivered tell={style.Rgb:x} quick=peer+self channel=filtered tlk={normal}/{shorter} release=ordered blank=exact expired=quiet withdrawal=exact");
    }

    private static void CheckOriginal(PlateInput input, Receipt tell, Receipt quick)
    {
        var table = new PlateTable();
        foreach (var line in new[] { tell, quick })
        {
            var obj = input.Objects[line.Source.Id];
            nint ptr = NameplateNative.GameObject(obj.Id);
            if (ptr != 0) throw new InvalidDataException("Unexpected engine speaker.");
            table.NoteBubble(ptr, obj.Type, Encoding.Latin1.GetString(line.Raw),
                NameplateNative.Decay(line.Raw.Length, line.PerChar, line.Forced), line.Channel, Environment.TickCount64 - line.Age);
        }
        table.Refresh(Environment.TickCount64, 0, NameplateKnobs.Anim.V, NameplateKnobs.MaxDist.V,
            NameplateKnobs.FadeDist.V, NameplateKnobs.Queue.V, TextRig.ViewportW, TextRig.ViewportH);
        bool enabled = NameplateKnobs.ChannelStyle.V;
        var original = RustHost.NameplateChannelStyle(RustHost.NameplateChatHooked(), enabled, tell.Channel);
        var received = RustHost.NameplateChannelStyle(tell.Channel >= 0, enabled, tell.Channel);
        if (!NameplateService.Suppressing || !enabled || RustHost.NameplateChatHooked() ||
            original.Rgb != 0 || received.Rgb == original.Rgb || table.Entries.Any(e => e.Used))
            throw new InvalidDataException("Recheck original CX speaker and channel access.");
        Console.WriteLine($"CX speech original lines=77 sources=2 banked=0 hook=off tell={original.Rgb} received={received.Rgb:x}");
    }
}
