using System.Runtime.InteropServices;
using CX.Services.Camera;

#if NWNANALOG_STANDALONE
using CX.Framework;

namespace CX.Framework
{
    public static unsafe partial class RustHost
    {
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern byte* cxrs_mouse_feedback_name(in MouseLookService.FeedbackMinors ids, byte minor, out nuint count);

        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern byte cxrs_mouse_feedback_bind(int generation, long view, uint player,
            delegate* unmanaged[Cdecl]<MouseLookService.WindowFeedback*, byte> read);

        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern byte cxrs_mouse_feedback_request(int generation, long view, uint player,
            in MouseLookService.FeedbackMinors ids, byte* bytes, int count);
    }
}

namespace CX.Services.Camera
{
    public sealed unsafe partial class MouseLookService
    {
        // Device lifetime. Area replacement alone does not change the protocol.
        internal static FeedbackMinors? WindowFeedbackIds { get; set; }

        internal static void BindWindowFeedback(int generation, long view, uint player,
            delegate* unmanaged[Cdecl]<WindowFeedback*, byte> read)
        {
            if (!WindowFeedbackIds.HasValue ||
                RustHost.cxrs_mouse_feedback_bind(generation, view, player, read) != 1)
                throw new InvalidOperationException("CX refused the mouse feedback reader.");
        }

        internal static bool RequestStandalone(int generation, long view, uint player, byte* bytes, int count) =>
            WindowFeedbackIds is { } ids &&
            RustHost.cxrs_mouse_feedback_request(generation, view, player, in ids, bytes, count) == 1;

        [StructLayout(LayoutKind.Sequential)]
        internal struct FeedbackMinors
        {
            internal byte Cancel, Dialog, Item, UseObject, Cast, Selected;

            internal readonly string KindName(byte minor)
            {
                byte* label = RustHost.cxrs_mouse_feedback_name(in this, minor, out nuint count);
                if (label == null || count == 0)
                    throw new InvalidDataException("CX refused the feedback protocol.");
                return System.Text.Encoding.UTF8.GetString(label, checked((int)count));
            }
        }

        [StructLayout(LayoutKind.Sequential)]
        internal struct WindowFeedback
        {
            internal byte HasPanel, HasCurrent, HasCreature, AiState;
            internal int QueuedCount;
            internal uint AiTarget;
        }
    }
}
#endif

namespace NWNAnalog.AlloyHost
{
    internal static unsafe class MouseProtocolInput
    {
        internal static MouseLookService.FeedbackMinors Read(byte* minors, int count)
        {
            if (minors == null || count != sizeof(MouseLookService.FeedbackMinors))
                throw new InvalidDataException("Incomplete CX player request IDs.");
            for (int i = 0; i < count; i++)
                if (minors[i] == 0 || new ReadOnlySpan<byte>(minors, i).Contains(minors[i]))
                    throw new InvalidDataException("Invalid or repeated CX player request ID.");
            return *(MouseLookService.FeedbackMinors*)minors;
        }
    }
}