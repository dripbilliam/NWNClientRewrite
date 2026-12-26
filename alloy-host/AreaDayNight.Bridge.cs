#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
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
    // One real scene owns both the update history and the native result.
    // A scene ID is only an identity. CX never dereferences it.
    internal sealed class AreaDayNight : IDisposable
    {
        private readonly int _thread = Environment.CurrentManagedThreadId;
        private readonly DbId _scene;
        private RustHost.RustDayNightMemory _memory;
        private bool _disposed;

        internal AreaDayNight(DbId scene)
        {
            if (!SceneDb.Scenes.Valid(scene)) throw new InvalidOperationException("No active lighting scene.");
            _scene = scene;
        }

        internal RustHost.RustDayNightStep Update(DbId scene, ref RustHost.RustDayNightReading reading, float delta)
        {
            RequireOwner();
            if (scene != _scene || !SceneDb.Scenes.Valid(scene))
                throw new InvalidOperationException("Stale area light input.");
            if (!Valid(reading.Day) || !Valid(reading.Night) || !Valid(reading.SunDir) || !Valid(reading.MoonDir))
                throw new InvalidDataException("Invalid day/night palette or direction.");
            reading.Area = (nint)_scene.Value;
            if (RustHost.cxrs_daynight_area(ref reading, ref _memory, delta, out var step) == 0)
                throw new InvalidDataException("CX rejected the area clock or transition.");
            return step;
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
            _memory = default;
            _disposed = true;
        }
    }
}
#endif
