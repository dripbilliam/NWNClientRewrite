using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;

namespace CX.Alloy
{
    public sealed unsafe partial class AlloyRenderer
    {
        // The same constant indices consumed by UploadTargetShape and
        // UploadVanillaEnv. Keep the other lanes at their untouched defaults.
        private static readonly int[] TargetI = GC.AllocateArray<int>(TgtObjType + 1, pinned: true);
        private static readonly float[] TargetF = GC.AllocateArray<float>(TgtRange + 1, pinned: true);
        private static readonly float[] TargetV = GC.AllocateArray<float>(3, pinned: true);
        private static readonly Vector4[] TargetV4 = GC.AllocateArray<Vector4>(TgtColour + 1, pinned: true);
        private static DbId _targetCamera;

        internal static void BindWorldInputs(DbId camera)
        {
            if (!SceneDb.Cameras.Valid(camera) || DbKeyhole.Standalone != null ||
                _shaderConstI != null || _shaderConstF != null || _shaderConstV != null || _shaderConstV4 != null)
                throw new InvalidOperationException("Cannot bind a second set of camera inputs.");
            DbKeyhole.Standalone = new(camera, TargetI, TargetF);
            fixed (int* p = TargetI) _shaderConstI = p;
            fixed (float* p = TargetF) _shaderConstF = p;
        }

        internal static void UnbindWorldInputs(DbId camera)
        {
            if (DbKeyhole.Standalone?.Id != camera) return;
            ReleaseHostTarget();
            DbKeyhole.Standalone = null;
            _shaderConstI = null;
            _shaderConstF = null;
            Array.Clear(TargetI);
            Array.Clear(TargetF);
        }

        internal static void HostTarget(DbId camera, int type, int shape, int flags, int spell, int feat,
            Vector2 size, float range, Vector3 point, Vector4 colour)
        {
            if (!SceneDb.Cameras.Valid(camera) || (!_hostCamera.IsNull && camera != _hostCamera) ||
                (!_targetCamera.IsNull && camera != _targetCamera))
                throw new InvalidOperationException("Target preview requires the active Alloy player camera.");
            if (type == 0)
            {
                ReleaseHostTarget();
                return;
            }
            // Replacing a wearer can release the follow object just before
            // this call. The same area's camera reacquires it in Draw, before
            // any CX pass. With no new follow, HostCamera clears the target.
            bool attached = !_hostCamera.IsNull;
            DbId scene = SceneDb.CamScene[camera.Index];
            if (!SceneDb.Scenes.Valid(scene) || !SceneDb.SceneIsWorld[scene.Index] ||
                !OwnsWorldView(scene, camera) ||
                HasRuntime != attached || type < 0 || !float.IsFinite(size.LengthSquared()) || !float.IsFinite(range) ||
                !float.IsFinite(point.LengthSquared()) || !float.IsFinite(colour.LengthSquared()))
                throw new InvalidDataException("Invalid NWN target preview.");
            if (_targetCamera.IsNull)
            {
                if (DbKeyhole.Standalone?.Id != camera || _shaderConstV != null || _shaderConstV4 != null)
                    throw new InvalidOperationException("Target preview requires the live camera's shader constants.");
                fixed (float* p = TargetV) _shaderConstV = p;
                fixed (Vector4* p = TargetV4) _shaderConstV4 = p;
                _targetCamera = camera;
            }
            // Programs.TgtIntNames orders the four disposition bits, origin,
            // spell and feat identifiers after the shape.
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
            if (_targetCamera.IsNull) return;
            _shaderConstV = null;
            _shaderConstV4 = null;
            _targetCamera = default;
            Array.Clear(TargetI, TgtShape, TgtInts);
            Array.Clear(TargetF, TgtSizeX, TgtRange - TgtSizeX + 1);
            Array.Clear(TargetV);
            Array.Clear(TargetV4);
        }

        internal static object TargetStats => new
        {
            active = !_targetCamera.IsNull, type = TargetI[TgtObjType], shape = TargetI[TgtShape],
            spell = TargetI[TgtShape + 6], feat = TargetI[TgtShape + 7], origin = TargetI[TgtShape + 5],
            range = TargetF[TgtRange], sizeX = TargetF[TgtSizeX], sizeY = TargetF[TgtSizeY],
            x = TargetV[0], y = TargetV[1], z = TargetV[2],
            r = TargetV4[TgtColour].X, g = TargetV4[TgtColour].Y, b = TargetV4[TgtColour].Z, a = TargetV4[TgtColour].W
        };
    }
}

namespace NWNAnalog.AlloyHost
{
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
                AlloyRenderer.HostTarget(_area.Camera, type, shape, flags, spell, feat, new((float)sizeX, (float)sizeY),
                    (float)range, new((float)x, (float)y, (float)z), new((float)r, (float)g, (float)b, (float)a));
                return 0;
            }
            catch (Exception error) { return Fail(error); }
        }
    }
}
