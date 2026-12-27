using System.Text.Json;
using CX.Framework;
using CX.Services.Camera;
using CX.Services.Nameplate;
using CX.Ui;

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
            First = fields.GetProperty("first").GetString()!, Last = fields.GetProperty("last").GetString()!
        };
        var prop = new PlateObject
        {
            Type = NameplateNative.TypePlaceable, Id = inventory.GetProperty("container").GetUInt32(),
            Name = inventory.GetProperty("loot").GetProperty("title").GetString()!
        };
        if (creature.First.Length + creature.Last.Length == 0 || prop.Name.Length == 0)
            throw new InvalidDataException("Missing installed names.");
        var actor = NameplateNative.GameObject(creature.Id);
        var placeable = NameplateNative.GameObject(prop.Id);
        if (actor != 0 || placeable != 0 ||
            NameplateNative.CreatureName(actor, creature.Type).Length != 0 ||
            NameplateNative.PlaceableName(placeable).Length != 0)
            throw new InvalidDataException("Unexpected original game name source.");
        Console.WriteLine("CX stock target names supplied=2 pointers=0 returned=0");
    }

    internal static void Run(ExtenderLog log, Action present, Action exercise)
    {
        CheckNames();
        var before = UiHost.Windows.ToArray();
        var targets = new PlateInput();
        PlateObject? Read(uint id) => targets.Objects.GetValueOrDefault(id);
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
                if (TabTargetService.Lock != 0 || frame.W != 0 || frame.H != 0 ||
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
            if (!UiHost.Windows.SequenceEqual(before) || TabTargetFrame.StandaloneWindow != null ||
                TabTargetFrame.Dragging || UiHost.HasPointerGrab || TextRig.RecordingPortrait != null)
                throw new InvalidDataException("Target frame survived its area.");
        }
        Console.WriteLine("CX target frame admissions=2 duplicate=refused unlocked=hidden chat-grabs=preserved release=clean");
    }
}