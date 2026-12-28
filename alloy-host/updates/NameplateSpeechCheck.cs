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

    private sealed record Receipt(int Channel, long Age, float Forced, Source Source, int Serial, byte[] Raw);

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
        }
        finally { NameplateService.ReleaseStandalone(); }
        NameplateWindowCheck.Inactive();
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
                NameplateNative.Decay(line.Raw.Length, 1, line.Forced), line.Channel, Environment.TickCount64 - line.Age);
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
