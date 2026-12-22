using System.Numerics;
using System.Runtime.InteropServices;

namespace NWNAnalog.AlloyHost;

internal sealed unsafe partial class ChatConnection
{
    private readonly delegate* unmanaged<long, int> _effectRows;
    private readonly delegate* unmanaged<long, int, ushort, byte, int, byte*, byte*, byte*, int, int*, float*, int*, float*, int*, int> _effect;

    public int VisualEffectRows()
    {
        if (!ReferenceEquals(LiveClient.NuiAppearances(), this))
            throw new InvalidOperationException("Retired NUI effect table owner.");
        int count = _effectRows(View);
        if (count < -1) throw new InvalidOperationException("Invalid NUI effect table owner.");
        return count;
    }

    internal bool TryNuiEffect(int appearance, ushort row, byte part, bool mute,
        out string root, out string impact, out string head, out float? alpha, out Vector3? tint, out bool orient)
    {
        if (!ReferenceEquals(LiveClient.NuiAppearances(), this))
            throw new InvalidOperationException("Retired NUI effect owner.");
        if ((uint)appearance > ushort.MaxValue) throw new ArgumentOutOfRangeException(nameof(appearance));
        const int capacity = 128;
        byte* rootModel = stackalloc byte[capacity];
        byte* impactModel = stackalloc byte[capacity];
        byte* headModel = stackalloc byte[capacity];
        float* color = stackalloc float[3];
        float opacity;
        int hasAlpha, hasVector, oriented;
        int status = _effect(View, appearance, row, part, mute ? 1 : 0, rootModel, impactModel, headModel,
            capacity, &hasAlpha, &opacity, &hasVector, color, &oriented);
        if (status == 0)
        {
            root = impact = head = "";
            alpha = null;
            tint = null;
            orient = false;
            return false;
        }
        if (status != 1) throw new InvalidOperationException("Invalid or retired NUI effect input.");
        root = Marshal.PtrToStringUTF8((nint)rootModel)!;
        impact = Marshal.PtrToStringUTF8((nint)impactModel)!;
        head = Marshal.PtrToStringUTF8((nint)headModel)!;
        alpha = hasAlpha != 0 ? opacity : null;
        tint = hasVector != 0 ? new Vector3(color[0], color[1], color[2]) : null;
        orient = oriented != 0;
        return true;
    }
}
