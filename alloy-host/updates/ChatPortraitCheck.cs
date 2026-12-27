#if NWNANALOG_STANDALONE
using CX.Ui;

namespace CX.Services.Chat;

public sealed unsafe partial class ChatService
{
    internal static ChatPortraits ActivePortraits()
    {
        var active = _session ?? throw new InvalidOperationException("No active chat.");
        if (active.BelowArt == null || active.AboveArt == null || TextRig.RecordingPortrait != null)
            throw new InvalidDataException("Missing or still recording a CX portrait band.");
        return MainWindow!.AboveNui ? active.AboveArt : active.BelowArt;
    }
}
#endif