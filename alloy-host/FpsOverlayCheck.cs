using CX.Framework;
using CX.Services.Perf;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    private static bool _checkReadout;

    // Only the isolated NUI travel trial opts in. Never save the toggle
    // or copy any FPS, duration, latency or glyph data into a receipt.
    private static void StartReadoutCheck(string peer)
    {
        if (Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_NUI_MODEL_CHECK") != "1" ||
            Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_NUI_TRAVEL_CHECK") != "1" ||
            Environment.GetEnvironmentVariable("NWNANALOG_NUI_TRIAL_READOUT") != "1") return;
        if (peer != "127.0.0.1:5135" || _checkReadout || !ServerPing.StandaloneBound ||
            ServerPing.StandaloneRunning || ServerPing.LastMs >= 0 || FpsKnobs.Enabled.Enforced ||
            FpsKnobs.Enabled.V || !FpsKnobs.Enabled.Enforce("1"))
            throw new InvalidOperationException("Invalid private readout admission.");
        _checkReadout = true;
    }

    private static void EndReadoutCheck()
    {
        if (!_checkReadout) return;
        _checkReadout = false;
        bool retired = !ServerPing.StandaloneBound && !ServerPing.StandaloneRunning && ServerPing.LastMs < 0;
        FpsKnobs.Enabled.Release();
        if (FpsKnobs.Enabled.V || !retired)
            throw new InvalidOperationException("Retired readout retained a server binding, worker or reply.");
    }

    private static bool ReadoutDrawn()
    {
        if (_fpsWindow == null || !UiHost.Windows.Contains(_fpsWindow) || !GameGate.InGame) return false;
        var list = UiHostService.Windows(_fpsWindow.DrawBand);
#if NWNANALOG_STANDALONE
        if (_readoutFrame != UiHost.DrawFrameNo || _readoutEnd <= _readoutFirst ||
            _readoutEnd > list.VertN || _fpsWindow.W <= 0 || _fpsWindow.H <= 0) return false;
        for (int i = 0; i < list.CmdN; i++)
        {
            ref readonly var cmd = ref list.Cmds[i];
            if (cmd.Kind == UiDrawKind.Text && cmd.First < _readoutEnd &&
                cmd.First + cmd.Count > _readoutFirst && cmd.OffX == _fpsWindow.X && cmd.OffY == _fpsWindow.Y)
                return true;
        }
#else
        for (int i = 0; i < list.CmdN; i++)
        {
            ref readonly var cmd = ref list.Cmds[i];
            if (cmd.Kind != UiDrawKind.Text || cmd.OffY != 6f || cmd.Count <= 6) continue;
            // CX draws a backing rectangle at (0, 0) before its glyphs,
            // translated six pixels from the right and top viewport edges.
            int v = cmd.First * VertexBatch.Floats;
            if (list.Verts[v] == 0 && list.Verts[v + 1] == 0 && list.Verts[v + 7] == .55f &&
                Math.Abs(cmd.OffX + list.Verts[v + VertexBatch.Floats] - (TextRig.ViewportW - 6f)) < .01f)
                return true;
        }
#endif
        return false;
    }
}
