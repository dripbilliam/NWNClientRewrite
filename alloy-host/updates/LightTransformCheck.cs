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

    private static readonly Dictionary<int, Queue<(byte[] Data, NuiCurveOwner Reader)>> MirroredInputs = [];

    [UnmanagedCallersOnly]
    public static int CheckLightInput(int generation, int serial, byte* declaration, nint owner,
        delegate* unmanaged<nint, int, float*, int> sample, delegate* unmanaged<nint, int> release)
    {
        try
        {
            if (declaration == null || sample == null || release == null || owner == 0)
                throw new InvalidDataException("Invalid light input.");
            var inputs = LightInputs;
            if (generation == 2 && serial > 0)
            {
                if (!MirroredInputs.TryGetValue(serial, out inputs)) MirroredInputs[serial] = inputs = new();
                if (inputs.Count >= 4) throw new InvalidDataException("Unexpected mirror admission.");
            }
            else if (generation != 1 || serial != LightInputs.Count + 1 || serial > 6)
                throw new InvalidDataException("Invalid light serial.");
            inputs.Enqueue((new ReadOnlySpan<byte>(declaration, 640).ToArray(),
                new NuiCurveOwner(owner, sample, release)));
            return 0;
        }
        catch (Exception error) { _fileError = error.ToString(); return 1; }
    }

    internal static void ClearLightInputs()
    {
        while (LightInputs.TryDequeue(out var input)) input.Reader.Dispose();
        foreach (var queue in MirroredInputs.Values)
            while (queue.TryDequeue(out var physical)) physical.Reader.Dispose();
        MirroredInputs.Clear();
    }

    internal static bool AllMirrorInputsUsed => MirroredInputs.Count == 2 && MirroredInputs.Values.All(q => q.Count == 0);

    internal static NuiCurveOwner BindMirror(DbId rider, CX.Services.Nui.NuiSourceEffect input)
    {
        var (data, owner) = MirroredInputs[input.Id].Dequeue();
        try
        {
            if (input.Count != 1 || input.FirstScope != 0 || !data.AsSpan().SequenceEqual(input.Declared))
                throw new InvalidDataException("CX selected the wrong effect declaration.");
            nint shell = Facade.ObjectShell(rider);
            fixed (byte* bytes = data) owner.Bind(shell, (nint)bytes);
            if (ObjectBridge.ObjectVisualScale!(rider) != 1.125f || VisualXform.AnimSpeed(shell) != 1.25f)
                throw new InvalidDataException("The mounted effect did not receive its native transform.");
            owner.RequireValid();
            return owner;
        }
        catch { owner.Dispose(); throw; }
    }

    internal static NuiCurveOwner CheckLightShell(DbId obj, DbId sibling)
    {
        var (data, reader) = LightInputs.Dequeue();
        try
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
            fixed (byte* src = data) reader.Bind(shell, (nint)src);
            var (other, second) = LightInputs.Dequeue();
            using (second)
            {
                nint peer = Facade.ObjectShell(sibling);
                fixed (byte* src = other) second.Bind(peer, (nint)src);
                try
                {
                    VisualXform.BindPreview(shell, second.Sample);
                    throw new InvalidDataException("Duplicate effect reader accepted.");
                }
                catch (InvalidOperationException e) when (e.Message == "Duplicate visual transform owner.") { }
                try
                {
                    VisualXform.ReleasePreview(shell, second.Sample);
                    throw new InvalidDataException("Wrong owner released the live effect reader.");
                }
                catch (InvalidOperationException e) when (e.Message == "Wrong visual transform owner.") { }
                if (ObjectBridge.ObjectVisualScale!(sibling) != 1.75f || ObjectBridge.ObjectVisualScale(obj) != scale)
                    throw new InvalidDataException("Crossed visual readers.");
                second.RequireValid();
            }
            if (ObjectBridge.ObjectVisualScale!(sibling) != 1f || ObjectBridge.ObjectVisualScale(obj) != scale)
                throw new InvalidDataException("Sibling release affected a live reader.");

            nint address = ((delegate* unmanaged<nint, nint>)LiveArea.GobSlot(shell, 29))(shell);
            if (address != VisualXform.Of(shell) || !new ReadOnlySpan<byte>((void*)address, data.Length).SequenceEqual(data))
                throw new InvalidDataException("Bound object lost visual bytes.");
            ObjectBridge.ObjectVisualAdjust!(obj, ref p, ref q, ref s, out lerping);
            reader.RequireValid();
            if (s != scale || p != new Vector3(0, 0, z) || MathF.Abs(q.Z - .7071068f) > .0001f ||
                MathF.Abs(q.W - .7071068f) > .0001f || !lerping || VisualXform.AnimSpeed(shell) != 1.25f)
                throw new InvalidDataException($"Incorrect CX visual samples {s}, {p}, {q}, lerping={lerping}.");
            return reader;
        }
        catch { reader.Dispose(); throw; }
    }

    internal static void CheckLightOutput(DbId obj, NuiCurveOwner reader)
    {
        nint shell = Facade.ObjectShell(obj);
        float scale = ((delegate* unmanaged<nint, float>)LiveArea.GobSlot(shell, 91))(shell);
        EVec position;
        EQuat rotation;
        ((delegate* unmanaged<nint, nint, nint>)LiveArea.GobSlot(shell, 92))(shell, (nint)(&position));
        ((delegate* unmanaged<nint, nint, nint>)LiveArea.GobSlot(shell, 93))(shell, (nint)(&rotation));
        reader.RequireValid();
        var world = SceneDb.ObjWorld[obj.Index];
        bool composed = Matrix4x4.Decompose(world, out var size, out var orientation, out var at);
        Console.WriteLine($"CX bound preview scale={scale} position={position.V} turn={rotation.Q} matrix={size} {at} {orientation}");
        if (!composed || scale != 2.2f || ObjectBridge.ObjectAdjustedScale!(obj) != scale ||
            !float.IsFinite(size.LengthSquared() + at.LengthSquared() + orientation.LengthSquared() +
                            position.V.LengthSquared() + rotation.Q.LengthSquared()) ||
            MathF.Abs(size.X - scale) > .001f || Vector3.Distance(at, position.V) > .001f ||
            MathF.Abs(Quaternion.Dot(orientation, rotation.Q)) < .9999f ||
            MathF.Abs(Quaternion.Dot(rotation.Q, Facade.ShellRot(shell))) > .8f ||
            MathF.Abs(Vector3.Distance(at, Facade.ShellPos(shell)) - 1.5f) > .001f)
            throw new InvalidDataException("Attached CX preview disagrees with its adjusted object getters.");
        Console.WriteLine("CX light effect bound yaw=90 speed=1.25 moving=True sibling=released duplicate=rejected foreign=rejected composed=True");
    }
}