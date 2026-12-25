using System.Numerics;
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

#if NWNANALOG_STANDALONE
    internal static AlloyRenderer.ShaderCamera? CameraOwner => AlloyRenderer.StandaloneShaderCamera;
#else
    internal static DbKeyhole.StandaloneCamera? CameraOwner => DbKeyhole.Standalone;
#endif

    internal static void BindWorldInputs(DbId camera)
    {
#if NWNANALOG_STANDALONE
        AlloyRenderer.AttachStandaloneShaderInputs(new(camera, TargetI, TargetF, TargetV, TargetV4));
#else
        fixed (float* point = TargetV)
        fixed (Vector4* vectors = TargetV4)
            AlloyRenderer.AttachStandaloneShaderInputs(new(camera, TargetI, TargetF), point, vectors);
#endif
    }

    internal static void UnbindWorldInputs(DbId camera)
    {
        if (CameraOwner?.Id != camera) return;
        ReleaseHostCamera(camera);
        AlloyRenderer.ReleaseStandaloneShaderInputs(camera);
        Array.Clear(TargetI);
        Array.Clear(TargetF);
        Array.Clear(TargetV4);
    }

    internal static void HostTarget(DbId camera, int type, int shape, int flags, int spell, int feat,
        Vector2 size, float range, Vector3 point, Vector4 colour)
    {
        if (!SceneDb.Cameras.Valid(camera) || CameraOwner?.Id != camera)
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
}
