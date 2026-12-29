using System.Text.Json;
using CX.Framework;
using CX.Alloy.Db;
using CX.Alloy;
using CX.Services.Camera;
using CX.Services.Nameplate;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class TargetFrameCheck
{
    internal static void Original(ExtenderLog log, HookService hooks)
    {
        var before = UiHost.Windows.ToArray();
        var frames = FrameRegistry.Global;
        var registered = frames.Names(FramePhase.PostPresent).ToArray();
        if (registered.Count(n => n == "TabTarget") != 1 ||
            Array.IndexOf(registered, "TabTarget") <= Array.IndexOf(registered, "AimAssist") ||
            RustHost.cxrs_tab_target_window_register(frames.RustHandle) != 0)
            throw new InvalidDataException("Wrong or duplicate native TabTarget registration.");
        bool mouse = RustHost.MouseLookInit(hooks);
        new TabTargetService().Initialize(log, hooks);
        var tab = RustHost.TabTargetStats();
        var look = RustHost.MouseLookReport();
        if (mouse || look.AssistReady != 0 || tab.Ready != 0 || tab.Lock != 0 ||
            !UiHost.Windows.SequenceEqual(before) || !frames.Names(FramePhase.PostPresent).SequenceEqual(registered))
            throw new InvalidDataException("Recheck CX target startup without the original game.");
        Console.WriteLine("CX target stock mouse=refused assist=off tab=refused lock=0 callbacks=0");
        Console.WriteLine("CX target postPresent=1 afterAim=true duplicate=refused");
    }

    internal static unsafe KeyNames.WindowKeys CheckArea(DbId camera, DbId scene, ExtenderLog log, Action present)
    {
        if (!GameGate.InGame || sizeof(TabTargetService.WindowObject) != 72 ||
            sizeof(TabTargetService.WindowArea) != 152 || sizeof(TabTargetService.WindowKey) != 36)
            throw new InvalidDataException("Invalid CX targeting input layout or session.");
        using var doc = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS")!));
        var source = doc.RootElement.EnumerateArray().Single(p => p.TryGetProperty("chatAreas", out _)).GetProperty("chatAreas");
        var app = CameraService.App();
        int visible = 0, hidden = 0;
        foreach (var visit in source.EnumerateArray())
        {
            uint player = visit.GetProperty("self").GetUInt32();
            TabTargetService.WindowArea area = default;
            TargetAreaInput.SetView(ref area, camera, scene, player);
            // A world camera has no private viewport. Projector.from_camera
            // uses the active window in this case, so preserve both zeros.
            if (player == 0 || area.Player != player || area.Area != scene.Value ||
                area.Eye != DbCamera.PosOf(camera) || area.Rot != DbCamera.RotOf(camera) ||
                area.Fov != DbCamera.ViewAngleOf(camera) || !(area.Fov > 0) || area.Near != SceneDb.CamNear[camera.Index] ||
                area.Width != 0 || area.Height != 0 || area.WindowWidth <= 0 || area.WindowHeight <= 0 ||
                area.WindowWidth != PresentTarget.Width || area.WindowHeight != PresentTarget.Height)
                throw new InvalidDataException("CX target area lost its active camera or controlled actor.");
            var aim = MouseAimInput.Read(camera, scene, player, null, 0);
            if (sizeof(MouseLookService.WindowObject) != 28 || sizeof(MouseLookService.WindowAim) != 72 ||
                aim.Eye != area.Eye || aim.Rot != area.Rot || aim.Width != area.Width || aim.Height != area.Height ||
                aim.WindowWidth != area.WindowWidth || aim.WindowHeight != area.WindowHeight ||
                aim.Near != area.Near || aim.Fov != area.Fov || aim.Player != player || aim.Count != 0 || aim.Objects != null)
                throw new InvalidDataException("Mouse and target camera owners disagree.");
            foreach (var row in visit.GetProperty("rows").EnumerateArray())
            {
                uint id = row.GetProperty("id").GetUInt32();
                if (!TabTargetService.ResolveTarget(app, id, out _).IsNull)
                    throw new InvalidDataException("A standalone actor unexpectedly resolved through a game pointer.");
                if (row.GetProperty("visible").GetBoolean()) ++visible;
                else ++hidden;
            }
        }
        if (app != 0 || visible == 0 || hidden == 0 || TabTargetService.Lock != 0 || RustHost.TabTargetStats().Ready != 0)
            throw new InvalidDataException("Missing target acquisition controls.");
        try
        {
            TabTargetService.WindowArea stale = default;
            TargetAreaInput.SetView(ref stale, camera, default, source[0].GetProperty("self").GetUInt32());
            throw new InvalidDataException("A detached area borrowed the active target camera.");
        }
        catch (InvalidOperationException e) when (e.Message == "Missing or stale CX target camera.") { }
        try
        {
            MouseAimInput.Read(camera, default, source[0].GetProperty("self").GetUInt32(), null, 0);
            throw new InvalidDataException("A detached area borrowed the CX aim camera.");
        }
        catch (InvalidOperationException e) when (e.Message == "Missing or stale CX target camera.") { }
        using var notes = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_NOTE_INPUTS")!));
        var data = notes.RootElement;
        var keys = data.GetProperty("settings_keys").Deserialize<uint[]>()!;
        var codes = data.GetProperty("settings_codes").Deserialize<Dictionary<string, int>>()!;
        var names = data.GetProperty("settings_names").Deserialize<Dictionary<int, string>>()!;
        var window = new KeyNames.WindowKeys(keys[15], keys[16], keys[17], keys[18],
            name => codes.GetValueOrDefault(name), key => names.GetValueOrDefault(key, ""));
        CheckKeys(window);
        MouseServiceCheck.Run(log, window, present);
        string[] bindings = [TabTarget.CycleKey.Default, TabTarget.ClearKey.Default, TabTarget.LockKey.Default];
        if (bindings.Any(name => window.Code(name) <= 0 || window.Code(name) == KeyNames.Code(name)))
            throw new InvalidDataException("Recheck the window and original CX target key codes.");
        Console.WriteLine($"CX target inputs camera=matched stale=refused keys=3 original=unavailable visible={visible} hidden={hidden}");
        return window;
    }

    private static void CheckKeys(KeyNames.WindowKeys window)
    {
        Knob<string>[] settings = [TabTarget.CycleKey, TabTarget.AllyKey, TabTarget.AttackKey, TabTarget.ClearKey, TabTarget.LockKey];
        if (!KnobFile.Holding || settings.Any(k => k.Enforced || k.V != k.Default))
            throw new InvalidOperationException("Target settings require a private, unmodified profile.");
        int writes = KnobFile.Writes;
        var reads = new List<string>();
        var owner = window with { Key = name =>
        {
            reads.Add(name);
            int code = window.Key(name);
            if (code <= 0 || window.Name(code) != name) throw new InvalidDataException($"Unresolved target key {name}.");
            return code;
        }};
        var next = owner with { };
        void CheckReads()
        {
            if (!reads.SequenceEqual(settings.Select(k => k.V).Where(name => name.Length > 0)))
                throw new InvalidDataException($"Unexpected CX key readers: {string.Join(",", reads)}.");
            reads.Clear();
        }
        try
        {
            TabTargetService.BindWindowKeys(owner with { Key = _ => throw new InvalidDataException("Reader withdrawn.") });
            throw new InvalidDataException("CX accepted a failed target key reader.");
        }
        catch (InvalidDataException e) when (e.Message == "Reader withdrawn.") { }

        TabTargetService.BindWindowKeys(owner);
        try
        {
            CheckReads();
            try
            {
                TabTargetService.BindWindowKeys(next);
                throw new InvalidDataException("CX replaced a live target key reader.");
            }
            catch (InvalidOperationException e) when (e.Message == "CX target keys already bound.") { }
            for (int i = 0; i < settings.Length; ++i)
            {
                if (!settings[i].Enforce($"F{i + 5}")) throw new InvalidDataException("Target key policy failed.");
                CheckReads();
            }
        }
        finally
        {
            TabTargetService.ReleaseWindowKeys(owner);
            foreach (var setting in settings) setting.Release();
        }
        if (reads.Count != 0 || settings.Any(k => k.Enforced || k.V != k.Default) || KnobFile.Writes != writes)
            throw new InvalidDataException("A retired key reader ran or its policy persisted.");

        TabTargetService.BindWindowKeys(next);
        try
        {
            CheckReads();
            try
            {
                TabTargetService.ReleaseWindowKeys(owner);
                throw new InvalidDataException("A stale window cleared CX target keys.");
            }
            catch (InvalidOperationException e) when (e.Message == "Stale CX target keys.") { }
            TabTargetService.KeysChanged();
            CheckReads();
        }
        finally { TabTargetService.ReleaseWindowKeys(next); }
        Console.WriteLine("CX target keys policy=5 duplicate=refused rollback=clean stale=refused retired=0 writes=0");
    }

    private static void CheckNames()
    {
        using var doc = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS")!));
        var player = doc.RootElement.EnumerateArray().Single(p => p.TryGetProperty("targetNames", out _));
        var inventory = player.GetProperty("trade").GetProperty("inventory");
        using var received = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS")! + ".target"));
        var fields = received.RootElement[0];
        var creature = new PlateObject
        {
            Type = NameplateNative.TypeCreature, Id = inventory.GetProperty("player").GetUInt32(),
            First = ChatConnection.ByteText(fields.GetProperty("first").GetString()!),
            Last = ChatConnection.ByteText(fields.GetProperty("last").GetString()!),
            OverrideName = ChatConnection.ByteText(fields.GetProperty("overrideName").GetString()!)
        };
        var prop = new PlateObject
        {
            Type = NameplateNative.TypePlaceable, Id = inventory.GetProperty("container").GetUInt32(),
            Name = ChatConnection.ByteText(inventory.GetProperty("loot").GetProperty("title").GetString()!)
        };
        if (creature.First.Length + creature.Last.Length == 0 || prop.Name.Length == 0)
            throw new InvalidDataException("Missing installed names.");
        var actor = NameplateNative.GameObject(creature.Id);
        var placeable = NameplateNative.GameObject(prop.Id);
        if (actor != 0 || placeable != 0 ||
            NameplateNative.CreatureName(actor, creature.Type).Length != 0 ||
            NameplateNative.PlaceableName(placeable).Length != 0)
            throw new InvalidDataException("Unexpected original game name source.");
        var area = new PlateInput { Area = inventory.GetProperty("areaId").GetUInt32() };
        creature.Area = area.Area;
        creature.NativeLifetime = 1;
        creature.KnownLifetime = 1;
        area.Objects.Add(creature.Id, creature);
        var app = CameraService.App();
        if (app != IntPtr.Zero || !TabTargetService.ResolveTarget(app, creature.Id, out _).IsNull)
            throw new InvalidDataException("The installed actor unexpectedly has an original camera target.");
        var ready = creature.Identity;
        PlateObject? Borrow() => TargetDisclosure.Borrow(area, creature.Id, 1, 1, ready);
        if (TargetDisclosure.Borrow(area, creature.Id, 1, 1, null) != null)
            throw new InvalidDataException("Missing frame metadata was accepted.");
        foreach (var (native, known) in new[] { (0, 1), (1, 0) })
        {
            creature.NativeLifetime = native;
            creature.KnownLifetime = known;
            if (TargetDisclosure.Borrow(area, creature.Id, native, known, creature.Identity) != null)
                throw new InvalidDataException("A zero object lifetime reached the target frame.");
        }
        creature.NativeLifetime = creature.KnownLifetime = 1;
        if (Borrow() != creature) throw new InvalidDataException("The current actor was unavailable.");
        var replacement = new PlateObject { Type = creature.Type, Id = creature.Id, Area = area.Area,
            NativeLifetime = 2, KnownLifetime = 1 };
        area.Objects[creature.Id] = replacement;
        if (Borrow() != null) throw new InvalidDataException("An old lock saw a replacement actor.");
        if (TargetDisclosure.Borrow(area, creature.Id, 2, 1, ready) != null)
            throw new InvalidDataException("Previous target metadata authorized a replacement actor.");
        replacement.NativeLifetime = 1;
        replacement.KnownLifetime = 2;
        if (Borrow() != null) throw new InvalidDataException("An old lock saw a new disclosure.");
        if (TargetDisclosure.Borrow(area, creature.Id, 1, 2, ready) != null)
            throw new InvalidDataException("Previous target metadata authorized a new disclosure.");
        replacement.KnownLifetime = 1;
        replacement.Area++;
        if (Borrow() != null) throw new InvalidDataException("An old lock crossed areas.");
        replacement.Area = area.Area;
        replacement.Retired = true;
        if (Borrow() != null) throw new InvalidDataException("An old lock saw a retired actor.");
        area.Objects.Clear();
        if (Borrow() != null) throw new InvalidDataException("An old lock saw a withdrawn actor.");
        Console.WriteLine("CX target source current=matched stale=5 metadata=3 zero=2 original=absent");
        string expected = ChatConnection.ByteText(player.GetProperty("name").GetString()!);
        if (RustHost.NameplateCreatureName(creature) != expected || RustHost.NameplatePlaceableName(prop) != prop.Name)
            throw new InvalidDataException("CX lost an installed name.");
        creature.OverrideName = ChatConnection.ByteText(received.RootElement[1].GetProperty("overrideName").GetString()!);
        if (creature.OverrideName.Length == 0 || RustHost.NameplateCreatureName(creature) != expected)
            throw new InvalidDataException("The override suppressed the original stats.");
        creature.OverrideName = "\u0085" + prop.Name + "\u00a0";
        if (RustHost.NameplateCreatureName(creature) != prop.Name)
            throw new InvalidDataException("CX lost the nonempty override.");
        creature.OverrideName = new string('a', 257);
        if (RustHost.NameplateCreatureName(creature) != expected)
            throw new InvalidDataException("Out-of-range override reached the display name.");
        Console.WriteLine("CX target names original=unavailable creature=matched placeable=matched override=bounded");
    }

    // A real target may become undisclosed before the next PostPresent clears
    // the lock. The UI must release its hit immediately in that interval.
    internal sealed class LockFrame : IDisposable
    {
        private readonly PlateInput _plates;
        private readonly PlateObject _subject;
        private readonly Func<TargetMouseInput?> _highlight;
        private readonly Window _window;
        private readonly Window[] _before;
        private float _x, _y;

        internal LockFrame(ExtenderLog log, uint area, TabTargetService.WindowObject row,
            Func<TargetMouseInput?> highlight)
        {
            _before = UiHost.Windows.ToArray();
            _plates = new PlateInput { Area = area };
            _subject = new PlateObject
            {
                Id = row.Id, Type = checked((byte)row.Kind), Area = area, Position = row.Pos,
                Visible = row.Visible != 0, NativeLifetime = row.NativeLifetime, KnownLifetime = row.KnownLifetime
            };
            if (row.Kind == TabTargetCore.TypeCreature)
            {
                var path = Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS")! + ".guard";
                using var doc = JsonDocument.Parse(File.ReadAllBytes(path));
                var fields = doc.RootElement;
                if (fields.GetProperty("area").GetUInt32() != area || fields.GetProperty("id").GetUInt32() != row.Id ||
                    fields.GetProperty("native").GetInt64() != row.NativeLifetime ||
                    fields.GetProperty("known").GetInt64() != row.KnownLifetime)
                    throw new InvalidDataException("Target metadata describes a different guard.");
                _subject.Attitude = checked((byte)row.Attitude);
                _subject.First = ChatConnection.ByteText(fields.GetProperty("first").GetString()!);
                _subject.Last = ChatConnection.ByteText(fields.GetProperty("last").GetString()!);
                _subject.Portrait = fields.GetProperty("portrait").GetString()!;
                if (RustHost.NameplateCreatureName(_subject).Length == 0 || _subject.Portrait.Length == 0)
                    throw new InvalidDataException("Missing guard name or portrait.");
            }
            _plates.Objects.Add(row.Id, _subject);
            _highlight = highlight;
            TabTargetFrame.InstallStandalone(log, Read);
            _window = TabTargetFrame.StandaloneWindow!;
        }

        private PlateObject? Read(uint id)
        {
            if (_highlight() is not { } exact || exact.Id != id) return null;
            return TargetDisclosure.Borrow(_plates, id, exact.Native, exact.Known, _subject.Identity);
        }

        internal void CheckDraw()
        {
            var rect = TabTargetFrame.StandaloneRects;
            _x = rect.CloseX + rect.CloseSize * 0.5f;
            _y = rect.CloseY + rect.CloseSize * 0.5f;
            if (TabTargetFrame.StandaloneIdentity != _subject.Identity || !TabTargetFrame.StandaloneNamed ||
                TabTargetFrame.StandaloneVertices <= 0 || !rect.CloseContains(_x, _y) ||
                UiHost.HitTest(_x, _y) != _window)
                throw new InvalidDataException($"CX target frame identity {TabTargetFrame.StandaloneIdentity}, vertices {TabTargetFrame.StandaloneVertices}, hit {UiHost.HitTest(_x, _y) == _window}.");
        }

        internal void CheckPortrait(Action present)
        {
            for (int attempt = 0; attempt < 24; ++attempt)
            {
                present();
                CheckDraw();
                var rect = TabTargetFrame.StandaloneRects;
                if (!rect.HasPortrait || !TabTargetFrame.StandalonePortrait)
                    throw new InvalidDataException("CX omitted the locked guard portrait.");
                var list = UiHostService.Windows(_window.DrawBand);
                int quads = 0;
                for (int i = 0; i < list.CmdN; ++i)
                {
                    var cmd = list.Cmds[i];
                    if (cmd.Kind != UiDrawKind.Portrait || cmd.Tex == 0 || cmd.Count != 6) continue;
                    int vertex = cmd.First * VertexBatch.Floats;
                    if (list.Verts[vertex] + cmd.OffX == rect.PortraitX &&
                        list.Verts[vertex + 1] + cmd.OffY == rect.PortraitY) ++quads;
                }
                if (quads > 1) throw new InvalidDataException("Duplicate locked guard portrait.");
                if (quads == 1)
                {
                    Console.WriteLine($"CX target guard={_subject.Id} portrait={_subject.Portrait} quads=1 name=present hit=current");
                    return;
                }
            }
            throw new InvalidDataException("No resident portrait at the locked guard frame.");
        }

        private static bool Route(int button, bool down, int x, int y)
        {
            TabTargetFrame.StandalonePointer(x, y);
            return HudPointer.Route(null, button, down, x, y, 0, false, false);
        }

        internal void BeginDrag()
        {
            var rect = TabTargetFrame.StandaloneRects;
            int x = (int)(rect.X + rect.W / 2), y = (int)(rect.Y + rect.H / 2);
            Route(0, false, x, y);
            if (!Route(1, true, x, y) || !TabTargetFrame.Dragging || !UiHost.HasPointerGrab)
                throw new InvalidDataException("The current target did not acquire its drag.");
            Route(0, false, x + 4, y + 1);
        }

        internal void Close()
        {
            int x = (int)_x, y = (int)_y;
            Route(0, false, x, y);
            if (!Route(1, true, x, y) || TabTargetService.Lock != 0)
                throw new InvalidDataException("The CX close button did not clear the current lock.");
            Route(1, false, x, y);
        }

        internal void Withdraw()
        {
            if (!_plates.Objects.Remove(_subject.Id) || TabTargetService.Lock != _subject.Id ||
                UiHost.HitTest(_x, _y) == _window)
                throw new InvalidDataException("CX retained the withdrawn door hit before PostPresent.");
        }

        internal void CheckHidden()
        {
            if (TabTargetFrame.StandaloneVertices != 0 || TabTargetFrame.StandaloneIdentity != default ||
                TabTargetFrame.Dragging || UiHost.HasPointerGrab || UiHost.HitTest(_x, _y) == _window)
                throw new InvalidDataException("CX retained a frame after losing the target.");
        }

        public void Dispose()
        {
            TabTargetFrame.ReleaseStandalone();
            if (TabTargetFrame.StandaloneWindow != null || !UiHost.Windows.SequenceEqual(_before) ||
                _window.DrawContent != null || _window.OnMouseButton != null)
                throw new InvalidDataException("Locked frame survived release.");
        }
    }

    internal static void Run(ExtenderLog log, Action present, Action exercise)
    {
        CheckNames();
        var before = UiHost.Windows.ToArray();
        var targets = new PlateInput();
        int reads = 0;
        PlateObject? Read(uint id)
        {
            ++reads;
            return targets.Objects.GetValueOrDefault(id);
        }
        Window? previous = null;
        for (int visit = 0; visit < 2; ++visit)
        {
            TabTargetFrame.InstallStandalone(log, Read);
            try
            {
                var frame = UiHost.Windows.Except(before).Single();
                if (frame != TabTargetFrame.StandaloneWindow || frame == previous || frame.Frame == null ||
                    frame.Z >= 0 || !frame.CapturesPointer || frame.Focusable)
                    throw new InvalidDataException("Missing or reused CX target window.");
                previous = frame;
                try
                {
                    TabTargetFrame.InstallStandalone(log, Read);
                    throw new InvalidDataException("Accepted overlapping target windows.");
                }
                catch (InvalidOperationException e) when (e.Message == "Target frame already registered.") { }
                if (visit == 0) exercise();
                present();
                if (reads != 0 || TabTargetService.Lock != 0 || frame.W != 0 || frame.H != 0 ||
                    TabTargetFrame.StandaloneVertices != 0 || TabTargetFrame.StandaloneIdentity != default ||
                    TabTargetFrame.Dragging || UiHost.HasPointerGrab || UiHost.AnyKeyboardOwner ||
                    !UiHost.Windows.Contains(frame) || UiHost.Windows.Count != before.Length + 1)
                    throw new InvalidDataException("Idle target frame took input, retained a target or changed owners.");
            }
            finally
            {
                TabTargetFrame.ReleaseStandalone();
                TabTargetFrame.ReleaseStandalone();
            }
            if (previous?.DrawContent != null || previous?.OnMouseButton != null || previous?.OnMouseMotion != null ||
                !UiHost.Windows.SequenceEqual(before) || TabTargetFrame.StandaloneWindow != null ||
                TabTargetFrame.Dragging || UiHost.HasPointerGrab || TextRig.RecordingPortrait != null)
                throw new InvalidDataException("Target frame survived its area.");
        }
        Console.WriteLine("CX target frame admissions=2 duplicate=refused unlocked=hidden chat-grabs=preserved release=clean");
    }
}