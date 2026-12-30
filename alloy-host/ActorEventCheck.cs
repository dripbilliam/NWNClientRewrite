using System.Runtime.InteropServices;
using System.Text;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    internal static void CheckActorEventNames()
    {
        ProbeActorEvent(0, "startwalk\0ignored"u8, "startwalk"u8);
        ProbeActorEvent(2, [0x41, 0xe9, 0xff, 0], "A\u00e9\u00ff"u8);
        ProbeActorEvent(3, default, default);
        foreach (int count in new[] { ActorEventBufferSize - 1, ActorEventBufferSize })
        {
            byte[] input = Encoding.ASCII.GetBytes(new string('z', count) + "\0");
            ProbeActorEvent(count, input, input.AsSpan(0, count));
        }
        byte[] longName = Encoding.ASCII.GetBytes(new string('x', 4096) + "\0");
        ProbeActorEvent(4, longName, longName.AsSpan(0, 4096));
        try { ProbeActorEvent(5, [0xe9, 0], "\u00e9"u8); }
        catch (InvalidOperationException e) when (e.Message == "Actor 23/5 rejected CX event '\u00e9'.") { return; }
        throw new InvalidOperationException("Actor callback rejection was lost.");
    }

    private static unsafe void ProbeActorEvent(int model, ReadOnlySpan<byte> input, ReadOnlySpan<byte> expected)
    {
        var sink = (nint)(delegate* unmanaged<long, long, long, int, byte*, int>)&ReceiveProbeEvent;
        var listener = new Listener(23, model, 42, sink, 0);
        Span<byte> buffer = stackalloc byte[ActorEventBufferSize];
        buffer.Fill(0xff);
        fixed (byte* source = input)
        {
            var delivered = SendActorEvent(17, listener, (nint)source, buffer);
            bool compact = model == 1 || model == ActorEventBufferSize - 1;
            if (!delivered.SequenceEqual(expected) || (compact && !delivered.Overlaps(buffer))
                    || (model == ActorEventBufferSize && delivered.Overlaps(buffer)))
                throw new InvalidOperationException($"Actor event snapshot changed on model {model}.");
        }
    }

    [UnmanagedCallersOnly]
    private static unsafe int ReceiveProbeEvent(long generation, long id, long serial, int model, byte* name)
    {
        try
        {
            if (generation != 17 || id != 23 || serial != 42 || name == null) return 0;
            // The outer pointer must still be valid after nested dispatch.
            if (model == 0) ProbeActorEvent(1, "loopwalk\0"u8, "loopwalk"u8);
            var text = MemoryMarshal.CreateReadOnlySpanFromNullTerminated(name);
            return model switch
            {
                0 => text.SequenceEqual("startwalk"u8) ? 1 : 0,
                1 => text.SequenceEqual("loopwalk"u8) ? 1 : 0,
                2 => text.SequenceEqual("A\u00e9\u00ff"u8) ? 1 : 0,
                3 => text.IsEmpty ? 1 : 0,
                4 => text.Length == 4096 && !text.ContainsAnyExcept((byte)'x') ? 1 : 0,
                ActorEventBufferSize - 1 or ActorEventBufferSize =>
                    text.Length == model && !text.ContainsAnyExcept((byte)'z') ? 1 : 0,
                _ => 0
            };
        }
        catch { return 0; }
    }
}
