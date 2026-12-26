using System.Numerics;
using System.Text.Json;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Graphics;
using CX.Services.Nui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

// Exercise the same Show request used by CX cards and held images. The texture
// name, slot, camera, light and model must all come from CX's normal frame.
internal static unsafe class PreviewViewportCheck
{
    internal static (uint Image, int Width, int Height) Unbound { get; private set; }
    private static NewAurObjectFn _factory;

    internal static void Install(ExtenderLog log, HookService hooks)
    {
        // Control for the original executable. No synthetic SDL hook or game context.
        NuiFlush.Install(log, hooks);
        if (NuiFlush.Stats() != "nui: engine (not armed)")
            throw new InvalidDataException("Unexpected original NUI flush.");
        // The parser can read the server's request even without a live window.
        CxWindows.Init(log, hooks);
        const string document = """{"root":{"type":"image","value":"@model:jar","cx":{"model":{"target":"model:plc_x0_jar","size":"64x64"}}}}""";
        var plan = CxTranslate.Translate("modelview", document);
        if (plan.Headless || plan.Refused.Count != 0 || plan.Sets.Count != 2 ||
            !plan.Sets.Exists(s => s.Key == "model.jar.target" && s.Value == "model:plc_x0_jar") ||
            !plan.Sets.Exists(s => s.Key == "model.jar.size" && s.Value == "64x64") ||
            RustHost.NuiCxArmed || ServerPolicy.TryGet("model.jar.target", out _) ||
            ServerPolicy.TryGet("model.jar.size", out _))
            throw new InvalidDataException($"Unexpected policy control sets={plan.Sets.Count} refused={plan.Refused.Count} armed={RustHost.NuiCxArmed}.");
        Console.WriteLine("CX server model document parsed target and size, original hooks unarmed, no policy acquired.");
        WindowInputs.BindRecorder(log);
        NuiFlush.ReleaseStandalone();
        WindowInputs.BindRecorder(log);
        if (FrameRegistry.Global.Names(FramePhase.PrePresent).Count(name => name == "NuiFlush.record") != 1)
            throw new InvalidDataException("Window restart did not retain exactly one CX recorder.");
        Console.WriteLine("CX window restart retained one recorder.");
        uint image = NuiModelView.Show("jar", out int w, out int h);
        Unbound = (image, w, h);
        NuiModelView.InstallStandalone(log, Open);
        try { NuiModelView.InstallStandalone(log, Open); }
        catch (InvalidOperationException e) when (e.Message == "Cannot install CX model views.") { return; }
        throw new InvalidDataException("Duplicate CX model views installed.");
    }

    private static NuiModelView.IViewport? Open(string name, int w, int h)
    {
        if (_factory == null) throw new InvalidOperationException("Preview requested outside the current module.");
        return LiveArea.OpenNuiViewport(name, w, h, _factory);
    }

    private const string ModelDocument = """
        {"root":{"type":"image","value":"@model:jar","cx":{"model":{
          "size":"64x64","bg":"#000000ff","target":{"bind":"target"},
          "light":{"bind":"light"},"lightambient":{"bind":"lightambient"},
          "lightcolor":{"bind":"lightcolor"},"lightdir":{"bind":"lightdir"}}}}}
        """;

    private static uint Show()
    {
        uint tex = NuiModelView.Show("jar", out int w, out int h);
        if (w != 64 || h != 64) throw new InvalidDataException($"Wrong CX preview dimensions {w}x{h}.");
        return tex;
    }

    private static void CheckWindowInput(uint texture)
    {
        NuklearContext.CheckLocalInput((ctx, clear) =>
        {
            QueueWindow(ctx, texture);
            if (GuiCapture.LayerN != 0 || GuiCapture.DrawN != 0 ||
                NuiFlush.StandaloneLive || NuiFlush.StandaloneCommands != 0)
                throw new InvalidDataException("Unexpected standalone NUI capture.");
            clear(true);
            Console.WriteLine($"CX viewport window control queued=True layers=0 draws=0 {NuiFlush.Stats()}");
        });
    }

