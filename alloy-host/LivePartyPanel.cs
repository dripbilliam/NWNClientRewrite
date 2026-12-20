using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Graphics.Rhi;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int CheckPartyPanel(int generation, int screenW, int screenH, int x, int y, int width, int height, int step,
                                      byte* portrait, byte* clip, double sample)
    {
        try
        {
            RequireOwner();
            if (_ui != 0 || _window != null || _area is not { Ready: true } area || step is < 0 or > 2)
                throw new InvalidOperationException("Party input checks require the offscreen area.");
            if (area.Generation != generation) throw new InvalidOperationException("Rejected stale party area.");
            area.CheckPartyPanelInputs(_vk!, _log!, screenW, screenH, x, y, width, height, step,
                                       Text(portrait), Text(clip), (float)sample);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    // A panel has a real CX scene without InitBSP, its own orthographic
    // camera and controls from the active module's model catalog.
    private DbId _partyScene, _partyCamera, _partyBacking, _partyPortrait, _partyHealth;

    private static unsafe DbId PartyControl(string name, DbId scene, DbId parent = default, string? hook = null)
    {
        nint shell;
        byte[] key = System.Text.Encoding.UTF8.GetBytes(name + "\0");
        fixed (byte* model = key) shell = LiveClient.NewAurObject((nint)model, 0, 0);
        if (shell == 0) throw new InvalidDataException($"CX refused party control {name}.");
        var obj = Facade.ObjectId(shell);
        if (!SceneDb.Objects.Valid(obj)) throw new InvalidDataException($"Invalid CX control {name}.");
        try
        {
            if (SceneDb.ObjModel[obj.Index] == null || SceneDb.ObjPartCount[obj.Index] == 0)
                throw new InvalidDataException($"Missing party model or parts for {name}.");
            SceneDb.ObjFlags[obj.Index] |= ObjFlag.Gui;
            if (parent.IsNull)
                ObjectSlots.JoinScene(obj, shell, scene, SceneDb.SceneFacade[scene.Index]);
            else
            {
                int part = DbAnim.PartByName(parent, hook!);
                if (part < 0) throw new InvalidDataException($"Missing party anchor {hook}.");
                ObjectSlots.AttachAt(obj, shell, parent, part, ObjectSlots.Mode(0));
            }
            if (SceneDb.ObjScene[obj.Index] != scene)
                throw new InvalidDataException($"Party control {name} joined the wrong scene.");
            DbAnim.ComposeFor(obj);
            return obj;
        }
        catch
        {
            DestroyModelObject(obj);
            throw;
        }
    }

    private void SetPartyStatus(string portrait, string clip, float sample)
    {
        // The game's portrait selection admits DDS and TGA only. Auto also accepts PLT.
        if (ObjectTex.Replace(_partyPortrait, "gui_replace01", portrait, kind: TexKind.Plain) <= 0)
            throw new InvalidDataException($"CX refused the party portrait {portrait}.");
        // A status change can sample a different point on the same frozen clip.
        if (DbAnim.PlayAnimation(_partyHealth, clip, 0, RunFlags.NoFadeIn | RunFlags.NoReuse, sample) == 0)
            throw new InvalidDataException($"CX refused the party health clip {clip}.");
        DbAnim.AnimateObject(_partyHealth, 0);
    }

    private void AdmitPartyPanel()
    {
        if (!_partyScene.IsNull) return;
        nint panel = CreateScene("sceneGUI_pnl_party_bar");
        _partyScene = Facade.SceneId(panel);
        try
        {
            _partyCamera = CreateSceneCamera(panel, "pnl_party_bar", false);
            DbCamera.SetViewAngle(_partyCamera, 0);
            DbCamera.SetOrientation(_partyCamera, Quaternion.Identity);
            _partyBacking = PartyControl("pnl_party_bar", _partyScene);
            _partyPortrait = PartyControl("pb_portrait", _partyScene, _partyBacking, "portrait");
            _partyHealth = PartyControl("ctl_playr_health", _partyScene, _partyBacking, "health");
        }
        catch
        {
            RetirePartyPanel();
            throw;
        }
    }

    private void PlacePartyPanel(int x, int y, int width, int height)
    {
        AdmitPartyPanel();
        // The panel origin is the upper left. One Aurora GUI unit spans 100 logical pixels.
        DbCamera.SetViewPort(_partyCamera, x, y, width, height);
        DbCamera.SetPosition(_partyCamera, new Vector3(0, -height / 100f, 10));
        DbAnim.ComposeFor(SceneDb.CamObj[_partyCamera.Index]);
    }

    private void RetirePartyPanel()
    {
        if (_partyScene.IsNull) return;
        if (SceneDb.Objects.Valid(_partyHealth)) DestroyModelObject(_partyHealth);
        if (SceneDb.Objects.Valid(_partyPortrait)) DestroyModelObject(_partyPortrait);
        if (SceneDb.Objects.Valid(_partyBacking)) DestroyModelObject(_partyBacking);
        if (SceneDb.Cameras.Valid(_partyCamera)) DestroySceneCamera(_partyCamera);
        DestroyScene(_partyScene);
        _partyHealth = _partyPortrait = _partyBacking = _partyCamera = _partyScene = default;
    }

    // Submit the panel after the perspective view. The regular CX frame
    // boundary draws both, and owns layer ordering and the single present.
    internal unsafe void RequestPartyView()
    {
        if (_partyScene.IsNull) return;
        if (!SceneDb.Scenes.Valid(_partyScene) || !SceneDb.Cameras.Valid(_partyCamera) ||
            !SceneDb.Objects.Valid(_partyBacking) || SceneDb.ObjScene[_partyBacking.Index] != _partyScene ||
            !SceneDb.Objects.Valid(_partyPortrait) || !SceneDb.Objects.Valid(_partyHealth))
            throw new InvalidOperationException("Party panel lost a native owner.");
        nint view = SceneDb.CamFacade[_partyCamera.Index];
        if (view == 0 || Facade.CameraId(view) != _partyCamera)
            throw new InvalidOperationException("Missing CX party camera.");
        ((delegate* unmanaged<nint, void>)CameraSlots.Table[3])(view);
        var frame = RenderSnapshot.Building;
        if (frame.ViewCount != 2 || DbFeed.ViewCount != 2 || frame.Views[1].World ||
            frame.Views[1].Perspective || frame.Views[1].Scene != _partyScene || frame.Views[1].Camera != _partyCamera)
            throw new InvalidOperationException("CX refused the party panel view.");
        ref var gui = ref frame.Views[1];
        int c = _partyCamera.Index;
        if (gui.X != SceneDb.CamViewX[c] || gui.Y != SceneDb.CamViewY[c] ||
            gui.W != SceneDb.CamViewW[c] || gui.H != SceneDb.CamViewH[c] ||
            gui.CamPos != DbCamera.PosOf(_partyCamera))
            throw new InvalidOperationException("CX party panel view differs from its camera.");
    }

    // Replace reports a matching slot before CX has resolved its resource. Check
    // the result after the registry settles and before requesting a frame.
    private int CheckPartyPortrait(string portrait, bool requireRecipe)
    {
        int picture = _partyPortrait.Index;
        int first = SceneDb.ObjPartFirst[picture], matched = 0;
        for (int p = first; p < first + SceneDb.ObjPartCount[picture]; ++p)
        {
            if (SceneDb.PartTexId[p * 4] == 0) continue;
            if (requireRecipe && SceneDb.PartRecipe[p] < 0)
                throw new InvalidDataException($"No CX portrait recipe for {portrait}.");
            var tex = SceneDb.PartTex(p, 0);
            if (TexRegistry.ResrefOf(tex) != portrait)
                throw new InvalidDataException($"Stale CX portrait {portrait}.");
            if (!requireRecipe && TexRegistry.StateOf(tex) == TexState.Failed)
                throw new InvalidDataException($"Missing CX portrait raster {portrait}.");
            // The registry can share a previously acquired slot by resref.
            TexRegistry.ExpectKind(tex, TexKind.Plain);
            if (!TexRegistry.Resident(tex))
                throw new InvalidDataException($"Nonresident CX portrait {portrait}.");
            ++matched;
        }
        if (matched == 0) throw new InvalidDataException($"No bound CX portrait {portrait}.");
        return matched;
    }

    private void CheckPartyStatus(string portrait, string clip, float sample, ExtenderLog log)
    {
        void Attached(DbId child, string hook)
        {
            int o = child.Index, part = DbAnim.PartByName(_partyBacking, hook);
            if (part < 0 || SceneDb.ObjAttachTo[o] != _partyBacking || SceneDb.ObjAttachPart[o] != part ||
                SceneDb.ObjScene[o] != _partyScene ||
                Vector3.Distance(SceneDb.ObjWorld[o].Translation, SceneDb.PartWorld[part].Translation) > .0001f)
                throw new InvalidDataException($"Party control detached from {hook}.");
        }
        Attached(_partyPortrait, "portrait");
        Attached(_partyHealth, "health");
        int matched = CheckPartyPortrait(portrait, requireRecipe: true);
        DbAnim.GetAnimation(_partyHealth, clip, out float time, out float duration);
        int health = _partyHealth.Index, dynamicParts = 0;
        int first = SceneDb.ObjPartFirst[health];
        for (int p = first; p < first + SceneDb.ObjPartCount[health]; ++p)
        {
            int recipe = SceneDb.PartRecipe[p], range = DbAnim.DynRange(p);
            if (recipe >= 0 && range >= 0 && DrawRecipe.Range(recipe) == range) ++dynamicParts;
        }
        log.Info($"Party controls portrait={portrait} matches={matched} health={clip} time={time}/{duration} dynamic={dynamicParts}");
        if (DbAnim.CurrentAnimation(_partyHealth) != clip || DbAnim.RunCount(_partyHealth) != 1 ||
            Math.Abs(time - sample) > .0001f || dynamicParts == 0)
            throw new InvalidDataException($"CX health pose missing at {clip}/{sample}.");
    }

    internal void CheckPartyPanelInputs(VkBackend vk, ExtenderLog log, int screenW, int screenH,
                                       int x, int y, int width, int height, int step,
                                       string portrait, string clip, float sample)
    {
        if (screenW is < 1 or > 4096 || screenH is < 1 or > 4096 || width <= 0 || height <= 0 ||
            x < 0 || y < 0 || x > screenW - width || y > screenH - height)
            throw new InvalidDataException("Invalid party viewport.");
        if (string.IsNullOrEmpty(portrait) || string.IsNullOrEmpty(clip) || !float.IsFinite(sample) || sample < 0)
            throw new InvalidDataException("Invalid party status input.");
        if (_partyScene.IsNull != (step == 0))
            throw new InvalidOperationException("Unexpected party panel lifetime before resize.");
        // Standalone currently never installs GuiPass. Test only the unregistered
        // refusal. Once startup is connected, require actual draws instead.
        if (GuiPass.Armed || GuiPass.Screen(out _, out _) || AlloyGate.Failed ||
            FrameRegistry.Global.Names(FramePhase.PrePresent).Contains("GuiPass.flush"))
            throw new InvalidOperationException("Party input check requires the unregistered GUI pass.");
        PresentTarget.Ensure(screenW, screenH);
        if (step == 0) AdmitPartyPanel();
        DbId panel = _partyScene, camera = _partyCamera, body = _partyBacking;
        DbId eye = SceneDb.CamObj[camera.Index], picture = _partyPortrait, health = _partyHealth;
        var portraitModel = SceneDb.ObjModel[picture.Index]!;
        var healthModel = SceneDb.ObjModel[health.Index]!;
        var model = SceneDb.ObjModel[body.Index]!;
        int before = AlloyRenderer.FrameSeq;
        try
        {
            PlacePartyPanel(x, y, width, height);
            SetPartyStatus(portrait, clip, sample);
            var members = DbScene.Members(panel);
            if (_partyScene != panel || _partyCamera != camera || members.IndexOf(eye) < 0 ||
                members.IndexOf(picture) < 0 || members.IndexOf(health) < 0 || picture != _partyPortrait ||
                health != _partyHealth || ModelCache.RefsOf(portraitModel) != 1 || ModelCache.RefsOf(healthModel) != 1 ||
                members.IndexOf(body) < 0 || DbScene.World() != Scene || DbKeyhole.Standalone?.Id != Camera ||
                SceneDb.SceneIsWorld[panel.Index] || SceneDb.CamScene[camera.Index] != panel ||
                DbCamera.ViewAngleOf(camera) != 0 || SceneDb.ObjScene[body.Index] != panel ||
                _partyBacking != body || DbAnim.PartByName(body, "portrait") < 0 ||
                DbAnim.PartByName(body, "health") < 0 || ModelCache.RefsOf(model) != 1)
                throw new InvalidDataException("Invalid native party scene, control or model attachments.");
            TilePixelCheck.ReadFrame(this, vk, new(10, 5, 18), Quaternion.Identity, 40,
                checkTextures: () => CheckPartyPortrait(portrait, requireRecipe: false));
            log.Info($"Party input {screenW}x{screenH} rect={x},{y},{width},{height}: {model.Name}, " +
                $"parts={SceneDb.ObjPartCount[body.Index]}, camera={camera.Value}, scene={panel.Value}, " +
                $"GUI capture={GuiPass.Capturing}, DbGui={DbGui.LastWhy}, issued={DbGui.LastIssued}.");
            if (AlloyRenderer.FrameSeq != before + 1 || vk.HostFrameHeld || vk.Presents != 0 || vk.Faults != 0 ||
                AlloyGate.Failed || GuiPass.Armed || GuiPass.Capturing || GuiPass.Screen(out _, out _) ||
                DbGui.LastWhy != 'p' || DbGui.LastIssued != 0)
                throw new InvalidDataException("Expected CX to refuse the unarmed GUI view.");
            CheckPartyStatus(portrait, clip, sample, log);
            SeamFrame.Viewport(out float vx, out float vy, out float vw, out float vh);
            GuiUpscale.Ask(camera, vx, vy, vw, vh, SeamFrame.GuiScale, out var up);
            if (vw != screenW || vh != screenH || SeamFrame.GuiScale != 1 ||
                !DbCamera.PickSegment(camera, x, y + height - 1, vx, vy, vw, vh, in up, out var first, out _) ||
                !DbCamera.PickSegment(camera, x + width - 1, y, vx, vy, vw, vh, in up, out _, out _) ||
                DbCamera.PickSegment(camera, x - 1, y, vx, vy, vw, vh, in up, out _, out _) ||
                DbCamera.PickSegment(camera, x + width, y, vx, vy, vw, vh, in up, out _, out _) ||
                Math.Abs(first.X - .005f) > .0001f || Math.Abs(first.Y + .005f) > .0001f)
                throw new InvalidDataException("CX party camera missed the authored top-left origin or viewport edges.");
        }
        catch
        {
            CheckRetirement();
            if (AlloyRenderer.FrameSeq == before)
                log.Info($"Party input rejected before frame and released portrait={portrait} clip={clip}.");
            throw;
        }
        if (step != 2) return;
        CheckRetirement();
        log.Info("Party panel inputs and release verified. Native HUD drawing blocked, GuiPass unarmed.");

        void CheckRetirement()
        {
            RetirePartyPanel();
            if (DbKeyhole.Standalone?.Id != Camera || SceneDb.Scenes.Valid(panel) ||
                SceneDb.Cameras.Valid(camera) || SceneDb.Objects.Valid(eye) ||
                SceneDb.Objects.Valid(picture) || SceneDb.Objects.Valid(health) ||
                ModelCache.RefsOf(portraitModel) != 0 || ModelCache.RefsOf(healthModel) != 0 ||
                SceneDb.Objects.Valid(body) || ModelCache.RefsOf(model) != 0 || DbScene.World() != Scene)
                throw new InvalidDataException("CX party panel retained scene, camera, control or model.");
        }
    }
}
