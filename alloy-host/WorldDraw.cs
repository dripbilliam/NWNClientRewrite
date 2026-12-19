using CX.Alloy.Db;
using CX.Framework;
using CX.Graphics;
using CX.Graphics.Rhi;
using CX.Rhi;
using NWNAnalog.AlloyHost;

namespace CX.Alloy;

// NWNAnalog owns the window, viewport and camera. Run the same assembly's world
// pass directly, without starting the extender or installing game hooks.
public sealed unsafe partial class AlloyRenderer
{
    internal static long HostDraws => _vkc.Drawn;
    internal static long HostSkipped => _vkc.Skipped;
    // CX latches this diagnostic after a nonempty grass shadow flush.
    // Reset it on retirement so the next area must establish its own proof.
    internal static bool HostGrassCastLive => _vkGrass.CastLive;
    internal static void ClearHostGrassCast() => _vkGrass.CastLive = false;
    internal static int RenderWidth { get; private set; }
    internal static int RenderHeight { get; private set; }
    internal static VkBackend StartHost(ExtenderLog log)
    {
        _log = log;
        if (!Renderer.OnVulkan) throw new InvalidOperationException("Alloy Vulkan is not available.");
        PresentTarget.Attach(log);
        ScreenOwner.AttachWindowLog(log);
        SceneFeed.Attach(log);
        RenderSnapshot.Attach(log);
        new FramePump().Initialize(log);
        AttachWorldPasses(log);
        // Approved standalone startup exception. CX normally reads this setting
        // after nwmain's symbol checks, before building the vertex programs.
        _skinning = Renderer.OwnSkin.Boot;
        if (!Skinning) throw new InvalidOperationException("Alloy requires ownskin for the standalone world.");
        var vk = AlloyDevice.Vulkan(log) ?? throw new InvalidOperationException("Alloy refused the Vulkan device.");
        if (vk.Faults != 0) throw new InvalidOperationException("Alloy could not start Vulkan cleanly.");
        FramePump.Available = true;
        FrameDelta.Resolve(log);
        SeamDraw.Install(log);
        AlloyGate.Arm(log);
        if (!FrameRegistry.Global.Register(FramePhase.Start, 9, Mdl.ModelCache.Pump, "ModelCache.pump", log))
            throw new InvalidOperationException("CX refused model cache maintenance.");
        FrameRegistry.Global.Seal();
        if (!FrameRegistry.Global.Sealed || SeamDraw.Pass == null || DbFeed.Draw == null || !FrameDelta.Ready)
            throw new InvalidOperationException("CX frame services did not initialize.");
        _armed = true;
        return vk;
    }

    private static VkColourState? _dedicatedState;
    private static ImageId _dedicatedG0;

    // In an area with no point lights, the deferred light walk can return before
    // reading G0..2. Reflections and the post stack would then reuse those three
    // memory lanes while the writes are still live. Keep distinct images through
    // the next resize. All passes, formats and Vulkan hazard checks stay enabled.
    private static void KeepUnlitTargets(VkBackend vk, int width, int height, ExtenderLog log)
    {
        if (!VkEnsure(vk, width, height, log))
            throw new InvalidOperationException("Alloy could not allocate world targets.");
        var state = _vkc;
        if (ReferenceEquals(_dedicatedState, state) && _dedicatedG0.Equals(state.G0)) return;
        var g0 = VkTarget(vk, Format.Rgba32Ui, width, height, "Alloy dedicated g-buffer 0");
        var g1 = VkTarget(vk, Format.Rgba32Ui, width, height, "Alloy dedicated g-buffer 1");
        var g2 = VkTarget(vk, Format.Rg32Ui, width, height, "Alloy dedicated g-buffer 2");
        if (g0.IsNull || g1.IsNull || g2.IsNull)
        {
            vk.Destroy(g0); vk.Destroy(g1); vk.Destroy(g2);
            throw new InvalidOperationException("Alloy could not allocate separate G-buffer images.");
        }
        vk.Destroy(state.G0); vk.Destroy(state.G1); vk.Destroy(state.G2);
        state.G0 = g0;
        state.G1 = g1;
        state.G2 = g2;
        _dedicatedState = state;
        _dedicatedG0 = g0;
        log.Info($"Dedicated Alloy G-buffer at {width}x{height} for a frame without point lights.");
    }

