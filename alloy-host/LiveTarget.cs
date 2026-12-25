using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using static CX.Alloy.AlloyRenderer;

namespace NWNAnalog.AlloyHost;

internal static unsafe partial class WorldShaderInputs
{
    internal static object TargetStats
    {
        get
        {
            DbId camera = CameraOwner?.Id ?? default;
            int flags = 0;
            for (int bit = 0; bit < 5; ++bit) flags |= TargetI[TgtShape + 1 + bit] << bit;
            return new
            {
                camera = camera.Value, scene = SceneDb.Cameras.Valid(camera) ? SceneDb.CamScene[camera.Index].Value : 0u,
                uploaded = _submittedFrame is int frame && AlloyRenderer.TargetUploaded(frame, TargetI, TargetF, TargetV, TargetV4),
                active = TargetI[TgtObjType] != 0, type = TargetI[TgtObjType], shape = TargetI[TgtShape], flags,
                spell = TargetI[TgtShape + 6], feat = TargetI[TgtShape + 7], origin = TargetI[TgtShape + 5],
                range = TargetF[TgtRange], sizeX = TargetF[TgtSizeX], sizeY = TargetF[TgtSizeY],
                x = TargetV[0], y = TargetV[1], z = TargetV[2],
                r = TargetV4[TgtColour].X, g = TargetV4[TgtColour].Y, b = TargetV4[TgtColour].Z, a = TargetV4[TgtColour].W
            };
        }
    }
}

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int Target(int generation, int type, int shape, int flags, int spell, int feat,
        double sizeX, double sizeY, double range, double x, double y, double z, double r, double g, double b, double a)
    {
        try
        {
            RequireOwner();
            if (_area == null || _area.Generation != generation)
                throw new InvalidOperationException("Stale Alloy target generation.");
            WorldShaderInputs.HostTarget(_area.Camera, type, shape, flags, spell, feat, new((float)sizeX, (float)sizeY),
                (float)range, new((float)x, (float)y, (float)z), new((float)r, (float)g, (float)b, (float)a));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}
