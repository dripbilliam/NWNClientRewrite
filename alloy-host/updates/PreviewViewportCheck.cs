using System.Numerics;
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

    internal static void Install(ExtenderLog log)
    {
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

    private static void Set(string key, string value)
    {
        if (!ServerPolicy.Set("model.jar." + key, value))
            throw new InvalidDataException("Rejected model policy " + key);
    }

    private static uint Show()
    {
        uint tex = NuiModelView.Show("jar", out int w, out int h);
        if (w != 64 || h != 64) throw new InvalidDataException($"Wrong CX preview dimensions {w}x{h}.");
        return tex;
    }

    internal static void Run(ExtenderLog log, SeamRegistry registry, SecondaryWindow window)
    {
        var vk = AlloyDevice.VulkanMade ?? throw new InvalidOperationException("Missing CX Vulkan device.");
        var frames = FrameRegistry.Global;
        if (frames.Names(FramePhase.PrePresent).Count(n => n == "NuiModelView.frame") != 1 ||
            ServerPolicy.HasPrefix("model.jar.") || _factory != null)
            throw new InvalidDataException("Unexpected model view owner.");
        int objects = SceneDb.Objects.Live, scenes = SceneDb.Scenes.Live, cameras = SceneDb.Cameras.Live;
        _factory = (NewAurObjectFn)registry.Replacements.Single(r => r.Symbol == SymbolMap.NewCAurObject).Handler;
        uint id = 0;
        DbId scene = default, camera = default, model = default;
        try
        {
            Set("size", "64x64");
            Set("target", "model:plc_x0_jar");
            Set("light", "server");
            Set("lightambient", "#ff0000");
            Set("lightcolor", "#000000");
            Set("bg", "#000000ff");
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
                !slot.Light.Server || slot.Light.Ambient != Vector3.UnitX || slot.Light.Color != Vector3.Zero)
                throw new InvalidDataException("Wrong mounted model, scene, camera or light.");
            var red = Present(id);
            Set("lightambient", "#00ff00");
            var green = Present(id);
            if (Show() != id || NuiModelDoll.OfTexture(id) != slot || slot.Light.Ambient != Vector3.UnitY ||
                red.Ink < 8 || red.Red <= red.Green || green.Ink < 8 || green.Green <= green.Red)
                throw new InvalidDataException($"CX preview changed owner or failed to shade {red} -> {green}.");
            Console.WriteLine($"CX viewport lit texture={id} red={red.Red} green={green.Green} submitted on same owner");

            Set("target", "player");
            Present();
            if (Show() != 0 || SceneDb.Scenes.Valid(scene) || SceneDb.Cameras.Valid(camera) ||
                SceneDb.Objects.Valid(model)) throw new InvalidDataException("Unbound player reused a named model.");
            Set("target", "model:cx_missing_view");
            Present();
            if (Show() != 0) throw new InvalidDataException("Missing model reused a stale image.");
            Set("target", "model:plc_x0_jar");
            for (int i = 0; i < 60 && Show() == 0; ++i) Present();
            if (Show() != id || !slot.Rendered || !SceneDb.Objects.Valid(Facade.ObjectId(slot.Doll.Model)))
                throw new InvalidDataException("CX did not rebuild the named view.");
            scene = Facade.SceneId(slot.Doll.Scene);
            camera = Facade.CameraId(slot.Doll.Camera);
            model = Facade.ObjectId(slot.Doll.Model);
        }
        finally
        {
            NuiModelView.ReleaseAreaViews();
            Set("*", "");
            _factory = null;
        }
        if (NuiModelDoll.OfTexture(id) != null || SceneDb.Scenes.Valid(scene) || SceneDb.Cameras.Valid(camera) ||
            SceneDb.Objects.Valid(model) || objects != SceneDb.Objects.Live || cameras != SceneDb.Cameras.Live ||
            scenes != SceneDb.Scenes.Live || ServerPolicy.HasPrefix("model.jar."))
            throw new InvalidDataException("CX retained the retired preview.");
        Console.WriteLine("CX viewport refused player and absent resource, restored model and released all owners");

        (int Ink, int Red, int Green) Present(uint texture = 0)
        {
            long previous = vk.Presents;
            frames.Run(FramePhase.Start);
            // The view's name is minted by the normal GUI flush. Keep a real
            // background layer while the requested model has no image.
            if (texture == 0) FrameInputCheck.QueueGui();
            else PreviewPixelCheck.Queue(texture);
            frames.Run(FramePhase.PrePresent);
            var sample = texture == 0 ? default : PreviewPixelCheck.Read(log);
            if (!ScreenOwner.Present(window.Handle)) throw new InvalidDataException("CX preview did not present.");
            frames.Run(FramePhase.PostPresent);
            if (vk.Presents != previous + 1 || vk.HostFrameHeld || vk.Faults != 0 || !window.Poll())
                throw new InvalidDataException("CX preview frame ownership failed. " + vk.LastFault);
            return sample;
        }
    }
}