    internal static string ShowInstalled(string keyPath, string resref, bool hidden = false)
    {
        int width = hidden ? 640 : 960, height = hidden ? 360 : 540, frames = hidden ? 3 : 120;
        var log = new ExtenderLog { Tap = Console.Error.WriteLine };
        try
        {
            var vk = StartHost(log);
            using var model = new InstalledScene(keyPath, resref);
            TexRegistry.StartPreview(model);
            using var window = new SecondaryWindow(width, height);
            window.Attach(vk, hidden);
            PresentTarget.Ensure(width, height);
            if (AlloyGate.Failed) throw new InvalidOperationException(AlloyGate.CapabilityReason);
            for (int i = 0; i < frames; ++i)
            {
                if (!window.Poll()) throw new OperationCanceledException("Preview window closed.");
                RecordPreview(vk, model, true, 1f / 60f);
                if (hidden && i == 0 &&
                    (ScreenOwner.Present(0) || ScreenOwner.Present(-1) || !vk.HostFrameHeld || vk.Presents != 0))
                    throw new InvalidOperationException("CX accepted a different window.");
                long before = vk.Presents;
                if (!ScreenOwner.Present(window.Handle) || AlloyGate.Failed || vk.Presents != before + 1)
                    throw new InvalidOperationException($"Alloy did not present frame {i}.");
                if (vk.Faults != 0) throw new InvalidOperationException($"Alloy reported {vk.Faults} Vulkan faults on frame {i}.");
                FrameRegistry.Global.Run(FramePhase.PostPresent);
                if (FrameSeq != i + 1 || FramePump.Presents != FrameSeq || vk.HostFrameHeld || !window.Poll())
                    throw new InvalidOperationException("CX did not finish the presented frame.");
            }
            if (resref.Equals("plc_i05", StringComparison.OrdinalIgnoreCase))
                EmitterSim.CheckBrazier();
            int textures = TexRegistry.CountOwners(checkLayers: true).Textures;
            return $"Alloy Vulkan {resref}.mdl | {width}x{height} | {textures} textures | {vk.Presents} presents on secondary display | {_vkc.Drawn} draws | {_vkc.Skipped} skipped";
        }
        finally
        {
            ClosePreview();
        }
    }

    internal static void ClosePreview()
    {
        try { TexRegistry.EndPreview(); }
        finally { AlloyDevice.Forget(); }
    }

    // Standalone probes have no outer game loop. Drive the same admission
    // points with a fixed time step and no extra elapsed time during loading.
    internal static ImageId RecordPreview(VkBackend vk, InstalledScene model,
                                          bool window, float delta)
    {
        bool simulate = window || delta > 0f;
        for (int attempt = 0; attempt < 1800; ++attempt)
        {
            if (TexRegistry.TexturesReady())
            {
                if (RequestWorld(vk, model.Scene, model.Camera, out var target, window, delta, simulate)) return target;
                delta = 0;
            }
            Thread.Sleep(1);
        }
        throw new TimeoutException("Alloy preview did not reach texture residency.");
    }

    internal static float HostDelta { get; private set; }

    // The native pass has now seen the active recipes, lights, halos and
    // particles. Leave the image unclaimed if a new owner is still loading.
    private static bool AdmitHostResources(DbId scene, DbId camera)
    {
        if (!TexRegistry.ReadyAfterFold())
        {
            Particles.InvalidatePtrs();
            return false;
        }
        var vk = AlloyDevice.VulkanMade ?? throw new InvalidOperationException("Missing Vulkan device.");
        if (LiveClient.FrameArea is { } area)
        {
            if (area.Scene != scene || area.Camera != camera)
                throw new InvalidOperationException("Stale area in the Alloy world pass.");
            VerifyHostCamera(camera);
            CasterPass.HostShadows.Record(scene, camera, SceneDb.SceneFocus[scene.Index], area.SunShadows);
        }
        else
        {
            if (TexRegistry.SessionSource is not InstalledScene)
                throw new InvalidOperationException("Missing area for the world view.");
            FrameInputs.AreaAmbient = SceneDb.SceneAmbient[scene.Index];
            FrameInputs.HasAreaAmbient = true;
        }
        RenderWidth = PostChain.RenderSize(PresentTarget.Width);
        RenderHeight = PostChain.RenderSize(PresentTarget.Height);
        if (Lighting.Deferred.V && FrameInputs.LightCount == 0)
            KeepUnlitTargets(vk, RenderWidth, RenderHeight, _log!);
        return true;
    }

