using System.Numerics;
using System.Text.Json;
using CX.Alloy.Mdl;
using CX.Alloy.Db;
using NWNAnalog.AlloyHost;
using CX.Framework;
using CX.Services.Nameplate;
using CX.Ui;

namespace NWNAnalog.Upgrade;

internal static class NameplateWindowCheck
{
    private static int Advertised() =>
        Capabilities.Collect(Product.Version).Count(e => e.Name == "cx_cap_nameplate");

    internal static void Inactive()
    {
        NameplateStatsCheck.Detached();
        NameplateBandCheck.Empty();
        if (NameplateService.PlateArt != null) throw new InvalidDataException("Active nameplate artwork after teardown.");
        if (NameplateService.StandaloneActive || NameplateService.StandaloneInput != null ||
            NameplateKnobs.G.Status != null || NameplateService.Suppressing || Advertised() != 0 ||
            RustHost.NameplateArmed() || RustHost.NameplateChatHooked())
            throw new InvalidDataException("Nameplate area or original hooks still active.");
    }

    private static PlateObject DisclosedActor(PlateInput input, out string modelName)
    {
        using var doc = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS")!));
        var wizard = doc.RootElement.EnumerateArray().Single(p => p.TryGetProperty("cameraActor", out _));
        var row = wizard.GetProperty("cameraActor");
        modelName = row.GetProperty("model").GetString()!;
        var position = row.GetProperty("position");
        using var data = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS")! + ".plate"));
        var fields = data.RootElement[0];
        var actor = new PlateObject
        {
            Id = row.GetProperty("id").GetUInt32(), Type = row.GetProperty("kind").GetByte(),
            NativeLifetime = row.GetProperty("nativeLifetime").GetInt64(),
            KnownLifetime = row.GetProperty("clientKnownLifetime").GetInt64(),
            Plated = true, Area = wizard.GetProperty("targetMember").GetProperty("queue").GetProperty("withdrawn").GetProperty("playerAreaId").GetUInt32(),
            Position = new(position.GetProperty("x").GetSingle(), position.GetProperty("y").GetSingle(), position.GetProperty("z").GetSingle()),
            First = ChatConnection.ByteText(fields.GetProperty("first").GetString()!),
            Last = ChatConnection.ByteText(fields.GetProperty("last").GetString()!),
            OverrideName = ChatConnection.ByteText(fields.GetProperty("overrideName").GetString()!),
            Name = ChatConnection.ByteText(wizard.GetProperty("name").GetString()!)
        };
        if (actor.Id != wizard.GetProperty("facts").GetProperty("playerOid").GetUInt32() ||
            actor.Type != NameplateNative.TypeCreature || actor.Name.Length == 0 ||
            actor.NativeLifetime <= 0 || actor.KnownLifetime <= 0 || actor.Area == 0 ||
            actor.First.Length + actor.Last.Length == 0 || RustHost.NameplateCreatureName(actor) != actor.Name)
            throw new InvalidDataException("Missing installed nameplate actor.");
        input.Area = actor.Area;
        input.Objects.Add(actor.Id, actor);
        return actor;
    }

    private static void CheckOriginal(PlateInput input, PlateObject actor)
    {
        if (actor.Identity.Resolve(input) != actor || NameplateService.StandaloneInput != input)
            throw new InvalidDataException("Nameplate actor or session missing.");
        var table = new PlateTable();
        var pointer = NameplateNative.GameObject(actor.Id);
        table.Note(pointer, actor.Type);
        table.Refresh(Environment.TickCount64, 0, NameplateKnobs.Anim.V, NameplateKnobs.MaxDist.V,
            NameplateKnobs.FadeDist.V, NameplateKnobs.Queue.V, TextRig.ViewportW, TextRig.ViewportH);
        if (NameplateNative.Ready || pointer != 0 || table.Entries.Any(e => e.Used) || table.VisibleCount != 0)
            throw new InvalidDataException("Recheck original nameplate object access.");
        Console.WriteLine($"CX nameplate original id={actor.Id} lifetime={actor.NativeLifetime}/{actor.KnownLifetime} ready=0 object=absent used=0 visible=0");
    }

