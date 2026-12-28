#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using CX.Engine;
using CX.Framework;
using CX.Services.Nameplate;

namespace CX.Framework
{
    public static unsafe partial class RustHost
    {
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        private static extern int cxrs_window_combat_text(byte active, byte disclosed, byte bubble, uint id,
            ExoStringRec* text, ExoStringRec* font, Vec3 colour,
            delegate* unmanaged[Cdecl]<uint, byte, byte*, nuint, float, float, float, void> note);

        internal static bool CaptureFloaty(bool active, bool disclosed, bool bubble, uint id,
            ReadOnlySpan<byte> body, ReadOnlySpan<byte> font, Vec3 colour,
            delegate* unmanaged[Cdecl]<uint, byte, byte*, nuint, float, float, float, void> note)
        {
            fixed (byte* line = body, face = font)
            {
                ExoStringRec text = new() { Buf = line, Len = (uint)body.Length };
                ExoStringRec name = new() { Buf = face, Len = (uint)font.Length };
                int result = cxrs_window_combat_text((byte)(active ? 1 : 0), (byte)(disclosed ? 1 : 0),
                    (byte)(bubble ? 1 : 0), id, &text, &name, colour, note);
                return result switch
                {
                    0 => false,
                    1 => true,
                    _ => throw new InvalidOperationException("CX combat capture unavailable.")
                };
            }
        }
    }
}

namespace CX.Services.CombatText
{
    public sealed unsafe partial class CombatTextService
    {
        internal static bool CaptureStandalone(PlateObject source, ReadOnlySpan<byte> body,
            ReadOnlySpan<byte> font, Vec3 colour)
        {
            var current = TargetDisclosure.Borrow(NameplateService.StandaloneInput, source.Id,
                source.NativeLifetime, source.KnownLifetime, source.Identity);
            return RustHost.CaptureFloaty(StandaloneActive, ReferenceEquals(current, source),
                source.Anchor.HasValue, source.Id, body, font, colour, &OnRustNoteFloaty);
        }
    }
}
#endif
