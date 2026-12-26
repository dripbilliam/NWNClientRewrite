#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using System.Numerics;
using CX.Alloy;
using CX.Engine;
using CX.Services.DayNight;
using CX.Alloy.Db;
using CX.Framework;

namespace CX.Framework
{
    public static unsafe partial class RustHost
    {
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern byte cxrs_daynight_area(ref RustDayNightReading reading,
            ref RustDayNightMemory memory, float dt, out RustDayNightStep step);
    }
}

namespace NWNAnalog.AlloyHost
{
    public static unsafe partial class LiveClient
    {
        // Server direction requests carry two real endpoints and a world-clock interval.
        // CX's turn has no scene state and can run before the area's first frame.
        [UnmanagedCallersOnly]
        public static int AreaLightTurn(Vector3* from, Vector3* to, double progress, Vector3* result)
        {
            try
            {
                if (from == null || to == null || result == null || !double.IsFinite(progress) ||
                    progress < 0 || progress > 1 || !float.IsFinite(from->LengthSquared()) ||
                    !float.IsFinite(to->LengthSquared())) return 1;
                *result = DayNightBlend.Turn(*from, *to, (float)progress);
                return float.IsFinite(result->LengthSquared()) ? 0 : 1;
            }
            catch (Exception) { return 1; }
        }
    }

    // One real scene owns both the update history and the native result.
    // A scene ID is only an identity. CX never dereferences it.
    internal sealed class AreaDayNight : IDisposable
    {
        internal const int FieldCount = 16;
        private readonly int _thread = Environment.CurrentManagedThreadId;
        private readonly DbId _scene;
        private RustHost.RustDayNightMemory _memory;
        private RustHost.RustLightFrame _light;
        private bool _ready, _presenting, _disposed;

        internal AreaDayNight(DbId scene)
        {
            if (!SceneDb.Scenes.Valid(scene)) throw new InvalidOperationException("No active lighting scene.");
            _scene = scene;
        }

        // ClientArea stores each RGB in the low three bytes, red first.
        internal static RustHost.RustLightSet Palette(int ambient, int diffuse, int fog, int amount)
        {
            static RustHost.RustVec3 Rgb(int value) => new()
            {
                X = (value & 255) / 255f, Y = ((value >> 8) & 255) / 255f, Z = ((value >> 16) & 255) / 255f
            };
            return new() { Ambient = Rgb(ambient), Diffuse = Rgb(diffuse), Fog = Rgb(fog), FogAmount = checked((byte)amount) };
        }

        internal RustHost.RustLightSet Light => _ready && !_disposed ? _light.Light :
            throw new InvalidOperationException("No current CX light frame.");

        // The ClientArea palette words and physical flags are immutable across
        // an update. Time and the two live directions can change every tick.
        internal RustHost.RustDayNightStep Sample(DbId scene, ReadOnlySpan<int> fields,
            Vector3 moon, Vector3 sun, float elapsed, float duration, float delta, out bool night)
        {
            if (fields.Length != FieldCount || (uint)fields[15] > byte.MaxValue ||
                (uint)fields[9] > 4 || (uint)fields[10] > 1 || (uint)fields[11] > 1 ||
                (uint)fields[13] > 1 || (uint)fields[14] > 1 ||
                !float.IsFinite(elapsed) || elapsed < 0 || !float.IsFinite(duration) || duration <= 0)
                throw new InvalidDataException("Invalid ClientArea lighting or clock.");
            int period = fields[9];
            bool cycle = fields[10] != 0;
            var phase = cycle && elapsed < duration ? period switch
            {
                3 => DayNightPhase.Dawn, 4 => DayNightPhase.Dusk, _ => DayNightPhase.None
            } : DayNightPhase.None;
            var reading = new RustHost.RustDayNightReading
            {
                Night = Palette(fields[0], fields[1], fields[2], fields[3]),
                Day = Palette(fields[4], fields[5], fields[6], fields[7]),
                MoonDir = DayNightBlend.ToRust(moon), SunDir = DayNightBlend.ToRust(sun),
                Opacity = checked((byte)fields[8]),
                Running = (byte)phase,
                IsNight = (byte)(cycle ? (period is 2 or 4 ? 1 : 0) : fields[11]),
                T = phase == DayNightPhase.None ? 0 : elapsed / duration
            };
            var step = Update(scene, ref reading, delta);
            night = reading.IsNight != 0;
            return step;
        }

        internal RustHost.RustDayNightStep Update(DbId scene, ref RustHost.RustDayNightReading reading, float delta)
        {
            RequireOwner();
            if (_presenting || scene != _scene || !SceneDb.Scenes.Valid(scene))
                throw new InvalidOperationException("Stale area light input.");
            if (!Valid(reading.Day) || !Valid(reading.Night) || !Valid(reading.SunDir) || !Valid(reading.MoonDir))
                throw new InvalidDataException("Invalid day/night palette or direction.");
            reading.Area = (nint)_scene.Value;
            if (RustHost.cxrs_daynight_area(ref reading, ref _memory, delta, out var step) == 0)
                throw new InvalidDataException("CX rejected the area clock or transition.");
            _light = step.Frame;
            _ready = true;
            return step;
        }

        internal void RunPrePresent(DbId scene, ReadOnlySpan<int> keys, int walk)
        {
            RequireOwner();
            if (!_ready || _presenting || scene != _scene || !SceneDb.Scenes.Valid(scene))
                throw new InvalidOperationException("Missing or busy day/night scene.");
            _presenting = true;
            try { Beams.PresentArea(ref _light, keys, walk); }
            finally { _presenting = false; }
        }

        private static bool Valid(RustHost.RustVec3 v)
            => float.IsFinite(v.X) && float.IsFinite(v.Y) && float.IsFinite(v.Z);

        private static bool Valid(RustHost.RustLightSet l)
            => Valid(l.Ambient) && Valid(l.Diffuse) && Valid(l.Fog) && float.IsFinite(l.FogAmount);

        private void RequireOwner()
        {
            if (Environment.CurrentManagedThreadId != _thread)
                throw new InvalidOperationException("Day/night update outside the world thread.");
            ObjectDisposedException.ThrowIf(_disposed, this);
        }

        public void Dispose()
        {
            if (_disposed) return;
            RequireOwner();
            if (_presenting) throw new InvalidOperationException("Day/night presentation in progress.");
            _light = default;
            _memory = default;
            _disposed = true;
        }
    }
}
#endif
