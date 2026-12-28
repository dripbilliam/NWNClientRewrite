using System.Text.Json;
using CX.Alloy.Db;

namespace NWNAnalog.AlloyHost;

internal static class ServerNuiDiagnosticsCheck
{
    internal static void Run(ServerNuiSession session, IResourceSource catalog, Action<int, long> opened)
    {
        void Frame(object data) => session.Receive(JsonSerializer.SerializeToUtf8Bytes(data));
        const int token = 17;
        const long first = 5001, second = 5002;
        void Bind(long serial, params string[] names) => Frame(new
        {
            kind = "nui-binds", major = 55, minor = 4,
            updates = names.Select(bind => new { token, nativeSerial = serial, bind, value = 1 })
        });
        void Close(long serial) => Frame(new { kind = "nui-destroy", major = 55, minor = 2, token, nativeSerial = serial });
        void Check(int expected, bool enabled = true, long opening = 0)
        {
            session.Update(catalog);
#if NWNANALOG_STANDALONE
            if (opening != 0) opened(token, opening);
#endif
            int actual = session.PollBindDiagnostics(enabled);
            if (actual != expected || session.PollBindDiagnostics(enabled) != 0 || session.Next() != null)
                throw new InvalidOperationException($"Debug Nui expected {expected} unknown bindings, got {actual}, or produced output.");
        }

        Frame(new
        {
            kind = "nui-create", major = 55, minor = 1, token, nativeSerial = first, id = "diagnostic", format = 1,
            layout = new
            {
                title = new { bind = "caption" }, cx = new { background = new { bind = "panel_bg" } },
                root = new { type = "group", children = new[] {
                    new { type = "label", visible = false, value = new { bind = "hidden" } }
                } }
            }
        });
        Bind(first, "disabled");
        Check(0, opening: first);
        Bind(first, "caption", "hidden", "panel_bg", "unknown", "unknown");
        Bind(first - 1, "stale");
        Check(2);
        Bind(first, "next");
        Frame(new
        {
            kind = "nui-layout", major = 55, minor = 5, token, nativeSerial = first, element = "_window_",
            layout = new { type = "label", value = new { bind = "next" } }
        });
        Bind(first, "hidden");
        Check(0);
        Bind(first, "withdrawn");
        Close(first);
        Check(0);
        Frame(new
        {
            kind = "nui-create", major = 55, minor = 1, token, nativeSerial = second, id = "diagnostic", format = 1,
            layout = new { root = new { type = "label", value = "other" } }
        });
        Bind(first, "old");
        Bind(second, "next");
        Check(1, opening: second);
        Bind(second, "discard");
        Check(0, false);
        Bind(second, "disabled");
        Check(0);
        Close(second);
        Check(0, false);
        if (session.Count != 0) throw new InvalidOperationException("Debug Nui retained a window.");
        Console.WriteLine("Debug Nui disabled, enabled, CX policy, replace, detach, duplicate, reuse and release passed with no extra replies.");
    }
}
