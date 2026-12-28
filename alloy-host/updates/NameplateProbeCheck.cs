using System.Text.Json;
using CX.Framework;
using CX.Services.Nameplate;

namespace NWNAnalog.Upgrade;

internal static class NameplateProbeCheck
{
    internal static void Run(PlateInput input, PlateTable.Entry shown, Action present)
    {
        if (Environment.GetEnvironmentVariable("NWNANALOG_PLATE_RECEIPTS") is not { Length: > 0 } path) return;
        using var data = JsonDocument.Parse(File.ReadAllBytes(path + ".bands"));
        var words = data.RootElement.GetProperty("feedback").Deserialize<int[]>()!;
        var registry = CommandRegistry.Global;
        if (!words.SequenceEqual(new[] { 1, 3, 1, 0, 2 }) || General.Commands.Enforced || !General.Commands.Enforce("0"))
            throw new InvalidDataException("Missing feedback sequence or busy command policy.");
        try
        {
            if (registry.TryDispatch("/nameplate probe", out _))
                throw new InvalidDataException("The disabled plate command still ran.");
        }
        finally { General.Commands.Release(); }
        if (!General.Commands.Enforce("1"))
            throw new InvalidDataException("Unable to enable local commands.");
        int previous = input.FeedbackWord;
        try
        {
            var command = registry.Commands.Single(c => c.Name == "/nameplate");
            if (command.Exempt || command.Run.Target != NameplateKnobs.G ||
                NameplateKnobs.G.Status?.Method.DeclaringType != typeof(NameplateService) ||
                WindowPlateInputs.GameObject(shown) is not { } actor || !WindowPlateInputs.Ready ||
                !WindowPlateInputs.AnchorRaw(actor, out _, out _) || !WindowPlateInputs.CameraPosition(out _, out _, out _) ||
                !WindowPlateInputs.CameraForward(out _, out _, out _) || NameplateNative.GameObject(shown.Id) != 0)
                throw new InvalidDataException("Missing current nameplate window inputs.");
            foreach (int word in words)
            {
                input.FeedbackWord = word;
                if (!registry.TryDispatch("/nameplate", out var reply) || reply == null ||
                    !reply.EndsWith($"tracked=1 overflow=0 feedbackword={word}", StringComparison.Ordinal))
                    throw new InvalidDataException($"Unexpected nameplate report {reply}.");
            }
            input.FeedbackWord = words[1];
            if (!registry.TryDispatch("/nameplate probe", out var armed) || armed != "[nameplate] probe")
                throw new InvalidDataException($"Original probe command returned {armed}.");
            present();
            present();
            Console.WriteLine($"CX nameplate status id={shown.Id} reported={string.Join('/', words)}");
        }
        finally
        {
            input.FeedbackWord = previous;
            General.Commands.Release();
        }
    }

    // A still-pending button at area release must never log the next owner.
    internal static void Transition(bool attached)
    {
        if (Environment.GetEnvironmentVariable("NWNANALOG_PLATE_RECEIPTS") is not { Length: > 0 }) return;
        if (General.Commands.Enforced || !General.Commands.Enforce("1"))
            throw new InvalidDataException("Busy command setting at area transition.");
        try
        {
            var registry = CommandRegistry.Global;
            if (attached)
            {
                if (!registry.TryDispatch("/nameplate probe", out var reply) || reply != "[nameplate] probe")
                    throw new InvalidDataException("Unable to arm a final probe.");
            }
            else
            {
                if (!registry.TryDispatch("/nameplate", out var reply) || reply == null ||
                    reply.Contains("feedbackword=") || reply.Contains("tracked="))
                    throw new InvalidDataException("The command retained an expired area.");
                Console.WriteLine("CX nameplate probe gate=honored feedback=1/3/1/0/2 object=resolved camera=current released=clean");
            }
        }
        finally { General.Commands.Release(); }
    }
}
