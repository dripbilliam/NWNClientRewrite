using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal static class ViewportCheck
{
    private static unsafe void CheckClockOwnership()
    {
        float other = .375f;
        bool bindRejected = false, releaseRejected = false;
        try { FrameDelta.BindStandalone(&other); }
        catch (InvalidOperationException) { bindRejected = true; }
        try { FrameDelta.UnbindStandalone(&other); }
        catch (InvalidOperationException) { releaseRejected = true; }
        if (!bindRejected || !releaseRejected || !FrameDelta.Ready || FrameDelta.Delta(0f) != 0f)
            throw new InvalidOperationException("A foreign clock replaced or retired the active window clock.");
    }

    internal static string Run(string key)
    {
        var log = new ExtenderLog { Tap = Program.PreviewLog };
        using var resources = new CX.MdlCheck.KeyBif(key);
        var vk = AlloyRenderer.StartHost(log);
        try
        {
            CheckClockOwnership();
            using var world = new InstalledScene(resources, "plc_x0_jar", log);
            TexRegistry.StartPreview(world);
            foreach (float invalid in new[] { 0f, -1f, float.NaN, float.PositiveInfinity })
            {
                try { WindowInputs.Publish(invalid, .25f); }
                catch (ArgumentOutOfRangeException) { continue; }
                throw new InvalidOperationException("Accepted invalid GUI scale.");
            }
            foreach (float invalid in new[] { -1f, float.NaN, float.PositiveInfinity })
            {
                try { WindowInputs.Publish(1f, invalid); }
                catch (ArgumentOutOfRangeException) { continue; }
                throw new InvalidOperationException("Accepted invalid frame clock.");
            }
            if (!FrameDelta.Ready || FrameDelta.Delta(0f) != 0f || FrameDelta.Delta(FrameDelta.DtFloor) != FrameDelta.DtFloor ||
                SeamFrame.ScreenW != 0 || SeamFrame.ScreenH != 0)
                throw new InvalidOperationException("An invalid request published window inputs.");
            foreach (var (w, h, scale) in new[] {
                (640, 360, 1f), (640, 360, 1.5f), (640, 360, 1f), (800, 600, 2f), (640, 360, 1f) })
            {
                PresentTarget.Ensure(w, h);
                float step = scale == 1f ? 0f : 1f / 60f;
                try { AlloyRenderer.RecordPreview(vk, world, false, step, scale); }
                finally
                {
                    SeamFrame.Viewport(out float x, out float y, out float width, out float height);
                    log.Info($"CX view target={PresentTarget.Width}x{PresentTarget.Height}, rect={x},{y},{width},{height}, " +
                        $"screen={SeamFrame.ScreenW}x{SeamFrame.ScreenH}, scale={SeamFrame.GuiScale}.");
                }
                if (FrameDelta.Delta(0f) != step || !GameGate.InModule || !AlloyGate.Alloy)
                    throw new InvalidOperationException("The world view lost its clock or active module.");
                if (!vk.WaitSubmitted()) throw new InvalidOperationException("No submitted view.");
                FrameRegistry.Global.Run(FramePhase.PostPresent);
#if NWNANALOG_STANDALONE
                // The native allocation report names shared images by lane.
                // Each standalone G-buffer must have its own allocation.
                var allocations = vk.Largest(256);
                foreach (var name in new[] { "vk g-buffer 0", "vk g-buffer 1", "vk g-buffer 2" })
                    if (!allocations.Any(a => a.Name == name && a.Bytes > 0))
                        throw new InvalidOperationException($"No separate {name} allocation at {w}x{h}.");
                log.Info($"CX reported three separate G-buffer allocations at {w}x{h}.");
#endif
                SeamFrame.Viewport(out var left, out var bottom, out var vw, out var vh);
                ref readonly var view = ref AlloyCamera.WorldView;
                DbCamera.Rect(world.Camera, left, bottom, vw, vh, SeamFrame.GuiScale,
                    out float x0, out float y0, out float cw, out float ch);
                log.Info($"CX camera viewport {x0},{y0},{cw},{ch}, world {view.X},{view.Y},{view.W},{view.H}.");
                int camera = world.Camera.Index;
                if (SceneDb.CamViewW[camera] != 0 || SceneDb.CamViewH[camera] != 0 ||
                    left != 0 || bottom != 0 || vw != w || vh != h ||
                    SeamFrame.ScreenW != w || SeamFrame.ScreenH != h || SeamFrame.GuiScale != scale ||
                    cw != w / scale || ch != h / scale || x0 != (w - cw) * .5f || y0 != (h - ch) * .5f ||
                    view.X != 0 || view.Y != 0 || view.W != w || view.H != h || !view.Perspective ||
                    vk.Presents != 0 || vk.Faults != 0 || vk.HostFrameHeld)
                    throw new InvalidOperationException("Invalid offscreen view or target lifetime.");
                GuiUpscale.Ask(world.Camera, left, bottom, vw, vh, SeamFrame.GuiScale, out var up);
                foreach (var point in new[] { (w / 2, h / 2), (1, 1), (w - 1, h - 1) })
                {
                    if (!DbCamera.PickSegment(world.Camera, point.Item1, point.Item2, left, bottom, vw, vh,
                            in up, out var a, out var b) || a == b)
                        throw new InvalidOperationException("CX refused an in-view pick.");
                    var point3 = (a + b) * 0.5f;
                    var gui = DbCamera.MapToScreen(world.Camera, point3, false, left, bottom, vw, vh, SeamFrame.GuiScale);
                    if (!float.IsFinite(gui.LengthSquared()) || Math.Abs(gui.X - (x0 + point.Item1 / scale)) > .01f ||
                        Math.Abs(gui.Y - (y0 + point.Item2 / scale)) > .01f)
                        throw new InvalidOperationException($"CX GUI mapping failed at scale {scale}.");
                    var screen = DbCamera.MapToScreen(world.Camera, point3, false, left, bottom, vw, vh, 1f);
                    if (!float.IsFinite(screen.LengthSquared()) || Math.Abs(screen.X - point.Item1) > 0.01f ||
                        Math.Abs(screen.Y - point.Item2) > 0.01f)
                        throw new InvalidOperationException($"CX pick {point} projected to {screen}.");
                }
            }
            log.Info("Verified frame inputs without a camera override.");
        }
        finally { AlloyRenderer.ClosePreview(); }
        SeamFrame.Viewport(out _, out _, out float rw, out float rh);
        if (FrameDelta.Ready || FrameDelta.Delta(1f) != 0f || rw != 0 || rh != 0 || SeamFrame.ScreenW != 0 || SeamFrame.ScreenH != 0 || SeamFrame.GuiScale != 1f)
            throw new InvalidOperationException("CX retained a released window.");
        WindowInputs.Attach();
        try
        {
            if (!FrameDelta.Ready || FrameDelta.Delta(0f) != 0f)
                throw new InvalidOperationException("The new window inherited the retired frame clock.");
        }
        finally { WindowInputs.Detach(); }
        return "CX viewport verified across two target changes, GUI scale, teardown and reattachment";
    }
}
