using CX.Alloy;
using CX.Framework;
using CX.Graphics;
using CX.Graphics.Rhi;

namespace NWNAnalog.Upgrade;

// One real CX Lit program on the startup check's Vulkan device. The device owns the
// arena. Keep the earlier slices alive through cancellation and camera replacement.
internal sealed unsafe class TargetStageCheck : IDisposable
{
    private readonly nint _key;
    private readonly RustAlloyArenaHead* _arena;
    private readonly LooseMember[] _fields;
    private readonly int _bytes;
    private ulong _program, _layout;
    private int _previous = -1;

    internal TargetStageCheck()
    {
        var vk = AlloyDevice.VulkanMade ?? throw new InvalidOperationException("No live Vulkan device.");
        _key = vk.Handle;
        if (_key == 0 || vk.Fake != null) throw new InvalidOperationException("Expected a native device.");
        _arena = RustHost.cxrs_alloy_arena_open(_key, 0, Math.Max(vk.UniformAlign, 16));
        if (_arena == null || _arena->Buffer.IsNull) throw new InvalidOperationException("No Vulkan uniform arena.");
        _program = SlotPrograms.Get(vk, (uint)ProgId.Lit, RustHost.ProgGetNoFallback).Handle;
        if (_program == 0) throw new InvalidDataException("CX refused the Lit world shader.");
        try
        {
            _layout = RustHost.cxrs_alloy_loose_of(_key, _program);
            if (_layout == 0) throw new InvalidDataException("CX returned no Lit layout.");
            _fields = RustHost.LooseMembers(_key, _layout, out _bytes);
            if (_bytes <= 0) throw new InvalidDataException("Empty CX Lit block.");
        }
        catch { Dispose(); throw; }
    }

    internal void Stage(RustAlloyFeatTerms terms, AlloyRenderer.ShaderCamera input)
    {
        RustAlloyBindTerms bind = new() { Kind = RustHost.FillLit };
        RustAlloyLitTerms lit = default;
        byte[] earlier = _arena->Bytes[.._arena->Used].ToArray();
        int at = RustHost.cxrs_alloy_loose_stage(_key, _layout, &bind, &terms, &lit, null, _previous);
        if (at < earlier.Length || at > _arena->Used - _bytes ||
            !earlier.AsSpan().SequenceEqual(_arena->Bytes[..earlier.Length]))
            throw new InvalidDataException("CX refused a changed target or overwrote an earlier block.");
        int used = _arena->Used;
        int same = RustHost.cxrs_alloy_loose_stage(_key, _layout, &bind, &terms, &lit, null, at);
        if (same != at || _arena->Used != used)
            throw new InvalidDataException("CX failed to reuse identical terms.");
        _previous = at;

        var block = _arena->Bytes.Slice(at, _bytes);
        bool? Matches(ReadOnlySpan<byte> data, int[] integers)
            => AlloyRenderer.TargetBlockMatches(_fields, data, integers, input.Floats, input.Point, input.Vectors);
        if (Matches(block, input.Integers) != true)
            throw new InvalidDataException("Target values differ from CX's staged block.");
        var stale = (int[])input.Integers.Clone();
        stale[AlloyRenderer.TgtShape + 6] ^= 1;
        if (Matches(block, stale) != false || Matches(block[..1], input.Integers) != false)
            throw new InvalidDataException("The diagnostic accepted a stale spell or truncated block.");
        Console.WriteLine($"Rust Lit staging spell {terms.TargetInt[6]}, object {terms.TargetInt[8]}, {_fields.Length} fields, {_bytes} bytes, offset {at}");
    }

    public void Dispose()
    {
        bool removed = _layout == 0 || RustHost.cxrs_alloy_loose_remove(_key, _layout) != 0;
        _layout = 0;
        if (_program != 0) RustHost.ProgFree(_key, _program);
        _program = 0;
        if (!removed) throw new InvalidOperationException("Could not retire the Lit layout.");
    }
}
