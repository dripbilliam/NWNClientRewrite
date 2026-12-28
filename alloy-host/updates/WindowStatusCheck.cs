using CX.Framework;
using CX.Services.Chat;
using CX.Services.Chat.Render;
using CX.Services.Nui;
using CX.Services.Perf;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class WindowStatusCheck
{
    private static void Enabled(Action<CommandRegistry> test)
    {
        var commands = CommandRegistry.Global;
        if (General.Commands.Enforced || !General.Commands.Enforce("1"))
            throw new InvalidDataException("Expected a free CX command setting.");
        try { test(commands); }
        finally { General.Commands.Release(); }
    }

    internal static void Chat(ChatConnection input, ChatCompletionCheck.CheckKey check, Action present)
    {
        if (string.IsNullOrEmpty(Environment.GetEnvironmentVariable("NWNANALOG_CHECK_CHILD"))) return;
        if (General.Commands.Enforced || !General.Commands.Enforce("0"))
            throw new InvalidDataException("Cannot close the CX command gate.");
        try
        {
            if (CommandRegistry.Global.Knows("/nui") || CommandRegistry.Global.TryDispatch("/nui", out _))
                throw new InvalidDataException("The local NUI command ignored the setting.");
        }
        finally { General.Commands.Release(); }
        Enabled(commands =>
        {
            int sent = input.Sent, before = ChatService.LineCount;
            check(18, "/", "/");
            check(8, "/nui", "nui");
            check(0, "");
            ChatSendCheck.Edge(input, true);
            ChatSendCheck.Edge(input, false);
            present();
            if (input.Events.Count != 0 || input.Sent != sent || ChatService.WantsKey ||
                ChatService.LineCount != before + 1 ||
                !WindowRenderer.RingScratch(ChatService.LineCount).Take(ChatService.LineCount)
                    .Any(l => l?.RawText.StartsWith("[nui] ", StringComparison.Ordinal) == true &&
                              l.RawText.Contains("Broken layouts explained:")))
                throw new InvalidDataException("The NUI report did not reach the chat window locally.");
            Console.WriteLine("CX status chat gate=honored reply=local sent=0");
        });
    }

    private static string Read(CommandRegistry commands)
    {
        if (!commands.TryDispatch("/nui", out var reply) || string.IsNullOrEmpty(reply))
            throw new InvalidDataException("Missing CX NUI report.");
        return reply;
    }

    internal static void Open() => Enabled(commands =>
    {
        var command = commands.Commands.Single(c => c.Name == "/nui");
        if (command.Run.Target != NuiKnobs.G || command.Exempt ||
            NuiKnobs.G.Status?.Method.DeclaringType != typeof(NuiService) ||
            !commands.TryDispatch("/nui solve", out var query) || query?.StartsWith("[nui] solve ") != true ||
            !Read(commands).StartsWith("[nui] Skipped "))
            throw new InvalidDataException("CX lost ownership of the NUI command.");
    });

    internal static void Child() => Enabled(commands =>
    {
        var draws = NuiService.Activity.Drawn;
        string child = Read(commands), again = Read(commands);
        Console.WriteLine($"CX status child {child}");
        Console.WriteLine($"CX status repeat {again}");
        if (!child.Contains("of 28 widget draws") || !child.Contains("Under the pointer: \"third\" row -1") ||
            !child.Contains(EnginePerfKnobs.Enabled.Boot ? "Layout solve (Rust):" : "Layout solve:") ||
            !again.Contains("Skipped 0 of 0 widget draws") || !again.Contains("No layout solved since") ||
            !again.Contains("Under the pointer: \"third\" row -1") || NuiService.Activity.Drawn != draws)
            throw new InvalidDataException("The child counters, hit or interval reset did not match CX.");
    });

    internal static void Loading() => Enabled(commands =>
    {
        string loading = Read(commands);
        if (!loading.Contains("Window loader:") || !loading.Contains("(1 loading)"))
            throw new InvalidDataException("Missing pending server window in /nui.");
        Console.WriteLine($"CX status loading {loading}");
    });

    internal static void Settled() => Enabled(commands =>
    {
        string settled = Read(commands);
        if (!settled.Contains("(0 loading)") || !settled.Contains("Broken layouts explained: 1, not explained: 0."))
            throw new InvalidDataException("Missing CX loader or contradiction totals.");
        Console.WriteLine($"CX status settled {settled}");
    });

    internal static void Released() => Enabled(commands =>
    {
        var reply = Read(commands);
        if (!reply.Contains("Off-screen skip is not hooked") || !reply.Contains("NUI element is not tracked") ||
            commands.Commands.Count(c => c.Name == "/nui") != 1)
            throw new InvalidDataException("CX retained live widget diagnostics after release.");
        Console.WriteLine("CX status detached=unhooked command=single");
    });
}
