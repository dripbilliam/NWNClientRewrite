using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using CX.Framework;
using CX.Services.Nameplate;

namespace NWNAnalog.Upgrade;

internal static unsafe class NameplateBandCheck
{
    private sealed record TabFeedback(int Word, uint[] Pending, long[] Witness);
    private sealed record Source(long Revision, string[] Cells, int[] Refs, string[] Words,
        string[] Columns, string[][] Physical, string? Portrait, TabFeedback? Tab);

    internal static void CheckOriginal(PlateInput input, Action present)
    {
        if (Environment.GetEnvironmentVariable("NWNANALOG_PLATE_RECEIPTS") is not { Length: > 0 } path) return;
        var rows = JsonSerializer.Deserialize<Source>(File.ReadAllBytes(path + ".bands"), JsonSerializerOptions.Web)!;
        if (rows.Revision <= 0 || rows.Cells.Length != 6 || rows.Words.Length != rows.Cells.Length ||
            rows.Words.Any(string.IsNullOrEmpty) || !rows.Refs.SequenceEqual(Enumerable.Range(6409, 6)))
            throw new InvalidDataException("Recheck installed damagelevels and language.");
        Span<int> refs = stackalloc int[256];
        int count = RustHost.BandWordsReadStrrefs(refs);
        var first = Native.TlkText((uint)rows.Refs[0]);
        int gen = RustHost.BandWordsGeneration();
        BandWords.Stale();
        present();
        if (count != -1 || first != "6409" || first == rows.Words[0] ||
            RustHost.BandWordsGeneration() != gen + 1 || BandWords.Current.Length != 0 ||
            BandWords.CurrentCaptions.Length != 0)
            throw new InvalidDataException("Recheck original CX damage table access.");
        Console.WriteLine($"CX damage original installed={rows.Words.Length} rust={count} tlk={first} generation=advanced captions=0");
        var source = input.Bands = new BandSources();
        source.Begin(rows.Revision);
        Install(source, rows.Columns, rows.Physical);
        present();
        Empty();
        var bytes = File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_PLATE_TLK")!);
        source.Language(false, bytes);
        present();
        if (source.ReadRows(refs) != rows.Refs.Length || !refs[..rows.Refs.Length].SequenceEqual(rows.Refs))
            throw new InvalidDataException("CX did not select the installed physical column.");
        CheckWords(rows.Words);
        var words = BandWords.Current;
        var captions = BandWords.CurrentCaptions;
        int unchanged = RustHost.BandWordsGeneration();
        source.Begin(rows.Revision);
        present();
        if (RustHost.BandWordsGeneration() != unchanged || BandWords.Current != words ||
            BandWords.CurrentCaptions != captions)
            throw new InvalidDataException("CX rebuilt unchanged damage captions.");

        // Controls use the installed data with a replacement, withdrawal,
        // sparse and oversized physical tables and an incomplete file.
        source.Begin(rows.Revision + 1);
        source.SetOverride((uint)rows.Refs[3], Encoding.Latin1.GetBytes("<c\u008f\u007f\u00ff>" + rows.Words[1] + "</c>"));
        present();
        var colored = PlateLayout.BandEntry(BandWords.CurrentCaptions, 3);
        if (BandWords.Current == words || BandWords.CurrentCaptions == captions ||
            colored.Text != rows.Words[1] || colored.Colours == null || colored.Colours.Length != colored.Text.Length ||
            colored.Colours.Any(c => c != 0x8f7fff))
            throw new InvalidDataException("CX did not resolve the damage band override.");
        source.Begin(rows.Revision + 2);
        present();
        CheckWords(rows.Words);

        source.Table(null, 0, 0);
        present();
        Empty();
        Install(source, ["string_ref", "STRING_REF"], [["0x1909", "6410"], ["****", "6411"], ["-1", "6412"]]);
        present();
        CheckWords([rows.Words[0], "", ""]);
        Install(source, rows.Columns, Enumerable.Repeat(rows.Physical[2], 257).ToArray());
        present();
        CheckWords(Enumerable.Repeat(rows.Words[2], 256).ToArray());
        Install(source, rows.Columns, []);
        present();
        Empty();
        Install(source, rows.Columns, rows.Physical);
        present();
        CheckWords(rows.Words);
        try
        {
            source.Language(false, bytes.AsSpan(0, 18));
            throw new InvalidDataException("Admitted truncated TLK.");
        }
        catch (InvalidDataException e) when (e.Message == "Invalid active damage caption TLK.") { }
        present();
        Empty();
        source.Language(false, bytes);
        present();
        CheckWords(rows.Words);
        Console.WriteLine("CX damage installed=6 physical=matched cache=retained override=colored restored=6 sparse=3 cap=256 withdrawal=empty truncated=refused republish=6");
    }

