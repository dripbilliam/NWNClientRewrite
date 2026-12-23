using System.Numerics;
using CX.Services.Nui;
using System.Runtime.InteropServices;

namespace NWNAnalog.AlloyHost;

// The caller lends these buffers only for this invocation. The ordered
// (visual row, scope) pairs belong to this preview, not the world actor.
[StructLayout(LayoutKind.Sequential)]
public unsafe struct NuiProgramInput
{
    internal byte* Model, Clip, Anchor, Head;
    internal int* Prior;
    internal byte* Attached;
    internal int Count, Scope;
    internal float Speed, Forward, Up;
    internal byte Highlight, Freeze;
}

// One physical effect per synchronous callback. A null Model denotes no light.
[StructLayout(LayoutKind.Sequential)]
public unsafe struct NuiEffectSourceInput
{
    internal int Id;
    internal ushort Row;
    internal byte Shown, Lasting;
    internal uint Source;
    internal int Count, FirstScope, DeclaredSize;
    internal byte* Node, Declared;
    internal byte* Model, Clip, Anchor, Head;
    internal float Speed, Forward, Up;
    internal int Attached;
}

// The owning scene thread releases the RefCounted, even if the actor or chat
// has already retired. Never let a sample error unwind through a CX callback.
internal sealed unsafe class NuiCurveOwner : IDisposable
{
    private readonly int _thread = Environment.CurrentManagedThreadId;
    private readonly delegate* unmanaged<nint, int, float*, int> _sample;
    private readonly delegate* unmanaged<nint, int> _release;
    private nint _owner;
    private string? _failure;

    internal NuiCurveOwner(long view, int physical, delegate* unmanaged<long, int, nint> acquire,
        delegate* unmanaged<nint, int, float*, int> sample, delegate* unmanaged<nint, int> release)
        : this(acquire(view, physical), sample, release) { }

    internal NuiCurveOwner(nint owner, delegate* unmanaged<nint, int, float*, int> sample, delegate* unmanaged<nint, int> release)
    {
        _sample = sample;
        _release = release;
        _owner = owner;
        if (_owner == 0) throw new InvalidOperationException("Missing NUI effect curves for the current source.");
    }

    private float Fail(string reason)
    {
        Interlocked.CompareExchange(ref _failure, reason, null);
        return float.NaN;
    }

    internal float Sample(int index)
    {
        try
        {
            if (Environment.CurrentManagedThreadId != _thread) return Fail("NUI effect sampled outside the scene thread.");
            if (_owner == 0) return Fail("NUI effect curves already released.");
            if ((uint)index >= 10) return Fail("Invalid NUI effect curve index.");
            if (Volatile.Read(ref _failure) != null) return float.NaN;
            float value;
            if (_sample(_owner, index, &value) != 1 || !float.IsFinite(value))
                return Fail("Invalid sample from the NUI effect curve owner.");
            return value;
        }
        catch { return Fail("NUI effect curve sampling failed."); }
    }

    internal void RequireValid()
    {
        if (Volatile.Read(ref _failure) is { } failure) throw new InvalidOperationException(failure);
        ObjectDisposedException.ThrowIf(_owner == 0, this);
    }

    public void Dispose()
    {
        if (Environment.CurrentManagedThreadId != _thread)
            throw new InvalidOperationException("NUI effect curves must retire on the scene thread.");
        if (_owner == 0) return;
        if (_release(_owner) != 1) throw new InvalidOperationException("NUI effect curve release failed.");
        _owner = 0;
    }
}

internal sealed unsafe class NuiAudioOwner : IDisposable
{
    private readonly int _thread = Environment.CurrentManagedThreadId;
    private readonly delegate* unmanaged<nint, float, float, float, int> _move;
    private readonly delegate* unmanaged<nint, int> _release;
    private nint _owner;

    private NuiAudioOwner(delegate* unmanaged<nint, float, float, float, int> move,
        delegate* unmanaged<nint, int> release)
    {
        _move = move;
        _release = release;
    }

