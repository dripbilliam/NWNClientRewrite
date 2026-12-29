using System.Numerics;
using CX.Graphics;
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
        try { GuiPass.ReleaseWindow(&other); throw new InvalidDataException("Wrong window released the GUI."); }
        catch (InvalidOperationException) { }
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
            if (!GuiPass.Capturing || !GuiPass.Screen(out int guiW, out int guiH) || guiW != width || guiH != height)
                throw new InvalidDataException("CX GUI lost the shared viewport.");
            RustHost.QuickbarRefreshViewport(out int qw, out int qh);
            if ((qw, qh) != (width, height))
                throw new InvalidDataException($"Quickbar screen {qw}x{qh} diverged at scale {scale}.");
            Console.WriteLine($"CX GUI window {guiW}x{guiH} capturing={GuiPass.Capturing} owner={ScreenOwner.Owned}");
            if (RenderSnapshot.Building.ViewCount != 0) throw new InvalidDataException("Prior snapshot still building.");
            RenderSnapshot.RequestView(scene, camera);
            SeamFrame.Viewport(out float x, out float y, out float w, out float h);
            Console.WriteLine($"CX viewport {w}x{h} scale {SeamFrame.GuiScale} views {RenderSnapshot.Building.ViewCount}");
            if (RenderSnapshot.Building.ViewCount != 1 || x != 0 || y != 0 || w != width || h != height ||
                SeamFrame.ScreenW != width || SeamFrame.ScreenH != height || SeamFrame.GuiScale != scale ||
                DbAnim.GuiScaleNow() != scale || TextFontBake.GuiScale() != scale)
                throw new InvalidDataException("Incorrect first-view window inputs.");

            WindowInputs.PublishViewport(1.25f, .025f);
            RenderSnapshot.RequestView(scene, camera);
            var frame = RenderSnapshot.Publish();
            try
            {
                if (frame.ViewCount != 2 || SeamFrame.GuiScale != scale || DbAnim.GuiScaleNow() != scale ||
                    TextFontBake.GuiScale() != scale || ReferenceEquals(frame, RenderSnapshot.Building))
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

    // Native GUI test inputs only. The registered SeamDraw callback must flush both
    // layers, including the inner scissor, before the next frame sees the capture.
    internal static void QueueGui(bool exposeClear = false)
    {
        if (!GuiPass.Capturing || !GuiPass.Screen(out int width, out int height) || GuiCapture.LayerN != 0)
            throw new InvalidDataException("Expected an empty live GUI.");
        float* vertices = stackalloc float[] { -1,-1,0,0,0, 3,-1,0,0,0, -1,3,0,0,0 };
        for (int i = 0; i < 2; i++)
        {
            int inset = exposeClear && i == 0 ? width / 5 : i * width / 4;
            if (!GuiCapture.BeginRawLayer(0, 0, width, height, inset, 0, width - 2 * inset, height))
                throw new InvalidDataException("GUI layer refused.");
            GuiCapture.TextRun(vertices, 3, EngineTokens.TRIANGLES, Matrix4x4.Identity, 0,
                i == 0 ? new Vector4(1, 0, 0, 1) : new Vector4(0, 1, 0, 1),
                AlloyRenderer.GlOne, AlloyRenderer.GlZero, false, false);
        }
        if (GuiCapture.LayerN != 2 || GuiCapture.DrawN != 2)
            throw new InvalidDataException("Missing GUI inputs before the frame walk.");
    }

    internal static void ReadGui(ExtenderLog log, bool exposeClear = false)
    {
        if (GuiCapture.LayerN != 0 || GuiCapture.DrawN != 0 || !GuiPass.Screen(out int width, out int height) ||
            AlloyDevice.VulkanMade is not { Faults: 0 } vk)
            throw new InvalidDataException("GUI did not flush through the CX frame walk.");
        if (!vk.HostFrameHeld) throw new InvalidDataException("Expected a held GUI list before readback.");
        byte* rgb = stackalloc byte[4];
        foreach (int x in new[] { width / 8, width / 2, width * 7 / 8 })
        {
            string? error = NullGl.ReadScreen(vk, log, x, height / 2, 1, 1, rgb);
            if (error != null) throw new InvalidDataException(error);
            Console.WriteLine($"CX GUI sample {x} RGB {rgb[0]},{rgb[1]},{rgb[2]}");
            bool inner = x == width / 2;
            if (rgb[0] != (inner || exposeClear ? 0 : 255) || rgb[1] != (inner ? 255 : 0) || rgb[2] != 0)
                throw new InvalidDataException($"Unexpected GUI scissor result. {GuiPass.Stats()}");
        }
        if (vk.HostFrameHeld || vk.ScreenNow.IsNull)
            throw new InvalidDataException("Snapshot submission did not drain the GUI independently of the screen.");
        Console.WriteLine($"CX GUI after readback held={vk.HostFrameHeld} image={!vk.ScreenNow.IsNull}");
        Console.WriteLine(GuiPassVk.Stats());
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
            // The previous release queried DbAnim without an owner. A cached miss must
            // still allow the next window to supply its own scale.
            WindowInputs.Attach();
            try
            {
                WindowInputs.BindFrame();
                WindowInputs.PublishViewport(1.25f, .025f);
                SeamFrame.Latch();
                if (DbAnim.GuiScaleNow() != 1.25f || TextFontBake.GuiScale() != 1.25f)
                    throw new InvalidDataException("Reopened window lost its GUI scale.");
            }
            finally { WindowInputs.DetachWindow(); }
            Console.WriteLine($"CX reopened target {PresentTarget.Width}x{PresentTarget.Height}, faults={vk.Faults}");
        }
        finally { RendererSession.ReleaseDevice(); }
        Released();
    }

    internal static void Released()
    {
        SeamFrame.Viewport(out float x, out float y, out float w, out float h);
        Console.WriteLine($"CX released frame rect {w}x{h}, scale {SeamFrame.GuiScale}, target {PresentTarget.Width}x{PresentTarget.Height}");
        if (x != 0 || y != 0 || w != 0 || h != 0 || SeamFrame.ScreenW != 0 || SeamFrame.ScreenH != 0 || SeamFrame.GuiScale != 1 ||
            DbAnim.GuiScaleNow() != 1 || SeamFrame.WindowGuiScale != null)
            throw new InvalidOperationException("Frame inputs were retained.");
        if (GuiPass.Armed || GuiPass.Capturing || GuiPass.Screen(out _, out _) || GuiPassVk.Stats().Length != 0)
            throw new InvalidOperationException("CX retained GUI inputs or device resources.");
        RustHost.QuickbarViewport(out int qw, out int qh);
        if ((qw, qh) != (0, 0) || RustHost.QuickbarRefreshViewport(out _, out _))
            throw new InvalidOperationException("CX retained a quickbar viewport after window teardown.");
        var plan = RustHost.P19RendererPresentPlanEnsure(640, 360);
        Console.WriteLine($"CX next target 640x360 action {plan.Action}, resize {RustHost.P19PresentActResize}");
        if (PresentTarget.Width != 0 || PresentTarget.Height != 0 || PresentTarget.Composed ||
            plan.Action != RustHost.P19PresentActResize)
            throw new InvalidOperationException("CX would retain the previous device's screen.");
        try { WindowInputs.PublishViewport(1, 0); throw new InvalidDataException("Publish after window release."); }
        catch (InvalidOperationException) { }
    }
}
