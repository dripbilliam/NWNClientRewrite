using System.Runtime.InteropServices;
using System.Text.Json;
using CX.Framework;
using CX.Services.Camera;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static unsafe class MouseQueueCheck
{
    [StructLayout(LayoutKind.Sequential)]
    private struct Facts
    {
        internal int Queued;
        internal byte Attacking;
        internal uint Target;
    }

    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_mouse_feedback_read(int generation, long view, uint player, out Facts result);

    private static int _reads, _fires;
    private static bool _fail;
    private static MouseLookService.WindowFeedback _current;

    [UnmanagedCallersOnly(CallConvs = [typeof(System.Runtime.CompilerServices.CallConvCdecl)])]
    private static byte Reader(MouseLookService.WindowFeedback* facts)
    {
        ++_reads;
        if (facts == null || _fail) return 0;
        *facts = _current;
        return 1;
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(System.Runtime.CompilerServices.CallConvCdecl)])]
    private static byte RejectFire(int serial, uint obj)
    {
        ++_fires;
        return 0;
    }

    internal static void Check(JsonElement record, JsonElement data, int generation)
    {
        long view = long.Parse(Environment.GetEnvironmentVariable("NWNANALOG_TARGET_VIEW")!);
        uint player = record.GetProperty("facts").GetProperty("playerOid").GetUInt32();
        uint door = record.GetProperty("doorId").GetUInt32();
        var packets = data.GetProperty("packets");
        var first = packets.EnumerateObject().First().Value.GetBytesFromBase64();
        bool Submit(int owner, byte[] bytes, int length)
        {
            fixed (byte* p = bytes) return MouseLookService.RequestStandalone(owner, view, player, p, length);
        }
        void Clean()
        {
            var report = RustHost.MouseLookReport();
            if (report.FeedbackReady != 0 || report.FbSent != 0 || report.FbKind != 0 ||
                report.FbTarget != 0 || report.FbAgeMs != -1 || report.FbQueued != 0 ||
                report.FbAttacking != 0 || report.FbAiTarget != 0 || _fires != 0 ||
                Submit(generation, first, first.Length) ||
                cxrs_mouse_feedback_read(generation, view, player, out _) != 0)
                throw new InvalidDataException("Feedback survived withdrawal.");
        }

        Clean();
        MouseLookService.BindWindowTarget(generation, view, player, &RejectFire);
        try
        {
            int before = _reads;
            MouseLookService.BindWindowFeedback(generation, view, player, &Reader);
            var sample = RustHost.ActionFeedbackSample();
            if (sample.Ready != 1 || sample.Enabled != 0 || _reads != before ||
                RustHost.MouseLookReport().FeedbackReady != 1 ||
                RustHost.cxrs_mouse_feedback_bind(generation, view, player, &Reader) != 0 ||
                Submit(generation - 1, first, first.Length) || Submit(generation, first, 2) ||
                Submit(generation, [112, 54, 1], 3) || Task.Run(() => Submit(generation, first, first.Length)).Result ||
                cxrs_mouse_feedback_read(generation - 1, view, player, out _) != 0 || _reads != before)
                throw new InvalidDataException("CX feedback owner, mode or protocol gate failed.");

            // The latch itself checks the declared length. An incomplete
            // message reaches it without generating a pulse.
            if (!Submit(generation, first, 7) || RustHost.MouseLookReport().FbSent != 0)
                throw new InvalidDataException("Short feedback body generated an action.");
            if (data.TryGetProperty("queue", out var queue))
                CheckQueue(queue, generation, view, player);

            int sent = 0;
            uint expectedTarget = 0;
            byte expectedMinor = 0;
            foreach (var packet in packets.EnumerateObject())
            {
                var bytes = packet.Value.GetBytesFromBase64();
                if (!Submit(generation, bytes, bytes.Length))
                    throw new InvalidDataException($"CX refused {packet.Name} feedback.");
                switch (packet.Name)
                {
                    case "cancel":
                        expectedTarget = 0;
                        expectedMinor = 0;
                        break;
                    case "drive": case "split": case "abort": case "group": break;
                    default:
                        ++sent;
                        expectedTarget = packet.Name == "point" ? 0 : door;
                        expectedMinor = bytes[2];
                        break;
                }
                var now = RustHost.MouseLookReport();
                if (now.FbTarget != expectedTarget || now.FbKind != expectedMinor ||
                    now.FbSent != sent || (now.FbAgeMs == -1) != (expectedMinor == 0))
                    throw new InvalidDataException($"CX feedback for {packet.Name} gave {now.FbSent} sends, kind {now.FbKind}, target {now.FbTarget}.");
            }
            if (sent == 0) throw new InvalidDataException("No real player feedback requests.");

            // Interact keeps the same controlled player when the HUD is
            // hidden. Requests already sent by that player still arrive.
            if (packets.TryGetProperty("attack", out var attack))
            {
                var order = attack.GetBytesFromBase64();
                var cancel = packets.GetProperty("cancel").GetBytesFromBase64();
                try
                {
                    WindowInputs.PublishSession(true, hudHidden: true);
                    if (!GameGate.InModule || !GameGate.InWorld || GameGate.InGame || RustHost.TargetFireReady ||
                        Submit(generation - 1, order, order.Length))
                        throw new InvalidDataException("Unexpected hidden HUD admission.");
                    if (!Submit(generation, order, order.Length))
                        throw new InvalidDataException("CX rejected the admitted player's attack while the HUD was hidden.");
                    var hidden = RustHost.MouseLookReport();
                    if (hidden.FbSent != sent + 1 || hidden.FbTarget != door || hidden.FbKind != order[2])
                        throw new InvalidDataException("Hidden HUD lost the native attack latch.");
                    WindowInputs.PublishSession(true, modal: true, optionsShown: true);
                    if (!GameGate.InModule || GameGate.InWorld || !GameGate.OptionsOpen || GameGate.InGame ||
                        !Submit(generation, cancel, cancel.Length))
                        throw new InvalidDataException("CX rejected a queued cancellation with options open.");
                }
                finally { WindowInputs.PublishSession(true); }
                var resumed = RustHost.MouseLookReport();
                if (!GameGate.InGame || resumed.FeedbackReady != 1 || resumed.FbTarget != 0 ||
                    resumed.FbKind != 0 || resumed.FbSent != sent + 1 || resumed.FbAgeMs != -1 ||
                    !Submit(generation, order, order.Length) || RustHost.MouseLookReport().FbSent != sent + 2)
                    throw new InvalidDataException("CX lost the player or cancellation on HUD return.");
                Console.WriteLine("CX mouse HUD hidden=attack options=cancel resumed=attack stale=refused");
            }
        }
        finally
        {
            MouseLookService.ReleaseWindowTarget(generation, view, player);
            _current = default;
            _fail = false;
        }
        Clean();
    }

    private static void CheckQueue(JsonElement queue, int generation, long view, uint player)
    {
        uint target = queue.GetProperty("target").GetUInt32();
        int index = 0;
        int[] expected = [0, 1, 2, 0];
        foreach (var row in queue.GetProperty("samples").EnumerateArray())
        {
            int slots = row.GetProperty("slots").GetArrayLength();
            _current = new()
            {
                HasPanel = 1, HasCurrent = (byte)(slots == 0 ? 0 : 1), QueuedCount = Math.Max(0, slots - 1),
                HasCreature = 1, AiState = row.GetProperty("state").GetByte(),
                AiTarget = row.GetProperty("aiTarget").GetUInt32()
            };
            bool attacking = index is 1 or 2;
            int before = _reads;
            if (cxrs_mouse_feedback_read(generation, view, player, out var facts) != 1 || _reads != before + 1 ||
                facts.Queued != expected[index] || facts.Attacking != (attacking ? 1 : 0) ||
                facts.Target != (attacking ? target : 0))
                throw new InvalidDataException($"CX lost installed queue or AI target at stage {index}.");
            ++index;
        }
        _current = default;
        if (index != expected.Length || cxrs_mouse_feedback_read(generation, view, player, out var empty) != 1 ||
            empty.Queued != 0 || empty.Attacking != 0 || empty.Target != 0)
            throw new InvalidDataException("Missing actor or panel retained feedback.");
        _fail = true;
        if (cxrs_mouse_feedback_read(generation, view, player, out _) != 0)
            throw new InvalidDataException("Unreadable feedback sample accepted.");
        _fail = false;
        Console.WriteLine("CX mouse queue counts=0,1,2,0 target=matched no-panel=empty failure=refused");
    }
}