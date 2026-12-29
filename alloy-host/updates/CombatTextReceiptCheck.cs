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

    private static void Capacity(PlateIdentity first)
    {
        var table = new FloatyTable();
        var runs = CX.Services.Chat.Core.ColorRunParser.Parse("3");
        var other = first with { NativeLifetime = first.NativeLifetime + (1L << 32) };
        var last = first with { KnownLifetime = first.KnownLifetime + (1L << 32) };
        bool Note(PlateIdentity key) => table.Note(key.Id, FloatyKind.Damage, runs, 1, 1, 1, key);
        int Drop(PlateIdentity key) => table.WithdrawStandalone(key.Id, key.NativeLifetime, key.KnownLifetime);
        for (int i = 0; i < 125; ++i)
            if (!Note(first)) throw new InvalidDataException("Early CX queue refusal.");
        if (Drop(first) != 125 || !Note(other)) throw new InvalidDataException("Failed to position CX queue.");
        for (int i = 0; i < 125; ++i)
            if (!Note(first)) throw new InvalidDataException("Failed to wrap CX queue.");
        int before = table.CaptureCursor;
        if (!Note(last) || table.AcceptedAt(before, last) != FloatyKind.Damage ||
            table.AcceptedAt(before, first) != null || table.PendingCount != 127)
            throw new InvalidDataException("Missing last admitted combat note.");
        int full = table.CaptureCursor;
        if (Note(first) || table.AcceptedAt(full, first) != null || table.Overflow != 1 ||
            Drop(first) != 125 || table.PendingCount != 2 || !Note(first) ||
            table.Advance(0, 1, 1000, 1500) != 3 || table.PendingCount != 0 ||
            table.Live[0].Identity != other || table.Live[1].Identity != last || table.Live[2].Identity != first ||
            table.Live.Take(3).Any(s => s.Stack != 0) || table.Overflow != 1 || table.Expired != 0)
            throw new InvalidDataException("CX changed queue order, lost a disclosure or evicted a different lifetime.");
        if (!Note(last) || table.Advance(1, 1, 1000, 1500) != 3 ||
            table.Live[0].Identity != other || table.Live[1].Identity != first || table.Live[2].Identity != last ||
            table.Live[2].SpawnMs != 1 || Drop(first) != 1 || Drop(last) != 1 || Drop(other) != 1 ||
            table.LiveCount != 0 || table.StandaloneIds().Length != 0)
            throw new InvalidDataException("CX did not replace exactly the capped lifetime.");
        Console.WriteLine("CX combat ring accepted=127 overflow=1 removed=125 wrapped=ordered cap=exact high=both release=clean");
    }

    private static void Queued(PlateObject source, Func<bool> send, Action present)
    {
        var original = source.Identity;
        var changed = original with { KnownLifetime = original.KnownLifetime + (1L << 32) };
        int Drop(PlateIdentity key) => CombatTextService.WithdrawStandalone(key.Id, key.NativeLifetime, key.KnownLifetime);
        void Tracked(bool expected)
        {
            var ids = CombatTextService.StandaloneIds();
            if (expected ? ids.Length != 1 || ids[0] != source.Id : ids.Length != 0)
                throw new InvalidDataException("Unexpected CX active target IDs.");
        }
        Tracked(false);
        if (!send() || !send() || Drop(changed) != 0) throw new InvalidDataException("Pending capture failed.");
        Tracked(true);
        if (Drop(original) != 2 || Drop(original) != 0) throw new InvalidDataException("Pending retirement mismatch.");
        Tracked(false);
        present();
        Live(0);

        if (!send()) throw new InvalidDataException("No banner before disclosure change.");
        source.KnownLifetime = changed.KnownLifetime;
        try
        {
            present();
            Live(1);
            Tracked(true);
            if (Drop(changed) != 0 || Drop(original) != 1 || Drop(original) != 0)
                throw new InvalidDataException("The callback resolved a replacement at drain.");
            Tracked(false);
            Live(0);
        }
        finally { source.KnownLifetime = original.KnownLifetime; }
        if (!send()) throw new InvalidDataException("No disclosed banner.");
        present();
        Live(1);
        if (!send() || Drop(original with { NativeLifetime = original.NativeLifetime + (1L << 32) }) != 0 ||
            Drop(original) != 2)
            throw new InvalidDataException("Failed to withdraw pending and active banner together.");
        Tracked(false);
        present();
        Live(0);
        Console.WriteLine("CX combat withdrawal pending=2 repeated=0 changed=0 live=1 mixed=2 targets=clean");
    }

    // A controlled projection point from the installed model, shared by
    // both isolated draw tests. Live gameplay supplies the lifted anchor.
    private static void Head(PlateObject source, string modelName)
    {
        var model = ModelCache.Acquire(modelName) ?? throw new InvalidDataException("Missing combat model.");
        try
        {
            var point = PlateModelHook.Rest(model, source.Type)
                ?? throw new InvalidDataException($"No combat hook on {modelName}.");
            source.Anchor = source.Position + point;
        }
        finally { ModelCache.Release(model); }
    }

    private sealed record Subject(uint Id, byte[] Line, string Font, float[] Rgb, long[] Witness,
        uint Area, byte Type, float[] Position, string Model);

    private static PlateObject Disclosed(Subject note)
    {
        if (note.Witness.Length != 3 || note.Witness[0] != note.Id || note.Witness[1] <= 0 ||
            note.Witness[2] <= 0 || note.Position.Length != 3 || !note.Position.All(float.IsFinite) ||
            !note.Rgb.SequenceEqual(new float[] { 1, 1, 1 }))
            throw new InvalidDataException("Invalid scoped combat input.");
        var source = new PlateObject
        {
            Area = note.Area, Type = note.Type, Id = note.Id, Visible = true,
            NativeLifetime = note.Witness[1], KnownLifetime = note.Witness[2],
            Position = new(note.Position[0], note.Position[1], note.Position[2])
        };
        Head(source, note.Model);
        return source;
    }

    private static bool CaptureNote(PlateObject source, Subject note)
        => CombatTextService.CaptureStandalone(source, note.Line, Encoding.Latin1.GetBytes(note.Font),
            new Vec3 { X = note.Rgb[0], Y = note.Rgb[1], Z = note.Rgb[2] });

    internal static void Attack(ExtenderLog log, DbId camera, Action present)
    {
        if (Environment.GetEnvironmentVariable("NWNANALOG_ATTACK_WIRE") is not { Length: > 0 }) return;
        string path = Environment.GetEnvironmentVariable("NWNANALOG_PLATE_RECEIPTS")!;
        using var data = JsonDocument.Parse(File.ReadAllBytes(path + ".bands"));
        var notes = data.RootElement.GetProperty("attackReceipts").Deserialize<Subject[]>(JsonSerializerOptions.Web)!;
        if (notes is not [{ Id: uint.MaxValue, Type: 5, Model: "pmh0", Font: "", Area: 2147483649 },
            { Id: 2147483666, Type: 9, Model: "plc_a08", Font: "fnt_floaty_smal", Area: 2147483649 }] ||
            Encoding.Latin1.GetString(notes[0].Line) != "*Critical Hit!*" ||
            !notes[1].Line.AsSpan().SequenceEqual(Convert.FromBase64String("PGP/ZgE+MjQ8L2M+")))
            throw new InvalidDataException("Unexpected received CC5 or placeable damage.");
        var attacker = Disclosed(notes[0]);
        var chest = Disclosed(notes[1]);
        var input = new PlateInput { Camera = camera, Area = attacker.Area };
        input.Objects.Add(attacker.Id, attacker);
        input.Objects.Add(chest.Id, chest);
        var pos = DbCamera.PosOf(camera);
        var rot = DbCamera.RotOf(camera);
        NameplateWindowCheck.Inactive();
        CombatTextStatsCheck.Detached();
        CombatTextService.InstallStandalone(log);
        try
        {
            CombatTextStatsCheck.Begin();
            var window = CX.Ui.UiHost.Windows.Single(w => w.DrawContent?.Method.DeclaringType == typeof(CombatTextService));
            int Draw() => InteractFeedbackCheck.Vertices(window, present);
            NameplateService.InstallStandalone(log, input);
            try
            {
                DbCamera.SetOrientation(camera, System.Numerics.Quaternion.Identity);
                DbCamera.SetPosition(camera, attacker.Anchor!.Value + System.Numerics.Vector3.UnitZ * 10);
                present();
                Live(0);
                var point = chest.Anchor;
                chest.Anchor = null;
                if (CaptureNote(chest, notes[1])) throw new InvalidDataException("Admitted chest without bubble input.");
                chest.Anchor = point;
                if (!CaptureNote(attacker, notes[0]) || !CaptureNote(chest, notes[1]) ||
                    CombatTextService.StandalonePendingCount != 2)
                    throw new InvalidDataException("Missing original attack or following damage.");
                int combined = Draw();
                Live(2);
                int banner = CombatTextStatsCheck.Attack(attacker.Identity, chest.Identity, combined);
                var key = chest.Identity;
                if (CombatTextService.WithdrawStandalone(key.Id, key.NativeLifetime, key.KnownLifetime) != 1 ||
                    !input.Objects.Remove(key.Id) || CaptureNote(chest, notes[1]))
                    throw new InvalidDataException("The removed chest kept its combat receipt.");
                int remaining = Draw();
                Live(1);
                if (remaining != banner || CombatTextService.StandaloneIds() is not [uint.MaxValue])
                    throw new InvalidDataException("Withdrawal of the chest changed the attacker's banner.");
                CombatTextStatsCheck.Attack(attacker.Identity, null, remaining);
                Console.WriteLine($"CX combat attack packets=28/31/36 banner={banner} damage={combined - banner} chest=withdrawn attacker=retained");
            }
            finally { NameplateService.ReleaseStandalone(); }
        }
        finally
        {
            DbCamera.SetPosition(camera, pos);
            DbCamera.SetOrientation(camera, rot);
            CombatTextService.ReleaseStandalone();
        }
        CombatTextStatsCheck.Detached();
        NameplateWindowCheck.Inactive();
    }

    internal static void Damage(ExtenderLog log, DbId camera, Action present)
    {
        if (Environment.GetEnvironmentVariable("NWNANALOG_COMBAT_WIRE") is not { Length: > 0 }) return;
        string path = Environment.GetEnvironmentVariable("NWNANALOG_PLATE_RECEIPTS")!;
        using var data = JsonDocument.Parse(File.ReadAllBytes(path + ".bands"));
        var note = data.RootElement.GetProperty("damageReceipt").Deserialize<Subject>(JsonSerializerOptions.Web)!;
        if (note.Id != uint.MaxValue || note.Area != 2147483685 || note.Type != 5 || note.Model != "pme0" ||
            !note.Line.AsSpan().SequenceEqual(Convert.FromBase64String("PGP/ZgE+MTwvYz4=")) ||
            note.Font != "fnt_floaty_smal" || !CombatTextNative.IsDamageFont(note.Font))
            throw new InvalidDataException("Unexpected current damage receipt.");
        var source = Disclosed(note);
        var key = source.Identity;
        var anchor = source.Anchor!.Value;
        var input = new PlateInput { Camera = camera, Area = source.Area };
        input.Objects.Add(source.Id, source);
        var pos = DbCamera.PosOf(camera);
        var rot = DbCamera.RotOf(camera);
        var offset = System.Numerics.Vector3.UnitZ * 6;
        var window = CX.Ui.UiHost.Windows.Single(w => w.DrawContent?.Method.DeclaringType == typeof(CombatTextService));
        int Draw() => InteractFeedbackCheck.Vertices(window, present);
        long draws = 0;
        int submitted = 0;
        void Quiet(string reason)
        {
            if (Draw() != 0) throw new InvalidDataException($"Unexpected damage vertices with {reason}.");
            Live(1);
            if (CombatTextStatsCheck.Check(key, FloatyKind.Damage, 1, 0, 1, 0, submitted: submitted) != draws)
                throw new InvalidDataException($"Quiet damage counted a draw with {reason}.");
        }

        NameplateWindowCheck.Inactive();
        NameplateService.InstallStandalone(log, input);
        try
        {
            Live(0);
            DbCamera.SetOrientation(camera, System.Numerics.Quaternion.Identity);
            DbCamera.SetPosition(camera, anchor + offset);
            var life = CombatTextKnobs.Life;
            if (life.Enforced || !life.Enforce("6000")) throw new InvalidDataException("No damage duration hold.");
            try
            {
                bool Capture() => CaptureNote(source, note);
                if (!Capture() || CombatTextService.StandalonePendingCount != 1)
                    throw new InvalidDataException("Missing CC3 capture.");
                CombatTextStatsCheck.Check(key, FloatyKind.Damage, 1, 0, 0, 0, pending: 1, submitted: 0);
                int vertices = Draw();
                submitted = vertices;
                draws = CombatTextStatsCheck.Check(key, FloatyKind.Damage, 1, 0, 1, vertices, submitted: submitted);
                Live(1);
                if (vertices <= 0 || CombatTextService.StandalonePendingCount != 0 ||
                    NameplateNative.GameObject(source.Id) != 0 || CombatTextService.StandaloneIds() is not [uint.MaxValue])
                    throw new InvalidDataException("Missing CX damage draw.");
                source.NativeLifetime += 1L << 32;
                if (!WindowPlateInputs.AnchorRaw(source, out _, out _)) throw new InvalidDataException("Lost anchor.");
                Quiet("reused object");
                source.NativeLifetime = key.NativeLifetime;
                source.KnownLifetime += 1L << 32;
                Quiet("renewed disclosure");
                source.KnownLifetime = key.KnownLifetime;
                source.Retired = true;
                Quiet("retired target");
                source.Retired = false;
                source.Visible = false;
                Quiet("hidden target");
                source.Visible = true;
                source.Anchor = null;
                Quiet("no anchor");
                source.Anchor = anchor;
                DbCamera.SetPosition(camera, anchor - offset);
                if (!WindowPlateInputs.AnchorRaw(source, out _, out _)) throw new InvalidDataException("No mirrored point.");
                Quiet("target behind camera");
                DbCamera.SetPosition(camera, anchor + offset);
                int recovered = Draw();
                submitted += recovered;
                if (recovered <= 0 || CombatTextService.WithdrawStandalone(key.Id, key.NativeLifetime, key.KnownLifetime) != 1 ||
                    Draw() != 0 || CombatTextService.StandaloneIds().Length != 0)
                    throw new InvalidDataException("Damage text did not recover or retire.");
                Live(0);
                CombatTextStatsCheck.Check(key, FloatyKind.Damage, 1, 1, 0, 0, submitted: submitted);
                // Repeat this one input twice as a stack control. Both rows
                // reach a single DrawBatch, each with its own recorded end.
                if (!Capture() || !Capture()) throw new InvalidDataException("Missing duplicate control inputs.");
                int combined = Draw();
                submitted += combined;
                if (combined != vertices * 2 ||
                    CombatTextStatsCheck.Check(key, FloatyKind.Damage, 3, 1, 2, combined, submitted: submitted) != draws + 2 ||
                    CombatTextService.WithdrawStandalone(key.Id, key.NativeLifetime, key.KnownLifetime) != 2)
                    throw new InvalidDataException("Missing second combat slot or incorrect batch count.");
                CombatTextStatsCheck.Check(key, FloatyKind.Damage, 3, 3, 0, 0, submitted: submitted);
                Console.WriteLine($"CX combat stats pending=1 hidden=quiet single={vertices} stacked={combined} rows=2 withdrawn=3");
                Console.WriteLine($"CX combat damage packet=191 vertices={vertices} stale=2 retired=quiet hidden=quiet missing=quiet behind=quiet restored=1 withdrawn=1");
            }
            finally { life.Release(); }
        }
        finally
        {
            DbCamera.SetPosition(camera, pos);
            DbCamera.SetOrientation(camera, rot);
            NameplateService.ReleaseStandalone();
        }
        NameplateWindowCheck.Inactive();
    }

    internal static void Run(ExtenderLog log, DbId camera, Action present)
    {
        if (Environment.GetEnvironmentVariable("NWNANALOG_COMBAT_REPORTS") is not { Length: > 0 } folder) return;
        var notes = ReadNotes();
        var message = notes[1];
        var source = ReadActor(folder, message, out string modelName);
        OriginalKeys(source);
        CheckTarget(source.Identity);
        Capacity(source.Identity);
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
            Head(source, modelName);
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
            Queued(source, Send, present);
            CombatTextStatsCheck.Check(source.Identity, FloatyKind.Banner, 5, 5, 0, 0);
            var combat = CX.Ui.UiHost.Windows.Single(w => w.DrawContent?.Method.DeclaringType == typeof(CombatTextService));
            var pos = DbCamera.PosOf(camera);
            var rot = DbCamera.RotOf(camera);
            if (!CombatTextKnobs.BannerLife.Enforce("200")) throw new InvalidDataException("No duration hold.");
            try
            {
                DbCamera.SetOrientation(camera, System.Numerics.Quaternion.Identity);
                var anchor = source.Anchor ?? throw new InvalidDataException("Banner lost its source anchor.");
                DbCamera.SetPosition(camera, anchor + System.Numerics.Vector3.UnitZ * 6);
                if (!Send()) throw new InvalidDataException("Rust declined the disclosed scripted banner.");
                Live(0);
                int vertices = InteractFeedbackCheck.Vertices(combat, present);
                Live(1);
                if (!WindowPlateInputs.AnchorRaw(source, out _, out _) || NameplateNative.GameObject(source.Id) != 0 ||
                    vertices <= 0 || CombatTextService.StandaloneIds() is not [uint.MaxValue])
                    throw new InvalidDataException("Review the original combat projection with a live target.");
                CombatTextStatsCheck.Check(source.Identity, FloatyKind.Banner, 6, 5, 1, vertices);
                Console.WriteLine($"CX combat projection banner=94 active=1 anchor=ready gameObject=absent vertices={vertices}");
                Thread.Sleep(220);
                present();
                Live(0);
            }
            finally
            {
                DbCamera.SetPosition(camera, pos);
                DbCamera.SetOrientation(camera, rot);
                CombatTextKnobs.BannerLife.Release();
            }
            if (CombatTextService.StandaloneIds().Length != 0)
                throw new InvalidDataException("Expired combat target retained.");

            CombatTextStatsCheck.Check(source.Identity, FloatyKind.Banner, 6, 5, 0, 0, expired: 1);
            Console.WriteLine("CX combat stats banner=6 withdrawn=5 expired=1 duplicates=refused");
            // Release the area with one live banner and one undrained note.
            if (!Send()) throw new InvalidDataException("Expected a live banner at release.");
            present();
            Live(1);
            if (!Send() || CombatTextService.StandalonePendingCount != 1)
                throw new InvalidDataException("Expected a pending banner at release.");
        }
        finally { NameplateService.ReleaseStandalone(); }
        NameplateWindowCheck.Inactive();
        Declined();
        Live(1);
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
