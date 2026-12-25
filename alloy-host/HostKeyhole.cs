using CX.Alloy;
using CX.Alloy.Db;

namespace NWNAnalog.AlloyHost;

internal static unsafe partial class WorldShaderInputs
{
    internal static void HostKeyhole(DbId camera, int freeCamera, int cutscene, int enabled, int draw,
                                     double diameterA, double diameterB, double minZ)
    {
        if (CameraOwner is not { } input || input.Id != camera || !SceneDb.Cameras.Valid(camera))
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
    }
}
