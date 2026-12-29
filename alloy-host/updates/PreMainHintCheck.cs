using System.Text.Json;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Graphics;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class PreMainHintCheck
{
    internal static void Run(SessionCatalog source, SecondaryWindow surface)
    {
        var vk = AlloyDevice.VulkanMade ?? throw new InvalidDataException("No menu device.");
        using var input = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_NOTE_INPUTS")!));
        var page = input.RootElement.GetProperty("pre_main");
        var bytes = source.Read("pre_main", 2047) ?? throw new InvalidDataException("Missing pre_main.");
        if (Gff.TryParse(bytes, out string? why) is not { FileType: "GUI " } gui ||
            gui.Top.Get("Obj_ChildList") is not { Type: Gff.FieldType.List } list)
            throw new InvalidDataException($"Missing menu controls. {why}");
        var control = list.List.Single(c => string.Equals(c.Get("Obj_Tag")?.Text, page.GetProperty("tag").GetString(), StringComparison.OrdinalIgnoreCase));
        string tag = control.Get("Obj_Tag")?.Text ?? throw new InvalidDataException("Missing button tag.");
        string text = page.GetProperty("description").GetString()!;
        string notice = page.GetProperty("notice").GetString()!;
        if (!Theme.IsNative || control.Get("Obj_Type")?.Integer != 9 || string.IsNullOrEmpty(text) || string.IsNullOrEmpty(notice))
            throw new InvalidDataException("Missing native pregame hint inputs.");

        var before = UiHost.Windows.ToArray();
        bool requested = true;
        var hint = new PreMainHint(source, false, () => requested) { StartupNotice = notice };
        int shown;
        try
        {
            var popup = UiHost.Windows.Except(before).Single();
            int observed = 0;
            bool skinBeforeText = false;
            void Observe()
            {
                var layer = UiHostService.Windows(UiLayer.Popup);
                if (!TextRig.RecordingInto(layer)) return;
                ++observed;
                skinBeforeText = layer.CmdN >= 2 &&
                    layer.Cmds[layer.CmdN - 2] is { Kind: UiDrawKind.Skin, Tex: > 0, Count: > 0 } art &&
                    VkTextures.Resident(art.Tex) &&
                    layer.Cmds[layer.CmdN - 1] is { Kind: UiDrawKind.Text } glyphs &&
                    glyphs.Count == hint.NoticeVertices + hint.HintVertices;
            }
            popup.DrawOver += Observe;
            void Present()
            {
                long count = vk.Presents;
                int draw = observed;
                var frames = FrameRegistry.Global;
                frames.Run(FramePhase.Start);
                FrameInputCheck.QueueGui(exposeClear: true);
                frames.Run(FramePhase.PrePresent);
                if (!ScreenOwner.Present(surface.Handle)) throw new InvalidDataException("Hint presentation refused.");
                frames.Run(FramePhase.PostPresent);
                if (!surface.Poll() || !GameGate.AtMainMenu || vk.Faults != 0 || vk.HostFrameHeld ||
                    vk.Presents != count + 1 || observed != draw + 1)
                    throw new InvalidDataException("Missing popup frame or lost menu window.");
            }

            Present();
            int caption = hint.NoticeVertices;
            if (caption <= 0 || hint.HintVertices != 0 || !hint.Tip.Hover(tag, text, 610, 340, 340))
                throw new InvalidDataException("Missing startup notice or new hover.");
            if (!SpinWait.SpinUntil(() => hint.Tip.Alpha > 0, 5000) ||
                hint.Tip.Hover(tag, text, 612, 341, 341))
                throw new InvalidDataException("Moving on the same button reset the native dwell.");
            Present();
            shown = hint.HintVertices;
            if (!hint.Chrome.Raw.Armed || !skinBeforeText || shown <= 0 || hint.NoticeVertices != caption)
                throw new InvalidDataException($"Missing native tooltip art or text. Hint={shown} caption={caption} skin={skinBeforeText}.");
            hint.Tip.Cut();
            Present();
            if (hint.Tip.Hovering || hint.HintVertices != 0 || hint.NoticeVertices != caption || skinBeforeText)
                throw new InvalidDataException("Cut did not isolate the startup notice.");
            hint.Tip.Hover(tag, text, 612, 341, 341);
            requested = false;
            Present();
            if (hint.Tip.Hovering || hint.HintVertices != 0 || hint.NoticeVertices != 0)
                throw new InvalidDataException("A withdrawn menu kept its popup.");
            popup.DrawOver -= Observe;
        }
        finally { hint.Dispose(); }
        if (!hint.Chrome.Raw.ReleasedForCheck || !UiHost.Windows.SequenceEqual(before))
            throw new InvalidDataException("Menu popup retained artwork or a window.");
        Console.WriteLine($"CX pregame hint control={tag} skin=before-text vertices={shown} notice=separate cut=clean withdrawn=quiet released=clean");
    }
}
