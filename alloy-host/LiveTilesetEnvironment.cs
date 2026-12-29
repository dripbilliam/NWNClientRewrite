using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int TilesetEnvironment(int generation, byte* resref)
    {
        try
        {
            RequireOwner();
            if (_area == null || generation != _area.Generation || resref == null)
                throw new InvalidOperationException("Missing or stale area for tileset environment.");
            _area.TilesetEnvironment(MemoryMarshal.CreateReadOnlySpanFromNullTerminated(resref));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    // Drive the ordinary first view of this installed area. Only the stock
    // frame pass may choose, adopt or retry the tileset environment.
    [UnmanagedCallersOnly]
    public static int CheckEnvironmentFrame(int generation)
    {
        try
        {
            var area = CurrentArea(generation, 0);
            if (_ui != 0 || _window != null || _timing != null || _vk!.Presents != 0)
                throw new InvalidOperationException("Expected an offscreen environment check.");
            PresentTarget.Ensure(640, 360);
#if NWNANALOG_STANDALONE
            area.UpdateFogRange(40, 70, .5f, 90);
#else
            area.SetFog(new(.25f, .375f, .5f), .5f, 40, 70, .5f, 90);
#endif
            var focus = new Vector3(5f, 5f, 1f);
            if (!area.HasSubmittedCamera) area.SetCamera(focus + Vector3.UnitZ * 15, Quaternion.Identity, 45);
            area.AdvanceWorldScene(.05f, -1, 2, focus);
            DrainEnvironmentUploads();
            area.PreparePresentation(0, .05f);
            area.PresentCamera(0, Vector3.Zero);
            AlloyRenderer.RequestWorld(_vk, area.Scene, area.Camera, false, .05f);
            if (!_vk.WaitSubmitted() || _vk.HostFrameHeld || _vk.Presents != 0 || _vk.Faults != 0)
                throw new InvalidOperationException("Invalid offscreen environment frame.");
            FrameRegistry.Global.Run(FramePhase.PostPresent);
            area.CheckSubmittedSky(_log!);
            DrainEnvironmentUploads();
            _log!.Info($"Tileset generation {generation} CX {AlloyEnvMap.Describe()} " +
                       $"{DrawRecipe.WaterNote()} armed={AlloyRenderer._waterArmed}");
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    private static void DrainEnvironmentUploads()
    {
        for (int i = 0; !TexRegistry.TexturesReady(); ++i)
        {
            if (i >= 1800) throw new TimeoutException("Waiting for environment textures.");
            Thread.Sleep(1);
        }
    }
}

internal sealed partial class LiveArea
{
    private bool _tilesetSupplied;

    internal void TilesetEnvironment(ReadOnlySpan<byte> resref)
    {
        if (_tilesetSupplied || Count != 0)
            throw new InvalidOperationException("The tileset must be supplied once before its tiles.");
        if (resref.ContainsAnyInRange((byte)128, byte.MaxValue))
            throw new InvalidDataException("A tileset CResRef must be ASCII.");
        AlloyEnvMap.StandaloneTileSet(resref);
        _tilesetSupplied = true;
    }
}