    // One camera request from the application. CX owns the view, snapshot,
    // dirty lists, per-view dispatch, pass order, submission and frame clock.
    internal static bool RequestWorld(VkBackend vk, DbId scene, DbId camera, out ImageId target,
                                      bool window, float delta, bool simulate = true)
    {
        target = default;
        if (!AlloyGate.Alloy || AlloyGate.Failed || vk.HostFrameHeld || RenderSnapshot.Building.ViewCount != 0 ||
            DbFeed.ViewCount != 0 || (window && !vk.HostWindowAttached))
            throw new InvalidOperationException($"CX cannot accept a world view. {AlloyGate.Reason} {AlloyGate.CapabilityReason}");
        if (!float.IsFinite(delta) || delta < 0) throw new ArgumentOutOfRangeException(nameof(delta));
        HostDelta = delta;
        // The world camera owns a full Vulkan target. Supply its physical
        // rectangle on admission and resize, before CX snapshots this view.
        if (!SceneDb.Cameras.Valid(camera) || PresentTarget.Width <= 0 || PresentTarget.Height <= 0)
            throw new InvalidOperationException("Missing world camera or presentation target.");
        int c = camera.Index;
        if (SceneDb.CamViewX[c] != 0 || SceneDb.CamViewY[c] != 0 ||
            SceneDb.CamViewW[c] != PresentTarget.Width || SceneDb.CamViewH[c] != PresentTarget.Height)
            DbCamera.SetViewPort(camera, 0, 0, PresentTarget.Width, PresentTarget.Height);
        RenderSnapshot.RequestView(scene, camera);
        DbFeed.RequestView(scene, camera);
        var building = RenderSnapshot.Building;
        if (building.ViewCount != 1 || DbFeed.ViewCount != 1 || !building.Views[0].World ||
            !building.Views[0].Perspective || building.Views[0].Scene != scene || building.Views[0].Camera != camera)
            throw new InvalidOperationException("CX refused the world camera.");
        int waits = TexRegistry.LateTextureWaits;
        int resolves = PostChain.ResolveSeq, frames = FrameSeq;
        if (FramePump.Presents != frames) throw new InvalidOperationException("Unfinished CX frame.");
        if (simulate) EmitterSim.BeginHostStep(scene, delta);
        try { FrameRegistry.Global.Run(FramePhase.PrePresent); }
        finally { if (simulate) EmitterSim.EndHostStep(); }
        if (TexRegistry.LateTextureWaits != waits)
        {
            if (vk.HostFrameHeld || vk.AcquiredHostImage || PostChain.ResolveSeq != resolves ||
                FrameSeq != frames || FramePump.Presents != frames)
                throw new InvalidOperationException("Alloy recorded a frame during texture admission.");
            return false;
        }
        target = vk.ScreenNow;
        if (FrameSeq != frames || FramePump.Presents != unchecked(frames + 1) ||
            !vk.HostFrameHeld || target.IsNull || (window && !vk.AcquiredHostImage) ||
            PostChain.ResolveSeq != unchecked(resolves + 1) || AlloyGate.Failed || vk.Faults != 0 ||
            _vkc.Drawn <= 0 || _vkc.Skipped != 0)
            throw new InvalidOperationException($"Alloy drew {_vkc.Drawn}, skipped {_vkc.Skipped}. " +
                                                AlloyGate.CapabilityReason + DbPassNote());
        if (LiveClient.FrameArea != null)
        {
            CasterPass.HostShadows.VerifyRecorded();
            GrassField.HostRecorded();
        }
        return true;
    }
}

