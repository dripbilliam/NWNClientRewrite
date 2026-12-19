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
        DbFeed.Attach(log);
        DrawRecipe.Attach();
        SceneFeed.Attach(log);
        RenderSnapshot.Attach(log);
        RenderPasses.Register(log);
        PassRegistry.Global.Attach(log);
        FramePump.Deferred = static () =>
        {
            OwnedTextures.Drain();
            // Live sessions drain before admission so an unfinished asset
            // never consumes a swapchain image or steps a cycle twice.
            if (TexRegistry.SessionSource is not SessionCatalog) TexRegistry.Drain();
            PltColors.Upload();
            ContentTable.Upload();
            if (PltPalettes.Loaded) PltPalettes.Create();
        };
        RenderSnapshot.Fold = static _ =>
        {
            DbAnim.Settle();
            DbFeed.FoldFrame();
        };
        return AlloyDevice.Vulkan(log) ?? throw new InvalidOperationException("Alloy refused the Vulkan device.");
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

    internal static string ShowInstalled(string keyPath, string resref)
    {
        const int width = 960, height = 540, frames = 120;
        var log = new ExtenderLog { Tap = Console.Error.WriteLine };
        try
        {
            var vk = StartHost(log);
            using var model = new InstalledScene(keyPath, resref);
            int textures = TexRegistry.LoadPreview(model);
            using var window = new SecondaryWindow(width, height);
            window.Attach(vk);
            if (!vk.Resize(width, height)) throw new InvalidOperationException("Alloy rejected the window size.");
            var commands = new CommandList("Alloy world", 4 << 20, log);
            for (int i = 0; i < frames; ++i)
            {
                if (!window.Poll()) throw new OperationCanceledException("Preview window closed.");
                var target = vk.Screen();
                if (target.IsNull || !vk.AcquiredHostImage)
                    throw new InvalidOperationException("Alloy could not acquire the secondary window image.");
                DrawHostFrame(vk, commands, model.Scene, model.Camera, width, height, target, log, delta: 1f / 60f);
                long before = vk.Presents;
                if (!vk.HoldForPresent(commands) || !vk.Present(1, log) || vk.Presents != before + 1)
                    throw new InvalidOperationException($"Alloy did not present frame {i}.");
                if (vk.Faults != 0) throw new InvalidOperationException($"Alloy reported {vk.Faults} Vulkan faults on frame {i}.");
                PostChain.Painted();
                FramePump.OnFrame();
            }
            if (resref.Equals("plc_i05", StringComparison.OrdinalIgnoreCase))
                EmitterSim.CheckBrazier();
            return $"Alloy Vulkan {resref}.mdl | {width}x{height} | {textures} textures | {vk.Presents} presents on secondary display | {_vkc.Drawn} draws | {_vkc.Skipped} skipped";
        }
        finally
        {
            try { TexRegistry.ReleaseInstalled(); }
            finally { AlloyDevice.Forget(); }
        }
    }

    internal static void DrawHostFrame(VkBackend vk, CommandList commands, DbId scene, DbId camera,
                                       int width, int height, ImageId target, ExtenderLog log,
                                       System.Numerics.Vector3? shadowFocus = null, LiveArea? live = null,
                                       float delta = 0f)
    {
        if (!DbCamera.BuildView(camera, 0, 0, width, height, width, height, default, out var view)
            || !view.Valid || !view.Perspective)
            throw new InvalidOperationException("Invalid world camera.");
        var building = RenderSnapshot.Building;
        building.Views[building.ViewCount++] = new RenderSnapshot.ViewRec
        {
            Scene = scene, Camera = camera, World = true,
            View = view.View, Proj = view.Proj, X = view.X, Y = view.Y, W = view.W, H = view.H,
            Near = view.Near, Far = view.Far, Aspect = view.Aspect, Fovy = view.Fovy,
            DepthNear = view.DepthNear, DepthFar = view.DepthFar, Perspective = view.Perspective,
            CamPos = DbCamera.PosOf(camera), CamRot = DbCamera.RotOf(camera)
        };

        var frame = RenderSnapshot.Publish();
        try
        {
            ++_frameSeq;
            live?.FoldLighting(ref frame.Hoist);
            SceneFeed.TickFromView(scene, camera, in frame.Views[0], in frame.Hoist);
            // ReachFog can extend the camera projection during Publish. Keep
            // shadow culling and the visible world on the same published view.
            DbView = AlloyCamera.WorldView;
            DbCamera.SetViewVolume(camera, DbView);
            DbViewValid = true;
            DbPassScene = _dbPassScene = scene;
            PassGen++;
            if (DbOrder() == 0) throw new InvalidOperationException("No world geometry in Alloy draw order.");
            DbLights.Walk(scene, in frame.Hoist);
            if (live == null)
            {
                FrameInputs.AreaAmbient = SceneDb.SceneAmbient[scene.Index];
                FrameInputs.HasAreaAmbient = true;
            }
            LatchFrameTarget();
            if (shadowFocus.HasValue) CasterPass.HostShadows.Record(scene, camera, shadowFocus.Value, live!.SunShadows);
            if (live != null || delta > 0f) EmitterSim.HostStep(scene, delta);

            _inColourPass = true;
            int* display = stackalloc int[4];
            int* viewport = stackalloc int[4];
            if (!BeginOwnedFrame(display, viewport, out var f))
                throw new InvalidOperationException("Alloy refused the world frame. " + DbPassNote());
            RenderWidth = viewport[2];
            RenderHeight = viewport[3];
            DecalLayer.SetCamera(in f.Proj);
            VkFrameCamera(in f.View, in f.Proj);
            if (f.LightingOn && f.Perspective && Lighting.Deferred.V && AlloyLights.UploadedLights == 0)
                KeepUnlitTargets(vk, RenderWidth, RenderHeight, log);
            commands.Reset();
            if (!CullPassVk.Record(vk, commands, log, _dSrcVersion, _dSrcDirtyStart)
                || !VkRecordFrame(vk, commands, target, f.Vp, f.VpClean, f.View, f.Proj,
                                  viewport, display, f.Near, f.Far, f.LightingOn, f.Perspective, f.Groups, log))
                throw new InvalidOperationException("Alloy world recording failed.");
            if (shadowFocus.HasValue) CasterPass.HostShadows.VerifyRecorded();
            if (live != null) GrassField.HostRecorded();
            if (_vkc.Drawn <= 0 || _vkc.Skipped > 0 || AlloyGate.Failed)
                throw new InvalidOperationException($"Alloy drew {_vkc.Drawn} and skipped {_vkc.Skipped}. {AlloyGate.CapabilityReason}");
        }
        finally
        {
            _inColourPass = false;
            DbViewValid = false;
            RenderSnapshot.Release();
        }
    }
}

