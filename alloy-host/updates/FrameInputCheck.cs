using CX.Alloy;
using CX.Framework;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static unsafe class FrameInputCheck
{
    internal static void Run(DbId scene, DbId camera)
    {
        try { WindowInputs.Attach(); throw new InvalidDataException("Duplicate window accepted."); }
        catch (InvalidOperationException) { }
        try { WindowInputs.BindFrame(); throw new InvalidDataException("Duplicate binding accepted."); }
        catch (InvalidOperationException) { }
        int other = 0;
        try { SeamFrame.UnbindStandalone(&other); throw new InvalidDataException("Wrong window released the viewport."); }
        catch (InvalidOperationException) { }

        foreach (var (width, height, scale) in new[] { (640, 360, 1f), (800, 600, 1.5f), (640, 360, 2f) })
        {
            PresentTarget.Ensure(width, height);
            if (PresentTarget.Width != width || PresentTarget.Height != height)
                throw new InvalidDataException("Renderer could not resize the target.");
            WindowInputs.PublishViewport(scale, .025f);
            foreach (float invalid in new[] { 0f, -1f, float.NaN, float.PositiveInfinity })
            {
                try { WindowInputs.PublishViewport(invalid, 0); throw new InvalidDataException("Accepted invalid scale."); }
                catch (ArgumentOutOfRangeException) { }
            }
            try { WindowInputs.PublishViewport(1.25f, -1); throw new InvalidDataException("Accepted invalid clock."); }
            catch (ArgumentOutOfRangeException) { }
            GC.Collect(2, GCCollectionMode.Forced, blocking: true, compacting: true);
            if (RenderSnapshot.Building.ViewCount != 0) throw new InvalidDataException("Prior snapshot still building.");
            RenderSnapshot.RequestView(scene, camera);
            SeamFrame.Viewport(out float x, out float y, out float w, out float h);
            Console.WriteLine($"CX viewport {w}x{h} scale {SeamFrame.GuiScale} views {RenderSnapshot.Building.ViewCount}");
            if (RenderSnapshot.Building.ViewCount != 1 || x != 0 || y != 0 || w != width || h != height ||
                SeamFrame.ScreenW != width || SeamFrame.ScreenH != height || SeamFrame.GuiScale != scale)
                throw new InvalidDataException("Incorrect first-view window inputs.");

            WindowInputs.PublishViewport(1.25f, .025f);
            RenderSnapshot.RequestView(scene, camera);
            var frame = RenderSnapshot.Publish();
            try
            {
                if (frame.ViewCount != 2 || SeamFrame.GuiScale != scale || ReferenceEquals(frame, RenderSnapshot.Building))
                    throw new InvalidDataException("The window was sampled again inside one snapshot.");
                for (int i = 0; i < frame.ViewCount; ++i)
                {
                    ref var view = ref frame.Views[i];
                    if (!view.World || view.Scene != scene || view.Camera != camera || view.W != width ||
                        view.H != height || !view.Perspective || Math.Abs(view.Aspect - (float)width / height) > 1e-5f)
                        throw new InvalidDataException("Wrong camera geometry after CX projection.");
                }
            }
            finally { RenderSnapshot.Release(); }
        }
    }

    internal static void ReopenSameSize()
    {
        if (AlloyDevice.VulkanMade != null)
            throw new InvalidOperationException("Reopen requires a released device.");
        try
        {
            // Ensure must actually create a new Vulkan device for the old size.
            PresentTarget.Ensure(640, 360);
            if (AlloyDevice.VulkanMade is not { Faults: 0 } vk || PresentTarget.Width != 640 ||
                PresentTarget.Height != 360 || AlloyGate.Failed ||
                RustHost.P19RendererPresentPlanEnsure(640, 360).Action != RustHost.P19PresentActNoop)
                throw new InvalidOperationException("Same-size target was not recreated.");
            PresentTarget.Ensure(640, 360);
            if (!ReferenceEquals(vk, AlloyDevice.VulkanMade) || vk.Faults != 0)
                throw new InvalidOperationException("Repeated Ensure replaced or faulted the device.");
            Console.WriteLine($"CX reopened target {PresentTarget.Width}x{PresentTarget.Height}, faults={vk.Faults}");
        }
        finally { RendererSession.ReleaseDevice(); }
        Released();
    }

    internal static void Released()
    {
        SeamFrame.Viewport(out float x, out float y, out float w, out float h);
        Console.WriteLine($"CX released frame rect {w}x{h}, scale {SeamFrame.GuiScale}, target {PresentTarget.Width}x{PresentTarget.Height}");
        if (x != 0 || y != 0 || w != 0 || h != 0 || SeamFrame.ScreenW != 0 || SeamFrame.ScreenH != 0 || SeamFrame.GuiScale != 1)
            throw new InvalidOperationException("Frame inputs were retained.");
        var plan = RustHost.P19RendererPresentPlanEnsure(640, 360);
        Console.WriteLine($"CX next target 640x360 action {plan.Action}, resize {RustHost.P19PresentActResize}");
        if (PresentTarget.Width != 0 || PresentTarget.Height != 0 || PresentTarget.Composed ||
            plan.Action != RustHost.P19PresentActResize)
            throw new InvalidOperationException("CX would retain the previous device's screen.");
        try { WindowInputs.PublishViewport(1, 0); throw new InvalidDataException("Publish after window release."); }
        catch (InvalidOperationException) { }
    }
}
