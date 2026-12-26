using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Graphics;
using CX.Graphics.Rhi;
using CX.Rhi;

namespace NWNAnalog.AlloyHost;

// Headless regression only. Use the live catalog, placement ABI, scene and world pass.
// The test owns no window and cannot read or change a running game scene.
public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int StartOffscreenCheck(int shadowLights)
    {
        if (Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_OFFSCREEN_CHECK") != "1")
            return Fail(new InvalidOperationException("Offscreen test is not enabled."));
        // A test can reopen its own profile across processes. Never accept a
        // directory from the caller or open the player's normal CX profile.
        string? id = Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_OFFSCREEN_PROFILE_ID");
        if (id == null) return StartRenderer(0, true, shadowLights);
        if (!Guid.TryParseExact(id, "N", out var run))
            return Fail(new ArgumentException("Invalid offscreen test profile ID."));
        string profile = Path.Combine(Path.GetDirectoryName(typeof(Program).Assembly.Location)!,
            "host-data", "profile-checks", run.ToString("N"));
        return StartRenderer(0, true, shadowLights, profile);
    }

    [UnmanagedCallersOnly]
    public static int CheckTilePixels()
    {
        try
        {
            RequireOwner();
            if (_ui != 0 || _window != null || _area is not { Ready: true, Count: 2 } area)
                throw new InvalidOperationException("Expected the two-tile offscreen test area.");
            TilePixelCheck.Run(area, _vk!, _log!);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal static class TilePixelCheck
{
    private const int Width = 640, Height = 360;

    internal static void Run(LiveArea area, VkBackend vk, ExtenderLog log)
    {
        area.SetLighting(0, false, false, new(.65f), new(.35f), Vector3.UnitZ, new(1, 1, 2));
        area.SetFog(Vector3.Zero, 0, 40, 60, .5f, 80);
        SceneDb.SceneFocus[area.Scene.Index] = new(10, 5, 0);
        PresentTarget.Ensure(Width, Height);
        var left = TileBuild.CellPos(0, 0, 0);
        area.CheckActionMarkers(vk, log);
        int first = AlloyRenderer.FrameSeq;
        CheckFrame("initial", 2);
        LiveArea.ApplyTileTexture(area.Scene, left, "auditgreen");
        CheckFrame("shared", 1);
        ObjectReferencePixels.Run(area, vk, log);
        int lodFrames = AuthoredLodPixels.Run(area, vk, log);
        LiveArea.ApplyTileTexture(area.Scene, left, "");
        CheckFrame("cleared", 0);
        CheckAir(area, vk, log);
        area.DeleteTile(0);
        DbAnim.Settle();
        DbFeed.FoldFrame();
        CheckFrame("deleted", -1);
        if (AlloyRenderer.FrameSeq != first + 11 + lodFrames || vk.Presents != 0 || vk.HostFrameHeld || vk.Faults != 0)
            throw new InvalidOperationException("Unexpected frame or presentation state after tile checks.");

        void CheckFrame(string stage, int channel)
        {
            var pixels = ReadFrame(area, vk, new(10, 5, 18), Quaternion.Identity, 40);
            var path = Path.Combine(Path.GetDirectoryName(typeof(TilePixelCheck).Assembly.Location)!,
                                    "host-data", $"tile-{stage}.bgra");
            File.WriteAllBytes(path, pixels);
            // Look down -Z from 18 units up with 40 degrees vertical FOV.
            // Centres are 137 pixels either side of the screen midpoint.
            CheckPatch(Width / 2 - 137, channel);
            CheckPatch(Width / 2 + 137, 1);
            // The middle model is 2.5 units left and 2 up, then the
            // nested leaf is five units to its right. Both keep their own
            // textures through each root replacement and clear.
            foreach (int center in new[] { Width / 2 - 137, Width / 2 + 137 })
            {
                bool deleted = center < Width / 2 && channel < 0;
                CheckPatch(center - 69, deleted ? -1 : 0, Height / 2 - 55);
                CheckPatch(center + 69, deleted ? -1 : 2, Height / 2 - 55);
            }
            void CheckPatch(int x, int expected, int centerY = Height / 2)
            {
                Span<int> sum = stackalloc int[3];
                sum.Clear();
                int matches = 0;
                for (int y = centerY - 16; y < centerY + 16; ++y)
                for (int col = x - 16; col < x + 16; ++col)
                {
                    int p = (y * Width + col) * 4;
                    for (int c = 0; c < 3; ++c) sum[c] += pixels[p + c];
                    if (expected < 0)
                    {
                        if (pixels[p] + pixels[p+1] + pixels[p+2] < 24) ++matches;
                    }
                    else if (pixels[p + expected] > Math.Max(pixels[p + (expected + 1) % 3],
                                                       pixels[p + (expected + 2) % 3]) + 35) ++matches;
                }
                string result = $"{stage} x={x} y={centerY} RGB=({sum[2]/1024},{sum[1]/1024},{sum[0]/1024}) matches={matches}/1024";
                log.Info(result);
                if (matches < 1000) throw new InvalidDataException("Wrong tile output " + result);
            }
        }
    }

    // Exercise the CX settings on the installed scene through its regular DB pass.
    // Only observe the simulation here. The client has no atmosphere switch of its own.
    private static void CheckAir(LiveArea area, VkBackend vk, ExtenderLog log)
    {
        bool saved = Air.Enabled.V;
        try
        {
            Sample(false);
            Sample(true);
            Sample(false);
            log.Info("CX Air stopped, advanced and stopped again through the world pass.");
        }
        finally { Air.Enabled.Set(saved); }

        void Sample(bool enabled)
        {
            Air.Enabled.Set(enabled);
            float before = AirScene.Clock;
            ReadFrame(area, vk, new(10, 5, 18), Quaternion.Identity, 40, .02f);
            if (AirScene.On() != enabled || (enabled ? AirScene.Clock <= before : AirScene.Clock != before))
                throw new InvalidDataException($"CX Air enabled={enabled}, active={AirScene.On()}, clock={before}/{AirScene.Clock}.");
        }
    }

    // CX gates sun cascades on exterior views. LitShadow only selects local
    // lights. Confirm the control kept the same directional and ambient light.
    internal static (Vector3 Ambient, Vector3 Diffuse, Vector3 Direction) SunSample(bool interior)
    {
        if (FrameInputs.Interior != interior || !FrameInputs.HasSun || !FrameInputs.HasCamera ||
            !FrameInputs.HasAreaAmbient || !FrameInputs.HasAreaDiffuse ||
            CasterPass.CascadesFresh != !interior || (interior ? CasterPass.CascadeCount != 0 : CasterPass.CascadeCount <= 0))
            throw new InvalidOperationException($"Unexpected sun sample: interior={FrameInputs.Interior}, " +
                $"fresh={CasterPass.CascadesFresh}, cascades={CasterPass.CascadeCount}.");
        return (FrameInputs.AreaAmbient, FrameInputs.AreaDiffuse, FrameInputs.AreaDiffuseDir);
    }

    internal static byte[] ReadFrame(LiveArea area, VkBackend vk, Vector3 eye, Quaternion rotation, float fov,
                                     float delta = 0, Action? checkTextures = null, float guiScale = 1f, bool simulate = false)
    {
        area.CustomBar?.Publish();
        for (int i = 0; i < 1800; ++i)
        {
            if (!TexRegistry.TexturesReady()) { Thread.Sleep(1); continue; }
            checkTextures?.Invoke();
            area.SetCamera(eye, rotation, fov);
            area.PresentCamera(0, Vector3.Zero);
            var image = AlloyRenderer.RequestWorld(vk, area.Scene, area.Camera, false, delta, simulate, guiScale);
            if (!vk.WaitSubmitted() || vk.ScreenFormat != Format.Bgra8)
                throw new InvalidOperationException("Missing BGRA8 world output.");
            int width = PresentTarget.Width, height = PresentTarget.Height;
            var pixels = new byte[checked(width * height * 4)];
            var buffer = vk.CreateBuffer(new BufferDesc(pixels.Length, BufferUse.CopyDst, MemoryKind.Readback, "tile readback"));
            if (buffer.IsNull) throw new InvalidOperationException("Could not allocate tile readback.");
            try
            {
                using var commands = new CommandList("read CX tile output");
                commands.CopyImageToBuffer(new CopyToBufferCmd(image, new ImageRegion(0, 0, 0, 0), width, height, buffer, 0));
                if (!vk.Submit(commands) || !vk.WaitSubmitted() || !vk.ReadMapped(buffer, 0, pixels))
                    throw new InvalidOperationException("Tile readback failed.");
                FrameRegistry.Global.Run(FramePhase.PostPresent);
                return pixels;
            }
            finally { vk.Destroy(buffer); }
        }
        throw new TimeoutException("Tile textures did not become resident.");
    }
}
