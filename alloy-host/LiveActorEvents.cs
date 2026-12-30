using System.Runtime.InteropServices;
using System.Text;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Services.Anim;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int BindActorEvents(int generation, long id, long serial, nint receiver)
    {
        try
        {
            CurrentArea(generation, id).BindActorEvents((uint)id, serial, receiver,
                (nint)(delegate* unmanaged<nint, nint, nint, void>)&ActorEvent);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int UnbindActorEvents(int generation, long id, long serial)
    {
        try { CurrentArea(generation, id).UnbindActorEvents((uint)id, serial); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    // CX may pass event-specific data instead of the listener's user data.
    // The live Gob itself is the identity. Never unwind across its vtable.
    [UnmanagedCallersOnly]
    private static void ActorEvent(nint self, nint name, nint data)
    {
        var area = _area;
        if (area == null) return;
        try { area.DeliverActorEvent(self, name); }
        catch (Exception error) { area.EventFailure ??= error; }
    }

    [UnmanagedCallersOnly]
    public static int ActorPartPose(int generation, long id, int index, byte* name, float* pose)
    {
        try
        {
            if (name == null || pose == null) throw new ArgumentException("Missing part pose arguments.");
            DbId owner = CurrentArea(generation, id).AnimationOwner((uint)id, index);
            int part = ObjectSlots.PartByName(owner, name);
            if (part < 0) return 2;
            DbAnim.PartGetWorld(part, out var position, out var rotation);
            pose[0] = position.X;
            pose[1] = position.Y;
            pose[2] = position.Z;
            pose[3] = rotation.W;
            pose[4] = rotation.X;
            pose[5] = rotation.Y;
            pose[6] = rotation.Z;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    // Read-only for explicit inspection and withdrawal. The latter resumes
    // gameplay from the actual CX queue without advancing another copy.
    [UnmanagedCallersOnly]
    public static int ActorRuns(int generation, long id, int index, nint receive, nint context)
    {
        try
        {
            if (receive == 0) throw new ArgumentNullException(nameof(receive));
            var owner = CurrentArea(generation, id).AnimationOwner((uint)id, index);
            var write = (delegate* unmanaged<nint, byte*, int, float, float, float, float, int>)receive;
            int count = DbAnim.RunCount(owner);
            for (int i = 0; i < count; ++i)
            {
                var run = new RunRef(DbAnim.RunSlot(owner, i));
                if (run.IsNull || run.Clip == null)
                    throw new InvalidDataException($"Missing CX run for {id}/{index} slot {i}.");
                fixed (byte* name = Encoding.UTF8.GetBytes(run.Clip.Name + "\0"))
                    if (write(context, name, (int)run.Flags, run.Rate, run.Time, run.Blend, run.BlendTime) != 1)
                        throw new InvalidDataException($"Could not return CX run for {id}/{index} slot {i}.");
            }
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    private readonly record struct Listener(uint Id, int Model, long Serial, nint Receiver, nint Handle);
    private readonly Dictionary<DbId, Listener> _listeners = new();
    internal int ActorEventOwners => _listeners.Count;
    internal long ActorEventDeliveries { get; private set; }
    internal Exception? EventFailure;

    internal unsafe void BindActorEvents(uint id, long serial, nint receiver, nint handler)
    {
        Body body = BodyOf(id);
        if (!body.Posed || serial <= 0 || receiver == 0 || _listeners.ContainsKey(body.Root))
            throw new InvalidOperationException($"Invalid or duplicate actor event owner {id}.");
        _listeners.EnsureCapacity(_listeners.Count + body.Pieces.Count);
        try
        {
            for (int i = 0; i < body.Pieces.Count; ++i)
            {
                DbId obj = body.Pieces[i];
                nint shell = Facade.ObjectShell(obj);
                if (shell == 0 || Facade.ObjectId(shell) != obj)
                    throw new InvalidOperationException($"Missing CX actor object {id}/{i}.");
                var register = (delegate* unmanaged<nint, nint, nint, nint, nint>)GobSlot(shell, 11);
                nint handle = register(shell, handler, 0, 0);
                if (handle == 0) throw new InvalidOperationException($"CX refused listener for {id}/{i}.");
                _listeners.Add(obj, new(id, i, serial, receiver, handle));
            }
        }
        catch
        {
            StopActorEvents(body);
            throw;
        }
    }

    internal void UnbindActorEvents(uint id, long serial)
    {
        var body = BodyOf(id);
        if (!_listeners.TryGetValue(body.Root, out var owner) || owner.Serial != serial)
            throw new InvalidOperationException($"Stale actor event owner {id}.");
        StopActorEvents(body);
    }

    private unsafe void StopActorEvents(Body body)
    {
        foreach (DbId obj in body.Pieces)
        {
            if (!_listeners.Remove(obj, out var listener)) continue;
            nint shell = Facade.ObjectShell(obj);
            var release = (delegate* unmanaged<nint, nint, void>)GobSlot(shell, 83);
            release(shell, listener.Handle);
        }
    }

    // CX's authored names fit in 64 bytes including the terminator. Take a private
    // snapshot before callbacks can reenter or retire an owner. Never truncate a
    // longer name supplied by a DLL, or reinterpret non-ASCII Latin-1 as UTF-8.
    private const int ActorEventBufferSize = 64;
    private static unsafe ReadOnlySpan<byte> SendActorEvent(int generation, Listener listener, nint name, Span<byte> buffer)
    {
        var raw = MemoryMarshal.CreateReadOnlySpanFromNullTerminated((byte*)name);
        ReadOnlySpan<byte> wire;
        if (raw.Length < buffer.Length && System.Text.Ascii.IsValid(raw))
        {
            raw.CopyTo(buffer);
            buffer[raw.Length] = 0; // Even an empty name must stay distinct from a null footfall pointer.
            wire = buffer[..(raw.Length + 1)];
        }
        else
        {
            wire = Encoding.UTF8.GetBytes(Encoding.Latin1.GetString(raw) + "\0");
        }
        var send = (delegate* unmanaged<long, long, long, int, byte*, int>)listener.Receiver;
        fixed (byte* text = wire)
            if (send(generation, listener.Id, listener.Serial, listener.Model, text) != 1)
                throw new InvalidOperationException($"Actor {listener.Id}/{listener.Model} rejected CX event '{Encoding.UTF8.GetString(wire[..^1])}'.");
        return wire[..^1];
    }

    internal unsafe void DeliverActorEvent(nint shell, nint name)
    {
        DbId obj = Facade.ObjectId(shell);
        if (EventFailure != null || !_listeners.TryGetValue(obj, out var listener) ||
            !_actors.TryGetValue(listener.Id, out var body) || body.AdmissionOpen ||
            body.Pieces[listener.Model] != obj || Facade.ObjectShell(obj) != shell) return;
        Span<byte> buffer = stackalloc byte[ActorEventBufferSize];
        var delivered = SendActorEvent(Generation, listener, name, buffer);
        ++ActorEventDeliveries;
        if (Director is { First: false } capture && Disclosed(body))
        {
            try
            {
                string key = Encoding.UTF8.GetString(delivered);
                if (key.Length <= 64 && key.All(c => char.IsAsciiLetterOrDigit(c) || c is '_' or '-' or ' '))
                    capture.Event("animation.event", capture.Id("piece", obj), new { name = key });
                else capture.Missing("unclassified_animation_events");
            }
            catch { capture.Abort(); }
        }
    }

    private void CheckActorEvents()
    {
#if NWNANALOG_STANDALONE
        PoseInputs.Check();
#endif
        if (EventFailure is not { } error) return;
        EventFailure = null;
        throw new InvalidOperationException("CX gameplay callback failed.", error);
    }
}
