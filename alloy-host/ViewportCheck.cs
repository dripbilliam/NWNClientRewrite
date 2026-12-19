using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal static class ViewportCheck
{
    internal static string Run(string key)
    {
        var log = new ExtenderLog { Tap = Console.Error.WriteLine };
        try
        {
            var vk = AlloyRenderer.StartHost(log);
            using var world = new InstalledScene(key, "plc_x0_jar");
            TexRegistry.StartPreview(world);
            foreach (var (w, h) in new[] { (640, 360), (800, 600), (640, 360) })
            {
                PresentTarget.Ensure(w, h);
                // Inspect the original frame globals independently of the camera.
                // The standalone executable has no engine GL window.
                try { AlloyRenderer.RecordPreview(vk, world, false, 0f); }
                finally
                {
                    SeamFrame.Viewport(out float x, out float y, out float width, out float height);
                    log.Info($"CX view target={PresentTarget.Width}x{PresentTarget.Height}, rect={x},{y},{width},{height}, " +
                        $"screen={SeamFrame.ScreenW}x{SeamFrame.ScreenH}, scale={SeamFrame.GuiScale}.");
                }
                if (!vk.WaitSubmitted()) throw new InvalidOperationException("No submitted view.");
                FrameRegistry.Global.Run(FramePhase.PostPresent);
                SeamFrame.Viewport(out var left, out var bottom, out var vw, out var vh);
                ref readonly var view = ref AlloyCamera.WorldView;
                DbCamera.Rect(world.Camera, left, bottom, vw, vh, SeamFrame.GuiScale,
                    out float x0, out float y0, out float cw, out float ch);
                log.Info($"CX camera viewport {x0},{y0},{cw},{ch}, world {view.X},{view.Y},{view.W},{view.H}.");
                if (x0 != 0 || y0 != 0 || cw != w || ch != h ||
                    view.X != 0 || view.Y != 0 || view.W != w || view.H != h || !view.Perspective ||
                    vk.Presents != 0 || vk.Faults != 0 || vk.HostFrameHeld)
                    throw new InvalidOperationException("Invalid offscreen view or target lifetime.");
                GuiUpscale.Ask(world.Camera, left, bottom, vw, vh, SeamFrame.GuiScale, out var up);
                foreach (var point in new[] { (w / 2, h / 2), (1, 1), (w - 1, h - 1) })
                {
                    if (!DbCamera.PickSegment(world.Camera, point.Item1, point.Item2, left, bottom, vw, vh,
                            in up, out var a, out var b) || a == b)
                        throw new InvalidOperationException("CX refused an in-view pick.");
                    var screen = DbCamera.MapToScreen(world.Camera, (a + b) * 0.5f, false,
                        left, bottom, vw, vh, SeamFrame.GuiScale);
                    if (!float.IsFinite(screen.LengthSquared()) || Math.Abs(screen.X - point.Item1) > 0.01f ||
                        Math.Abs(screen.Y - point.Item2) > 0.01f)
                        throw new InvalidOperationException($"CX pick {point} projected to {screen}.");
                }
            }
            return "CX viewport verified across two target changes";
        }
        finally { AlloyRenderer.ClosePreview(); }
    }
}
