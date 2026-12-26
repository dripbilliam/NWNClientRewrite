using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Engine;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

// The installed check uses the client's native effect input, including the
// actual script-owned curve copy and its thread-bound release callback.
public static unsafe partial class LiveClient
{
    private static readonly Queue<(byte[] Data, NuiCurveOwner Reader)> LightInputs = new();

    [UnmanagedCallersOnly]
    public static int CheckLightInput(int generation, int serial, byte* declaration, nint owner,
        delegate* unmanaged<nint, int, float*, int> sample, delegate* unmanaged<nint, int> release)
    {
        try
        {
            if (generation != 1 || serial != LightInputs.Count + 1 || serial > 3 ||
                declaration == null || sample == null || release == null || owner == 0)
                throw new InvalidDataException("Invalid light input.");
            LightInputs.Enqueue((new ReadOnlySpan<byte>(declaration, 640).ToArray(),
                new NuiCurveOwner(owner, sample, release)));
            return 0;
        }
        catch (Exception error) { _fileError = error.ToString(); return 1; }
    }

    internal static void ClearLightInputs()
    {
        while (LightInputs.TryDequeue(out var input)) input.Reader.Dispose();
    }

    internal static void CheckLightShell(DbId obj)
    {
        var (data, reader) = LightInputs.Dequeue();
        using (reader)
        {
            nint shell = Facade.ObjectShell(obj);
            if (shell == 0 || Facade.ObjectId(shell) != obj || VisualXform.Size != data.Length ||
                EngineFn.LerpFloatRefresh != null || EngineFn.LerpFloatLerped != null ||
                Native.Sym(SymbolMap.YawPitchRoll) != 0)
                throw new InvalidDataException("Unexpected original executable access.");
            float scale = reader.Sample(0), yaw = reader.Sample(3), z = reader.Sample(8);
            reader.RequireValid();
            if (scale != 2.2f || yaw != 90f || z != 1.5f)
                throw new InvalidDataException("Missing source effect samples.");
            fixed (byte* src = data)
                ((delegate* unmanaged<nint, nint, void>)LiveArea.GobSlot(shell, 28))(shell, (nint)src);
            Vector3 p = default;
            var q = Quaternion.Identity;
            float s = 1;
            VisualXform.Adjust(shell, ref p, ref q, ref s, out bool lerping);
            if (!new ReadOnlySpan<byte>((void*)VisualXform.Of(shell), data.Length).SequenceEqual(data) ||
                p != Vector3.Zero || q != Quaternion.Identity || s != 1 || lerping)
                throw new InvalidDataException("Unbound CX visual reader unexpectedly active.");
            Console.WriteLine($"CX light input declared={data.Length} scale={scale} yaw={yaw} z={z} unbound=identity");
        }
    }
}