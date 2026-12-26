using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

// The owning scene thread releases the RefCounted, even if the actor or chat
// has already retired. Never let a sample error unwind through a CX callback.
internal sealed unsafe class NuiCurveOwner : IDisposable
{
    private readonly int _thread = Environment.CurrentManagedThreadId;
    private readonly delegate* unmanaged<nint, int, float*, int> _sample;
    private readonly delegate* unmanaged<nint, int> _release;
    private nint _owner, _shell;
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

    // The same declared bytes go to the CX setter for a live effect or its
    // separate preview. Each gets its own refreshed reader until retirement.
    internal void Bind(nint shell, nint declaration)
    {
        RequireValid();
        if (_shell != 0 || shell == 0 || declaration == 0 || Environment.CurrentManagedThreadId != _thread)
            throw new InvalidOperationException("Invalid effect curve binding.");
        var declare = (delegate* unmanaged<nint, nint, void>)LiveArea.GobSlot(shell, 28);
        VisualXform.BindPreview(shell, Sample);
        _shell = shell;
        declare(shell, declaration);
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
        if (_shell != 0)
        {
            VisualXform.ReleasePreview(_shell, Sample);
            _shell = 0;
        }
        if (_release(_owner) != 1) throw new InvalidOperationException("NUI effect curve release failed.");
        _owner = 0;
    }
}