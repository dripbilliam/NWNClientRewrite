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
    // Read-only evidence from the lit program's actual frame arena slice,
    // after VkLooseStage. A populated input table alone proves no upload.
    internal static bool TargetUploaded(int frame, int[] integers, float[] floats, float[] point,
                                        System.Numerics.Vector4[] vectors)
    {
        foreach (var program in _vkc.Progs)
        {
            if (program is not { Lit: true, LooseAt: >= 0 } || !program.HasKey ||
                program.LooseFrame != frame || program.LooseGen != _vkc.ArenaGen) continue;
            var loc = program.L.Feat;
            if (loc.TgtInt[0] < 0 || loc.TgtInt[TgtObjType - TgtShape] < 0 ||
                loc.TgtRangeL < 0 || loc.TgtWorldL < 0 || loc.TgtColL < 0) continue;
            bool Same<T>(int slot, T value) where T : unmanaged
            {
                if (slot < 0) return true; // This variant did not declare the optional lane.
                int offset = program.LooseAt + program.Members[slot].Offset;
                return _vkc.ArenaBytes.AsSpan(offset, sizeof(T)).SequenceEqual(
                    System.Runtime.InteropServices.MemoryMarshal.AsBytes(new ReadOnlySpan<T>(in value)));
            }
            for (int i = 0; i < TgtInts; ++i)
                if (!Same(loc.TgtInt[i], integers[TgtShape + i])) return false;
            return Same(loc.TgtSizeXL, floats[TgtSizeX]) && Same(loc.TgtSizeYL, floats[TgtSizeY]) &&
                   Same(loc.TgtRangeL, floats[TgtRange]) && Same(loc.TgtColL, vectors[TgtColour]) &&
                   Same(loc.TgtWorldL, new System.Numerics.Vector3(point[0], point[1], point[2]));
        }
        return false;
    }

    internal static long HostDraws => _vkc.Drawn;
    internal static long HostSkipped => _vkc.Skipped;
    // CX latches this diagnostic after a nonempty grass shadow flush.
    internal static bool HostGrassCastLive => _vkGrass.CastLive;
    internal static int RenderWidth { get; private set; }
    internal static int RenderHeight { get; private set; }
#if NWNANALOG_STANDALONE
    private static RendererSession? _rendererSession;
