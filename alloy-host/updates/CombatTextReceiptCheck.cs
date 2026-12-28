using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Engine;
using NWNAnalog.AlloyHost;
using System.Text.Json;
using CX.Framework;
using CX.Services.CombatText;
using CX.Services.Nameplate;

namespace NWNAnalog.Upgrade;

internal static class CombatTextReceiptCheck
{
    private sealed record Receipt(uint Id, byte[] Line, string Font, float[] Rgb, long[]? Witness, int Serial);

    private static Receipt[] ReadNotes()
    {
        string path = Environment.GetEnvironmentVariable("NWNANALOG_PLATE_RECEIPTS")!;
        using var data = JsonDocument.Parse(File.ReadAllBytes(path + ".bands"));
        return data.RootElement.GetProperty("combat").Deserialize<Receipt[]>(JsonSerializerOptions.Web)!;
    }

    private static PlateObject ReadActor(string folder, Receipt banner, out string modelName)
    {
        JsonElement Load(string file, string digest)
        {
            byte[] bytes = File.ReadAllBytes(Path.Combine(folder, file));
            if (!SHA256.HashData(bytes).AsSpan().SequenceEqual(Convert.FromHexString(digest)))
                throw new InvalidDataException($"Changed script report {file}.");
            using var data = JsonDocument.Parse(bytes);
            return data.RootElement.Clone();
        }
        var report = Load("native-script-floating-received-v5.json",
            "9a4ef2a3f3adbcd9969736f224967f1c253c8d3b0ec7471821131c9b298b33b8").GetProperty("scriptFloatingProof");
        var saved = Load("native-script-floating-received-v5.native.json",
            "f1f38e3f4716f51ad6dc8e5061294ba57207bca209b1a6c68fb17dd3d316062b");
        var delivery = report.GetProperty("deliveries")[3].GetProperty("metadata");
        var source = delivery.GetProperty("source");
        var message = report.GetProperty("native").GetProperty("events")[3];
        var world = saved.GetProperty("world");
        var batch = world.GetProperty("batches")[1];
        var publication = batch.GetProperty("publications")[0];
        modelName = batch.GetProperty("jobs")[11].GetProperty("model").GetString()!;
        var actor = saved.GetProperty("protocol_objects").EnumerateArray()
            .Single(o => o.GetProperty("id").GetDouble() == banner.Id);
        var xyz = actor.GetProperty("replicated").GetProperty("position");
        var who = new PlateObject
        {
            Id = source.GetProperty("id").GetUInt32(),
            Area = source.GetProperty("areaId").GetUInt32(),
            Type = source.GetProperty("objectType").GetByte(),
            NativeLifetime = source.GetProperty("nativeLifetime").GetInt64(),
            KnownLifetime = source.GetProperty("knownLifetime").GetInt64(),
            Position = new(xyz[0].GetSingle(), xyz[1].GetSingle(), xyz[2].GetSingle()),
            Visible = publication.GetProperty("success").GetBoolean()
        };
        if (message.GetProperty("serial").GetInt32() != banner.Serial || message.GetProperty("type").GetInt32() != 94 ||
            !message.GetProperty("bodyUtf8").EnumerateArray().Select(c => c.GetByte()).SequenceEqual(banner.Line) ||
            !who.Identity.Matches(banner.Id, banner.Witness![1], banner.Witness[2]) || !who.Visible ||
            who.Type != actor.GetProperty("type").GetDouble() || who.Area != world.GetProperty("area_id").GetDouble() ||
            world.GetProperty("generation").GetDouble() != delivery.GetProperty("generation").GetDouble() ||
            world.GetProperty("controlled_id").GetDouble() != who.Id || publication.GetProperty("id").GetDouble() != who.Id ||
            modelName != "pme0")
            throw new InvalidDataException("Mismatched scripted banner disclosure.");
        return who;
    }

    private static void Policy(bool enabled)
    {
        var knob = CombatTextKnobs.Enabled;
        if (!knob.ExpectsRustSlot || knob.RustSlot < 0 || !knob.RustStoreSynced() ||
            RustHost.KnobStoreLookup("combattext.enabled") != knob.RustSlot ||
            !RustHost.KnobStoreGetLive(knob.RustSlot, out ulong bits) ||
            bits != (enabled ? 1UL : 0UL) || knob.V != enabled)
            throw new InvalidDataException("The live Rust combat text policy is out of sync.");
    }

    private static void Live(int count)
    {
        if (RustHost.CombatTextArmed() || !CombatTextKnobs.G.Status!().Contains($"live={count} overflow=0"))
            throw new InvalidDataException($"Combat text expected {count}. {CombatTextKnobs.G.Status!()}");
    }