    internal static NuiAudioOwner? Acquire(long view, ushort row, Vector3 position,
        delegate* unmanaged<long, ushort, float, float, float, nint*, int> acquire,
        delegate* unmanaged<nint, float, float, float, int> move, delegate* unmanaged<nint, int> release)
    {
        var result = new NuiAudioOwner(move, release);
        nint owner = 0;
        int status = acquire(view, row, position.X, position.Y, position.Z, &owner);
        if (status == 0 && owner == 0) return null;
        if (status != 1 || owner == 0) throw new InvalidOperationException("NUI effect audio acquisition failed.");
        result._owner = owner;
        return result;
    }

    private void RequireThread()
    {
        if (_thread != Environment.CurrentManagedThreadId)
            throw new InvalidOperationException("NUI effect audio requires the scene thread.");
    }

    internal void Move(Vector3 position)
    {
        RequireThread();
        ObjectDisposedException.ThrowIf(_owner == 0, this);
        if (_move(_owner, position.X, position.Y, position.Z) != 1)
            throw new InvalidOperationException("NUI effect audio movement failed.");
    }

    public void Dispose()
    {
        RequireThread();
        nint owner = _owner;
        if (owner == 0) return;
        _owner = 0;
        int status = _release(owner);
        // Only a refused thread check leaves the native Variant alive.
        if (status == -2) _owner = owner;
        if (status != 1) throw new InvalidOperationException("NUI effect audio release failed.");
    }
}

internal sealed unsafe class NuiPulseOwner : IDisposable
{
    private readonly int _thread = Environment.CurrentManagedThreadId;
    private readonly delegate* unmanaged<nint, float, float*, int, int> _advance;
    private readonly delegate* unmanaged<nint, int> _published;
    private readonly delegate* unmanaged<nint, int> _release;
    private nint _owner;

    internal NuiPulseOwner(nint owner, delegate* unmanaged<nint, float, float*, int, int> advance,
        delegate* unmanaged<nint, int> published, delegate* unmanaged<nint, int> release)
    {
        _owner = owner;
        _advance = advance;
        _published = published;
        _release = release;
    }

    private void RequireThread()
    {
        if (_thread != Environment.CurrentManagedThreadId)
            throw new InvalidOperationException("NUI effect pulses require the scene thread.");
    }

    internal Vector3? Advance(float seconds, out float alpha)
    {
        RequireThread();
        ObjectDisposedException.ThrowIf(_owner == 0, this);
        float* values = stackalloc float[3];
        int count = _advance(_owner, seconds, values, 3);
        alpha = 0;
        if (count == 3 && float.IsFinite(values[0]) && float.IsFinite(values[1]) && float.IsFinite(values[2]))
            return new Vector3(values[0], values[1], values[2]);
        if (count != 1 || !float.IsFinite(values[0]))
            throw new InvalidOperationException("NUI effect pulse advance failed.");
        alpha = values[0];
        return null;
    }

    internal void Published()
    {
        RequireThread();
        ObjectDisposedException.ThrowIf(_owner == 0, this);
        if (_published(_owner) != 1) throw new InvalidOperationException("NUI effect pulse publication failed.");
    }

    public void Dispose()
    {
        RequireThread();
        if (_owner == 0) return;
        if (_release(_owner) != 1) throw new InvalidOperationException("NUI effect pulse release failed.");
        _owner = 0;
    }
}

// Lifetime follows one mounted model. CX owns playback, the game owns the
// delay between the impact request and its duration request.
internal sealed unsafe class NuiModelPhaseOwner(nint owner, delegate* unmanaged<nint, float, int> step,
    delegate* unmanaged<nint, int> release) : IDisposable
{
    private nint _owner = owner;

    internal bool Advance(float seconds)
    {
        ObjectDisposedException.ThrowIf(_owner == 0, this);
        return step(_owner, seconds) switch
        {
            0 => false,
            1 => true,
            _ => throw new InvalidOperationException("Invalid NUI model phase step.")
        };
    }

    public void Dispose()
    {
        if (_owner == 0) return;
        if (release(_owner) != 1) throw new InvalidOperationException("NUI model phase release failed.");
        _owner = 0;
    }
}

internal sealed unsafe partial class ChatConnection
{
    private readonly delegate* unmanaged<long, int, float, nint*, int> _modelPhase;
    private readonly delegate* unmanaged<nint, float, int> _modelStep;

