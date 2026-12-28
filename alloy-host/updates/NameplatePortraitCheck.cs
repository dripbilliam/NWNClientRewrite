using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Chat;
using CX.Services.Nameplate;
using CX.Ui;

namespace NWNAnalog.Upgrade;

internal static unsafe class NameplatePortraitCheck
{
    private const string Image = "po_el_m_06_m";
    private const string Absent = "zz_no_chat_33";

    internal static ChatPortraits Art => NameplateService.PlateArt
        ?? throw new InvalidDataException("Missing CX plate catalog.");

    private static int Resident(Window window, Action present)
    {
        for (int attempt = 0; attempt < 90; ++attempt)
        {
            var id = Art.Held(Image);
            if (!id.IsNull && TexRegistry.Resident(id))
            {
                int tid = TextRig.ResolveSized(id, out int w, out int h);
                if (tid == 0) { present(); continue; }
                if (w != 64 || h != 128 || TexRegistry.ResrefOf(id) != Image ||
                    AurTex.Ready || TextRig._aurGet != null)
                    throw new InvalidDataException($"Unexpected CX nameplate texture {w}x{h}.");
                var result = Observe(window, present, tid);
                if (result.Vertices <= 0 || result.Images != 1 || Art.Held(Image) != id || TextRig.RecordingPortrait != null)
                    throw new InvalidDataException($"Expected one CX portrait quad, received {result.Images}.");
                return result.Vertices;
            }
            present();
        }
        throw new InvalidDataException("CX did not request and upload the Wizard portrait.");
    }

    internal static void Empty(ChatPortraits art)
    {
        if (!art.Held(Image).IsNull || !art.Held(Absent).IsNull || TextRig.RecordingPortrait != null)
            throw new InvalidDataException("CX retained a nameplate portrait lease.");
    }

    internal static int Check(PlateTable.Entry shown, Window window, Action present)
    {
        if (!NameplateKnobs.Portraits.V || !shown.Alive || shown.Alpha <= 0 || shown.PortraitResref != Image)
            throw new InvalidDataException("The Wizard did not reach the plate with its real medium portrait.");
        int count = Resident(window, present);
        if (!NameplateKnobs.Portraits.Enforce("0"))
            throw new InvalidDataException("CX refused the portrait setting.");
        try
        {
            var off = Observe(window, present, 0);
            if (off.Images != 0 || off.Vertices <= 0)
                throw new InvalidDataException("Disabled portraits changed nameplate ownership.");
            Empty(Art);
            NameplateStatsCheck.Drawn(shown, 0);
        }
        finally { NameplateKnobs.Portraits.Release(); }
        int restored = Resident(window, present);
        if (restored != count) throw new InvalidDataException("CX portrait did not return.");
        Console.WriteLine($"CX plate portrait name={Image} resident=64x128 vertices={count} quads=1 sampler=texture disabled=empty restored=1");
        return count;
    }

    internal static void Withdrawal(PlateInput input, PlateObject who, Window window, Action present)
    {
        var oldEye = DbCamera.PosOf(input.Camera);
        var oldRot = DbCamera.RotOf(input.Camera);
        try
        {
            DbCamera.SetOrientation(input.Camera, System.Numerics.Quaternion.Identity);
            DbCamera.SetPosition(input.Camera, who.Anchor!.Value + System.Numerics.Vector3.UnitZ * 6);
            NameplateService.NoteStandalone(who.Id);
            Resident(window, present);
            NameplateService.WithdrawStandalone(who.Id, who.NativeLifetime, who.KnownLifetime);
            if (Observe(window, present, 0).Vertices != 0)
                throw new InvalidDataException("Withdrawn portrait still submitted a plate.");
            Empty(Art);

            who.Portrait = Absent;
            NameplateService.NoteStandalone(who.Id);
            static bool MissingLoad()
            {
                var held = Art.Held(Absent);
                return !held.IsNull && TexRegistry.StateOf(held) == TexState.Failed &&
                    TexRegistry.ResrefOf(held) == Absent;
            }
            int submitted = 0;
            for (int i = 0; i < 90; ++i)
            {
                var result = Observe(window, present, 0);
                if (result.Images != 0) throw new InvalidDataException("Unknown portrait drew an image.");
                submitted = result.Vertices;
                if (submitted > 0 && MissingLoad()) break;
            }
            if (submitted <= 0 || !MissingLoad() || !Art.Held(Image).IsNull)
                throw new InvalidDataException("Unknown portrait contaminated the visible plate.");
            who.Portrait = Image;
            NameplateService.NoteStandalone(who.Id);
            Resident(window, present);
            if (!Art.Held(Absent).IsNull) throw new InvalidDataException("Replaced portrait held stale image.");
        }
        finally
        {
            DbCamera.SetPosition(input.Camera, oldEye);
            DbCamera.SetOrientation(input.Camera, oldRot);
        }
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
                if (cmd.Tex != unchecked((uint)tid) || cmd.Count != 6 || cmd.Sampler || cmd.Clip)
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
