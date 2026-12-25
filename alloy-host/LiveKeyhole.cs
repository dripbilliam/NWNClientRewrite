using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int KeyholeInputs(int generation, int freeCamera, int cutscene, int enabled, int draw,
                                    double diameterA, double diameterB, double minZ)
    {
        try
        {
            RequireOwner();
            if (_area == null || generation != _area.Generation ||
                WorldShaderInputs.CameraOwner is not { } input || input.Id != _area.Camera ||
                !SceneDb.Cameras.Valid(input.Id))
                throw new InvalidOperationException("Missing current CX camera for keyhole settings.");
            if ((uint)(freeCamera | cutscene | enabled | draw) > 1 ||
                !float.IsFinite((float)diameterA) || !float.IsFinite((float)diameterB) || !float.IsFinite((float)minZ))
                throw new InvalidDataException("Invalid keyhole settings.");
            input.Free = freeCamera != 0;
            input.Cutscene = cutscene != 0;
            input.Integers[8] = enabled;
            input.Integers[9] = draw;
            input.Floats[AlloyRenderer.KeyholeDiaA] = (float)diameterA;
            input.Floats[AlloyRenderer.KeyholeDiaB] = (float)diameterB;
            input.Floats[AlloyRenderer.KeyholeMinZ] = (float)minZ;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CheckKeyholeFrame(int generation, int expectedOpen)
    {
        try
        {
            var area = CurrentArea(generation, 0);
            if (_ui != 0 || _window != null || _timing != null || _vk!.Presents != 0 || (uint)expectedOpen > 1)
                throw new InvalidOperationException("Expected an offscreen camera check.");
            PresentTarget.Ensure(640, 360);
            area.SetLighting(0, false, true, new(.35f), new(.65f), new(.65f, .45f, 1), new(1, 1, 2));
            area.SetFog(new(.25f, .375f, .5f), .5f, 40, 70, .5f, 90);
            DrainEnvironmentUploads();
            area.PrepareCameraCheck();
            AlloyRenderer.RequestWorld(_vk, area.Scene, area.Camera, false, .05f);
            if (!_vk.WaitSubmitted() || _vk.HostFrameHeld || _vk.Presents != 0 || _vk.Faults != 0)
                throw new InvalidOperationException("Invalid keyhole view submission.");
            FrameRegistry.Global.Run(FramePhase.PostPresent);
            DrainEnvironmentUploads();
            var camera = new CX.Engine.Camera(SceneDb.CamFacade[area.Camera.Index]);
            int cuts = 0, actors = 0, tiles = 0;
            for (int k = 0; k < AlloyRenderer.OrderCount; k++)
            {
                int slot = AlloyRenderer.OrderSlot(k);
                int p = AlloyRenderer._oDbPart[slot];
                if (p < 0) continue;
                DbId owner = SceneDb.PartObj[p];
                if (!SceneDb.Objects.Valid(owner)) throw new InvalidDataException("Stale camera draw owner.");
                ObjFlag flags = SceneDb.ObjFlags[owner.Index];
                bool character = AlloyRenderer.SlotCreatureObj(slot) >= 0;
                if (character) actors++;
                if ((flags & ObjFlag.Tile) != 0) tiles++;
                if (SceneDb.PartDissolve[p] == 1) continue;
                if ((flags & (ObjFlag.Tile | ObjFlag.Static)) == 0 || character ||
                    SceneDb.PartDissolve[p] != 0 || AlloyRenderer._oBox[slot].Max.Z <= camera.KeyholeCut)
                    throw new InvalidDataException($"Unexpected CX dissolve on {flags} part {p}.");
                cuts++;
            }
            if (WorldShaderInputs.CameraOwner is not { } input || input.Id != area.Camera)
                throw new InvalidOperationException("Missing active keyhole input owner.");
            // Observe the raw lanes and CX's camera only in this offscreen check.
            // No live frame holds a second camera or reads back a shader table.
            area.KeyholeCheck = new
            {
                camera = input.Id.Value, client = EngineLink.InClient(), checks = SelfCheckGuard.Enabled,
                diameterA = input.Floats[AlloyRenderer.KeyholeDiaA],
                diameterB = input.Floats[AlloyRenderer.KeyholeDiaB],
                minZ = input.Floats[AlloyRenderer.KeyholeMinZ], cut = camera.KeyholeCut
            };
            _log!.Info($"CX keyhole state={camera.KeyholeState} cut={camera.KeyholeCut} tiles={tiles} " +
                $"dissolved={cuts} creatures={actors} follow={SceneDb.CamFollow[area.Camera.Index].Value} {DbKeyhole.Stats()}");
            if (camera.KeyholeState != expectedOpen || tiles == 0 ||
                (expectedOpen == 1 ? cuts == 0 || actors == 0 : cuts != 0))
                throw new InvalidDataException($"CX keyhole expected {expectedOpen}, got {camera.KeyholeState}, " +
                    $"{tiles} tiles, {cuts} dissolved, {actors} creature parts. {DbKeyhole.Stats()}");
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    internal object? KeyholeCheck { get; set; }

    internal void PrepareCameraCheck()
    {
        PreparePresentation(_playerId ?? 0, .05f);
        PresentCamera(0, Vector3.Zero);
    }
}
