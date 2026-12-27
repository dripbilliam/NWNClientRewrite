using System.Text.Json;
using CX.Framework;
using CX.Services.Camera;
using CX.Services.Nameplate;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class TargetFrameCheck
{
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
        PlateObject? Borrow() => TargetDisclosure.Borrow(area, creature.Id, 1, 1);
        if (Borrow() != creature) throw new InvalidDataException("The current actor was unavailable.");
        var replacement = new PlateObject { Type = creature.Type, Id = creature.Id, Area = area.Area,
            NativeLifetime = 2, KnownLifetime = 1 };
        area.Objects[creature.Id] = replacement;
        if (Borrow() != null) throw new InvalidDataException("An old lock saw a replacement actor.");
        replacement.NativeLifetime = 1;
        replacement.KnownLifetime = 2;
        if (Borrow() != null) throw new InvalidDataException("An old lock saw a new disclosure.");
        replacement.KnownLifetime = 1;
        replacement.Area++;
        if (Borrow() != null) throw new InvalidDataException("An old lock crossed areas.");
        replacement.Area = area.Area;
        replacement.Retired = true;
        if (Borrow() != null) throw new InvalidDataException("An old lock saw a retired actor.");
        area.Objects.Clear();
        if (Borrow() != null) throw new InvalidDataException("An old lock saw a withdrawn actor.");
        Console.WriteLine("CX target source current=matched stale=5 original=absent");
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