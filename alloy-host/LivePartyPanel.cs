using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Graphics.Rhi;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // A panel has a real CX scene without InitBSP, its own orthographic
    // camera and controls from the active module's model catalog.
    private DbId _partyScene, _partyCamera, _partyBacking;

    private void AdmitPartyPanel()
    {
        if (!_partyScene.IsNull) return;
        nint panel = CreateScene("sceneGUI_pnl_party_bar");
        _partyScene = Facade.SceneId(panel);
        try
        {
            _partyCamera = CreateSceneCamera(panel, "pnl_party_bar", false);
            DbCamera.SetViewAngle(_partyCamera, 0);
            DbCamera.SetPosition(_partyCamera, new Vector3(0, 0, 10));
            DbCamera.SetOrientation(_partyCamera, Quaternion.Identity);
            DbAnim.ComposeFor(SceneDb.CamObj[_partyCamera.Index]);
            _partyBacking = AllocateModelObject("pnl_party_bar");
            SceneDb.ObjFlags[_partyBacking.Index] |= ObjFlag.Gui;
            DbScene.JoinNew(_partyScene, _partyBacking);
            BuildObjectTree(_partyBacking);
            DbAnim.ComposeFor(_partyBacking);
        }
        catch
        {
            RetirePartyPanel();
            throw;
        }
    }

    private void RetirePartyPanel()
    {
        if (_partyScene.IsNull) return;
        if (SceneDb.Objects.Valid(_partyBacking)) DestroyModelObject(_partyBacking);
        if (SceneDb.Cameras.Valid(_partyCamera)) DestroySceneCamera(_partyCamera);
        DestroyScene(_partyScene);
        _partyBacking = _partyCamera = _partyScene = default;
    }

    // Submit the panel after the perspective view. The regular CX frame
    // boundary draws both, and owns layer ordering and the single present.
    internal unsafe void RequestPartyView()
    {
        if (_partyScene.IsNull) return;
        if (!SceneDb.Scenes.Valid(_partyScene) || !SceneDb.Cameras.Valid(_partyCamera) ||
            !SceneDb.Objects.Valid(_partyBacking) || SceneDb.ObjScene[_partyBacking.Index] != _partyScene)
            throw new InvalidOperationException("Party panel lost a native owner.");
        nint view = SceneDb.CamFacade[_partyCamera.Index];
        if (view == 0 || Facade.CameraId(view) != _partyCamera)
            throw new InvalidOperationException("Missing CX party camera.");
        ((delegate* unmanaged<nint, void>)CameraSlots.Table[3])(view);
        var frame = RenderSnapshot.Building;
        if (frame.ViewCount != 2 || DbFeed.ViewCount != 2 || frame.Views[1].World ||
            frame.Views[1].Perspective || frame.Views[1].Scene != _partyScene || frame.Views[1].Camera != _partyCamera)
            throw new InvalidOperationException("CX refused the party panel view.");
    }

    internal void CheckPartyPanelInputs(VkBackend vk, ExtenderLog log)
    {
        for (int cycle = 0; cycle < 2; cycle++)
        {
            AdmitPartyPanel();
            DbId panel = _partyScene, camera = _partyCamera, body = _partyBacking;
            DbId eye = SceneDb.CamObj[camera.Index];
            var model = SceneDb.ObjModel[body.Index]!;
            try
            {
                AdmitPartyPanel();
                var members = DbScene.Members(panel);
                if (_partyScene != panel || _partyCamera != camera || members.IndexOf(eye) < 0 ||
                    members.IndexOf(body) < 0 || DbScene.World() != Scene || DbKeyhole.Standalone?.Id != Camera ||
                    SceneDb.SceneIsWorld[panel.Index] || SceneDb.CamScene[camera.Index] != panel ||
                    DbCamera.ViewAngleOf(camera) != 0 || SceneDb.ObjScene[body.Index] != panel ||
                    _partyBacking != body || DbAnim.PartByName(body, "portrait") < 0 ||
                    DbAnim.PartByName(body, "health") < 0 || ModelCache.RefsOf(model) != 1)
                    throw new InvalidDataException("Invalid native party scene, control or model attachments.");
                int before = AlloyRenderer.FrameSeq;
                TilePixelCheck.ReadFrame(this, vk, new(10, 5, 18), Quaternion.Identity, 40);
                log.Info($"Party input {cycle}: {model.Name}, parts={SceneDb.ObjPartCount[body.Index]}, " +
                    $"camera={camera.Value}, scene={panel.Value}, GUI capture={GuiPass.Capturing}, " +
                    $"DbGui={DbGui.LastWhy}, issued={DbGui.LastIssued}.");
                if (AlloyRenderer.FrameSeq != before + 1 || vk.HostFrameHeld || vk.Faults != 0 ||
                    (GuiPass.Capturing ? DbGui.LastIssued <= 0 || DbGui.LastWhy is not ('C' or 'd')
                                       : DbGui.LastWhy != 'p' || DbGui.LastIssued != 0))
                    throw new InvalidDataException("Unexpected native GUI view result.");
            }
            finally { RetirePartyPanel(); }
            if (DbKeyhole.Standalone?.Id != Camera || SceneDb.Scenes.Valid(panel) ||
                SceneDb.Cameras.Valid(camera) || SceneDb.Objects.Valid(eye) ||
                SceneDb.Objects.Valid(body) || ModelCache.RefsOf(model) != 0 || DbScene.World() != Scene)
                throw new InvalidDataException("CX party panel retained scene, camera, control or model.");
        }
        log.Info("Party panel inputs and release verified.");
    }
}
