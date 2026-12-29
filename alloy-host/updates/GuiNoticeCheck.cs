using CX.Alloy;
using CX.Framework;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class GuiNoticeCheck
{
    // Exercise the immediate loading text path before either a panel or a
    // regular GUI flush can allocate the Vulkan uniform arena.
    internal static void Run(ExtenderLog log)
    {
        var vk = AlloyDevice.VulkanMade ?? throw new InvalidDataException("No GUI device.");
        WindowInputs.RequireAreaGui(vk);
        int frame = AlloyRenderer.FrameSeq;
        long before = vk.Submits;
        if (vk.HasScreen || GuiPass.Screen(out _, out _) || GuiPassVk.ReplayLayersNow(log) ||
            vk.Submits != before || GuiPassVk.Stats().Length != 0)
            throw new InvalidDataException("Unexpected immediate GUI work before the first target.");

        using var window = new SecondaryWindow(640, 360);
        window.Attach(vk, hidden: true);
        PresentTarget.Ensure(640, 360);
        WindowInputs.PublishViewport(1, 0);
        if (!vk.HasScreen || !GuiPass.Capturing || !GuiPass.Screen(out int width, out int height) ||
            width != 640 || height != 360 || LoadScreen.PanelUp || GuiPassVk.Stats().Length != 0)
            throw new InvalidDataException("Missing cold GUI target or a premature flush.");
        TextRig.SampleViewport();
        before = vk.Submits;
        LoadScreen.Notice("NWNAnalog", "Loading…");
        string stats = GuiPassVk.Stats();
        if (vk.Submits <= before || AlloyRenderer.FrameSeq != frame ||
            !stats.StartsWith("gui vk: 0 submits, 1 draws", StringComparison.Ordinal))
            throw new InvalidDataException($"Missing immediate loading draw. {stats}");
        long submitted = vk.Submits - before, presents = vk.Presents;
        if (vk.ScreenNow.IsNull || !ScreenOwner.PresentVulkanNow() || vk.Presents != presents + 1 ||
            !vk.ScreenNow.IsNull || !window.Poll() || AlloyRenderer.FrameSeq != frame)
            throw new InvalidDataException("The immediate notice did not release its screen.");
        WindowInputs.RequireAreaGui(vk);
        Console.WriteLine($"CX cold notice unsized=refused deviceSubmits={submitted} presented=1 frame=unchanged {stats}");
    }
}
