using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Graphics;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

// Present through the normal CX frame walk. The unchanged green center is the
// control, sampled before presentation without recording any desktop content.
internal static class SettingsFrameCheck
{
    internal static void Present(SecondaryWindow surface, ExtenderLog log, bool missing = false, bool peek = false)
    {
        var panel = KnobPanelService.StandalonePanel ?? throw new InvalidDataException("Missing settings panel.");
        var window = KnobPanelService.StandaloneWindow ?? throw new InvalidDataException("Missing settings window.");
        var vk = AlloyDevice.VulkanMade ?? throw new InvalidDataException("Missing CX device.");
        if (!GameGate.AtMainMenu || !GuiPass.Capturing || !Renderer.OnVulkan || !TextRig.Ready ||
            window.PanelBlocked || vk.HostFrameHeld)
            throw new InvalidDataException("Settings frame has no live Vulkan menu.");
        bool open = panel.Open;
        int draw = UiHost.DrawFrameNo;
        int sequence = AlloyRenderer.FrameSeq;
        long count = vk.Presents;
        var frames = FrameRegistry.Global;
        frames.Run(FramePhase.Start);
        FrameInputCheck.QueueGui(exposeClear: true);
        // A reactivated slot can get a new sampler name in CX's deferred work
        // after the GUI flush, still within PrePresent. Observe the layer while
        // its actual window is recording, before the recorder is released.
        int observations = 0;
        Exception? invalid = null;
        void Observe()
        {
            try
            {
                var layer = UiHostService.Windows(window.DrawBand);
                if (!TextRig.RecordingInto(layer)) throw new InvalidDataException("Missing CX draw recorder.");
                if (peek)
                {
                    if (!panel.Peeking || window.WantsKeyboard || layer.CmdN != 0)
                        throw new InvalidDataException("Peek kept keyboard ownership or drew content.");
                }
                else if (missing) panel.CheckRefusal(layer);
                else if (open) panel.CheckSettingsImages(layer);
                else panel.CheckReleasedImages();
                observations++;
            }
            catch (Exception error) { invalid = error; }
        }
        window.DrawContent += Observe;
        try { frames.Run(FramePhase.PrePresent); }
        finally { window.DrawContent -= Observe; }
        var stream = UiHostService.Windows(window.DrawBand);
        byte[] pixels = new byte[64 * 64 * 3];
        PreviewPixelCheck.Read(log, pixels);
        int changed = 0;
        for (int i = 0; i < pixels.Length; i += 3)
            if (pixels[i] != 0 || pixels[i + 1] != 255 || pixels[i + 2] != 0) changed++;
        if (!ScreenOwner.Present(surface.Handle)) throw new InvalidDataException("Settings presentation refused.");
        frames.Run(FramePhase.PostPresent);
        if (invalid != null || observations != 1)
            throw new InvalidDataException($"Invalid CX settings observations {observations}.", invalid);
        if (!surface.Poll() || vk.HostFrameHeld || vk.Faults != 0 || vk.Presents != count + 1 ||
            AlloyRenderer.FrameSeq != sequence + 1 || UiHost.DrawFrameNo != draw + 1 ||
            !GameGate.AtMainMenu || !UiHost.Windows.Contains(window) || window.PanelBlocked)
            throw new InvalidDataException("CX settings did not receive one full frame.");
        Console.WriteLine($"CX settings frame open={panel.Open} waiting={panel.WaitingAny} commands={stream.CmdN} floats={stream.VertN} changed={changed} nullGl={NullGl.Active} vk={Renderer.OnVulkan}");
        int floats = KnobPanelService.StandaloneVertices;
        int skins = 0, text = 0;
        foreach (ref readonly var cmd in stream.Cmds.AsSpan(0, stream.CmdN))
        {
            if (cmd.Kind == UiDrawKind.Skin && cmd.Tex != 0) skins++;
            if (cmd.Kind == UiDrawKind.Text) text++;
        }
        Console.WriteLine($"CX settings output open={open} own={floats} text={text} skin={skins} native={Theme.IsNative}");
        if (peek)
        {
            if (!open || !panel.Open || !panel.Peeking || window.WantsKeyboard || TextRig.RecordingInto(stream) ||
                floats != 0 || stream.CmdN != 0 || stream.VertN != 0 || changed != 0)
                throw new InvalidDataException("Peek did not expose the original clear.");
            return;
        }
        if (panel.Open != open || TextRig.RecordingInto(stream) ||
            (open ? floats <= 0 || floats > stream.VertN || text == 0 || changed == 0
                  : floats != 0 || stream.CmdN != 0 || stream.VertN != 0 || changed != 0 || panel.WaitingAny))
            throw new InvalidDataException("Settings draw or withdrawal did not reach Vulkan.");
    }
}