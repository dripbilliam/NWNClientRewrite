using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Engine;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    // Use the gameplay delta exactly once. A texture or presentation wait
    // must never be added to the world simulation clock.
    [UnmanagedCallersOnly]
    public static int AdvanceWorldScene(int generation, double delta, long controlled, int geometry,
        double focusX, double focusY, double focusZ)
    {
        try
        {
            var area = CurrentArea(generation, 0);
            // Only viewless, unfocused actor checks can step before the
            // first camera sample. Never classify terrain against a missing view.
            if (!area.HasSubmittedCamera && (_ui != 0 || focusX != 0 || focusY != 0 || focusZ != 0))
                throw new InvalidOperationException("Missing camera for the CX world step.");
            long start = _timing == null ? 0 : System.Diagnostics.Stopwatch.GetTimestamp();
            area.AdvanceWorldScene((float)delta, controlled, geometry,
                new((float)focusX, (float)focusY, (float)focusZ));
            _timing?.SceneStep(start);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    internal nint RequireSceneFacade()
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        if (!SceneDb.Scenes.Valid(Scene)) throw new InvalidOperationException("Inactive CX scene.");
        nint scene = SceneDb.SceneFacade[Scene.Index];
        if (scene == 0 || Facade.SceneId(scene) != Scene)
            throw new InvalidOperationException($"CX cannot own scene {Scene.Value} (SceneSize={SeamLayout.SceneSize}).");
        return scene;
    }

    internal unsafe void AdvanceWorldScene(float delta, long controlled, int geometry, Vector3 focus, bool nativeFollow = false)
    {
        if (!float.IsFinite(delta) || delta < 0 || !float.IsFinite(focus.LengthSquared()))
            throw new ArgumentException("Invalid scene step or focus.");
        if (!SceneDb.Cameras.Valid(Camera) || SceneDb.CamScene[Camera.Index] != Scene)
            throw new InvalidOperationException("Expected the current CX world camera before scene animation.");
        RequireCompleteActors();
        nint scene = RequireSceneFacade();
        if (((delegate* unmanaged<nint, int, byte>)SceneSlots.Table[23])(scene, geometry) == 0)
            throw new InvalidDataException($"CX refused geometry mode {geometry}.");
        var at = new Vec3 { X = focus.X, Y = focus.Y, Z = focus.Z };
        ((delegate* unmanaged<nint, Vec3*, void>)SceneSlots.Table[22])(scene, &at);
        SetPlayer(controlled);
        PrepareProps();
        if (!nativeFollow) FollowCameraTarget(controlled);
        StepScene(scene, delta);
    }

    private unsafe void StepScene(nint scene, float delta)
    {
        if (CX.Alloy.AlloyWind.StandaloneScene == Scene)
            CX.Alloy.AlloyWind.Tick(0, delta);
        ((delegate* unmanaged<nint, float, void>)SceneSlots.Table[5])(scene, delta);
        CheckActorEvents();
    }

    internal void Animate(float dt)
    {
        if (!float.IsFinite(dt) || dt < 0) throw new ArgumentOutOfRangeException(nameof(dt));
        RequireCompleteActors();
        StepScene(RequireSceneFacade(), dt);
    }

    private void FollowCameraTarget(long controlled)
    {
        SceneDb.CamFollow[Camera.Index] = (ulong)controlled <= uint.MaxValue &&
            _actors.TryGetValue((uint)controlled, out var body) && !body.IsItem && body.Posed ? body.Root : default;
    }

    private static unsafe void DestroyScene(DbId scene)
    {
        nint shell = SceneDb.SceneFacade[scene.Index];
        if (shell == 0 || Facade.SceneId(shell) != scene)
            throw new InvalidOperationException("Lost CX scene before retirement.");
        ((delegate* unmanaged<nint, void>)SceneSlots.Table[1])(shell);
    }
}