internal static partial class GpuGolden
{
    // Offscreen verification only. A live window presents its Vulkan image directly.
    internal static string CheckWorld(string keyPath, string resref, bool stream = false)
    {
        const int w = 640, h = 360;
        var log = new ExtenderLog { Tap = Console.Error.WriteLine };
        try
        {
            var vk = AlloyRenderer.StartHost(log);
            using var model = new InstalledScene(keyPath, resref);
            TexRegistry.StartPreview(model);
            // Alloy's post stack resolves to the screen owned by the device.
            // With no window, this is its native offscreen color attachment.
            PresentTarget.Ensure(w, h);
            if (AlloyGate.Failed) throw new InvalidOperationException(AlloyGate.CapabilityReason);
            BufferId read = vk.CreateBuffer(new BufferDesc(w * h * 4, BufferUse.CopyDst | BufferUse.CopySrc,
                MemoryKind.Device, "installed model readback"));
            if (read.IsNull) throw new InvalidOperationException("Offscreen allocation failed.");
            ImageId target = AlloyRenderer.RecordPreview(vk, model, false, 0f);
            if (stream)
            {
                // Draw the dormant brazier, then start its actual emitters.
                // A preload would make this first-use transition disappear.
                if (!vk.WaitSubmitted() || PostRead(vk, log, target, w, h, 4, read) == null)
                    throw new InvalidOperationException("Inactive brazier readback failed.");
                FrameRegistry.Global.Run(FramePhase.PostPresent);
                int dormant = TexRegistry.CountOwners().Textures;
                int previous = AlloyRenderer.FrameSeq, late = TexRegistry.LateTextureWaits;
                target = AlloyRenderer.RecordPreview(vk, model, false, .2f);
                int active = TexRegistry.CountOwners().Textures;
                if (active <= dormant || TexRegistry.LateTextureWaits <= late ||
                    AlloyRenderer.FrameSeq != previous || !TexRegistry.ReadyAfterFold())
                    throw new InvalidOperationException($"Expected first-use emitter atlas admission. Textures {dormant} to {active}, waits {late} to {TexRegistry.LateTextureWaits}, frame {previous} to {AlloyRenderer.FrameSeq}.");
                log.Info($"First-use particle test. Textures {dormant} to {active}, waits {late} to {TexRegistry.LateTextureWaits}, frame {previous} to {AlloyRenderer.FrameSeq}.");
            }
            var owned = TexRegistry.CountOwners(checkLayers: true);
            int textures = owned.Textures;
            log.Info($"Texture owners {owned.References}, {System.Text.Json.JsonSerializer.Serialize(TexRegistry.StreamingStats)}");
            if (!vk.WaitSubmitted()) throw new InvalidOperationException("World submit failed.");
            var pixels = PostRead(vk, log, target, w, h, 4, read)
                ?? throw new InvalidOperationException("World readback failed.");
            FrameRegistry.Global.Run(FramePhase.PostPresent);
            if (AlloyRenderer.FrameSeq != (stream ? 2 : 1) || FramePump.Presents != AlloyRenderer.FrameSeq)
                throw new InvalidOperationException("Unexpected CX frame count across texture admission.");
            if (stream) EmitterSim.CheckBrazier();
            vk.Destroy(read);
            if (vk.Faults != 0) throw new InvalidOperationException($"Alloy reported {vk.Faults} Vulkan faults during readback.");
            if (vk.ScreenFormat != Format.Bgra8) throw new InvalidDataException($"Unexpected screen format {vk.ScreenFormat}.");
            File.WriteAllBytes(Path.Combine(AppContext.BaseDirectory, "host-data", "world.bgra"), pixels);
            int changed = 0;
            for (int i = 0; i < pixels.Length; i += 4)
                if (Math.Abs(pixels[i] - pixels[0]) + Math.Abs(pixels[i+1] - pixels[1]) + Math.Abs(pixels[i+2] - pixels[2]) > 24)
                    ++changed;
            // Smoke check only. This catches a cleared image or a camera dominated by a light's radius.
            if (changed < w * h / 100 || changed > w * h * 95 / 100)
                throw new InvalidOperationException($"Unexpected image coverage ({changed} pixels).");
            return $"Alloy Vulkan {resref}.mdl | {w}x{h} | {textures} textures | {changed} pixels different from background";
        }
        finally
        {
            AlloyRenderer.ClosePreview();
        }
    }
}
