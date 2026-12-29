using CX.Services.Chat;
using CX.Services.Chat.Core;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

// Shared by live chat reports and installed-content checks.
internal static class ChatDrawCounts
{
    internal static (int Text, int Skin, int Portraits) Read(ChatWindow? main)
    {
        int textCommands = 0, skinCommands = 0, portraits = 0;
        if (main != null && ChatService.StandaloneAreaActive)
        {
            foreach (var layer in UiHost.Layers)
            {
#if NWNANALOG_STANDALONE
                if (ChatService.MainRecorder is not { } recorder ||
                    !recorder.TryGetRange(layer, out int first, out int end)) continue;
#else
                const int first = 0, end = int.MaxValue;
#endif
                var list = UiHostService.Windows(layer);
                for (int i = 0; i < list.CmdN; i++)
                {
                    var cmd = list.Cmds[i];
                    if (cmd.Kind is not (UiDrawKind.Text or UiDrawKind.Skin or UiDrawKind.Portrait)) continue;
                    int limit = Math.Min(cmd.First + cmd.Count, end);
                    for (int j = Math.Max(first, cmd.First); j < limit; j++)
                    {
                        int offset = j * VertexBatch.Floats;
                        float x = list.Verts[offset] + cmd.OffX, y = list.Verts[offset + 1] + cmd.OffY;
                        if (x < main.X || y < main.Y || x >= main.X + main.W || y >= main.Y + main.H) continue;
                        if (cmd.Kind == UiDrawKind.Text) ++textCommands;
                        else if (cmd.Kind == UiDrawKind.Skin) ++skinCommands;
                        else ++portraits;
                        break;
                    }
                }
            }
        }
        return (textCommands, skinCommands, portraits);
    }
}