internal static partial class GpuGolden
{
    // Offscreen verification only. A live window presents its Vulkan image directly.
    internal static string CheckWorld(string keyPath, string resref)
    {
        const int w = 640, h = 360;
        var log = new ExtenderLog { Tap = Console.Error.WriteLine };
        try
        {
            var vk = AlloyRenderer.StartHost(log);
            using var model = new InstalledScene(keyPath, resref);
            int textures = TexRegistry.LoadPreview(model);
            // Alloy's post stack resolves to the screen owned by the device.
            // With no window, this is its native offscreen color attachment.
            if (!vk.Resize(w, h)) throw new InvalidOperationException("Offscreen screen allocation failed.");
            ImageId target = vk.Screen();
            BufferId read = vk.CreateBuffer(new BufferDesc(w * h * 4, BufferUse.CopyDst | BufferUse.CopySrc,
                MemoryKind.Device, "installed model readback"));
            if (target.IsNull || read.IsNull) throw new InvalidOperationException("Offscreen allocation failed.");
            var commands = new CommandList("installed model draw", 4 << 20, log);
            AlloyRenderer.DrawHostFrame(vk, commands, model.Scene, model.Camera, w, h, target, log);
            if (!vk.Submit(commands)) throw new InvalidOperationException("World submit failed.");
            var pixels = PostRead(vk, log, target, w, h, 4, read)
                ?? throw new InvalidOperationException("World readback failed.");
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
            try { TexRegistry.ReleaseInstalled(); }
            finally { AlloyDevice.Forget(); }
        }
    }
}
