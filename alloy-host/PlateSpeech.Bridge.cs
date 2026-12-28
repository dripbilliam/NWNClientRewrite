#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using System.Text;
using CX.Engine;
using CX.Framework;
using CX.Services.Chat;

namespace CX.Framework
{
    public static unsafe partial class RustHost
    {
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern byte cxrs_window_plate_bubbles();

        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern byte cxrs_window_plate_hilite(int on);

        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern uint cxrs_window_plate_text_capacity();

        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern int cxrs_window_plate_text(ExoStringRec* text, byte* output, uint capacity, out int full);
    }
}

namespace CX.Services.Nameplate
{
    public sealed unsafe partial class NameplateService
    {
        private static bool HasSpeechChannels => StandaloneActive && ChatService.StandaloneAreaActive;

        internal static (uint Rgb, float Alpha, float Shear) ObservedStyle(int channel)
        {
            var style = StyleOf(channel);
            return (style.Rgb, style.Alpha, style.Shear);
        }

        internal static void AreaHighlight(bool enabled)
        {
            if (!StandaloneActive) throw new InvalidOperationException("No nameplate area.");
            if (RustHost.cxrs_window_plate_hilite(enabled ? 1 : 0) != 0)
                _table.NoteDismissBubbles(creaturesOnly: true);
        }

        internal static void BubbleStandalone(uint id, ReadOnlySpan<byte> text, int channel,
            float perChar, float fixedSec, long ageMs)
        {
            var obj = DisclosedObject(id);
            if (RustHost.cxrs_window_plate_bubbles() == 0 || !NameplateNative.ChannelBubbles(channel)) return;
            long posted = checked(Environment.TickCount64 - ageMs);
            // Ordinary speech supplies the body. The SSF receipt already
            // contains the game's prefix. A blank is an explicit end event.
            if (channel >= 0 && !text.IsEmpty && NameplateNative.SpeakerPrefixed(obj.Type))
            {
                string prefix = $"[{obj.Name}]: ";
                var message = new byte[checked(prefix.Length + text.Length)];
                Encoding.Latin1.GetBytes(prefix, message);
                text.CopyTo(message.AsSpan(prefix.Length));
                text = message;
            }

            uint cap = RustHost.cxrs_window_plate_text_capacity();
            byte* buffer = stackalloc byte[checked((int)cap)];
            fixed (byte* body = text)
            {
                ExoStringRec record = new() { Buf = body, Len = (uint)text.Length };
                int size = RustHost.cxrs_window_plate_text(&record, buffer, cap, out int full);
                if ((uint)size > cap) throw new InvalidDataException("CX rejected speech bytes.");
                _table.NoteBubble(obj, RustHost.DecodeLatin1Bytes(buffer, (nuint)size),
                    NameplateNative.Decay(full, perChar, fixedSec), channel, posted);
            }
        }
    }

    public sealed partial class PlateTable
    {
        internal void NoteBubble(PlateObject obj, string text, float decaySec, int channel, long nowMs)
            => NoteBubble(Capture(obj), text, decaySec, channel, nowMs);
    }
}
#endif
