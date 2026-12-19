using System.Numerics;
using System.Runtime.InteropServices;
using System.Text;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Framework;
using CX.Graphics;
using CX.Graphics.Rhi;
using CX.Rhi;

namespace NWNAnalog.AlloyHost;

// Called on the game's main thread. Only the client's own lifecycle and raw
// game data cross the ABI. The live renderer and its SceneDb stay in process.
public static unsafe partial class LiveClient
{
    private static int _owner;
    private static nint _ui;
    private static string _error = "";
    private static StreamWriter? _file;
    private static ExtenderLog? _log;
    private static SessionCatalog? _resources;
    private static LiveArea? _area;
    internal static LiveArea? FrameArea => _area;
    private static VkBackend? _vk;
    private static SecondaryWindow? _window;
    private static LiveTiming? _timing;
    private static int _width, _height, _frames, _retired;
    private static long _areaStart;
    private static double _pendingDelta, _textureWorkMs;

    private static int Fail(Exception error)
    {
        _error = error.ToString();
        try { _file?.WriteLine(_error); } catch { }
        return 1;
    }

    private static void RequireOwner()
    {
        if (_owner != Environment.CurrentManagedThreadId || _vk == null)
            throw new InvalidOperationException("Alloy is not running on its owner thread.");
    }

    private static string Text(byte* value) => Marshal.PtrToStringUTF8((nint)value)
        ?? throw new ArgumentNullException(nameof(value));

    private static int Write(byte* dst, int capacity, string text)
    {
        if (dst == null || capacity <= 0) return 0;
        var buffer = new Span<byte>(dst, capacity);
        Encoding.UTF8.GetEncoder().Convert(text.AsSpan(), buffer[..^1], true, out _, out int count, out _);
        buffer[count] = 0;
        return count;
    }

    [UnmanagedCallersOnly]
    public static int LastError(byte* dst, int capacity) => Write(dst, capacity, _error);

    // Walk telemetry needs only the controlled joints. Reserve full scene
    // residency and shadow accounting for the phase boundaries.
    [UnmanagedCallersOnly]
    public static int PlayerSample(byte* dst, int capacity)
    {
        try
        {
            RequireOwner();
            var pose = _area?.ControlledPose(_frames) ?? throw new InvalidOperationException("No Alloy player.");
            return Write(dst, capacity, System.Text.Json.JsonSerializer.Serialize(pose));
        }
        catch (Exception error) { Fail(error); return 0; }
    }

    [UnmanagedCallersOnly]
    public static int Stats(byte* dst, int capacity)
    {
        try
        {
            var area = _area;
            var textures = TexRegistry.CountOwners();
            return Write(dst, capacity, System.Text.Json.JsonSerializer.Serialize(new
            {
                generation = area?.Generation ?? -1, tiles = area?.Count ?? 0, frames = _frames,
                catalog = _resources?.Stats, streaming = TexRegistry.StreamingStats, textureWorkMs = _textureWorkMs,
                presents = (_vk?.Presents ?? 0) - _areaStart, retired = _retired,
                draws = AlloyRenderer.HostDraws, skipped = AlloyRenderer.HostSkipped, faults = _vk?.Faults ?? 0,
                props = area?.PropCount ?? 0, propParts = area?.ResidentPropParts() ?? 0,
                actors = area?.ActorCount ?? 0, pieces = area?.ActorPieces ?? 0, actorParts = area?.ActorParts ?? 0,
                controlledPaletteRows = area?.ControlledPaletteRows(),
                plt = textures.Plts, actorMoves = area?.ActorMoves ?? 0,
                lookRequests = area?.LookRequests ?? 0, lookingActors = area?.LookingActors ?? 0,
                piecePlays = area?.PiecePlays ?? 0, playingActors = area?.PlayingActors ?? 0, controlled = area?.ControlledPose(_frames),
                grass = GrassField.HostStats(), targetPreview = AlloyRenderer.TargetStats, lighting = area?.LightStats(), particles = EmitterSim.HostStats, glow = HostGlow.Stats,
                placeableLights = area?.Lamps ?? 0, shadows = CasterPass.HostShadows.Stats,
                timing = _timing?.Snapshot(),
                lights = area == null ? 0 : FrameInputs.LightCount,
                localLights = area == null ? 0 : FrameInputs.LocalLightCount,
                shadowLights = area == null ? 0 : FrameInputs.LightsWithCube,
                renderWidth = AlloyRenderer.RenderWidth, renderHeight = AlloyRenderer.RenderHeight,
                textures = textures.Textures, textureReferences = textures.References, width = _width, height = _height
            }));
        }
        catch (Exception error) { Fail(error); return 0; }
    }

