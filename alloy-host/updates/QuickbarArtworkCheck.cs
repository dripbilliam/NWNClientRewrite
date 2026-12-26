using CX.Alloy.Db;
using CX.Framework;
using CX.Ui;

namespace CX.Services.Quickbar;

public sealed unsafe partial class QuickbarService
{
    internal static void CheckInstalledArt(Action present, string first, string second, Func<string> replace)
    {
        using var artwork = new QuickbarArtwork();
        try { using var duplicate = new QuickbarArtwork(); throw new InvalidDataException("Second quickbar accepted."); }
        catch (InvalidOperationException) { }
        if (!artwork.Set(4, "").IsNull || QuickbarArtwork.Resolve("") != 0)
            throw new InvalidDataException("Blank item pair claimed artwork.");
        TexId a = artwork.Set(5, first), b = artwork.Set(6, second);
        present();
        int aRefs = TexRegistry.GrassCheckReferences(a), bRefs = TexRegistry.GrassCheckReferences(b);
        if (a == b || aRefs <= 0 || bRefs <= 0 || !TextRig.Ready || TextRig.ViewportW <= 0 ||
            !TextRig.RecordingInto(null!)) throw new InvalidDataException("No ready CX quickbar recorder.");
        var commands = new UiDrawList();
        void CheckIcon(string name, TexId id)
        {
            int texture = QuickbarArtwork.Resolve(name);
            if (texture == 0 || TextRig.ResolveSized(id, out int w, out int h) != texture || w <= 0 || h <= 0 ||
                !TexRegistry.Resident(id) || TexRegistry.Forget(name))
                throw new InvalidDataException($"Quickbar icon not held or resident: {name}.");
            commands.Reset(TextRig.ViewportW, TextRig.ViewportH);
            TextRig.Record(commands);
            try
            {
                TextRig.DrawIcon(name, 19, 12, 32, 32);
                if (commands.CmdN != 0 || commands.VertN != 0)
                    throw new InvalidDataException("Stock name unexpectedly drew without original-game textures.");
                DrawSquareIcon(name, 10, 12, 60, 44, 1f);
            }
            finally { TextRig.Record(null); }
            if (commands.CmdN != 1 || commands.VertN != 6 * VertexBatch.Floats || commands.Cmds[0].Count != 6 ||
                commands.Verts[0] != 19 || commands.Verts[1] != 12 ||
                commands.Verts[2 * VertexBatch.Floats] != 51 || commands.Verts[2 * VertexBatch.Floats + 1] != 44 ||
                commands.Cmds[0].Kind != UiDrawKind.Icon || commands.Cmds[0].Tex != (uint)texture)
                throw new InvalidDataException($"No CX icon quad for {name}.");
            Console.WriteLine($"CX quickbar artwork {name} {w}x{h} original-lookup=0 quickbar=6");
        }
        CheckIcon(first, a);
        CheckIcon(second, b);
        try { artwork.Set(5, first + "\0"); throw new InvalidDataException("Accepted malformed name."); }
        catch (ArgumentException) { }
        try { artwork.Set(QuickbarNative.Buttons, first); throw new InvalidDataException("Accepted a 37th button."); }
        catch (ArgumentOutOfRangeException) { }
        const int last = QuickbarNative.Buttons - 1;
        if (artwork.Set(last, first) != a || TexRegistry.GrassCheckReferences(a) != aRefs + 1 ||
            artwork.Set(5, replace()) != b || TexRegistry.GrassCheckReferences(a) != aRefs ||
            TexRegistry.GrassCheckReferences(b) != bRefs + 1)
            throw new InvalidDataException("Replacement lost a shared slot.");
        CheckIcon(first, a);
        artwork.Set(last, null);
        artwork.Set(6, "");
        if (TexRegistry.GrassCheckReferences(a) != aRefs - 1 || TexRegistry.GrassCheckReferences(b) != bRefs)
            throw new InvalidDataException("Incorrect withdrawal of shared icons.");
        try { QuickbarArtwork.Resolve(first); throw new InvalidDataException("Withdrawn icon still exposed."); }
        catch (InvalidOperationException) { }
        CheckIcon(second, b);
        artwork.Dispose();
        if (TexRegistry.GrassCheckReferences(b) != bRefs - 1)
            throw new InvalidDataException("Final slot retained.");
        try { QuickbarArtwork.Resolve(second); throw new InvalidDataException("Retired view still exposed."); }
        catch (InvalidOperationException) { }
        Console.WriteLine("CX quickbar artwork replacement, sharing, invalid index, malformed name and release passed");
    }
}