    internal static void CheckDisclosure(PlateInput input, PlateObject actor, string modelName, Window window, Action present)
    {
        string expected = actor.Name;
        void Empty()
        {
            if (NameplateService.StandaloneIds().Length != 0 || NameplateService.ObservedPlate(actor.Id) != null ||
                NameplateService.StandaloneSpeakers().Length != 0)
                throw new InvalidDataException("Undisclosed nameplate survived.");
        }
        void ExpectIds()
        {
            if (!NameplateService.StandaloneIds().SequenceEqual(new[] { actor.Id }))
                throw new InvalidDataException("CX lost the current nameplate ID.");
        }
        PlateTable.Entry Entry()
        {
            ExpectIds();
            var row = NameplateService.ObservedPlate(actor.Id);
            if (row is not { Alive: true, Plated: true, LineCount: 0 } || row.Identity != actor.Identity ||
                row.Type != actor.Type || row.Plain != expected || NameplateService.StandaloneSpeakers().Length != 0)
                throw new InvalidDataException($"Missing CX nameplate for {actor.Id}, used={row != null}, alive={row?.Alive}, name={row?.Plain}, world={GameGate.InWorld}.");
            return row;
        }

        var oldEye = DbCamera.PosOf(input.Camera);
        var oldRot = DbCamera.RotOf(input.Camera);
        var key = actor.Identity;
        actor.Name = ""; // The production creature has the stats fields alone.
        actor.Visible = true;
        try
        {
            Empty();
            NameplateService.NoteStandalone(actor.Id);
            ExpectIds();
            if (NameplateService.ObservedPlate(actor.Id) != null)
                throw new InvalidDataException("CX bypassed the pending ring.");
            if (InteractFeedbackCheck.Vertices(window, present) != 0)
                throw new InvalidDataException("Missing anchor submitted a plate.");
            var first = Entry();
            NameplateStatsCheck.Quiet(1);
            // Exercise the physical projection with the installed model's own
            // authored world point. Gameplay popup lift needs the live client.
            var model = ModelCache.Acquire(modelName) ?? throw new InvalidDataException("Missing Wizard model.");
            try
            {
                int head = model.Find("HeadConjure");
                if (head < 0) throw new InvalidDataException($"Missing {modelName} head hook.");
                actor.Anchor = actor.Position + DbAnim.ModelRestPosition(model, head);
            }
            finally { ModelCache.Release(model); }
            DbCamera.SetOrientation(input.Camera, Quaternion.Identity);
            DbCamera.SetPosition(input.Camera, actor.Anchor.Value + Vector3.UnitZ * 6);
            input.Objects.Clear();
            input.Objects.Add(actor.Id, actor);
            int verts = InteractFeedbackCheck.Vertices(window, present);
            var shown = Entry();
            // Rust fade_step returns zero within one TickCount64 tick. Only
            // observe a subsequent frame when CX reports a zero-alpha arrival.
            if (verts == 0 && shown.Alpha == 0 && shown.HasWorld && shown.DistanceFade > 0)
            {
                long tick = Environment.TickCount64;
                if (!SpinWait.SpinUntil(() => Environment.TickCount64 > tick, 1000))
                    throw new InvalidDataException("No new tick for the nameplate fade.");
                Console.WriteLine("CX nameplate arrival alpha=0 vertices=0 awaiting native fade");
                verts = InteractFeedbackCheck.Vertices(window, present);
                shown = Entry();
            }
            if (!ReferenceEquals(first, shown) || !shown.HasWorld || shown.World != actor.Position ||
                !(shown.Distance > 0 && shown.Alpha > 0) || verts <= 0 || !NameplateKnobs.G.Status!().Contains("tracked=1 ") ||
                Math.Abs(shown.AnchorX - TextRig.ViewportW * .5f) > .5f || Math.Abs(shown.AnchorY - TextRig.ViewportH * .5f) > .5f)
                throw new InvalidDataException($"Missing CX projection {shown.AnchorX},{shown.AnchorY}, world={shown.HasWorld}, alpha={shown.Alpha}, fade={shown.DistanceFade}, verts={verts}, {NameplateKnobs.G.Status!()}.");
            if (actor.Damage < 0) NameplateProbeCheck.Run(input, shown, present);
            else CombatTextReceiptCheck.Original(actor, present);
            NameplateBandCheck.CheckDraw(actor, shown, window, present, verts);
            long draws = NameplateStatsCheck.Drawn(shown, actor.Portrait.Length == 0 ? 0 : 1);
            actor.Visible = false;
            if (InteractFeedbackCheck.Vertices(window, present) != 0 || Entry() != first)
                throw new InvalidDataException("Hidden object drew or lost its live feedback.");
            NameplatePortraitCheck.Empty(NameplatePortraitCheck.Art);
            if (NameplateStatsCheck.Quiet(1) != draws) throw new InvalidDataException("Hidden name counted a draw.");
            actor.Visible = true;
            DbCamera.SetPosition(input.Camera, actor.Position - Vector3.UnitZ * 6);
            if (InteractFeedbackCheck.Vertices(window, present) != 0 || Entry() != first)
                throw new InvalidDataException("Behind-camera object drew or lost its live feedback.");
            if (NameplateStatsCheck.Quiet(1) != draws) throw new InvalidDataException("Behind-camera name counted a draw.");
            input.Objects.Clear();
            present();
            NameplateStatsCheck.Quiet(0);
            Empty();
            if (first.Used || first.Identity != null) throw new InvalidDataException("Released slot kept its old identity.");

            input.Objects.Add(actor.Id, actor);
            NameplateService.NoteStandalone(actor.Id);
            NameplateService.WithdrawStandalone(actor.Id, key.NativeLifetime, key.KnownLifetime);
            Empty();
            present();
            Empty();
            // Negative controls. A late note must fail on either changed token.
            foreach (bool native in new[] { true, false })
            {
                NameplateService.NoteStandalone(actor.Id);
                if (native) actor.NativeLifetime++; else actor.KnownLifetime++;
                present();
                Empty();
                actor.NativeLifetime = key.NativeLifetime;
                actor.KnownLifetime = key.KnownLifetime;
            }
            NameplateService.NoteStandalone(actor.Id);
            present();
            var current = Entry();
            NameplateService.WithdrawStandalone(actor.Id, key.NativeLifetime, key.KnownLifetime + 1);
            if (Entry() != current) throw new InvalidDataException("Stale withdrawal evicted current feedback.");
            NameplateService.WithdrawStandalone(actor.Id, key.NativeLifetime, key.KnownLifetime);
            Empty();
            Console.WriteLine($"CX nameplate actor={actor.Id} pending=drained model={modelName} vertices={verts} hidden=quiet behind=quiet withdrawn=2 stale=3");
        }
        finally
        {
            DbCamera.SetPosition(input.Camera, oldEye);
            DbCamera.SetOrientation(input.Camera, oldRot);
        }
    }

