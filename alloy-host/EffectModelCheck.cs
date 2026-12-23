using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Graphics.Rhi;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int CheckEffectPixels(int generation, int serial)
    {
        try
        {
            var area = CurrentArea(generation, 0);
            if (_ui != 0 || _window != null || _timing != null || _vk!.Presents != 0 || area.Count != 2 ||
                Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_OFFSCREEN_CHECK") != "1")
                throw new InvalidOperationException("Expected the two-tile offscreen effect check.");
            area.CheckEffectPixels(_vk, _log!, serial);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    internal void CheckEffectPixels(VkBackend vk, ExtenderLog log, int serial)
    {
        var obj = EffectObject(serial);
        int i = obj.Index;
        nint shell = Facade.ObjectShell(obj);
        var point = new Vector3(6, 5, 1.25f);
        if (SceneDb.ObjScene[i] != Scene || !SceneDb.ObjAttachTo[i].IsNull || SceneDb.ObjPos[i] != point ||
            SceneDb.ObjModel[i]?.Name != "vdr_eleshield" ||
            DbAnim.GetAnimation(obj, "duration", out float time, out float length) == 0 ||
            MathF.Abs(time - .2f) > .001f || MathF.Abs(length - 1) > .001f)
            throw new InvalidDataException("Expected the playing elemental shield in the Wizard area.");

        PresentTarget.Ensure(640, 360);
        var target = point + .8f * Vector3.UnitZ;
        var ray = Vector3.Normalize(new Vector3(0, -1, .75f));
        var camera = Quaternion.CreateFromRotationMatrix(Matrix4x4.CreateWorld(Vector3.Zero, -ray, Vector3.UnitZ));
        byte[] Frame(float dt)
        {
            // ReadFrame requests a non-simulating view. Bind the ordinary world
            // emitter clock here so the original CX emitter pass runs as well.
            PreparePresentation(ControlledId, 0);
            EmitterSim.BeginHostStep(Scene, dt);
            try { return TilePixelCheck.ReadFrame(this, vk, target + ray * 4.7f, camera, 40, dt); }
            finally { EmitterSim.EndHostStep(); }
        }
        byte[] Settled()
        {
            AlloyRenderer.CameraCut();
            for (int n = 0; n < 3; ++n) Frame(0);
            return Frame(0);
        }
        void Show(bool visible)
        {
            EffectPose(serial, point, Quaternion.Identity, 1, visible, GroundMarker, 0, 0, "", 0);
            if (EffectObject(serial) != obj || Facade.ObjectShell(obj) != shell ||
                SceneDb.ObjScene[i] != (visible ? Scene : default))
                throw new InvalidOperationException("The effect changed owner or failed to change visibility.");
        }

        // The caller has advanced the scene by .2 seconds since starting the
        // clip. Submit that elapsed time to the render-side emitters once.
        for (int n = 0; n < 4; ++n) Frame(.05f);
        var shown = Settled();
        int particles = EmitterSim.HostParticleCount;
        byte[] hidden, control;
        try
        {
            Show(false);
            hidden = Settled();
            control = Frame(0);
        }
        finally { Show(true); }
        var restored = Settled();

        // Sample the central shield footprint at the identical physical view.
        // Two hidden frames measure residual per-frame noise in the same patch.
        static int Changed(byte[] a, byte[] b)
        {
            int count = 0;
            for (int y = 68; y < 292; ++y)
            for (int x = 212; x < 428; ++x)
            {
                int p = (y * 640 + x) * 4;
                if (Math.Abs(a[p] - b[p]) + Math.Abs(a[p+1] - b[p+1]) + Math.Abs(a[p+2] - b[p+2]) > 60)
                    ++count;
            }
            return count;
        }
        int before = Changed(shown, hidden), noise = Changed(hidden, control), after = Changed(restored, control);
        log.Info($"CX elemental shield changed pixels visible={before} hidden={noise} restored={after} particles={particles}");
        if (before <= noise + 16 || after <= noise + 16 || vk.Presents != 0 || vk.Faults != 0 || vk.HostFrameHeld ||
            SceneDb.ObjPos[i] != point || DbAnim.GetAnimation(obj, "duration", out float final, out _) == 0 || final != time)
            throw new InvalidDataException($"Invalid elemental shield comparison {before}/{noise}/{after}.");
    }
}
