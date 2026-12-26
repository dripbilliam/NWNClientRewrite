using System.Runtime.InteropServices;
using System.Numerics;
using CX.Alloy;
using CX.Engine;
using CX.Services.DayNight;
using CX.Alloy.Db;
using CX.Framework;

#if NWNANALOG_STANDALONE
namespace CX.Framework
{
    public static unsafe partial class RustHost
    {
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern byte cxrs_daynight_sample(ref RustDayNightReading reading,
            ref RustDayNightMemory memory, int dawn, int dusk, float elapsed, float duration,
            float dt, out RustDayNightStep step, out float heldSeconds);
    }
}
#endif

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

#if !NWNANALOG_STANDALONE
        // The retained client has CX's original vanilla and fixed palette APIs.
        // Its engine clock can receive ClientArea before scene admission.
        [UnmanagedCallersOnly]
        public static int AreaPalette(int* words, int count, double elapsed, double duration, float* result)
        {
            if (words == null || count != 12 || result == null) return 1;
            try
            {
                var reading = AreaLightClock.ReadClock(new ReadOnlySpan<int>(words, count), (float)elapsed, (float)duration);
                var moon = DayNightBlend.FromRust(in reading.Night);
                var sun = DayNightBlend.FromRust(in reading.Day);
                var phase = (DayNightPhase)reading.Running;
                bool night = reading.IsNight != 0;
                var frame = phase switch
                {
                    DayNightPhase.Dawn => DayNightBlend.Vanilla(moon, sun, reading.T, phase, reading.Opacity),
                    DayNightPhase.Dusk => DayNightBlend.Vanilla(sun, moon, reading.T, phase, reading.Opacity),
                    _ => DayNightBlend.Steady(night ? moon : sun, night, reading.Opacity)
                };
                var receipt = new Span<float>(result, 11);
                frame.Light.Ambient.CopyTo(receipt);
                frame.Light.Diffuse.CopyTo(receipt[3..]);
                frame.Light.Fog.CopyTo(receipt[6..]);
                receipt[9] = frame.Light.FogAmount;
                receipt[10] = frame.ShadowAlpha;
                return 0;
            }
            catch (Exception) { return 1; }
        }
#endif
    }

    internal static class AreaLightClock
    {
        // ClientArea stores each RGB in the low three bytes, red first.
        internal static RustHost.RustLightSet Palette(int ambient, int diffuse, int fog, int amount)
        {
            static RustHost.RustVec3 Rgb(int value) => new()
            {
                X = (value & 255) / 255f, Y = ((value >> 8) & 255) / 255f, Z = ((value >> 16) & 255) / 255f
            };
            return new() { Ambient = Rgb(ambient), Diffuse = Rgb(diffuse), Fog = Rgb(fog), FogAmount = checked((byte)amount) };
        }

        internal static RustHost.RustDayNightReading ReadClock(ReadOnlySpan<int> fields, float elapsed, float duration)
        {
            if (fields.Length < 12 || (uint)fields[9] > 4 || (uint)fields[10] > 1 || (uint)fields[11] > 1 ||
                !float.IsFinite(elapsed) || elapsed < 0 || !float.IsFinite(duration) || duration <= 0)
                throw new InvalidDataException("Invalid ClientArea lighting or clock.");
            int period = fields[9];
            bool cycle = fields[10] != 0;
#if !NWNANALOG_STANDALONE
            // Only the retained AreaPalette API consumes a precomputed phase.
            var phase = cycle && elapsed < duration ? period switch
            {
                3 => DayNightPhase.Dawn, 4 => DayNightPhase.Dusk, _ => DayNightPhase.None
            } : DayNightPhase.None;
#endif
            return new RustHost.RustDayNightReading
            {
                Night = Palette(fields[0], fields[1], fields[2], fields[3]),
                Day = Palette(fields[4], fields[5], fields[6], fields[7]),
                Opacity = checked((byte)fields[8]),
                IsNight = (byte)(cycle ? (period is 2 or 4 ? 1 : 0) : fields[11]),
#if !NWNANALOG_STANDALONE
                Running = (byte)phase,
                T = phase == DayNightPhase.None ? 0 : elapsed / duration
#endif
            };
        }
    }

#if NWNANALOG_STANDALONE
    // One real scene owns both the update history and the native result.
    internal sealed class AreaDayNight : IDisposable
    {
        internal const int FieldCount = 16;
        private readonly int _thread = Environment.CurrentManagedThreadId;
        private readonly DbId _scene;
        private RustHost.RustDayNightMemory _memory;
        private RustHost.RustLightFrame _light;
        private bool _ready, _presenting, _disposed;
        internal float HeldSeconds { get; private set; } = -1;

        internal AreaDayNight(DbId scene)
        {
            if (!SceneDb.Scenes.Valid(scene)) throw new InvalidOperationException("No active lighting scene.");
            _scene = scene;
        }

        internal RustHost.RustLightSet Light => _ready && !_disposed ? _light.Light :
            throw new InvalidOperationException("No current CX light frame.");

        // The ClientArea palette words and physical flags are immutable across
        // an update. Time and the two live directions can change every tick.
        internal RustHost.RustDayNightStep Sample(DbId scene, ReadOnlySpan<int> fields,
            Vector3 moon, Vector3 sun, float elapsed, float duration, float delta, out bool night)
        {
            if (fields.Length != FieldCount || (uint)fields[15] > byte.MaxValue ||
                (uint)fields[13] > 1 || (uint)fields[14] > 1)
                throw new InvalidDataException("Invalid ClientArea flags.");
            var reading = AreaLightClock.ReadClock(fields, elapsed, duration);
            reading.MoonDir = DayNightBlend.ToRust(moon);
            reading.SunDir = DayNightBlend.ToRust(sun);
            // The server sets timeOfDay until its next clock message. A fixed
            // area runs neither transition, even if the module is in dusk.
            int period = fields[10] != 0 ? fields[9] : 0;
            var step = Update(scene, ref reading, period == 3 ? 1 : 0, period == 4 ? 1 : 0,
                elapsed, duration, delta);
            night = reading.IsNight != 0;
            return step;
        }

        internal RustHost.RustDayNightStep Update(DbId scene, ref RustHost.RustDayNightReading reading,
            int dawn, int dusk, float elapsed, float duration, float delta)
        {
            RequireOwner();
            if (_presenting || scene != _scene || !SceneDb.Scenes.Valid(scene))
                throw new InvalidOperationException("Stale area light input.");
            if (!Valid(reading.Day) || !Valid(reading.Night) || !Valid(reading.SunDir) || !Valid(reading.MoonDir))
                throw new InvalidDataException("Invalid day/night palette or direction.");
            reading.Area = (nint)_scene.Value;
            if (RustHost.cxrs_daynight_sample(ref reading, ref _memory, dawn, dusk, elapsed, duration,
                delta, out var step, out float heldSeconds) == 0)
                throw new InvalidDataException("CX rejected the area clock or transition.");
            HeldSeconds = heldSeconds;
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
            HeldSeconds = -1;
            _light = default;
            _memory = default;
            _disposed = true;
        }
    }
#endif
}