    private static void CheckWithdrawal(PlateInput input, PlateObject actor, Action present)
    {
        using var doc = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS")!));
        var row = doc.RootElement.EnumerateArray().Single(p => p.TryGetProperty("targetMember", out _)).GetProperty("targetMember");
        var pos = row.GetProperty("position");
        var withdrawn = row.GetProperty("queue").GetProperty("withdrawn");
        var member = new PlateObject
        {
            Id = row.GetProperty("id").GetUInt32(), Type = row.GetProperty("kind").GetByte(),
            NativeLifetime = row.GetProperty("nativeLifetime").GetInt64(),
            KnownLifetime = row.GetProperty("clientKnownLifetime").GetInt64(),
            Area = input.Area, Plated = true, Visible = true,
            Position = new(pos.GetProperty("x").GetSingle(), pos.GetProperty("y").GetSingle(), pos.GetProperty("z").GetSingle()),
            Attitude = row.GetProperty("replicated").GetProperty("reaction").GetByte()
        };
        if (withdrawn.GetProperty("id").GetUInt32() != member.Id || member.Attitude == 0 ||
            withdrawn.GetProperty("clientKnownLifetime").ValueKind != JsonValueKind.Null ||
            withdrawn.GetProperty("playerAreaId").GetUInt32() != input.Area)
            throw new InvalidDataException("Missing same-area associate withdrawal.");

        input.Objects.Add(member.Id, member);
        NameplateService.NoteStandalone(member.Id);
        present();
        var entry = NameplateService.ObservedPlate(member.Id);
        if (entry?.Reaction != member.Attitude || entry.Identity != member.Identity)
            throw new InvalidDataException("Missing associate plate reaction.");
        member.Attitude = row.GetProperty("retiredReaction").GetByte();
        // Fill the original ring across its wrap point. The Wizard's pending
        // event in the middle must survive the associate's exact withdrawal.
        for (int i = 0; i < 127; ++i)
            NameplateService.NoteStandalone(i == 63 ? actor.Id : member.Id);
        NameplateService.WithdrawStandalone(member.Id, member.NativeLifetime, member.KnownLifetime);
        input.Objects.Remove(member.Id);
        if (entry.Used || !NameplateService.StandaloneIds().SequenceEqual(new[] { actor.Id }))
            throw new InvalidDataException("Withdrawal lost another object's pending note.");
        NameplateService.NoteStandalone(actor.Id);
        present();
        if (NameplateService.ObservedPlate(actor.Id)?.Identity != actor.Identity ||
            NameplateService.ObservedPlate(member.Id) != null || !NameplateKnobs.G.Status!().Contains("overflow=0 "))
            throw new InvalidDataException($"CX ring retained withdrawn feedback. {NameplateKnobs.G.Status!()}");
        NameplateService.WithdrawStandalone(actor.Id, actor.NativeLifetime, actor.KnownLifetime);
        Console.WriteLine($"CX nameplate member={member.Id} reaction=matched withdrawal=exact pending=wrapped survivor={actor.Id} overflow=0");
    }