    private static (uint Id, byte Kind, byte[] Body, Vec3 Colour)? _sample;

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    private static unsafe void Observe(uint id, byte kind, byte* line, nuint len, float r, float g, float b)
    {
        if (line != null && len <= 1024)
            _sample = (id, kind, new ReadOnlySpan<byte>(line, (int)len).ToArray(), new() { X = r, Y = g, Z = b });
    }

    // Exercise the borrowed call in isolation. The earlier damage packet
    // supplies bytes only and never enters the game table.
    private static unsafe void Borrowed(Receipt[] notes)
    {
        void Check(Receipt note, FloatyKind kind, byte[] line, int expected, Vec3 colour)
        {
            _sample = null;
            bool result = RustHost.CaptureFloaty(CombatTextService.StandaloneActive, true, true, note.Id, line,
                Encoding.Latin1.GetBytes(note.Font), colour, &Observe);
            if (expected == 0)
            {
                if (result || _sample != null) throw new InvalidDataException("Empty body reached CX callback.");
                return;
            }
            if (!result || _sample is not { } sample || sample.Id != note.Id || sample.Kind != (byte)kind ||
                !line.AsSpan(0, expected).SequenceEqual(sample.Body) || !colour.Equals(sample.Colour))
                throw new InvalidDataException($"CX borrowed capture failed for {note.Font} length {line.Length}.");
            _sample = null;
        }
        foreach (var note in notes)
            Check(note, note == notes[0] ? FloatyKind.Damage : FloatyKind.Banner, note.Line, note.Line.Length,
                new() { X = note.Rgb[0], Y = note.Rgb[1], Z = note.Rgb[2] });
        var tint = new Vec3 { X = .25f, Y = .5f, Z = .875f };
        var body = Enumerable.Repeat((byte)0xe9, 1025).ToArray();
        body[1023] = 0xf1;
        body[1024] = 0xfe;
        Check(notes[1] with { Font = "" }, FloatyKind.Banner, notes[1].Line, notes[1].Line.Length, tint);
        if (RustHost.CaptureFloaty(false, true, true, notes[1].Id, notes[1].Line, [], tint, &Observe) || _sample != null)
            throw new InvalidDataException("Detached source reached CX callback.");
        Check(notes[1], FloatyKind.Banner, [], 0, tint);
        Check(notes[1], FloatyKind.Banner, body[..1024], 1024, tint);
        Check(notes[1], FloatyKind.Banner, body, 1024, tint);
    }

    private static void CheckTarget(PlateIdentity target)
    {
        const int n = FloatyTable.MaxSlots;
        var bytes = MemoryMarshal.AsBytes(MemoryMarshal.CreateReadOnlySpan(ref target, 1));
        if (bytes.Length != 32 || BitConverter.ToUInt32(bytes) != target.Id || bytes[4] != target.Type ||
            BitConverter.ToUInt32(bytes[8..]) != target.Area || BitConverter.ToInt64(bytes[16..]) != target.NativeLifetime ||
            BitConverter.ToInt64(bytes[24..]) != target.KnownLifetime)
            throw new InvalidDataException("CX disclosure ABI layout changed.");
        var used = new byte[n];
        var ids = new PlateIdentity[n];
        var kinds = new byte[n];
        var seqs = new long[n];
        var stacks = new int[n];
        used[0] = used[1] = 1;
        ids[0] = ids[1] = target;
        seqs[0] = 4;
        seqs[1] = 1;
        stacks[0] = 1;
        stacks[1] = 0;
        var numeric = RustHost.FloatyChooseAdmitSlot(used, ids.Select(key => key.Id).ToArray(),
            kinds, seqs, stacks, target.Id, (byte)FloatyKind.Damage, 2);
        RustFloatyAdmitDecision Admit(PlateIdentity key, int max = 2, FloatyKind kind = FloatyKind.Damage)
            => RustHost.FloatyChooseAdmitSlot(used, ids, kinds, seqs, stacks, key, (byte)kind, max);
        var match = Admit(target);
        if (!numeric.Equals(match) || match is not { Accepted: 1, Evicted: 1, SlotIndex: 1, Stack: 0 } ||
            Admit(target, 3) is not { Accepted: 1, Evicted: 0, SlotIndex: 2, Stack: 2 } ||
            Admit(target, 2, FloatyKind.Banner) is not { Accepted: 1, Evicted: 0, SlotIndex: 2, Stack: 0 })
            throw new InvalidDataException("The original CX floaty decision changed.");
        var others = new[]
        {
            target with { Id = target.Id - 1 },
            target with { Type = (byte)(target.Type + 1) },
            target with { Area = target.Area + 1 },
            target with { NativeLifetime = target.NativeLifetime + 1 },
            target with { KnownLifetime = target.KnownLifetime + 1 },
            target with { NativeLifetime = target.NativeLifetime + (1L << 32) },
            target with { KnownLifetime = target.KnownLifetime + (1L << 32) }
        };
        foreach (var other in others)
            if (Admit(other) is not { Accepted: 1, Evicted: 0, SlotIndex: 2, Stack: 0 })
                throw new InvalidDataException($"CX lost a target field. {other}");
        Array.Fill(used, (byte)1);
        Array.Fill(ids, target);
        if (Admit(others[^1]) is not { Accepted: 0, Evicted: 0 })
            throw new InvalidDataException("Other lifetimes did not retain their occupied slots.");
        try
        {
            RustHost.FloatyChooseAdmitSlot(used, ids.AsSpan(1), kinds, seqs, stacks, target, 0, 2);
            throw new InvalidDataException("Short disclosure array accepted.");
        }
        catch (InvalidDataException e) when (e.Message == "Unexpected CX combat slot layout.") { }
        var buffer = new byte[n * bytes.Length + 1];
        try
        {
            var misaligned = MemoryMarshal.Cast<byte, PlateIdentity>(buffer.AsSpan(1));
            RustHost.FloatyChooseAdmitSlot(used, misaligned, kinds, seqs, stacks, target, 0, 2);
            throw new InvalidDataException("Unaligned disclosure array accepted.");
        }
        catch (InvalidOperationException e) when (e.Message == "CX declined combat target inputs.") { }
        Console.WriteLine("CX combat target fields=5 high=both low=both numeric=matched oldest=1 cap=2 banner=separate full=refused short=refused unaligned=refused");
    }

