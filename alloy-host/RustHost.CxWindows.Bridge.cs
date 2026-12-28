#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using System.Text;
using NWNAnalog.AlloyHost;

namespace CX.Framework;

// Rust borrows each UTF-8 span only for the duration of the native call.
public static unsafe partial class RustHost
{
    [StructLayout(LayoutKind.Sequential)]
    private struct NuiCxPair
    {
        public byte* Name;
        public nuint NameLen;
        public byte* Json;
        public nuint JsonLen;
    }

    [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_nui_cx_standalone_start(nint ctx, nint setCb);

    [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_nui_cx_standalone_stop(nint ctx);

    [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
    private static extern int cxrs_nui_cx_standalone_open_document(
        nint ctx, nint owner, byte* id, nuint idLen, byte* json, nuint jsonLen, nint document);

    [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_nui_cx_standalone_close(nint ctx, nint owner);

    [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_nui_cx_standalone_tick_document(
        nint ctx, nint owner, NuiCxPair* updates, nuint count, nint bindCb, nint refusalCb, ref byte closed);

    internal static bool NuiCxStandaloneStart(nint ctx, nint setCb)
        => cxrs_nui_cx_standalone_start(ctx, setCb) != 0;

    internal static bool NuiCxStandaloneStop(nint ctx)
        => cxrs_nui_cx_standalone_stop(ctx) != 0;

    internal static int NuiCxStandaloneOpen(nint ctx, nint owner, string id, string json)
    {
        byte[] name = Encoding.UTF8.GetBytes(id);
        byte[] body = Encoding.UTF8.GetBytes(json);
        fixed (byte* n = name, b = body)
        {
            nint document = NuiHydration.nwn_nui_json_parse(b, (nuint)body.Length);
            if (document == 0) throw new InvalidDataException("Invalid native server window document.");
            try
            {
                return cxrs_nui_cx_standalone_open_document(ctx, owner, n, (nuint)name.Length,
                    b, (nuint)body.Length, document);
            }
            finally { NuiHydration.nwn_nui_json_release(document); }
        }
    }

    internal static bool NuiCxStandaloneClose(nint ctx, nint owner)
        => cxrs_nui_cx_standalone_close(ctx, owner) != 0;

    internal static bool NuiCxStandaloneTick(nint ctx, nint owner,
        IReadOnlyList<(string Name, string Json)> updates, nint bindCb, nint refusalCb, ref byte closed)
    {
        int count = updates.Count;
        if (count == 0)
            return cxrs_nui_cx_standalone_tick_document(ctx, owner, null, 0, bindCb, refusalCb, ref closed) != 0;

        // Rust borrows all pairs synchronously, including repeated names in wire order.
        int size = 0;
        for (int i = 0; i < count; ++i)
        {
            var (name, json) = updates[i];
            size = checked(size + Encoding.UTF8.GetByteCount(name) + Encoding.UTF8.GetByteCount(json));
        }
        var bytes = new byte[size];
        fixed (byte* p = bytes)
        fixed (NuiCxPair* pairs = new NuiCxPair[count])
        {
            int at = 0;
            for (int i = 0; i < count; ++i)
            {
                var (name, json) = updates[i];
                int n = Encoding.UTF8.GetBytes(name, bytes.AsSpan(at));
                pairs[i].Name = p + at;
                pairs[i].NameLen = (nuint)n;
                at += n;
                int j = Encoding.UTF8.GetBytes(json, bytes.AsSpan(at));
                pairs[i].Json = j == 0 ? null : p + at;
                pairs[i].JsonLen = (nuint)j;
                at += j;
            }
            return cxrs_nui_cx_standalone_tick_document(ctx, owner, pairs, (nuint)count, bindCb, refusalCb, ref closed) != 0;
        }
    }
}
#endif