    internal NuiModelPhaseOwner? NuiModelPhase(bool played, float length, out bool duration)
    {
        if (!ReferenceEquals(LiveClient.NuiAppearances(), this))
            throw new InvalidOperationException("Retired NUI model effect owner.");
        nint owner = 0;
        int result = _modelPhase(View, played ? 1 : 0, length, &owner);
        if (result is not (0 or 1) || result == 1 && owner != 0)
        {
            if (owner != 0) _curveRelease(owner);
            throw new InvalidOperationException("Invalid NUI model phase start.");
        }
        duration = result == 1;
        return owner == 0 ? null : new NuiModelPhaseOwner(owner, _modelStep, _curveRelease);
    }

    private readonly delegate* unmanaged<long, int, nint> _effectCurves;
    private readonly delegate* unmanaged<nint, int, float*, int> _curveSample;
    private readonly delegate* unmanaged<nint, int> _curveRelease;
    private readonly delegate* unmanaged<long, ushort, float, float, float, nint*, int> _effectAudio;
    private readonly delegate* unmanaged<nint, float, float, float, int> _audioMove;
    private readonly delegate* unmanaged<nint, int> _audioRelease;
    private readonly delegate* unmanaged<nint, float, float*, int, int> _pulseAdvance;
    private readonly delegate* unmanaged<nint, int> _pulsePublished;
    private readonly delegate* unmanaged<long, int> _effectRows;
    private readonly delegate* unmanaged<long, int, ushort, byte, int, byte*, byte*, byte*, byte*, int, int*, float*, int*, float*, int*, nint*, NuiProgramInput*, int> _effect;

    private readonly delegate* unmanaged<long, uint, nint, delegate* unmanaged<nint, NuiEffectSourceInput*, int>, int> _effectSources;

    [UnmanagedCallersOnly]
    private static int ReadNuiEffectSource(nint context, NuiEffectSourceInput* input)
    {
        try
        {
            var rows = (List<NuiModelVfx.SourceEffect>)GCHandle.FromIntPtr(context).Target!;
            if (input == null || rows.Count >= 512 || input->Id <= 0 || input->Node == null ||
                input->Count < 0 || input->DeclaredSize != (input->Count == 0 ? 0 : 640) ||
                (input->Declared == null) != (input->DeclaredSize == 0)) return -1;
            NuiModelVfx.SourceLight? light = null;
            if (input->Model != null)
            {
                if (input->Clip == null || input->Anchor == null || input->Head == null ||
                    input->Attached is not (0 or 1) || !float.IsFinite(input->Speed) ||
                    !float.IsFinite(input->Forward) || !float.IsFinite(input->Up)) return -1;
                light = new NuiModelVfx.SourceLight(Marshal.PtrToStringUTF8((nint)input->Model)!,
                    Marshal.PtrToStringUTF8((nint)input->Clip)!, input->Speed,
                    Marshal.PtrToStringUTF8((nint)input->Anchor)!, Marshal.PtrToStringUTF8((nint)input->Head)!,
                    input->Forward, input->Up, input->Attached != 0);
            }
            rows.Add(new(input->Id, input->Row, input->Shown, input->Lasting, input->Source,
                Marshal.PtrToStringUTF8((nint)input->Node)!, input->Count, input->FirstScope,
                new ReadOnlySpan<byte>(input->Declared, input->DeclaredSize).ToArray(), light));
            return 0;
        }
        catch { return -1; }
    }

    internal NuiAudioOwner? NuiEffectAudio(ushort row, Vector3 position)
    {
        if (!ReferenceEquals(LiveClient.NuiAppearances(), this))
            throw new InvalidOperationException("Retired NUI effect audio source.");
        return NuiAudioOwner.Acquire(View, row, position, _effectAudio, _audioMove, _audioRelease);
    }

    internal NuiCurveOwner NuiEffectCurves(int physical)
    {
        if (!ReferenceEquals(LiveClient.NuiAppearances(), this))
            throw new InvalidOperationException("Retired NUI effect curve source.");
        return new(View, physical, _effectCurves, _curveSample, _curveRelease);
    }

    internal NuiModelVfx.SourceEffect[] NuiEffectSources(uint id)
    {
        if (!ReferenceEquals(LiveClient.NuiAppearances(), this))
            throw new InvalidOperationException("Retired NUI effect source owner.");
        var rows = new List<NuiModelVfx.SourceEffect>();
        var handle = GCHandle.Alloc(rows);
        try
        {
            if (_effectSources(View, id, GCHandle.ToIntPtr(handle), &ReadNuiEffectSource) != rows.Count)
                throw new InvalidOperationException("Invalid or retired NUI effect sources.");
            return rows.ToArray();
        }
        finally { handle.Free(); }
    }