    // Control for the existing CatalogProbe disclosure cases. The numeric
    // API cannot distinguish a later disclosure from an earlier one.
    private static void OriginalKeys(PlateObject source)
    {
        var a = source.Identity;
        var b = a with { KnownLifetime = a.KnownLifetime + (1L << 32) };
        var c = a with { NativeLifetime = a.NativeLifetime + (1L << 32) };
        if (a == b || a == c || a.Matches(b.Id, b.NativeLifetime, b.KnownLifetime) ||
            a.Matches(c.Id, c.NativeLifetime, c.KnownLifetime))
            throw new InvalidDataException("Disclosure control keys collapsed.");
        var table = new FloatyTable();
        var runs = CX.Services.Chat.Core.ColorRunParser.Parse("3");
        void Note(PlateIdentity who) => table.Note(who.Id, FloatyKind.Damage, runs, 1, 1, 1);
        Note(a);
        Note(b);
        if (table.Advance(0, 2, 1000, 1500) != 2 || table.Live[0].Stack != 0 || table.Live[1].Stack != 1)
            throw new InvalidDataException("Review numeric-only CX admission for different disclosure runs.");
        long oldest = table.Live[0].Seq;
        Note(c);
        if (table.Advance(1, 2, 1000, 1500) != 2 || table.Live[0].Seq == oldest || table.Live[1].Stack != 0)
            throw new InvalidDataException("Review original CX replacement on repeated object number.");
        table.Clear();
        if (table.Advance(2, 2, 1000, 1500) != 0) throw new InvalidDataException("Table failed to clear.");
        Console.WriteLine("CX combat numeric identity disclosures=3 stack=0/1 shared=1 evicted=oldest live=2 clear=all");
    }

