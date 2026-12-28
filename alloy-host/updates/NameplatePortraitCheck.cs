using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Chat;
using CX.Services.Nameplate;
using CX.Ui;

namespace NWNAnalog.Upgrade;

internal static unsafe class NameplatePortraitCheck
{
    internal static void Check(PlateTable.Entry shown, Window window, Action present)
    {
        const string image = "po_el_m_06_m";
        if (!NameplateKnobs.Portraits.V || !shown.Alive || shown.Alpha <= 0 || shown.PortraitResref != image)
            throw new InvalidDataException("The Wizard did not reach the plate with its real medium portrait.");
        using var art = new ChatPortraits(window);
        var id = TexRegistry.Acquire(image, TexKind.Plain);
        try
        {
            if (id.IsNull || !TexRegistry.EnsureResidentSync(id))
                throw new InvalidDataException("Installed nameplate portrait did not become resident.");
            int tid = TextRig.ResolveSized(id, out int width, out int height);
            var result = Observe(window, present, tid);
            if (tid == 0 || width <= 0 || height <= 0 || AurTex.Ready || TextRig._aurGet != null ||
                result.Vertices <= 0 || result.Images != 0 || !art.Held(image).IsNull ||
                TextRig.RecordingPortrait != null)
                throw new InvalidDataException("Recheck original nameplate portrait access.");
            Console.WriteLine($"CX plate portrait original name={image} resident={width}x{height} vertices={result.Vertices} engine=absent requests=0 quads=0");
        }
        finally { TexRegistry.Release(id); }
    }

    private static (int Vertices, int Images) Observe(Window window, Action present, int tid)
    {
        var layer = UiHostService.Windows(window.DrawBand);
        int first = -1, offset = -1, vertices = -1, images = 0;
        void Begin()
        {
            first = layer.CmdN;
            offset = layer.VertN;
        }
        void End()
        {
            vertices = (layer.VertN - offset) / VertexBatch.Floats;
            for (int i = first; i < layer.CmdN; i++)
            {
                var cmd = layer.Cmds[i];
                if (cmd.Kind != UiDrawKind.Portrait) continue;
                if (cmd.Tex != unchecked((uint)tid) || cmd.Count != 6 || cmd.Sampler)
                    throw new InvalidDataException("Unexpected nameplate portrait command.");
                ++images;
            }
        }
        var draw = window.DrawContent;
        window.DrawContent = (Action)Begin + draw + End;
        try { present(); }
        finally { window.DrawContent = draw; }
        if (first < 0 || vertices < 0) throw new InvalidDataException("No CX plate window draw.");
        return (vertices, images);
    }
}
