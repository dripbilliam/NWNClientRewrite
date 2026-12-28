using System.Text;
using System.Text.Json;
using CX.Framework;
using CX.Services.Nui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static unsafe class WindowColorCheck
{
    internal static void Start(ExtenderLog log, in NuklearContext.Inputs input)
    {
        _ = (NuiKnobs.Enabled, NuiKnobs.ColorTokens);
        using var hooks = new HookService(log);
        var fields = NuiColorInput.Read(input, out var font);
        bool original = RustHost.NuiColorInit(hooks,
            (nuint)(delegate* unmanaged[Cdecl]<byte*, nuint, void>)&NuiSolverInput.Report);
        if (original) throw new InvalidOperationException("Unexpected executable NUI color hooks.");
        var measure = new TextMeasure(font.UserData, font.Height, (NkFontTextWidthFn)fields.Width);
        var table = StandaloneCodepage.Active;
        using var notes = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_NOTE_INPUTS")!));
        try
        {
            WindowInputs.SetCodepage(notes.RootElement.GetProperty("single").Deserialize<int[]>()!);
            int high = Native.Codepoint(128);
            var literal = "<cool>Hi</c>"u8;
            var mapped = Encoding.UTF8.GetBytes("<c" + char.ConvertFromUtf32(high) + "ol>Hi</c>");
            var direct = NuiColorText.Width(literal, measure);
            Span<ColorPiece> pieces = stackalloc ColorPiece[NuiColorText.MaxPieces];
            int count = NuiColorText.Plan(mapped, 0xffc8c8c8, measure, pieces);
            Console.WriteLine($"CX color original={original} inputs=5 on={NuiKnobs.ColorTokens.V} visible={measure.Of("Hi"u8)} raw={measure.Of(literal)} direct={direct} code128={high} mapped={count} color={(count > 0 ? pieces[0].Color : 0):x8}");
        }
        finally
        {
            NuiColorText.EndFrame();
            if (table == null) WindowInputs.ReleaseLanguage();
            else WindowInputs.SetCodepage(table);
        }
    }
}