    private static void Install(BandSources source, string[] columns, string[][] rows)
    {
        var fields = columns.Concat(rows.SelectMany(r => r)).ToArray();
        var pointers = new nint[fields.Length];
        try
        {
            for (int i = 0; i < pointers.Length; i++) pointers[i] = Marshal.StringToCoTaskMemUTF8(fields[i]);
            fixed (nint* cells = pointers) source.Table((byte**)cells, pointers.Length, columns.Length);
        }
        finally
        {
            foreach (nint p in pointers) Marshal.FreeCoTaskMem(p);
        }
    }

    private static void CheckWords(string[] expected)
    {
        if (!BandWords.Current.SequenceEqual(expected) || BandWords.CurrentCaptions.Length != expected.Length ||
            PlateLayout.BandText(BandWords.Current, expected.Length).Length != 0 ||
            PlateLayout.BandEntry(BandWords.CurrentCaptions, expected.Length).Text.Length != 0)
            throw new InvalidDataException($"CX damage caption table mismatch, received {BandWords.Current.Length} of {expected.Length} rows.");
        for (int i = 0; i < expected.Length; ++i)
            if (PlateLayout.BandEntry(BandWords.CurrentCaptions, i).Text != expected[i])
                throw new InvalidDataException($"Incorrect damage caption at physical row {i}.");
    }

