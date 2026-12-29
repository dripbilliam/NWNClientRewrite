#if NWNANALOG_STANDALONE
using CX.Ui;
using NWNAnalog.AlloyHost;
using CX.Alloy.Db;
using CX.Services.Chat.Core;

namespace CX.Services.Chat;

public sealed unsafe partial class ChatService
{
    internal static void SettlePortrait(Action present)
    {
        // Hit rectangles are final layout positions. Let CX finish the slide
        // before comparing a recorded vertex to the corresponding live hit.
        for (int i = 0; ChatAnim.Residual != 0f; ++i)
        {
            if (i == 120) throw new InvalidDataException($"CX chat slide did not settle: {ChatAnim.Residual}.");
            Thread.Sleep(16);
            present();
        }
    }

    internal static void CheckPortraitDraw(PortraitHit hit, string image)
    {
        // The installed merchant supplies a tiny portrait and also has a medium variant.
        if (image != "po_hu_m_28_t") throw new InvalidDataException("Unexpected installed speaker.");
        var art = ActivePortraits();
        var held = art.Held("po_hu_m_28_m");
        if (held.IsNull || TexRegistry.Final(held))
            throw new InvalidDataException($"No medium portrait. Tiny held={!art.Held(image).IsNull}.");
        int tid = TextRig.ResolveSized(held, out int width, out int height);
        if (tid == 0 || width <= 0 || height <= 0 || TextRig._aurGet != null)
            throw new InvalidDataException("Chat portrait is not resident in the standalone catalog.");
        var band = MainWindow!.AboveNui ? _session!.Above! : _uiWindow!;
        var list = UiHostService.Windows(band.DrawBand);
        int matches = 0;
        var points = new List<(float X, float Y)>();
        for (int i = 0; i < list.CmdN; ++i)
        {
            var cmd = list.Cmds[i];
            if (cmd.Kind != UiDrawKind.Portrait || cmd.Tex != unchecked((uint)tid)) continue;
            if (cmd.Count != 6 || !cmd.Clip || cmd.Cw <= 0 || cmd.Ch <= 0)
                throw new InvalidDataException("Invalid portrait draw geometry.");
            int v = cmd.First * VertexBatch.Floats;
            float x = list.Verts[v] + cmd.OffX, y = list.Verts[v + 1] + cmd.OffY;
            points.Add((x, y));
            if (x >= hit.X && x < hit.X + hit.W && y >= hit.Y && y < hit.Y + hit.H) ++matches;
        }
        if (matches != 1) throw new InvalidDataException($"Expected one speaker quad in the CX hit, found {matches}, rect={hit.X},{hit.Y},{hit.W},{hit.H} residual={ChatAnim.Residual} points={string.Join(" ", points)}.");
        Console.WriteLine($"CX chat portrait image={image} medium={width}x{height} clipped=1 hit=matched");
    }

    internal static void CheckAreaArtReleased()
    {
        if (_session?.WindowSkin != null || _session?.ArtCatalog != null || TextRig.RecordingPortrait != null)
            throw new InvalidDataException("Retired area retained a chat art owner.");
        _settings.Panel.CheckReleasedImages();
    }

    internal static void CheckChatProbe()
    {
        if (!Render.ChatSkin.Native || _session?.WindowSkin is not { Armed: true } skin ||
            ChatCatalog(skin) != null)
            throw new InvalidDataException("Missing native chat skin or catalog available outside the owner draw.");
    }

    private static Skin CheckChatArt(Action present)
    {
        CheckChatProbe();
        var band = MainWindow!.AboveNui ? _session!.Above! : _uiWindow!;
        var draw = band.DrawContent!;
        var skin = _session!.WindowSkin!;
        int frames = 0;
        // Only count commands emitted by the original chat window itself.
        band.DrawContent = () =>
        {
            var stream = UiHostService.Windows(band.DrawBand);
            int first = stream.CmdN;
            draw();
            uint frame = skin.CheckResidentFrame(false);
            for (int i = first; i < stream.CmdN; ++i)
            {
                var cmd = stream.Cmds[i];
                if (cmd.Kind == UiDrawKind.Skin && cmd.Tex == frame && cmd.Count > 0) frames++;
            }
        };
        try { present(); }
        finally { band.DrawContent = draw; }
        if (frames == 0) throw new InvalidDataException("No native frame command from the chat window.");
        Console.WriteLine($"CX chat native frame draws={frames} catalog=owned");
        return skin;
    }

    internal static Action CheckPortraitLifetime(ChatConnection input, Action present)
    {
        var art = ActivePortraits();
        const string installed = "po_hu_m_28_m", missing = "zz_no_chat_33";
        AppendStandalone(input, "area"u8, 1, 8, 0xfffffffe, "po_hu_m_28_t"u8);
        AppendStandalone(input, "unavailable"u8, 1, 8, 0xfffffffe, "zz_no_chat_33"u8);
        present();
        var skin = CheckChatArt(present);
        var owned = art.Held(installed);
        if (owned.IsNull || TextRig.ResolveSized(owned, out _, out _) == 0 || !TexRegistry.Final(art.Held(missing)))
            throw new InvalidDataException("The chat catalog mixed up the missing and installed portraits.");
        return () =>
        {
            CheckAreaArtReleased();
            if (!skin.ReleasedForCheck) throw new InvalidDataException("Chat retained its native frame.");
            Console.WriteLine($"CX chat skin release=clean cachedLook={Render.ChatSkin.Native}");
            if (!art.Held(installed).IsNull || !art.Held(missing).IsNull || TextRig.RecordingPortrait != null ||
                TexRegistry.StateOf(owned) is not (TexState.Idle or TexState.Free))
                throw new InvalidDataException($"Released chat surface retained a portrait: {TexRegistry.StateOf(owned)}.");
            Console.WriteLine("CX chat portrait missing=absent release=clean");
        };
    }

    internal static ChatPortraits ActivePortraits()
    {
        var active = _session ?? throw new InvalidOperationException("No active chat.");
        if (active.BelowArt == null || active.AboveArt == null || TextRig.RecordingPortrait != null)
            throw new InvalidDataException("Missing or still recording a CX portrait band.");
        return MainWindow!.AboveNui ? active.AboveArt : active.BelowArt;
    }
}
#endif