    [UnmanagedCallersOnly]
    public static int StartWindow(long hwnd)
    {
        try
        {
            if (_owner != 0 || hwnd == 0) throw new InvalidOperationException("The client needs one live game window.");
            _owner = Environment.CurrentManagedThreadId;
            _ui = (nint)hwnd;
            Environment.SetEnvironmentVariable("CX_MANAGED", typeof(LiveClient).Assembly.Location);
            var logs = Program.ConfigureDirectories();
            _file = new StreamWriter(Path.Combine(logs, $"live-{Environment.ProcessId}.log"), false)
                { AutoFlush = true };
            _log = new ExtenderLog { Tap = _file.WriteLine };
            _vk = AlloyRenderer.StartHost(_log);
            // Keep FSR as temporal AA while matching the game viewport pixel for pixel.
            Post.Scale.V = 1f;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int OpenAreaWithSource(int generation, int width, int height, double transition, int shadowLights,
                               int profile, delegate* unmanaged<byte*, int, byte**, int> read, delegate* unmanaged<byte*, int, int> kind,
                               delegate* unmanaged<byte*, int, nint, delegate* unmanaged<nint, byte*, int, byte*, void>, long> locate)
    {
        try
        {
            RequireOwner();
            if (_area != null || _resources != null) throw new InvalidOperationException("Retire the previous Alloy area before opening another.");
            if (shadowLights < 0) throw new ArgumentOutOfRangeException(nameof(shadowLights));
            if (profile is not (0 or 1)) throw new ArgumentOutOfRangeException(nameof(profile));
            var catalog = new SessionCatalog(read, kind, locate);
            _resources = catalog;
            TexRegistry.SessionSource = catalog;
            MtrFeed.Attach(_log!);
            catalog.InstallModels();
            InstalledPalettes.Load();
            _file!.WriteLine(PltPalettes.Note());
            CasterPass.HostShadows.Initialize(_log!, shadowLights);
            _areaStart = _vk!.Presents;
            _frames = 0;
            _pendingDelta = _textureWorkMs = 0;
            var timing = profile == 1 ? new LiveTiming(_vk) : null;
            _area = new LiveArea(catalog, generation, width, height, transition);
            GameGate.InModule = true;
            GrassField.HostBegin(_area.Scene, _log!);
            HostGlow.Begin(_area.Scene);
            FrameSnapshot.OwnNoise();
            _timing = timing;
            _file!.WriteLine($"Area generation {generation}, {width}x{height} tiles.");
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int PlaceTile(int generation, int index, byte* resref, int elevation, int orientation,
                                double r1, double g1, double b1, double r2, double g2, double b2)
    {
        try
        {
            RequireOwner();
            if (_area == null || generation != _area.Generation)
                throw new InvalidOperationException("Tile belongs to a different area.");
            _area.Tile(index, Text(resref), elevation, orientation,
                new((float)r1, (float)g1, (float)b1), new((float)r2, (float)g2, (float)b2));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int Camera(int generation, double x, double y, double z, double w,
                             double qx, double qy, double qz, double fovy)
    {
        try
        {
            RequireOwner();
            if (_area == null || _area.Generation != generation)
                throw new InvalidOperationException("Camera belongs to a different area.");
            _area.SetCamera(new((float)x, (float)y, (float)z), new((float)qx, (float)qy, (float)qz, (float)w), (float)fovy);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int Draw(int generation, int width, int height, double fx, double fy, double fz,
                           double delta, long controlled, int nowMs, double windX, double windY, double windZ)
    {
        LiveTiming? timing = null;
        try
        {
            RequireOwner();
            var area = _area;
            if (area == null || area.Generation != generation || !area.Ready) throw new InvalidOperationException("The current area is stale or incomplete.");
            if (!double.IsFinite(delta) || delta < 0) throw new ArgumentOutOfRangeException(nameof(delta));
            long start = System.Diagnostics.Stopwatch.GetTimestamp();
            bool ready = TexRegistry.TexturesReady();
            _textureWorkMs += System.Diagnostics.Stopwatch.GetElapsedTime(start).TotalMilliseconds;
            if (!ready)
            {
                if (_frames > 0) _pendingDelta += delta;
                return 2;
            }
            delta += _pendingDelta;
            _pendingDelta = 0;
            var vk = _vk!;
            timing = _timing;
            timing?.Begin();
            if (_window == null)
            {
                _window = new SecondaryWindow(width, height);
                _window.AttachBelow(vk, _ui);
            }
            else _window.PlaceBelow(width, height, false);
            if (width != _width || height != _height)
            {
                PresentTarget.Ensure(width, height);
                if (AlloyGate.Failed) throw new InvalidOperationException(AlloyGate.CapabilityReason);
                _width = width;
                _height = height;
            }
            timing?.Animation();
            area.ControlledId = checked((uint)controlled);
            area.PrepareProps();
            area.Animate((float)delta);
            HostGlow.Advance((float)delta);
            timing?.Camera();
            area.PresentCamera(nowMs, new Vector3((float)windX, (float)windY, (float)windZ));
            var focus = new Vector3((float)fx, (float)fy, (float)fz);
            SceneDb.SceneFocus[area.Scene.Index] = focus;
            timing?.Fold();
            if (!AlloyRenderer.RequestWorld(vk, area.Scene, area.Camera, out _, true, (float)delta))
            {
                // This attempt already advanced the scene. Only an early wait above banks its delta.
                timing?.Cancel();
                return 2;
            }
            timing?.Present();
            long previous = vk.Presents;
            if (!ScreenOwner.Present(_window.Handle) || AlloyGate.Failed || vk.Presents != previous + 1 || vk.Faults != 0)
                throw new InvalidOperationException($"Alloy failed to present frame {_frames}, {vk.Faults} Vulkan faults.");
            timing?.Presented();
            FrameRegistry.Global.Run(FramePhase.PostPresent);
            timing?.Window();
            _window.PlaceBelow(width, height, true);
            timing?.Complete();
            if (++_frames == 1)
                _file!.WriteLine($"Presented generation {area.Generation}, {area.Count} tiles, {AlloyRenderer.HostDraws} draws, {width}x{height}.");
            return 0;
        }
        catch (Exception error)
        {
            timing?.Cancel();
            return Fail(error);
        }
    }

    private static void ReleaseArea()
    {
        _window?.Hide();
        if (_area == null && _resources == null) return;
        try
        {
            if (_area == null) return;
            try { CasterPass.HostShadows.ReleaseArea(); }
            finally
            {
                try { HostGlow.End(_area.Scene); }
                finally
                {
                    try { EmitterSim.HostReset(); }
                    finally { _area.Dispose(); }
                }
            }
        }
        finally
        {
            _timing = null;
            _area = null;
            TexRegistry.EndCatalog();
            FrameSnapshot.ReleaseHostNoise();
            try { DbFeed.ModuleEdge(_log); }
            finally
            {
                if (ReferenceEquals(ModelCache.Source, _resources)) ModelCache.SetSource(null);
                _resources?.Dispose();
                _resources = null;
            }
            Programs.State.SpliceStale = true;
            TexRegistry.RetireCatalogTextures();
            // EndCatalog cleared the module gate. Release any remaining pages now.
            LightmapBake.ReleaseIdle();
            ++_retired;
        }
    }

    [UnmanagedCallersOnly]
    public static int Retire()
    {
        try { RequireOwner(); ReleaseArea(); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int Shutdown()
    {
        try
        {
            if (_owner == 0) return 0;
            if (_owner != Environment.CurrentManagedThreadId) throw new InvalidOperationException("Shutdown on wrong thread.");
            try { ReleaseArea(); }
            finally
            {
                try { _window?.Dispose(); }
                finally
                {
                    AlloyDevice.Forget();
                    _file?.Dispose();
                    _vk = null;
                    _window = null;
                    _file = null;
                    _owner = 0;
                }
            }
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}
