#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using CX.Framework;
using NWNAnalog.AlloyHost;

namespace CX.Framework
{
    public static unsafe partial class RustHost
    {
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern byte cxrs_chat_window_line(
            byte* raw, nuint length, uint channel, int minor, uint player,
            byte* portrait, nuint portraitLength,
            delegate* unmanaged[Cdecl]<byte*, nuint, uint, uint, int, uint, int, byte*, nuint, void> ingest);
    }
}

namespace CX.Services.Chat
{
    public sealed unsafe partial class ChatService
    {
        internal static void AppendStandalone(ChatConnection input, ReadOnlySpan<byte> raw,
            uint channel, int minor, uint player, ReadOnlySpan<byte> portrait)
        {
            if (_session is not { Area: true } session || input != session.Input)
                throw new InvalidOperationException("Retired chat receiver.");

            // The host and CX callbacks are synchronous on this connection's UI thread.
            // OnRustIngest catches faults at its native boundary. A full ring's size
            // cannot distinguish an accepted append from a failed one.
            long before = _ingestCount, faults = _faults;
            fixed (byte* bytes = raw)
            fixed (byte* name = portrait)
            {
                if (RustHost.cxrs_chat_window_line(bytes, (nuint)raw.Length, channel, minor, player,
                        name, (nuint)portrait.Length, &OnRustIngest) != 1)
                    throw new InvalidDataException("CX refused the incoming chat fields.");
            }
            if (_faults != faults || _ingestCount != before + 1)
                throw new InvalidOperationException("CX could not confirm one incoming chat line.");
        }
    }
}
#endif