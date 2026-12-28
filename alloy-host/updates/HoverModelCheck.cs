using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Services.Cards;
using CX.Services.Hotkeys;
using CX.Services.Nui;
using CX.Ui;

namespace NWNAnalog.Upgrade;

internal static class HoverModelCheck
{
    // The only source of this model request is the actual card callback.
    // Observe its submitted texture without requesting a view from the test.
    internal static void Run(nint context, Window window, Action hover)
    {
        var layer = UiHostService.Windows(window.DrawBand);
        int first = -1, last = -1;
        void Begin() => first = layer.VertN / VertexBatch.Floats;
        void End() => last = layer.VertN / VertexBatch.Floats;
        var draw = window.DrawContent;
        uint texture = 0;
        DbId scene = default, camera = default, model = default;
        if (ServerPolicy.HasPrefix("model.cardjar.")) throw new InvalidDataException("Stale card policy.");
        NuiModelView.BindSharedModels(context);
        try
        {
            window.DrawContent = (Action)Begin + draw + End;
            Send("P6Gmodel.cardjar.target=model:plc_x0_jar"u8);
            Send("P6Gmodel.cardjar.size=64x64"u8);
            Send("""P6Gcard.third={"delay":0,"fadein":0,"fadeout":0,"blocks":[{"type":"status","icon":"@model:cardjar","px":64,"text":"Inspect"}]}"""u8);
            if (Shown() != 0 || CardRegistry.Find("third")?.Views?.Single().Icons.Single().Model != "cardjar")
                throw new InvalidDataException("Model card inherited a texture or lost the key.");
            for (int frame = 0; frame < 90 && texture == 0; frame++) texture = Shown();
            var slot = NuiModelDoll.OfTexture(texture) ?? throw new InvalidDataException("Missing model on the card.");
            scene = Facade.SceneId(slot.Doll.Scene);
            camera = Facade.CameraId(slot.Doll.Camera);
            model = Facade.ObjectId(slot.Doll.Model);
            if (!slot.Rendered || !SceneDb.Scenes.Valid(scene) || SceneDb.SceneIsWorld[scene.Index] ||
                !SceneDb.Cameras.Valid(camera) || SceneDb.CamScene[camera.Index] != scene ||
                !SceneDb.Objects.Valid(model) || SceneDb.ObjScene[model.Index] != scene ||
                SceneDb.ObjModel[model.Index]?.Name != "plc_x0_jar" || Shown() != texture)
                throw new InvalidDataException("Card lost its own model, camera or texture.");
            if (!Capabilities.Collect(Product.Version).Where(p => p.Name == "cx_cap_modelview")
                .Select(p => p.Value).SequenceEqual([9]))
                throw new InvalidDataException("Model capability was not live during card presentation.");
            Send("P6Gnui.modelview=0"u8);
            if (NuiKnobs.ModelView.V || Shown() != 0) throw new InvalidDataException("Disabled model remained on the card.");
            Send("P6Gnui.modelview="u8);
            if (!NuiKnobs.ModelView.V) throw new InvalidDataException("Model setting did not recover.");
            uint resumed = 0;
            for (int frame = 0; frame < 90 && resumed == 0; frame++) resumed = Shown();
            if (NuiModelDoll.OfTexture(resumed)?.Rendered != true)
                throw new InvalidDataException("Model card did not recover.");
            Send("P6Gcard.third="u8);
            Send("P6Gmodel.cardjar.target="u8);
            Send("P6Gmodel.cardjar.size="u8);
            if (Shown() != 0) throw new InvalidDataException("Card survived policy release.");
            NuiModelView.ReleaseAreaViews();
            if (NuiModelDoll.OfTexture(resumed) != null || NuiModelDoll.OfTexture(texture) != null ||
                SceneDb.Objects.Valid(model) || SceneDb.Cameras.Valid(camera) || SceneDb.Scenes.Valid(scene))
                throw new InvalidDataException("A card-owned scene survived area teardown.");
        }
        finally
        {
            window.DrawContent = draw;
            NuiModelView.UnbindSharedModels(context);
        }
        Console.WriteLine("CX card model name=plc_x0_jar request=popup image=6 reused=live toggle=restored area=clean version=9");

        uint Shown()
        {
            first = last = -1;
            hover();
            if (first < 0 || last < first) throw new InvalidDataException("Card callback did not run.");
            var commands = layer.Cmds.AsSpan(0, layer.CmdN).ToArray()
                .Where(c => c.First < last && c.First + c.Count > first && c.Kind == UiDrawKind.Icon).ToArray();
            if (commands.Length == 0) return 0;
            if (commands.Length != 1 || commands[0].Count != 6 || CardService.StandaloneRead.Images != 6 * VertexBatch.Floats)
                throw new InvalidDataException("Unexpected card model commands.");
            return commands[0].Tex;
        }

        static void Send(ReadOnlySpan<byte> data)
        {
            if (!HotkeyServerLinkService.ReceiveStandalone(data)) throw new InvalidDataException("Card model policy rejected.");
        }
    }
}
