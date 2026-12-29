using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;

namespace CX.Ui;

// Test-only observations. Do not acquire a reference or generate artwork here.
public sealed partial class Skin
{
    internal bool ReleasedForCheck => !Armed && _catalog == null && PartsCleared;
    internal bool PartsCleared =>
        (_partsHeld == null || Array.TrueForAll(_partsHeld, id => id.IsNull)) &&
        Array.TrueForAll(_tid, t => t == 0);

    // Header and edit share the frame texture. A full-size center quad is
    // specific to the frame, even if CX merges adjacent skin commands.
    private static bool CoversPanel(UiDrawList stream, in UiCmd cmd, KnobPanel panel)
    {
        if (cmd.Clip || panel.Collapsed || cmd.Count < 9 * 6) return false;
        var p = stream.Verts;
        const int stride = VertexBatch.Floats;
        for (int v = cmd.First; v + 5 < cmd.First + cmd.Count; v += 6)
        {
            int a = v * stride, b = (v + 2) * stride;
            if (Math.Abs(p[a] + cmd.OffX - panel.X) <= 5 && Math.Abs(p[b] + cmd.OffX - panel.X - panel.W) <= 5 &&
                Math.Abs(p[a + 1] + cmd.OffY - panel.Y) <= 5 && Math.Abs(p[b + 1] + cmd.OffY - panel.Y - panel.H) <= 5)
                return true;
        }
        return false;
    }

    internal int CountFrameDraws(Window band, Action present)
    {
        var draw = band.DrawContent!;
        int frames = 0;
        // Only count commands emitted by the original window itself.
        band.DrawContent = () =>
        {
            var stream = UiHostService.Windows(band.DrawBand);
            int first = stream.VertN / VertexBatch.Floats;
            int start = Math.Max(0, stream.CmdN - 1);
            draw();
            uint frame = CheckResidentFrame(false);
            for (int i = start; i < stream.CmdN; ++i)
            {
                var cmd = stream.Cmds[i];
                if (cmd.Kind == UiDrawKind.Skin && cmd.Tex == frame && cmd.Count > 0 &&
                    cmd.First + cmd.Count > first) frames++;
            }
        };
        try { present(); }
        finally { band.DrawContent = draw; }
        return frames;
    }

    internal uint CheckResidentFrame(bool clipped)
    {
        if (!Armed || !ReferenceEquals(_catalog, TexRegistry.TextureFiles) ||
            _partsHeld == null || _partsHeld.Length != NativeChrome.Count)
            throw new InvalidDataException($"Missing native artwork {Missing}.");
        for (int i = 0; i < _partsHeld.Length; i++)
        {
            TexId id = _partsHeld[i];
            if (!TexRegistry.TryResident(id, out uint tex, out _) || !VkTextures.Resident(tex) ||
                tex != unchecked((uint)_tid[i]) || _w[i] <= 0 || _h[i] <= 0 ||
                !string.Equals(TexRegistry.ResrefOf(id), _res[i], StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException($"Lost native {_res[i]} clip={clipped} part={i} id={id.Value} state={TexRegistry.StateOf(id)} res={TexRegistry.ResrefOf(id)} live={tex} used={_tid[i]} size={_w[i]}x{_h[i]} resident={VkTextures.Resident(tex)}.");
        }
        return unchecked((uint)_tid[NativeChrome.Frame]);
    }

    internal int CheckImages(UiDrawList stream, KnobPanel panel, bool clipped)
    {
        uint frameId = CheckResidentFrame(clipped);
        int draws = 0;
        bool frame = false, close = false;
        foreach (ref readonly var cmd in stream.Cmds.AsSpan(0, stream.CmdN))
        {
            if (cmd.Kind != UiDrawKind.Skin || cmd.Clip != clipped) continue;
            if (cmd.Count <= 0 || Array.IndexOf(_tid, unchecked((int)cmd.Tex)) < 0 ||
                (clipped && (cmd.Cw <= 0 || cmd.Ch <= 0)))
                throw new InvalidDataException("Invalid CX settings draw.");
            draws++;
            frame |= cmd.Tex == frameId && CoversPanel(stream, cmd, panel);
            close |= cmd.Tex == unchecked((uint)_tid[NativeChrome.Close]);
        }
        if (draws == 0 || !clipped && !(frame && close))
            throw new InvalidDataException($"Settings art clipped={clipped} draws={draws} frame={frame} close={close}.");
        return draws;
    }
}

public sealed partial class KnobPanel
{
    internal void CheckSettingsImages(UiDrawList stream)
    {
        int frame = _chrome.Raw.CheckImages(stream, this, false);
        int rows = _rowArt.Raw.CheckImages(stream, this, true);
        Console.WriteLine($"CX settings art parts={NativeChrome.Count} frame={frame} rows={rows} resident=True");
    }

    internal void CheckReleasedImages()
    {
        if (!_chrome.Raw.ReleasedForCheck || !_rowArt.Raw.ReleasedForCheck)
            throw new InvalidDataException("Settings kept references after owner release.");
    }

    internal void CheckRefusal(UiDrawList stream)
    {
        Skin frame = _chrome.Raw, rows = _rowArt.Raw;
        if (frame.Armed || frame.Missing != "slider=zz_missing_176" || !frame.PartsCleared ||
            rows.Armed || !rows.PartsCleared)
            throw new InvalidDataException($"Failed skin withdrawal missing={frame.Missing} frameClear={frame.PartsCleared} rowsClear={rows.PartsCleared} rowsArmed={rows.Armed}.");
        foreach (ref readonly var cmd in stream.Cmds.AsSpan(0, stream.CmdN))
            if (cmd.Kind == UiDrawKind.Skin) throw new InvalidDataException("Refused skin still drew.");
        Console.WriteLine("CX settings live missing slider refused frame=clear rows=clear");
    }
}