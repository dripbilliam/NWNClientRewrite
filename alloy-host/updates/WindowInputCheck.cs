using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Framework;
using CX.Graphics.Rhi;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class WindowInputCheck
{
    [DllImport("user32.dll")]
    private static extern bool SetWindowPos(nint hwnd, nint after, int x, int y, int w, int h, uint flags);

    private static void Refuse(VkBackend vk, nint hwnd, int interval)
    {
        try { vk.AttachStandaloneWindow(hwnd, interval); }
        catch (InvalidOperationException) { return; }
        throw new InvalidDataException("CX accepted an invalid or second window.");
    }

    internal static void Run(ExtenderLog log, bool visible)
    {
        var vk = AlloyDevice.VulkanMade ?? throw new InvalidOperationException("No device.");
        var frames = FrameRegistry.Global;
        if (frames.Names(FramePhase.PrePresent).Count(n => n == "ScreenOwner.latencyBegin") != 1 ||
            frames.Names(FramePhase.PostPresent).Count(n => n == "ScreenOwner.latencySleep") != 1 ||
            vk.Presents != 0 || ScreenOwner.Owned || ScreenOwner.Armed)
            throw new InvalidDataException("Unexpected screen lifetime before attachment.");
        for (int i = 0; i < 2; i++)
        {
            using (var window = new SecondaryWindow(640, 360))
            {
                Refuse(vk, 0, 1);
                Refuse(vk, -1, 0);
                Refuse(vk, window.Handle, 2);
                if (ScreenOwner.Present(window.Handle) || ScreenOwner.Armed)
                    throw new InvalidDataException("Presented before window attachment.");
                window.Attach(vk, hidden: !visible);
                Refuse(vk, window.Handle, 0);
                if (!ScreenOwner.Owned || vk.StandaloneWindow != window.Handle || vk.StandaloneInterval != 1)
                    throw new InvalidDataException("Wrong CX screen owner.");
                Console.WriteLine($"CX window {i + 1} on {window.DisplayDescription}, visible={window.Visible}");
                (int Width, int Height) previous = default;
                foreach (var (width, height) in new[] { (640, 360), (800, 600), (800, 600), (640, 360), (640, 360) })
                {
                    if (!SetWindowPos(window.Handle, 0, 0, 0, width, height, 0x16) || !window.Poll())
                        throw new InvalidDataException("Window resize failed.");
                    PresentTarget.Ensure(width, height);
                    RustHost.QuickbarViewport(out int oldW, out int oldH);
                    WindowInputs.PublishViewport(1f, .016f);
                    bool resized = RustHost.QuickbarRefreshViewport(out int qw, out int qh);
                    if ((qw, qh) != (width, height) || resized != ((oldW, oldH) != (width, height)) ||
                        RustHost.QuickbarRefreshViewport(out int repeatedW, out int repeatedH) ||
                        (repeatedW, repeatedH) != (width, height))
                        throw new InvalidDataException("Quickbar viewport missed or repeated a size change.");
                    Console.WriteLine($"CX window quickbar {qw}x{qh} changed={resized} repeated=False");
                    long count = vk.Presents;
                    int seq = AlloyRenderer.FrameSeq;
                    if (vk.HostFrameHeld) throw new InvalidDataException("Prior frame still held.");
                    frames.Run(FramePhase.Start);
                    FrameInputCheck.QueueGui();
                    frames.Run(FramePhase.PrePresent);
                    if (!vk.HostFrameHeld || vk.ScreenNow.IsNull || vk.FrameSize != (width, height) ||
                        ScreenOwner.Present(0) || ScreenOwner.Present(-1) || vk.Presents != count)
                        throw new InvalidDataException("Wrong window accepted or missing screen.");
                    if (!ScreenOwner.Present(window.Handle) || vk.Presents != count + 1 ||
                        !vk.ScreenNow.IsNull || AlloyGate.Failed || vk.Faults != 0)
                        throw new InvalidDataException($"Present failed: {ScreenOwner.Stats()} {vk.LastFault}");
                    frames.Run(FramePhase.PostPresent);
                    var facts = vk.ReadWindowFacts();
                    if (facts.Held != 0 || facts.Width == 0 || facts.Height == 0 ||
                        (previous == (width, height) && (facts.Width != width || facts.Height != height)))
                        throw new InvalidDataException("Vulkan held a submitted list or did not resize.");
                    previous = (width, height);
                    if (AlloyRenderer.FrameSeq != seq + 1 || !window.Poll())
                        throw new InvalidDataException("Window or frame sequence lost.");
                    Console.WriteLine($"CX window presented {width}x{height} swap={facts.Width}x{facts.Height} presents={vk.Presents} faults={vk.Faults}");
                }
            }
            if (vk.StandaloneWindow != 0 || ScreenOwner.Owned || ScreenOwner.Armed || vk.Faults != 0)
                throw new InvalidDataException("CX retained the window.");
            Console.WriteLine($"CX window released {i + 1}, faults={vk.Faults}");
        }
        if (!new Checker(log).ExpectFlushed() || vk.Presents != 10)
            throw new InvalidDataException("Missing completed presentations.");
    }
}
