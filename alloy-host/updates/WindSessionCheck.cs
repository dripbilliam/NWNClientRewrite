using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static unsafe class WindSessionCheck
{
    private static readonly Vector3 Start = new(2, 2, -.34f);
    private static readonly Vector3 Moved = new(2.25f, 2, -.34f);

    private static int Sources(out Vector3 at, out float radius, out float duration, out float strength, out float left)
    {
        Span<Vector3> positions = stackalloc Vector3[2];
        Span<float> r = stackalloc float[2], d = stackalloc float[2], s = stackalloc float[2], l = stackalloc float[2];
        int count = AlloyWind.PointSources(positions, r, d, s, l);
        at = positions[0]; radius = r[0]; duration = d[0]; strength = s[0]; left = l[0];
        return count;
    }

    private static int Count => Sources(out _, out _, out _, out _, out _);

    private static readonly Vector3 Breeze = new(.25f, -.125f, .5f);

    private static void Reject<T>(Action action) where T : Exception
    {
        try { action(); }
        catch (T) { return; }
        throw new InvalidDataException("Invalid wind owner or input accepted.");
    }

    internal static void Bind(ExtenderLog log, DbId scene, DbId gui, DbId obj, nint world)
    {
        Reject<InvalidOperationException>(() => WindowInputs.BindWind(log, gui));
        WindowInputs.BindWind(log, scene);
        Reject<InvalidOperationException>(() => WindowInputs.BindWind(log, scene));
        Reject<InvalidOperationException>(() => WindowInputs.DetachClock());
        Reject<InvalidOperationException>(() => AlloyWind.ReleaseStandalone(gui));
        if (!AlloyWind.Owned || AlloyWind.StandaloneScene != scene || Count != 0 || AlloyWind.Base != default)
            throw new InvalidDataException("CX wind startup retained the preceding world.");

        // These are already the area's game units and radians. Check the
        // native sampler responds to each angle, without duplicating its math.
        Vector3 sample = new(1, 2, 0);
        Vector3 Sample(float yaw, float pitch)
        {
            AlloyWind.TuneStandalone(scene, Breeze, yaw, pitch);
            return AlloyWind.Wind(sample, .125f);
        }
        Vector3 straight = Sample(0, 0), yawed = Sample(1, 0), pitched = Sample(1, .5f);
        Reject<ArgumentException>(() => AlloyWind.TuneStandalone(gui, default, 0, 0));
        Reject<ArgumentException>(() => AlloyWind.TuneStandalone(scene, new(float.NaN), 0, 0));
        Reject<ArgumentException>(() => AlloyWind.TuneStandalone(scene, default, float.PositiveInfinity, 0));
        Reject<ArgumentException>(() => AlloyWind.TuneStandalone(scene, default, 0, float.NaN));
        if (straight == Vector3.Zero || straight == yawed || yawed == pitched || AlloyWind.Base != Breeze ||
            !float.IsFinite(pitched.LengthSquared()) || pitched != AlloyWind.Wind(sample, .125f))
            throw new InvalidDataException("CX did not consume or retain area wind tuning.");

        LiveArea.SetCreatureWind(obj, true);
        try
        {
            LiveArea.AnimateScene(world, .016f);
            if (Count != 0) throw new InvalidDataException("Stationary actor emitted wind.");
            LiveArea.PoseRoot(obj, Moved, Quaternion.Identity);
            LiveArea.AnimateScene(world, .016f);
            CheckSource(.25f);
            nint panel = SceneDb.SceneFacade[gui.Index];
            if (panel == 0 || Facade.SceneId(panel) != gui) throw new InvalidDataException("No live panel.");
            LiveArea.AnimateScene(panel, 1f);
            CheckSource(.25f);
            LiveArea.AnimateScene(world, .125f);
            CheckSource(.125f);
            LiveArea.AnimateScene(world, .125f);
            CheckSource(0f);
            LiveArea.AnimateScene(world, .016f);
            if (Count != 0 || AlloyWind.Point(Start) != default)
                throw new InvalidDataException("CX did not expire movement wind.");
            LiveArea.PoseRoot(obj, Start, Quaternion.Identity);
            LiveArea.AnimateScene(world, .016f);
            LiveArea.AnimateScene(world, .5f);
            if (Count != 0) throw new InvalidDataException("Return gust did not expire.");
            Console.WriteLine("CX wind movement=1 panel=unchanged lifetime=0.25 zero=live expired=True tuning=True");
        }
        finally { LiveArea.SetCreatureWind(obj, false); }
        LiveArea.PoseRoot(obj, Moved, Quaternion.Identity);
        LiveArea.AnimateScene(world, .016f);
        LiveArea.PoseRoot(obj, Start, Quaternion.Identity);
        if (Count != 0) throw new InvalidDataException("Disabled actor emitted wind.");
    }

    private static void CheckSource(float life)
    {
        int count = Sources(out var pos, out float radius, out float duration, out float strength, out float left);
        if (count != 1 || pos != Moved || radius != 1 || duration != .25f || strength != 2.5f ||
            MathF.Abs(left - life) > 1e-6f || AlloyWind.Point(Start).X >= 0)
            throw new InvalidDataException($"Expected one CX gust with {life} seconds, got {count} at {pos} with {left}.");
    }

    // Keep a fresh movement source alive through the actual presentation
    // path, including the worlds which exit during a loading hold.
    internal static void BeforeRemoval(DbId obj, nint world)
    {
        LiveArea.PoseRoot(obj, Start, Quaternion.Identity);
        LiveArea.SetCreatureWind(obj, true);
        LiveArea.AnimateScene(world, .016f);
        LiveArea.PoseRoot(obj, Moved, Quaternion.Identity);
        LiveArea.AnimateScene(world, .016f);
        CheckSource(.25f);
    }

    internal static void Camera(DbId camera) => WorldShaderInputs.HostCamera(camera, 1000, 0, Breeze);

    internal static void Presented(int frame, DbId scene, DbId camera)
    {
        if (frame == 0)
        {
            CheckSource(.25f);
            if (AlloyWind.Base != Breeze || AlloyRenderer.Rt.AreaWind != Breeze)
                throw new InvalidDataException("World fold lost the supplied wind.");
            AlloyWind.TuneStandalone(scene, default, 0, 0);
            WorldShaderInputs.HostCamera(camera, 1000, 0, default);
        }
        else if (frame == 1)
        {
            CheckSource(.25f - .016f);
            if (AlloyWind.Base != default || AlloyRenderer.Rt.AreaWind != default || AlloyRenderer.AreaWind() != default)
                throw new InvalidDataException("Calm world retained the previous wind.");
            LiveArea.AnimateScene(SceneDb.SceneFacade[scene.Index], .016f);
            CheckSource(.25f - 2 * .016f);
        }
        else if (frame == 2)
        {
            CheckSource(.25f - 2 * .016f);
            Console.WriteLine("CX wind present stepped=0.25 unticked=0.234 nextStep=0.218 calm=True");
        }
    }

    internal static void Release(DbId scene)
    {
        if (AlloyWind.StandaloneScene.IsNull) return;
        AlloyWind.ReleaseStandalone(scene);
        Reject<InvalidOperationException>(() => AlloyWind.ReleaseStandalone(scene));
        Reject<ArgumentException>(() => AlloyWind.TuneStandalone(scene, Breeze, 1, .5f));
        if (AlloyWind.Owned || Count != 0 || AlloyWind.Base != default || !AlloyWind.StandaloneScene.IsNull)
            throw new InvalidDataException("Wind state survived area retirement.");
        Console.WriteLine("CX wind released, late tuning refused.");
    }

    // A live installed creature must reach CX's movement check even in the
    // control. An uninitialized Gob would also produce zero point sources.
    internal static void Original(ExtenderLog log, HookService hooks, DbId obj, nint world)
    {
        if (!ViewKnobs.Wind.V || AlloyWind.Owned || Count != 0)
            throw new InvalidDataException("Expected wind enabled and no prior wind owner.");
        AlloyWind.Attach(log);
        AlloyWind.Install(log, hooks);
        LiveArea.SetCreatureWind(obj, true);
        try
        {
            Step(Start);
            Step(Moved);
            if ((SceneDb.ObjSeamFlags[obj.Index] & (uint)SeamFlag.Wind) == 0 ||
                SceneDb.ObjSeamWind[obj.Index] != 2.5f || AlloyWind.Owned || Count != 0)
                throw new InvalidDataException("Recheck upstream wind access for a moved creature.");
            Console.WriteLine($"CX wind original moved=True strength=2.5 owned={AlloyWind.Owned} sources={Count} {AlloyWind.Describe()}");
            Step(Start);
        }
        finally { LiveArea.SetCreatureWind(obj, false); }

        void Step(Vector3 pos)
        {
            LiveArea.PoseRoot(obj, pos, Quaternion.Identity);
            AlloyWind.Tick(0, .016f);
            ((delegate* unmanaged<nint, float, void>)SceneSlots.Table[5])(world, .016f);
            if (SceneDb.ObjSeamPrevPos[obj.Index] != pos)
                throw new InvalidDataException("The CX creature did not reach MovedGust.");
        }
    }
}