    internal static void Run(ExtenderLog log, DbId camera, Action present)
    {
        if (Environment.GetEnvironmentVariable("NWNANALOG_COMBAT_REPORTS") is not { Length: > 0 } folder) return;
        var notes = ReadNotes();
        var message = notes[1];
        var source = ReadActor(folder, message, out string modelName);
        OriginalKeys(source);
        CheckTarget(source.Identity);
        var input = new PlateInput { Camera = camera, Area = source.Area };
        input.Objects.Add(source.Id, source);
        var colour = new Vec3 { X = message.Rgb[0], Y = message.Rgb[1], Z = message.Rgb[2] };
        byte[] font = Encoding.Latin1.GetBytes(message.Font);
        bool Send() => CombatTextService.CaptureStandalone(source, message.Line, font, colour);
        void Declined()
        {
            if (Send()) throw new InvalidDataException("Unexpected combat dispatch.");
        }

        var enabled = CombatTextKnobs.Enabled;
        if (!KnobFile.Holding || enabled.Enforced || !enabled.V || CombatTextKnobs.BannerLife.Enforced)
            throw new InvalidDataException("Expected unused isolated combat policy.");
        NameplateWindowCheck.Inactive();
        NameplateService.InstallStandalone(log, input);
        try
        {
            present();
            Policy(true);
            Live(0);
            Declined(); // no bubble anchor
            var model = ModelCache.Acquire(modelName) ?? throw new InvalidDataException("Missing script model.");
            try
            {
                int head = model.Find("HeadConjure");
                if (head < 0) throw new InvalidDataException("Missing script model head.");
                source.Anchor = source.Position + DbAnim.ModelRestPosition(model, head);
            }
            finally { ModelCache.Release(model); }
            source.Retired = true;
            Declined();
            source.Retired = false;
            input.Objects.Clear();
            Declined();
            input.Objects.Add(source.Id, source);
            if (!NameplateKnobs.Enabled.Enforce("0")) throw new InvalidDataException("Nameplate hold refused.");
            try
            {
                present();
                if (NameplateService.Suppressing) throw new InvalidDataException("Nameplates still suppressing.");
                Declined();
            }
            finally { NameplateKnobs.Enabled.Release(); }
            present();
            if (!NameplateService.Suppressing) throw new InvalidDataException("Master did not recover.");
            enabled.Set(false);
            try { Policy(false); Declined(); }
            finally { enabled.Set(true); }
            Policy(true);
            if (!enabled.Enforce("0")) throw new InvalidDataException("No combat policy hold.");
            try { Policy(false); Declined(); }
            finally { enabled.Release(); }
            Policy(true);
            Borrowed(notes);
            present();
            Live(0);
            if (!CombatTextKnobs.BannerLife.Enforce("200")) throw new InvalidDataException("No duration hold.");
            try
            {
                if (!Send()) throw new InvalidDataException("Rust declined the disclosed scripted banner.");
                Live(0);
                present();
                Live(1);
                Thread.Sleep(220);
                present();
                Live(0);
            }
            finally { CombatTextKnobs.BannerLife.Release(); }
        }
        finally { NameplateService.ReleaseStandalone(); }
        NameplateWindowCheck.Inactive();
        Declined();
        present();
        Live(0);
        Console.WriteLine("CX combat capture gate=anchor+object+master+ui+policy bytes=0/1024/1025 latin1=exact rgb=exact kinds=both banner=6/6 ring=0/1/0 hook=off");
    }

    // These are independent sessions. Neither packet authorizes a delivery to
    // the later Wizard disclosure, even though the object number is the same.
    internal static void Original(PlateObject actor, Action present)
    {
        if (Environment.GetEnvironmentVariable("NWNANALOG_COMBAT_REPORTS") is not { Length: > 0 }) return;
        var notes = ReadNotes();
        if (notes.Length != 2 || notes.Any(n => n.Id != uint.MaxValue || !n.Rgb.SequenceEqual(new float[] { 1, 1, 1 })) ||
            notes[0].Witness != null || notes[0].Serial != 0 || notes[0].Font != "fnt_floaty_smal" ||
            !notes[0].Line.AsSpan().SequenceEqual(Convert.FromBase64String("PGP/AQE+MzwvYz4=")) ||
            !CombatTextNative.IsDamageFont(notes[0].Font) || notes[1].Font != "fnt_galahad14" ||
            CombatTextNative.IsDamageFont(notes[1].Font) || notes[1].Serial != 5 ||
            notes[1].Witness is not [uint.MaxValue, 6, 6] || Encoding.Latin1.GetString(notes[1].Line) != "NATIVE_SCRIPT94_ECHO")
            throw new InvalidDataException("Combat text packet, serial or CX font classification mismatch.");
        if (!CombatTextService.StandaloneActive || !NameplateService.Suppressing ||
            !WindowPlateInputs.AnchorRaw(actor, out _, out _) || NameplateNative.GameObject(actor.Id) != 0 ||
            RustHost.CombatTextArmed() || !CombatTextKnobs.G.Status!().Contains("live=0 overflow=0"))
            throw new InvalidDataException("Recheck native hook and standalone anchor ownership.");
        present();
        if (RustHost.CombatTextArmed() || !CombatTextKnobs.G.Status!().Contains("live=0 overflow=0"))
            throw new InvalidDataException("Unexpected combat text from font classification alone.");
        Console.WriteLine("CX combat packets damage=3 banner=94 serial=5 fonts=matched anchor=available gameObject=absent hook=off live=0");
    }
}
