#if NWNANALOG_STANDALONE
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Text;
using CX.Alloy.Db;
using CX.Framework;

namespace CX.Framework
{
    public static unsafe partial class RustHost
    {
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern byte cxrs_ui_sound_output(ulong owner, int generation,
            delegate* unmanaged[Cdecl]<ulong, int, byte*, int, byte> kind,
            delegate* unmanaged[Cdecl]<ulong, int, byte*, int, short*, int, int, void> play);
    }
}

namespace NWNAnalog.AlloyHost
{
    // Rust borrows the device and the active area's WAV catalog on the game thread.
    // The receiver consumes the name or the already synthesized sample before returning.
    internal sealed unsafe class UiSoundBinding : IDisposable
    {
        private static UiSoundBinding? _current;
        private readonly int _thread = Environment.CurrentManagedThreadId;
        private readonly int _generation;
        private readonly ulong _owner;
        private readonly delegate* unmanaged<ulong, int, byte*, int, short*, int, int, int> _send;
        private Exception? _error;

        internal UiSoundBinding(int generation, ulong owner,
            delegate* unmanaged<ulong, int, byte*, int, short*, int, int, int> send)
        {
            if (owner == 0 || generation < 0 || send == null || _current != null)
                throw new InvalidOperationException("Invalid or duplicate UI audio device.");
            _owner = owner;
            _generation = generation;
            _send = send;
            if (RustHost.cxrs_ui_sound_output(owner, generation, &Kind, &Play) != 1)
                throw new InvalidOperationException("CX refused the UI audio device.");
            _current = this;
        }

        private bool Current(ulong owner, int generation) =>
            _owner == owner && _generation == generation && _thread == Environment.CurrentManagedThreadId;

        [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
        private static byte Kind(ulong owner, int generation, byte* cue, int length)
        {
            var area = _current;
            if (area == null || !area.Current(owner, generation)) return 0;
            try
            {
                if (cue == null || length is < 1 or > 16) throw new InvalidDataException("Invalid UI sound name.");
                var source = TexRegistry.SessionSource ?? throw new InvalidOperationException("No UI sound catalog.");
                return checked((byte)source.StorageKind(Encoding.ASCII.GetString(cue, length), 4));
            }
            catch (Exception ex) { area._error ??= ex; return 0; }
        }

        [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
        private static void Play(ulong owner, int generation, byte* cue, int length, short* pcm, int count, int rate)
        {
            var area = _current;
            if (area == null || !area.Current(owner, generation) || area._error != null) return;
            try
            {
                if (area._send(owner, generation, cue, length, pcm, count, rate) != 1)
                    throw new InvalidOperationException("Area refused a CX UI sound.");
            }
            catch (Exception ex) { area._error ??= ex; }
        }

        internal void Check()
        {
            if (_error != null) throw new InvalidOperationException("CX UI audio delivery failed.", _error);
        }

        public void Dispose()
        {
            if (_current != this) return;
            if (_thread != Environment.CurrentManagedThreadId ||
                RustHost.cxrs_ui_sound_output(_owner, _generation, null, null) != 1)
                throw new InvalidOperationException("Could not release the CX UI audio device.");
            _current = null;
        }
    }
}
#endif