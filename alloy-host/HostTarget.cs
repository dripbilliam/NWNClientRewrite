using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using static CX.Alloy.AlloyRenderer;

namespace NWNAnalog.AlloyHost;

internal static unsafe partial class WorldShaderInputs
{
    // The original GLRender tables live across spell changes. CX reads the
    // same integer and float lanes for DbKeyhole and the world uniforms.
    private static readonly int[] TargetI = GC.AllocateArray<int>(TgtObjType + 1, pinned: true);
    private static readonly float[] TargetF = GC.AllocateArray<float>(TgtRange + 1, pinned: true);
    private static readonly float[] TargetV = GC.AllocateArray<float>(3, pinned: true);
    private static readonly Vector4[] TargetV4 = GC.AllocateArray<Vector4>(TgtColour + 1, pinned: true);

    internal static void BindWorldInputs(DbId camera)
    {
        fixed (float* point = TargetV)
        fixed (Vector4* vectors = TargetV4)
            AlloyRenderer.AttachStandaloneShaderInputs(new(camera, TargetI, TargetF), point, vectors);
    }

    internal static void UnbindWorldInputs(DbId camera)
    {
        if (DbKeyhole.Standalone?.Id != camera) return;
        ReleaseHostCamera(camera);
        AlloyRenderer.ReleaseStandaloneShaderInputs(camera);
        Array.Clear(TargetI);
        Array.Clear(TargetF);
        Array.Clear(TargetV4);
    }

    internal static void HostTarget(DbId camera, int type, int shape, int flags, int spell, int feat,
        Vector2 size, float range, Vector3 point, Vector4 colour)
    {
        if (!SceneDb.Cameras.Valid(camera) || DbKeyhole.Standalone?.Id != camera)
            throw new InvalidOperationException("Target preview requires the active Alloy player camera.");
        if (type == 0)
        {
            ReleaseHostTarget();
            return;
        }
        // A new wearer can acquire this camera's follow in Draw. With no
        // follow the view submission clears the target before CX draws.
        DbId scene = SceneDb.CamScene[camera.Index];
        if (!SceneDb.Scenes.Valid(scene) || !SceneDb.SceneIsWorld[scene.Index] || !OwnsWorldView(scene, camera) ||
            type < 0 || !float.IsFinite(size.LengthSquared()) || !float.IsFinite(range) ||
            !float.IsFinite(point.LengthSquared()) || !float.IsFinite(colour.LengthSquared()))
            throw new InvalidDataException("Invalid NWN target preview.");
        _submittedFrame = null;
        // Programs.TgtIntNames orders four disposition flags, origin, spell and feat.
        TargetI[TgtShape] = shape;
        for (int bit = 0; bit < 5; ++bit) TargetI[TgtShape + 1 + bit] = (flags >> bit) & 1;
        TargetI[TgtShape + 6] = spell;
        TargetI[TgtShape + 7] = feat;
        TargetI[TgtObjType] = type;
        TargetF[TgtSizeX] = size.X;
        TargetF[TgtSizeY] = size.Y;
        TargetF[TgtRange] = range;
        TargetV4[TgtColour] = colour;
        point.CopyTo(TargetV);
    }

    private static void ReleaseHostTarget()
    {
        _submittedFrame = null;
        Array.Clear(TargetI, TgtShape, TgtInts);
        Array.Clear(TargetF, TgtSizeX, TgtRange - TgtSizeX + 1);
        Array.Clear(TargetV);
        TargetV4[TgtColour] = default;
    }

    internal static object TargetStats
    {
        get
        {
            DbId camera = DbKeyhole.Standalone?.Id ?? default;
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
