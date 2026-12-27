using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.AlloyHost
{
    internal sealed unsafe partial class ChatConnection
    {
        internal ChatConnection() { }

        internal ChatConnection(long view, delegate* unmanaged<long, uint*, float*, nint,
            delegate* unmanaged<nint, uint, int, byte*, float*, int>, int> area)
        {
            View = view;
            _area = area;
        }

        internal int CompletionReads => _areaReads;
    }
}

namespace NWNAnalog.Upgrade
{
    // Replay only the area reader's input records from the local server.
    // The editor, area read, callbacks, routing and Rust matcher are the live implementations.
    internal sealed unsafe class ChatCompletionCheck : IDisposable
    {
        private readonly JsonDocument _players = JsonDocument.Parse(File.ReadAllBytes(
            Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS")!));
        private GCHandle _lease;
        private readonly JsonElement _areas;
        internal readonly ChatConnection Input;
        internal int Visit;
        internal int Calls;

        internal ChatCompletionCheck()
        {
            _areas = _players.RootElement.EnumerateArray().Single(row => row.TryGetProperty("chatAreas", out _))
                .GetProperty("chatAreas");
            _lease = GCHandle.Alloc(this);
            Input = new ChatConnection((long)GCHandle.ToIntPtr(_lease), &Read) { Focused = true };
        }

        [UnmanagedCallersOnly]
        private static int Read(long view, uint* self, float* origin, nint context,
            delegate* unmanaged<nint, uint, int, byte*, float*, int> emit)
        {
            try
            {
                var source = (ChatCompletionCheck)GCHandle.FromIntPtr((nint)view).Target!;
                ++source.Calls;
                if (source.Visit < 0) return -1;
                var area = source._areas[source.Visit];
                *self = area.GetProperty("self").GetUInt32();
                area.GetProperty("position").Deserialize<float[]>()!.AsSpan().CopyTo(new Span<float>(origin, 3));
                var rows = area.GetProperty("rows");
                foreach (var row in rows.EnumerateArray())
                {
                    fixed (float* pos = row.GetProperty("position").Deserialize<float[]>()!)
                    fixed (byte* name = Encoding.UTF8.GetBytes(row.GetProperty("name").GetString() + "\0"))
                        if (emit(context, row.GetProperty("id").GetUInt32(),
                            row.GetProperty("visible").GetBoolean() ? 1 : 0, name, pos) != 0) return -1;
                }
                return rows.GetArrayLength();
            }
            catch { return -1; }
        }

        public void Dispose()
        {
            _lease.Free();
            _players.Dispose();
        }
    }
}