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
            // Both live and standalone sessions drain before frame admission.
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
            TexRegistry.StartPreview(model);
            using var window = new SecondaryWindow(width, height);
            window.Attach(vk);
            if (!vk.Resize(width, height)) throw new InvalidOperationException("Alloy rejected the window size.");
            var commands = new CommandList("Alloy world", 4 << 20, log);
            for (int i = 0; i < frames; ++i)
            {
                if (!window.Poll()) throw new OperationCanceledException("Preview window closed.");
                RecordPreview(vk, commands, model, width, height, log, true, 1f / 60f);
                long before = vk.Presents;
                if (!vk.HoldForPresent(commands) || !vk.Present(1, log) || vk.Presents != before + 1)
                    throw new InvalidOperationException($"Alloy did not present frame {i}.");
                if (vk.Faults != 0) throw new InvalidOperationException($"Alloy reported {vk.Faults} Vulkan faults on frame {i}.");
                PostChain.Painted();
                FramePump.OnFrame();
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
    internal static ImageId RecordPreview(VkBackend vk, CommandList commands, InstalledScene model,
                                          int width, int height, ExtenderLog log, bool window, float delta)
    {
        bool simulate = window || delta > 0f;
        for (int attempt = 0; attempt < 1800; ++attempt)
        {
            if (TexRegistry.TexturesReady())
            {
                if (TryDrawHostFrame(vk, commands, model.Scene, model.Camera, width, height, log, out var target,
                                     window, delta: delta, simulate: simulate)) return target;
                delta = 0;
            }
            Thread.Sleep(1);
        }
        throw new TimeoutException("Alloy preview did not reach texture residency.");
    }

    internal static bool TryDrawHostFrame(VkBackend vk, CommandList commands, DbId scene, DbId camera,
                                         int width, int height, ExtenderLog log, out ImageId target, bool window,
                                         System.Numerics.Vector3? shadowFocus = null, LiveArea? live = null,
                                         float delta = 0f, LiveTiming? timing = null, bool simulate = true)
    {
        target = default;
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
            live?.FoldLighting(ref frame.Hoist);
            SceneFeed.TickFromView(scene, camera, in frame.Views[0], in frame.Hoist);
            // ReachFog can extend the camera projection during Publish. Keep
            // shadow culling and the visible world on the same published view.
            DbView = AlloyCamera.WorldView;
            DbCamera.SetViewVolume(camera, DbView);
            DbViewValid = true;
            DbPassScene = _dbPassScene = scene;
            PassGen++;
            if (simulate) EmitterSim.HostStep(scene, delta);
            if (!TexRegistry.ReadyAfterFold())
            {
                // Particle pointers are valid only for this capture. Preserve
                // the simulation and motion history across the skipped draw.
                if (simulate) Particles.InvalidatePtrs();
                return false;
            }

            // Jitter, last-frame visibility and motion vectors count recorded
            // frames. A rejected attempt must not move their frame number.
            ++_frameSeq;
            if (DbOrder() == 0) throw new InvalidOperationException("No world geometry in Alloy draw order.");
            DbLights.Walk(scene, in frame.Hoist);
            if (live == null)
            {
                FrameInputs.AreaAmbient = SceneDb.SceneAmbient[scene.Index];
                FrameInputs.HasAreaAmbient = true;
            }
            timing?.Acquire();
            target = vk.Screen();
            if (target.IsNull || (window && !vk.AcquiredHostImage))
                throw new InvalidOperationException("Could not acquire the Alloy Vulkan image.");
            timing?.Record();
            LatchFrameTarget();
            if (shadowFocus.HasValue) CasterPass.HostShadows.Record(scene, camera, shadowFocus.Value, live!.SunShadows);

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
            return true;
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
            if (!vk.Resize(w, h)) throw new InvalidOperationException("Offscreen screen allocation failed.");
            BufferId read = vk.CreateBuffer(new BufferDesc(w * h * 4, BufferUse.CopyDst | BufferUse.CopySrc,
                MemoryKind.Device, "installed model readback"));
            if (read.IsNull) throw new InvalidOperationException("Offscreen allocation failed.");
            var commands = new CommandList("installed model draw", 4 << 20, log);
            ImageId target = AlloyRenderer.RecordPreview(vk, commands, model, w, h, log, false, 0f);
            if (stream)
            {
                // Draw the dormant brazier, then start its actual emitters.
                // A preload would make this first-use transition disappear.
                if (!vk.Submit(commands) || PostRead(vk, log, target, w, h, 4, read) == null)
                    throw new InvalidOperationException("Inactive brazier readback failed.");
                PostChain.Painted();
                FramePump.OnFrame();
                int dormant = TexRegistry.CountOwners().Textures;
                int previous = AlloyRenderer.FrameSeq, late = TexRegistry.LateTextureWaits;
                target = AlloyRenderer.RecordPreview(vk, commands, model, w, h, log, false, .2f);
                int active = TexRegistry.CountOwners().Textures;
                if (active <= dormant || TexRegistry.LateTextureWaits <= late ||
                    AlloyRenderer.FrameSeq != previous + 1 || !TexRegistry.ReadyAfterFold())
                    throw new InvalidOperationException($"Expected first-use emitter atlas admission. Textures {dormant} to {active}, waits {late} to {TexRegistry.LateTextureWaits}, frame {previous} to {AlloyRenderer.FrameSeq}.");
                log.Info($"First-use particle test. Textures {dormant} to {active}, waits {late} to {TexRegistry.LateTextureWaits}, frame {previous} to {AlloyRenderer.FrameSeq}.");
                EmitterSim.CheckBrazier();
            }
            var owned = TexRegistry.CountOwners(checkLayers: true);
            int textures = owned.Textures;
            log.Info($"Texture owners {owned.References}, {System.Text.Json.JsonSerializer.Serialize(TexRegistry.StreamingStats)}");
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
            AlloyRenderer.ClosePreview();
        }
    }
}