    internal static void Run(ExtenderLog log, DbId camera, DbId scene, Action present,
        ChatConnection chat, ChatCompletionCheck.CheckKey check)
    {
        Inactive();
        if (!GameGate.InModule || !TextRig.Ready || NameplateKnobs.Enabled.Enforced || !NameplateKnobs.Enabled.V ||
            !SceneDb.Cameras.Valid(camera) || SceneDb.CamScene[camera.Index] != scene)
            throw new InvalidDataException("Missing installed nameplate area.");
        var before = UiHost.Windows.ToArray();
        var input = new PlateInput { Camera = camera };
        var actor = DisclosedActor(input, out string modelName);
        var actorName = actor.Name;
        try
        {
            NameplateService.InstallStandalone(log, new PlateInput { Area = scene.Value });
            throw new InvalidDataException("Nameplate admission without camera.");
        }
        catch (InvalidOperationException e) when (e.Message == "Missing nameplate area, camera or UI.") { }
        Inactive();

        int generation = RustHost.BandWordsGeneration();
        BandSources? bands = null;
        NameplateService.InstallStandalone(log, input);
        try
        {
            try
            {
                NameplateService.InstallStandalone(log, input);
                throw new InvalidDataException("Duplicate nameplate admission.");
            }
            catch (InvalidOperationException e) when (e.Message == "An area already owns nameplates.") { }
            NameplateStatsCheck.Begin();
            var window = UiHost.Windows.Except(before).Single();
            if (window.Focusable || window.Layer != UiLayer.UnderGui || window.HitTestOverride != null ||
                window.DrawContent == null || window.OnMouseButton == null ||
                !ReferenceEquals(NameplateService.StandaloneInput, input) || NameplateKnobs.G.Status == null ||
                !NameplateService.Suppressing || Advertised() != 1)
                throw new InvalidDataException("CX nameplate window or initial master edge missing.");
            present();
            if (RustHost.BandWordsGeneration() != generation + 1)
                throw new InvalidDataException("CX missed the module edge in the nameplate draw.");
            NameplateBandCheck.CheckOriginal(input, present);
            bands = input.Bands;
            CheckOriginal(input, actor);
            CheckDisclosure(input, actor, modelName, window, present);
            NameplateTellCheck.Run(input, actor, actorName, window, present, chat, check);
            CheckWithdrawal(input, actor, present);
            if (!NameplateKnobs.Enabled.Enforce("0"))
                throw new InvalidDataException("Nameplate disable policy refused.");
            try
            {
                NameplateService.NoteStandalone(actor.Id);
                if (NameplateService.StandaloneIds().Length != 0)
                    throw new InvalidDataException("Disabled nameplates admitted feedback before the next frame.");
                present();
                NameplateStatsCheck.Quiet(0);
                if (NameplateService.Suppressing || Advertised() != 0 || !NameplateService.StandaloneActive)
                    throw new InvalidDataException("Nameplate window lost the disabled master edge.");
            }
            finally { NameplateKnobs.Enabled.Release(); }
            present();
            if (!NameplateService.Suppressing || Advertised() != 1 || !UiHost.Windows.Contains(window) ||
                RustHost.NameplateArmed() || RustHost.NameplateChatHooked())
                throw new InvalidDataException("CX did not restore the area nameplate source.");
            NameplateProbeCheck.Transition(true);
        }
        finally { NameplateService.ReleaseStandalone(); }
        NameplateService.ReleaseStandalone();
        if (bands is { IsClosed: false } || input.Bands != null)
            throw new InvalidDataException("CX retained damage sources after area release.");
        Inactive();
        if (!UiHost.Windows.SequenceEqual(before))
            throw new InvalidDataException("Nameplate window retained after area release.");
        NameplateProbeCheck.Transition(false);
        NameplateBandCheck.CheckActor(log, camera, modelName, actorName, present);
        NameplateSpeechCheck.Run(log, camera, present);
        CombatTextReceiptCheck.Run(log, camera, present);
        NameplateStatsCheck.Detached();
        Console.WriteLine("CX plate stats current=matched hidden=empty behind=empty withdrawn=empty hit=accepted clicks=7 release=clean");
        Console.WriteLine("CX nameplate area window=UnderGui camera=required duplicate=refused master=on-off-on capability=1-0-1 hooks=off release=clean");
    }
}
