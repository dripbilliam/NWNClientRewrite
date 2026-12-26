using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    private static unsafe nint CreateScene(string title)
    {
        byte[] name = System.Text.Encoding.UTF8.GetBytes(title + "\0");
        fixed (byte* p = name)
        {
            nint shell = SceneFactories.Scene(p);
            return shell != 0 ? shell : throw new InvalidOperationException($"CX refused scene {title}.");
        }
    }

    internal static DbId CreateWorldCamera(nint world, string name) => CreateSceneCamera(world, name, true);

    private static unsafe DbId CreateSceneCamera(nint scene, string name, bool world)
    {
        byte[] cameraName = System.Text.Encoding.UTF8.GetBytes(name + "\0");
        nint view;
        fixed (byte* p = cameraName) view = SceneFactories.Camera(p);
        if (view == 0) throw new InvalidOperationException("CX refused the scene camera.");
        DbId camera = Facade.CameraId(view);
        try
        {
            if (!SceneDb.Cameras.Valid(camera) ||
                ((delegate* unmanaged<nint, nint, int>)CameraSlots.Table[6])(view, scene) != 1)
                throw new InvalidOperationException("CX could not attach the camera to this scene.");
            DbId obj = SceneDb.CamObj[camera.Index];
            if (!SceneDb.Objects.Valid(obj)) throw new InvalidOperationException("Missing CX camera object.");
            // SceneSlots.Animate advances a world camera separately after its
            // objects. Enrolling the embedded Gob as well would solve a live
            // follow twice. Panel cameras still carry their GUI riders.
            if (world)
            {
                DbId owner = SceneDb.CamScene[camera.Index];
                if (!SceneDb.ObjScene[obj.Index].IsNull || !SceneDb.Scenes.Valid(owner) ||
                    owner != Facade.SceneId(scene) || !SceneDb.SceneIsWorld[owner.Index])
                    throw new InvalidOperationException("Incorrect CX world camera scene ownership.");
                // The camera itself joined the scene, not its embedded Gob.
                // Give CX the actual scene kind for its shell retirement policy.
                SeamShell.NoteScene(view, SceneDb.SceneIsWorld[owner.Index]);
                WorldShaderInputs.BindWorldInputs(camera);
            }
            else ObjectSlots.JoinScene(obj, new CX.Engine.Camera(view).GobSub, Facade.SceneId(scene), scene);
            return camera;
        }
        catch
        {
            ((delegate* unmanaged<nint, void>)CameraSlots.Table[1])(view);
            throw;
        }
    }

    private static unsafe void DestroySceneCamera(DbId camera)
    {
        nint view = SceneDb.CamFacade[camera.Index];
        if (view == 0 || Facade.CameraId(view) != camera)
            throw new InvalidOperationException("Lost CX camera before retirement.");
        ((delegate* unmanaged<nint, void>)CameraSlots.Table[1])(view);
    }

    private static unsafe void DestroyScene(DbId scene)
    {
        nint shell = SceneDb.SceneFacade[scene.Index];
        if (shell == 0 || Facade.SceneId(shell) != scene)
            throw new InvalidOperationException("Lost CX scene before retirement.");
        ((delegate* unmanaged<nint, void>)SceneSlots.Table[1])(shell);
    }

    private static (DbId Scene, DbId Camera) MapScene(string name)
    {
        nint shell = CreateScene("sceneGUI_" + name);
        DbId scene = Facade.SceneId(shell);
        DbId camera = default;
        try
        {
            camera = CreateSceneCamera(shell, name, false);
            DbCamera.SetViewAngle(camera, 0);
            DbCamera.SetOrientation(camera, Quaternion.Identity);
            return (scene, camera);
        }
        catch
        {
            if (SceneDb.Cameras.Valid(camera)) DestroySceneCamera(camera);
            DestroyScene(scene);
            throw;
        }
    }

    private static unsafe void RequestGuiView(DbId scene, DbId camera, bool perspective = false)
    {
        if (!SceneDb.Scenes.Valid(scene) || !SceneDb.Cameras.Valid(camera) || SceneDb.CamScene[camera.Index] != scene)
            throw new InvalidOperationException("Missing native GUI scene or camera.");
        nint shell = SceneDb.CamFacade[camera.Index];
        if (shell == 0 || Facade.CameraId(shell) != camera) throw new InvalidOperationException("Unbound CX GUI camera.");
        var frame = RenderSnapshot.Building;
        int view = frame.ViewCount;
        ((delegate* unmanaged<nint, void>)CameraSlots.Table[3])(shell);
        if (frame.ViewCount != view + 1 || DbFeed.ViewCount != frame.ViewCount ||
            frame.Views[view].World || frame.Views[view].Perspective != perspective ||
            frame.Views[view].Scene != scene || frame.Views[view].Camera != camera)
            throw new InvalidOperationException("CX rejected a native GUI view.");
    }
}