#endif

    internal static VkBackend StartHost(ExtenderLog log)
    {
        WindowInputs.Attach();
        try { return StartHostDevice(log); }
        catch
        {
#if NWNANALOG_STANDALONE
            try { AlloyDevice.Forget(); }
            finally
            {
                FramePump.Available = false;
                try { WindowInputs.Detach(); }
                finally { ReleaseRendererSession(); }
            }
#else
            WindowInputs.Detach();
#endif
            throw;
        }
    }

    private static VkBackend StartHostDevice(ExtenderLog log)
    {
        if (!Renderer.OnVulkan) throw new InvalidOperationException("Alloy Vulkan is not available.");
#if NWNANALOG_STANDALONE
        if (_rendererSession != null) throw new InvalidOperationException("CX renderer already started.");
        _rendererSession = new RendererSession(log);
        _rendererSession.Initialize();
#else
        PresentTarget.Attach(log);
        new FramePump().Initialize(log, null!);
        if (!AttachStandaloneWorldPasses(log))
            throw new InvalidOperationException("CX refused standalone renderer pass registration.");
        new SceneInputs().Initialize(log, null!);
#endif
        if (!Shadows.Enabled.Boot || Shadows.Stage.Boot < 4 || !Shadows.Gather.V ||
            !CasterPass.InitializeStandalone(log))
            throw new InvalidOperationException("CX refused the standalone shadow pass.");
#if !NWNANALOG_STANDALONE
        // Approved standalone startup exception. CX normally reads this setting
        // after nwmain's symbol checks, before building the vertex programs.
        _skinning = Renderer.OwnSkin.Boot;
        if (!Skinning) throw new InvalidOperationException("Alloy requires ownskin for the standalone world.");
#endif
        var vk = AlloyDevice.Vulkan(log) ?? throw new InvalidOperationException("Alloy refused the Vulkan device.");
        if (vk.Faults != 0) throw new InvalidOperationException("Alloy could not start Vulkan cleanly.");
        FramePump.Available = true;
#if !NWNANALOG_STANDALONE
        SeamDraw.Install(log);
        AlloyGate.ArmStandalone(log, static () =>
        {
            EngineLayout.RequireHostRuntimeLayout();
            EngineLayout.RequireParticleLayout();
        });
#endif
        if (!FrameRegistry.Global.Register(FramePhase.Start, 9, Mdl.ModelCache.Pump, "ModelCache.pump", log))
            throw new InvalidOperationException("CX refused model cache maintenance.");
        WindowInputs.BindGui(log);
#if NWNANALOG_STANDALONE
        new MovieService().Initialize(log, _rendererSession.Hooks);
#else
        new MovieService().Initialize(log, null!);
#endif
        if (FrameRegistry.Global.Names(FramePhase.PrePresent).Count(n => n == "Movie.frame") != 1 ||
            FrameRegistry.Global.Names(FramePhase.PostPresent).Count(n => n == "Movie.onscreen") != 1)
            throw new InvalidOperationException("Missing CX movie callbacks.");
        FrameRegistry.Global.EnableStandaloneCallbackGuard();
        FrameRegistry.Global.Seal();
        if (!FrameRegistry.Global.Sealed || SeamDraw.Pass == null || DbFeed.Draw == null || !FrameDelta.Ready)
            throw new InvalidOperationException($"CX frame startup refused. Registry sealed={FrameRegistry.Global.Sealed}, " +
                $"world pass={SeamDraw.Pass != null}, scene draw={DbFeed.Draw != null}, clock={FrameDelta.Ready} " +
                $"({FrameDelta.Missing}).");
        // CX starts its embedded-only shader worker on the first target.
        // Finish it before attaching any thread-bound session catalog.
        PresentTarget.Ensure(640, 360);
        if (AlloyGate.Failed) throw new InvalidOperationException(AlloyGate.CapabilityReason);
        JoinPrewarmCold(vk);
        return vk;
    }

    internal static string ShowInstalled(string keyPath, string resref, bool hidden = false)
    {
        int width = hidden ? 640 : 960, height = hidden ? 360 : 540, frames = hidden ? 3 : 120;
        using var resources = new CX.MdlCheck.KeyBif(keyPath);
        var log = new ExtenderLog { Tap = Console.Error.WriteLine };
        try
        {
            var vk = StartHost(log);
            using var model = new InstalledScene(resources, resref, log);
            TexRegistry.StartPreview(model);
            if (hidden)
            {
                // A preview that cannot fit the preferred display must still start. Never show this window.
                using var oversized = new SecondaryWindow(8192, 4096);
                if (oversized.Handle == 0 || oversized.Visible)
                    throw new InvalidOperationException("Invalid hidden oversized preview.");
            }
            using var window = new SecondaryWindow(width, height);
            window.Attach(vk, hidden);
            if (hidden)
            {
                bool refused = false;
                try { vk.AttachStandaloneWindow(window.Handle, 0); }
                catch (InvalidOperationException) { refused = true; }
                if (!refused || vk.StandaloneWindow != window.Handle || vk.StandaloneInterval != 1)
                    throw new InvalidOperationException("Duplicate window attach changed presentation ownership.");
            }
            PresentTarget.Ensure(width, height);
            if (AlloyGate.Failed) throw new InvalidOperationException(AlloyGate.CapabilityReason);
            for (int i = 0; i < frames; ++i)
            {
                if (!window.Poll()) throw new OperationCanceledException("Preview window closed.");
                RecordPreview(vk, model, true, 1f / 60f);
                if (hidden && i == 0)
                {
                    bool refused = false;
                    try { vk.StandaloneWindowResized(window.Handle); }
                    catch (InvalidOperationException) { refused = true; }
                    if (!refused || ScreenOwner.Present(0) || ScreenOwner.Present(-1) || !vk.HostFrameHeld || vk.Presents != 0)
                        throw new InvalidOperationException("CX accepted a mid-frame resize or a different window.");
                }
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
            return $"Alloy Vulkan {resref}.mdl | {width}x{height} | {textures} textures | {vk.Presents} presents on {window.DisplayDescription} | {_vkc.Drawn} draws | {_vkc.Skipped} skipped";
        }
        finally
        {
            ClosePreview();
        }
    }

    internal static void ClosePreview()
    {
        try { TexRegistry.EndPreview(); }
        finally { CloseDevice(); }
    }

#if NWNANALOG_STANDALONE
    private static void ReleaseRendererSession()
    {
        _rendererSession?.Dispose();
        _rendererSession = null;
    }
#endif

    internal static void CloseDevice()
    {
        try
        {
            try { MovieService.ReleaseStandalone(shutdown: true); }
            finally { AlloyDevice.Forget(); }
        }
        finally
        {
            FramePump.Available = false;
#if NWNANALOG_STANDALONE
            try { WindowInputs.Detach(); }
            finally { ReleaseRendererSession(); }
#else
            WindowInputs.Detach();
#endif
        }
    }

    // Standalone probes have no outer game loop. Drive the same admission
    // points with a fixed time step and no extra elapsed time during loading.
    internal static ImageId RecordPreview(VkBackend vk, InstalledScene model,
                                          bool window, float delta, float guiScale = 1f)
    {
        bool simulate = window || delta > 0f;
        for (int attempt = 0; attempt < 1800; ++attempt)
        {
            if (TexRegistry.TexturesReady())
                return RequestWorld(vk, model.Scene, model.Camera, window, delta, simulate, guiScale);
            Thread.Sleep(1);
        }
        throw new TimeoutException("Alloy preview did not reach texture residency.");
    }

    internal static ImageId RequestWorld(VkBackend vk, DbId scene, DbId camera,
                                         bool window, float delta, bool simulate = true, float guiScale = 1f)
    {
        if (!AlloyGate.Alloy || AlloyGate.Failed || vk.HostFrameHeld || RenderSnapshot.Building.ViewCount != 0 ||
            DbFeed.ViewCount != 0 || (window && !vk.HostWindowAttached))
            throw new InvalidOperationException($"CX cannot accept a world view. {AlloyGate.Reason} {AlloyGate.CapabilityReason}");
        if (!SceneDb.Cameras.Valid(camera)) throw new InvalidOperationException("Missing world camera.");
        if (LiveClient.FrameArea is { } current)
        {
            if (current.Scene != scene || current.Camera != camera)
                throw new InvalidOperationException("Stale area in the Alloy world pass.");
            GrassField.CheckStandaloneAtlases(scene);
        }
        else if (TexRegistry.SessionSource is not InstalledScene)
            throw new InvalidOperationException("Missing area for the world view.");
        // The stock world camera inherits the frame viewport from CX.
        WindowInputs.Publish(guiScale, delta);
        if (LiveClient.FrameArea != null)
        {
            nint view = SceneDb.CamFacade[camera.Index];
            if (view == 0 || Seam.Facade.CameraId(view) != camera)
                throw new InvalidOperationException("Missing live CX camera.");
            // CX RenderScene owns view registration and the keyhole decision.
            ((delegate* unmanaged<nint, void>)Seam.CameraSlots.Table[3])(view);
        }
        else
        {
            // The command-line InstalledScene has no live player or camera facade.
            RenderSnapshot.RequestView(scene, camera);
            DbFeed.RequestView(scene, camera);
        }
        var building = RenderSnapshot.Building;
        if (building.ViewCount != 1 || DbFeed.ViewCount != 1 || !building.Views[0].World ||
            !building.Views[0].Perspective || building.Views[0].Scene != scene || building.Views[0].Camera != camera)
            throw new InvalidOperationException("CX refused the world camera.");
        if (LiveClient.LoadingActive) LiveClient.RequestLoadingView();
        int resolves = PostChain.ResolveSeq, frames = FrameSeq;
        if (FramePump.Presents != frames) throw new InvalidOperationException("Unfinished CX frame.");
        if (LiveClient.FrameArea != null) CasterPass.ShadowObservation.BeforeView();
        if (simulate) EmitterSim.BeginHostStep(scene, delta);
        try { FrameRegistry.Global.Run(FramePhase.PrePresent); }
        finally { if (simulate) EmitterSim.EndHostStep(); }
        RenderWidth = _vkc.W;
        RenderHeight = _vkc.H;
        var target = vk.ScreenNow;
        if (FrameSeq != frames || FramePump.Presents != unchecked(frames + 1) ||
            !vk.HostFrameHeld || target.IsNull || (window && !vk.AcquiredHostImage) ||
            PostChain.ResolveSeq != unchecked(resolves + 1) || AlloyGate.Failed || vk.Faults != 0 ||
            _vkc.Drawn <= 0 || _vkc.Skipped != 0)
            throw new InvalidOperationException($"Alloy drew {_vkc.Drawn}, skipped {_vkc.Skipped}. " +
                                                AlloyGate.CapabilityReason + DbPassNote());
        if (LiveClient.FrameArea != null)
        {
            WorldShaderInputs.VerifyHostCamera(camera);
            CasterPass.ShadowObservation.VerifyRecorded(camera);
            GrassField.HostRecorded();
        }
        return target;
    }
}