    public int VisualEffectRows()
    {
        if (!ReferenceEquals(LiveClient.NuiAppearances(), this))
            throw new InvalidOperationException("Retired NUI effect table owner.");
        int count = _effectRows(View);
        if (count < -1) throw new InvalidOperationException("Invalid NUI effect table owner.");
        return count;
    }

    internal bool TryNuiEffect(int appearance, ushort row, byte part, bool mute,
        ReadOnlySpan<int> prior, Span<byte> attached, out NuiModelVfx.SourceLight? listed, out int scope,
        out string root, out string impact, out string head, out string texture, out float? alpha, out Vector3? tint,
        out bool highlight, out bool freeze, out bool orient, out NuiPulseOwner? pulse)
    {
        if (!ReferenceEquals(LiveClient.NuiAppearances(), this))
            throw new InvalidOperationException("Retired NUI effect owner.");
        if ((uint)appearance > ushort.MaxValue) throw new ArgumentOutOfRangeException(nameof(appearance));
        const int capacity = 128;
        byte* rootModel = stackalloc byte[capacity];
        byte* impactModel = stackalloc byte[capacity];
        byte* headModel = stackalloc byte[capacity];
        byte* programTexture = stackalloc byte[capacity];
        float* color = stackalloc float[3];
        float opacity;
        int hasAlpha, hasVector, oriented;
        nint owner = 0;
        int count = prior.Length / 2;
        if (prior.Length % 2 != 0 || count >= NuiModelVfx.MaxRows || attached.Length <= count)
            throw new ArgumentException("Invalid NUI light list.");
        byte* model = stackalloc byte[capacity];
        byte* clip = stackalloc byte[capacity];
        byte* anchor = stackalloc byte[capacity];
        byte* socket = stackalloc byte[capacity];
        NuiProgramInput light = new()
        {
            Model = model, Clip = clip, Anchor = anchor, Head = socket, Count = count, Scope = -1
        };
        int status;
        fixed (int* pairs = prior)
        fixed (byte* states = attached)
        {
            light.Prior = pairs;
            light.Attached = states;
            status = _effect(View, appearance, row, part, mute ? 1 : 0, rootModel, impactModel, headModel,
                programTexture, capacity, &hasAlpha, &opacity, &hasVector, color, &oriented, &owner, &light);
        }
        listed = null;
        scope = light.Scope;
        highlight = light.Highlight != 0;
        freeze = light.Freeze != 0;
        if (status == 0)
        {
            root = impact = head = texture = "";
            alpha = null;
            tint = null;
            orient = false;
            pulse = null;
            return false;
        }
        if (status != 1) throw new InvalidOperationException("Invalid or retired NUI effect input.");
        try
        {
            root = Marshal.PtrToStringUTF8((nint)rootModel)!;
            impact = Marshal.PtrToStringUTF8((nint)impactModel)!;
            head = Marshal.PtrToStringUTF8((nint)headModel)!;
            texture = Marshal.PtrToStringUTF8((nint)programTexture)!;
            if (scope >= 0)
            {
                if (scope > byte.MaxValue || owner != 0 || !float.IsFinite(light.Speed) ||
                    !float.IsFinite(light.Forward) || !float.IsFinite(light.Up))
                    throw new InvalidDataException("Invalid listed NUI light.");
                listed = new NuiModelVfx.SourceLight(Marshal.PtrToStringUTF8((nint)model)!,
                    Marshal.PtrToStringUTF8((nint)clip)!, light.Speed, Marshal.PtrToStringUTF8((nint)anchor)!,
                    Marshal.PtrToStringUTF8((nint)socket)!, light.Forward, light.Up, attached[count] != 0);
            }
            alpha = hasAlpha != 0 ? opacity : null;
            tint = hasVector != 0 ? new Vector3(color[0], color[1], color[2]) : null;
            orient = oriented != 0;
            pulse = owner == 0 ? null : new NuiPulseOwner(owner, _pulseAdvance, _pulsePublished, _curveRelease);
            return true;
        }
        catch
        {
            if (owner != 0) _curveRelease(owner);
            throw;
        }
    }
}