    internal static void CheckActor(ExtenderLog log, CX.Alloy.Db.DbId camera, string model, string name, Action present)
    {
        if (Environment.GetEnvironmentVariable("NWNANALOG_PLATE_ACTOR") is not { Length: > 0 } path) return;
        using var capture = JsonDocument.Parse(File.ReadAllBytes(path));
        var root = capture.RootElement;
        var world = root.GetProperty("last_world");
        var row = world.GetProperty("controlled");
        var names = row.GetProperty("nativeActorNameState");
        var fields = names.GetProperty("publication");
        var state = row.GetProperty("replicated");
        var xyz = state.GetProperty("position");
        var who = new PlateObject
        {
            Id = checked((uint)row.GetProperty("id").GetDouble()),
            Type = checked((byte)row.GetProperty("objectType").GetDouble()),
            Area = checked((uint)row.GetProperty("areaId").GetDouble()),
            NativeLifetime = checked((long)row.GetProperty("nativeLifetime").GetDouble()),
            KnownLifetime = checked((long)row.GetProperty("clientKnownLifetime").GetDouble()),
            Position = new(xyz[0].GetSingle(), xyz[1].GetSingle(), xyz[2].GetSingle()),
            First = fields.GetProperty("first").GetProperty("text").GetString()!,
            Last = fields.GetProperty("last").GetProperty("text").GetString()!,
            OverrideName = names.GetProperty("override").GetProperty("text").GetString()!,
            Name = name,
            Attitude = checked((byte)state.GetProperty("reaction").GetDouble()),
            Damage = checked((byte)state.GetProperty("damageLevel").GetDouble())
        };
        if (!root.GetProperty("success").GetBoolean() || !root.GetProperty("gameplay_success").GetBoolean() ||
            row.GetProperty("replicationRemoved").GetBoolean() || !fields.GetProperty("current").GetBoolean() ||
            !names.GetProperty("override").GetProperty("known").GetBoolean() ||
            who.Id != world.GetProperty("world").GetProperty("controlled_id").GetDouble() ||
            who.Area != world.GetProperty("area_id").GetDouble() || who.Type != NameplateNative.TypeCreature ||
            who.NativeLifetime <= 0 || who.KnownLifetime <= 0 || who.Damage != 0 ||
            string.Concat(who.First, " ", who.Last) != name || model != "pme0")
            throw new InvalidDataException("Expected the retained Wizard disclosure and its actual damage byte.");
        var input = new PlateInput { Camera = camera, Area = who.Area };
        input.Objects.Add(who.Id, who);
        var before = CX.Ui.UiHost.Windows.ToArray();
        NameplateWindowCheck.Inactive();
        NameplateService.InstallStandalone(log, input);
        var art = NameplatePortraitCheck.Art;
        try
        {
            NameplateStatsCheck.Begin();
            var table = Environment.GetEnvironmentVariable("NWNANALOG_PLATE_RECEIPTS")!;
            var rows = JsonSerializer.Deserialize<Source>(File.ReadAllBytes(table + ".bands"), JsonSerializerOptions.Web)!;
            var source = input.Bands = new BandSources();
            source.Begin(rows.Revision);
            source.Language(false, File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_PLATE_TLK")!));
            Install(source, rows.Columns, rows.Physical);
            who.Portrait = rows.Portrait ?? throw new InvalidDataException("Missing retained Wizard portrait.");
            var window = CX.Ui.UiHost.Windows.Except(before).Single();
            if (rows.Tab is not { Word: 2, Pending: [var id], Witness: [var disclosed, var native, var known] } tab ||
                id != disclosed || !who.Identity.Matches(id, native, known))
                throw new InvalidDataException("Held Tab did not deliver the current Wizard identity.");
            input.FeedbackWord = tab.Word;
            who.Plated = true;
            NameplateWindowCheck.CheckDisclosure(input, who, model, window, present);
            Console.WriteLine($"CX held Tab id={id} lifetime={native}/{known} word={input.FeedbackWord} pending={tab.Pending.Length} drawn=1 withdrawn=1");
            NameplatePortraitCheck.Withdrawal(input, who, window, present);
        }
        finally { NameplateService.ReleaseStandalone(); }
        NameplateWindowCheck.Inactive();
        NameplatePortraitCheck.Empty(art);
        Console.WriteLine("CX plate portrait absent=quiet hidden=empty withdrawal=empty missing=failed replacement=exact release=clean");
    }

    internal static void CheckDraw(PlateObject actor, PlateTable.Entry shown, CX.Ui.Window window, Action present, int verts)
    {
        if (actor.Damage < 0)
        {
            NameplatePortraitCheck.Empty(NameplatePortraitCheck.Art);
            return;
        }
        verts = NameplatePortraitCheck.Check(shown, window, present);
        if (shown.Damage != actor.Damage || !NameplateKnobs.HealthBand.V ||
            PlateLayout.BandText(BandWords.Current, shown.Damage) != "Uninjured" ||
            !NameplateKnobs.HealthBand.Enforce("0"))
            throw new InvalidDataException("The disclosed band did not reach the CX plate.");
        int plain;
        try { plain = InteractFeedbackCheck.Vertices(window, present); }
        finally { NameplateKnobs.HealthBand.Release(); }
        int restored = InteractFeedbackCheck.Vertices(window, present);
        if (plain <= 0 || plain >= verts || restored != verts || actor.Identity != shown.Identity)
            throw new InvalidDataException($"Damage submission {verts}/{plain}/{restored}.");
        Console.WriteLine($"CX damage disclosure id={actor.Id} lifetime={actor.NativeLifetime}/{actor.KnownLifetime} level={shown.Damage} vertices={verts}/{plain}/{restored}");
    }

    internal static void Empty()
    {
        if (BandWords.Current.Length != 0 || BandWords.CurrentCaptions.Length != 0)
            throw new InvalidDataException("Withdrawn damage captions survived release.");
    }
}