internal static partial class GpuGolden
{
    // Offscreen verification only. A live window presents its Vulkan image directly.
    internal static string CheckWorld(string keyPath, string resref, bool stream = false)
    {
        const int w = 640, h = 360;
        using var resources = new CX.MdlCheck.KeyBif(keyPath);
        var log = new ExtenderLog { Tap = Console.Error.WriteLine };
        try
        {
            var vk = AlloyRenderer.StartHost(log);
            using var model = new InstalledScene(resources, resref, log);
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
                int previous = AlloyRenderer.FrameSeq;
                target = AlloyRenderer.RecordPreview(vk, model, false, .2f);
                if (!vk.WaitSubmitted() || vk.Faults != 0 || AlloyRenderer.FrameSeq != previous)
                    throw new InvalidOperationException("First-use emitter submission failed.");
                FrameRegistry.Global.Run(FramePhase.PostPresent);
                if (TexRegistry.OwnersReady())
                    throw new InvalidOperationException("The inactive brazier did not request an atlas on first use.");
                target = AlloyRenderer.RecordPreview(vk, model, false, .01f);
                int active = TexRegistry.CountOwners().Textures;
                if (active <= dormant || AlloyRenderer.FrameSeq != previous + 1 || !TexRegistry.OwnersReady())
                    throw new InvalidOperationException($"Missing emitter atlas after CX streaming. Textures {dormant} to {active}.");
                log.Info($"First-use particle test. Textures {dormant} to {active}, frame {previous} to {AlloyRenderer.FrameSeq}.");
            }
            var owned = TexRegistry.CountOwners(checkLayers: true);
            int textures = owned.Textures;
            log.Info($"Texture owners {owned.References}, {System.Text.Json.JsonSerializer.Serialize(TexRegistry.StreamingStats)}");
            if (!vk.WaitSubmitted()) throw new InvalidOperationException("World submit failed.");
            var pixels = PostRead(vk, log, target, w, h, 4, read)
                ?? throw new InvalidOperationException("World readback failed.");
            FrameRegistry.Global.Run(FramePhase.PostPresent);
            if (AlloyRenderer.FrameSeq != (stream ? 3 : 1) || FramePump.Presents != AlloyRenderer.FrameSeq)
                throw new InvalidOperationException("Unexpected CX frame count across texture admission.");
            if (stream)
            {
                EmitterSim.CheckBrazier();
                // The client setting controls drawing only. The same installed scene
                // must keep simulating while hidden and draw again without reloading.
                int atlasCount = TexRegistry.CountOwners().Textures;
                foreach (int enabled in new[] { 0, 1 })
                {
                    LiveClient.ApplyParticleOptions(enabled, -1);
                    var image = AlloyRenderer.RecordPreview(vk, model, false, .01f);
                    if (!vk.WaitSubmitted() || PostRead(vk, log, image, w, h, 4, read) == null)
                        throw new InvalidOperationException("Particle preference readback failed.");
                    FrameRegistry.Global.Run(FramePhase.PostPresent);
                    log.Info("Particle preference " + System.Text.Json.JsonSerializer.Serialize(EmitterSim.HostStats));
                    if (Particles.VkOn != (enabled != 0) || EmitterSim.HostParticleCount <= 0 ||
                        (enabled == 0 && AlloyRenderer.HostParticleGroups != 0) ||
                        TexRegistry.CountOwners().Textures != atlasCount)
                        throw new InvalidOperationException("Unexpected CX particle visibility, simulation or atlas lifetime.");
                    if (enabled != 0) EmitterSim.CheckBrazier();
                }
            }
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
