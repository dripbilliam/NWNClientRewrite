using System.Text.Json;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Graphics;
using CX.Services.Quickbar;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    private static string InstalledSheetIcon()
    {
        using var rows = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_SPELL_INPUTS")!));
        using var players = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS")!));
        var icons = rows.RootElement.GetProperty("featIcons");
        foreach (var feat in players.RootElement[0].GetProperty("facts").GetProperty("feats").EnumerateArray())
        {
            int id = feat.GetInt32();
            if ((uint)id < icons.GetArrayLength() && icons[id].GetString() is { Length: > 0 and <= 16 } name && name != "****")
                return name;
        }
        throw new InvalidDataException("No installed feat icon for the player's sheet.");
    }

    // Read the same pixels with and without each surface. A covered cursor
    // would change when the quickbar beneath it is withdrawn.
    internal static unsafe void CheckQuickbarCursor(ExtenderLog log, SeamRegistry registry, int x, int y, Action<Action?> capture)
    {
        const int size = 16;
        if (!GuiPass.Screen(out int width, out int height) || !QuickbarNative.EngineDragging())
            throw new InvalidDataException("Missing external drag or viewport.");
        string icon = InstalledSheetIcon();
        try
        {
            QuickbarArtwork.Resolve(icon);
            throw new InvalidDataException("Quickbar already holds the sheet icon.");
        }
        catch (InvalidOperationException e) when (e.Message == $"No active quickbar icon {icon}.") { }
        bool above = QuickbarKnobs.AboveNui.V, hidden = QuickbarKnobs.Hidden.V;
        var (scene, camera) = MapScene("MouseOverlay");
        DbId image = default;
        try
        {
            QuickbarKnobs.AboveNui.SetTransient(true);
            image = QuickbarObject(registry, "gui_icon_1x1l");
            ObjectSlots.JoinScene(image, Facade.ObjectShell(image), scene, SceneDb.SceneFacade[scene.Index]);
            DbAnim.ComposeFor(image);
            BindDragImage(image, icon);
            PositionDragCamera(camera, x, y, width, height);

            byte[] Sample(bool bar, bool cursor)
            {
                QuickbarKnobs.Hidden.SetTransient(!bar);
                if (cursor) RequestDragView(scene, camera);
                byte[] pixels = new byte[size * size * 3];
                capture(() =>
                {
                    if (GuiCapture.LayerN != 0 || GuiCapture.DrawN != 0 ||
                        AlloyDevice.VulkanMade is not { Faults: 0, HostFrameHeld: true } vk ||
                        (cursor && DbGui.LastIssued <= 0))
                        throw new InvalidDataException("Missing quickbar overlay frame. " + DbGui.Stats());
                    fixed (byte* p = pixels)
                    {
                        string? error = NullGl.ReadScreen(vk, log, x - size / 2, height - y - size / 2, size, size, p);
                        if (error != null) throw new InvalidDataException(error);
                    }
                    if (vk.HostFrameHeld || vk.ScreenNow.IsNull || vk.Faults != 0)
                        throw new InvalidDataException("No presentable quickbar screen after readback.");
                });
                return pixels;
            }

            capture(null);
            var bare = Sample(false, false);
            var button = Sample(true, false);
            var over = Sample(true, true);
            var alone = Sample(false, true);
            PositionDragCamera(camera, x < width / 2 ? x + 64 : x - 64, y, width, height);
            var moved = Sample(true, true);
            var released = Sample(true, false);

            // A translucent edge can retain a little of the background. Require
            // strong contrast from both controls and nearly the same resulting
            // color on the shortcut and on bare GUI for the same set of pixels.
            static int Distance(byte[] a, byte[] b, int i) =>
                Math.Max(Math.Abs(a[i] - b[i]), Math.Max(Math.Abs(a[i + 1] - b[i + 1]), Math.Abs(a[i + 2] - b[i + 2])));
            int onTop = 0, changed = 0, visible = 0;
            for (int i = 0; i < bare.Length; i += 3)
            {
                bool barPixel = Distance(button, bare, i) >= 64;
                bool iconPixel = Distance(button, over, i) >= 32;
                if (barPixel) ++visible;
                if (iconPixel) ++changed;
                if (barPixel && iconPixel && Distance(over, alone, i) <= 4 && Distance(alone, bare, i) >= 32) ++onTop;
            }
            bool restored = moved.AsSpan().SequenceEqual(button) && released.AsSpan().SequenceEqual(button);
            Console.WriteLine($"CX quickbar cursor icon={icon} at={x},{y} visible={visible} changed={changed} onTop={onTop} restored={restored}");
            if (onTop < size * size / 2 || !restored)
                throw new InvalidDataException("The sheet cursor did not cover and release the quickbar independently.");
        }
        finally
        {
            QuickbarKnobs.Hidden.SetTransient(hidden);
            QuickbarKnobs.AboveNui.SetTransient(above);
            if (SceneDb.Objects.Valid(image)) ObjectSlots.DestroyRecord(image);
            DestroySceneCamera(camera);
            DestroyScene(scene);
        }
    }
}