    internal static void QueueWindow(nint ctx, uint texture)
    {
        if (!GuiPass.Screen(out int width, out int height) || NuiModelDoll.OfTexture(texture) is not { Rendered: true })
            throw new InvalidDataException("Missing live preview for the window.");
        var box = new Nuklear.Bounds { X = (width - 96) / 2, Y = (height - 96) / 2, W = 96, H = 96 };
        Nuklear.nk_input_begin(ctx);
        Nuklear.nk_input_end(ctx);
        int shown = Nuklear.nk_begin_titled(ctx, "modelview", "modelview", box, Nuklear.NoScrollbar);
        try
        {
            if (shown == 0) throw new InvalidDataException("Nuklear refused the window.");
            Nuklear.nk_layout_row_dynamic(ctx, 72, 1);
            Nuklear.nk_image(ctx, Nuklear.nk_image_id(unchecked((int)texture)));
        }
        finally { Nuklear.nk_end(ctx); }
    }

    internal static void Run(ExtenderLog log, SeamRegistry registry, SecondaryWindow window, Action finishLoading)
    {
        var vk = AlloyDevice.VulkanMade ?? throw new InvalidOperationException("Missing CX Vulkan device.");
        var frames = FrameRegistry.Global;
        if (frames.Names(FramePhase.PrePresent).Count(n => n == "NuiModelView.frame") != 1 ||
            frames.Names(FramePhase.PrePresent).Count(n => n == "NuiFlush.record") != 1 ||
            ServerPolicy.HasPrefix("model.jar.") || _factory != null)
            throw new InvalidDataException("Unexpected model view owner.");
        int objects = SceneDb.Objects.Live, scenes = SceneDb.Scenes.Live, cameras = SceneDb.Cameras.Live;
        _factory = (NewAurObjectFn)registry.Replacements.Single(r => r.Symbol == SymbolMap.NewCAurObject).Handler;
        uint id = 0;
        NuklearContext? owner = null;
        ServerNuiWindow? document = null;
        bool playerRejected = false;
        DbId scene = default, camera = default, model = default;
        try
        {
            OpenOwner(1);
            if (Show() != 0 || Show() != 0) throw new InvalidDataException("Unrendered texture was exposed.");
            for (int i = 0; i < 60 && id == 0; ++i)
            {
                Present();
                id = Show();
            }
            var slot = NuiModelDoll.OfTexture(id) ?? throw new InvalidDataException("No rendered CX preview. " + DbGui.Stats());
            scene = Facade.SceneId(slot.Doll.Scene);
            camera = Facade.CameraId(slot.Doll.Camera);
            model = Facade.ObjectId(slot.Doll.Model);
            if (!slot.Rendered || slot.Doll.Mounted == null || NuiModelDoll.OfScene(slot.Doll.Scene) != slot ||
                !SceneDb.Scenes.Valid(scene) || SceneDb.SceneIsWorld[scene.Index] ||
                SceneDb.CamScene[camera.Index] != scene || SceneDb.ObjScene[model.Index] != scene ||
                SceneDb.ObjModel[model.Index]?.Name != "plc_x0_jar" ||
                slot.Light != NuiModelLook.EngineLight)
                throw new InvalidDataException("Wrong mounted model, scene, camera or light.");
            ReleaseOwner();
            CheckWindowInput(id);
            WindowStyleCheck.Run(id);
            OpenOwner(2);
            using (var second = NuklearContext.FromEmbeddedFont(log))
            {
                RequireRejection(second.Bind);
                RequireRejection(() => NuiFlush.UnbindStandalone(second.Live.Context));
                RequireRejection(NuiFlush.ReleaseStandalone);
            }
            if (!CX.Ui.LoadScreen.PanelUp) throw new InvalidDataException("Missing loading control before GUI test.");
            Present(id, covered: true);
            if (NuiFlush.StandaloneFrames != 1 || NuiFlush.StandaloneCommands != 0 || NuiFlush.StandaloneLayers != 0)
                throw new InvalidDataException("Window content leaked through the loading screen.");
            finishLoading();
            if (CX.Ui.LoadScreen.PanelUp) throw new InvalidDataException("CX retained the loading control.");
            Console.WriteLine("CX window queue cleared under the real loading control, released before drawing");
            var original = Present(id);
            if (original.Ink < 8) throw new InvalidDataException("Empty CX default-lit model.");
            Update("light", "server");
            Update("lightambient", "#ff0000");
            Update("lightcolor", "#000000");
            var red = Present(id);
            if (!slot.Light.Server || slot.Light.Ambient != Vector3.UnitX || slot.Light.Color != Vector3.Zero)
                throw new InvalidDataException("CX rejected server lighting.");
            Update("lightambient", "#00ff00");
            var green = Present(id);
            if (Show() != id || NuiModelDoll.OfTexture(id) != slot || slot.Light.Ambient != Vector3.UnitY ||
                red.Ink < 8 || red.Red <= red.Green || green.Ink < 8 || green.Green <= green.Red)
                throw new InvalidDataException($"CX preview changed owner or failed to shade {red} -> {green}.");
            Console.WriteLine($"CX viewport lit texture={id} red={red.Red} green={green.Green} submitted on same owner");

            // The server supplies a non-unit vector. Only CX may normalize it or
            // decide whether it applies. Remove just the mode, leaving the fields.
            Update("lightambient", "#000000");
            Update("lightcolor", "#ff0000");
            Update("lightdir", "0,0,2");
            var direct = Present(id);
            if (slot.Light.Dir != Vector3.UnitZ || slot.Light.Color != Vector3.UnitX ||
                slot.Light.Ambient != Vector3.Zero || direct.Red < 8 || direct.Red <= direct.Green)
                throw new InvalidDataException($"Missing CX directional model light {slot.Light}, {direct}.");
            Update("light", "");
            var restored = Present(id);
            if (Show() != id || NuiModelDoll.OfTexture(id) != slot || slot.Light != NuiModelLook.EngineLight ||
                Facade.ObjectId(slot.Doll.Model) != model || restored != original)
                throw new InvalidDataException($"CX retained the server light {original} -> {restored}.");
            Console.WriteLine($"CX viewport engine pixels={original.Ink} direct red={direct.Red} restored on same model");

            long commands = NuiFlush.StandaloneCommands;
            if (NuiFlush.StandaloneFrames != 6 || commands < 5)
                throw new InvalidDataException("Window recorder lost a presentation.");
            ReleaseOwner();
            OpenOwner(3);
            if (Present(id) != original || NuiFlush.StandaloneFrames != 1)
                throw new InvalidDataException("Rebound recorder did not display the same lit model.");

            Update("target", "player");
            Present();
            if (Show() != 0 || SceneDb.Scenes.Valid(scene) || SceneDb.Cameras.Valid(camera) ||
                SceneDb.Objects.Valid(model)) throw new InvalidDataException("Unbound player reused a named model.");
            document!.Tick();
            if (!playerRejected) throw new InvalidDataException("The target refusal did not reach its window.");
            Update("target", "model:cx_missing_view");
            Present();
            if (Show() != 0) throw new InvalidDataException("Missing model reused a stale image.");
            Update("target", "model:plc_x0_jar");
            for (int i = 0; i < 60 && Show() == 0; ++i) Present();
            if (Show() != id || !slot.Rendered || !SceneDb.Objects.Valid(Facade.ObjectId(slot.Doll.Model)))
                throw new InvalidDataException("CX did not rebuild the named view.");
            scene = Facade.SceneId(slot.Doll.Scene);
            camera = Facade.CameraId(slot.Doll.Camera);
            model = Facade.ObjectId(slot.Doll.Model);
            ReleaseOwner();
            Console.WriteLine($"CX window recorder commands={commands} frames=5 rebound=1 atlas released after each owner");
            Console.WriteLine("CX model light binds reached the installed preview through three document owners.");
        }
        finally
        {
            try { document?.Dispose(); }
            finally { owner?.Dispose(); }
            NuiModelView.ReleaseAreaViews();
            _factory = null;
        }
        if (NuiModelDoll.OfTexture(id) != null || SceneDb.Scenes.Valid(scene) || SceneDb.Cameras.Valid(camera) ||
            SceneDb.Objects.Valid(model) || objects != SceneDb.Objects.Live || cameras != SceneDb.Cameras.Live ||
            scenes != SceneDb.Scenes.Live || ServerPolicy.HasPrefix("model.jar."))
            throw new InvalidDataException("CX retained the retired preview.");
        Console.WriteLine("CX viewport refused player and absent resource, restored model and released all owners");

        void OpenOwner(int serial)
        {
            owner = NuklearContext.FromEmbeddedFont(log);
            owner.Bind();
            nint ctx = owner.Live.Context;
            if (serial == 1) ServerWindowPolicyCheck.Run(ctx);
            document = new ServerNuiWindow(ctx, serial, serial + 100, "modelview", ModelDocument, OnEvent);
            Update("target", "model:plc_x0_jar");
        }

        void OnEvent(string body, bool close)
        {
            using var message = JsonDocument.Parse(body);
            var reply = message.RootElement;
            var evt = reply.GetProperty("events").EnumerateArray().Single();
            var payload = evt.GetProperty("payload").EnumerateArray().Select(p => p.GetString());
            if (close || playerRejected || document == null || document.Token != 3 ||
                reply.GetProperty("token").GetInt32() != document.Token ||
                reply.GetProperty("serial").GetInt64() != document.Serial ||
                evt.GetProperty("type").GetString() != "refused" || evt.GetProperty("element").GetString() != "cx" ||
                evt.GetProperty("index").GetInt32() != -1 ||
                !payload.SequenceEqual(["model", "model.jar.target", "player", "game object source is not bound"]))
                throw new InvalidDataException("Unexpected preview event " + body);
            playerRejected = true;
            Console.WriteLine("CX refused the unsupported target back to its owning window.");
        }

        void Update(string key, string value)
        {
            var live = document ?? throw new InvalidOperationException("Missing model document.");
            live.Update(key, JsonSerializer.SerializeToElement(value));
            live.Tick();
            if (!live.HasPolicyBind(key)) throw new InvalidDataException("Unregistered model input " + key);
        }

        void ReleaseOwner()
        {
            document!.Dispose();
            document = null;
            if (ServerPolicy.HasPrefix("model.jar."))
                throw new InvalidDataException("CX retained the retired document policy.");
            var current = owner ?? throw new InvalidOperationException("Missing window owner.");
            var ctx = current.Live.Context;
            uint atlas = current.Atlas;
            current.Dispose();
            owner = null;
            RequireRejection(() => NuiFlush.UnbindStandalone(ctx));
            if (RustHost.NuiCxArmed || NuiFlush.OwnsStandalone(ctx) || NuiFlush.StandaloneLive || VkTextures.Has(atlas) ||
                NuiFlush.StandaloneCommands != 0 || NuiFlush.StandaloneFrames != 0 || NuiFlush.StandaloneLayers != 0)
                throw new InvalidDataException("CX retained window state or its font atlas.");
        }

        static void RequireRejection(Action action)
        {
            try { action(); }
            catch (InvalidOperationException) { return; }
            throw new InvalidDataException("Accepted an invalid window lifetime.");
        }

        (int Ink, int Red, int Green) Present(uint texture = 0, bool covered = false)
        {
            long previous = vk.Presents;
            frames.Run(FramePhase.Start);
            // The view's name is minted by the normal GUI flush. Keep a real
            // background layer while the requested model has no image.
            long before = NuiFlush.StandaloneCommands;
            if (texture == 0) FrameInputCheck.QueueGui();
            else
            {
                if (owner == null || !NuiFlush.OwnsStandalone(owner.Live.Context) ||
                    !VkTextures.Resident(owner.Atlas) || owner.Queued != 0 ||
                    GuiCapture.LayerN != 0 || GuiCapture.DrawN != 0)
                    throw new InvalidDataException("Unexpected GUI source before native window recording.");
                QueueWindow(owner.Live.Context, texture);
                if (owner.Queued == 0) throw new InvalidDataException("No native window commands queued.");
                if (covered) FrameInputCheck.QueueGui();
            }
            frames.Run(FramePhase.PrePresent);
            if (texture != 0 && ((!covered && (NuiFlush.StandaloneCommands <= before || NuiFlush.StandaloneLayers <= 0)) ||
                owner!.Queued != 0 || !NuiFlush.StandaloneLive))
                throw new InvalidDataException("CX did not record and consume the native window. " + NuiFlush.Stats());
            var sample = texture == 0 || covered ? default : PreviewPixelCheck.Read(log);
            if (!ScreenOwner.Present(window.Handle)) throw new InvalidDataException("CX preview did not present.");
            frames.Run(FramePhase.PostPresent);
            if (vk.Presents != previous + 1 || vk.HostFrameHeld || vk.Faults != 0 || !window.Poll())
                throw new InvalidDataException("CX preview frame ownership failed. " + vk.LastFault);
            return sample;
        }
    }
}
