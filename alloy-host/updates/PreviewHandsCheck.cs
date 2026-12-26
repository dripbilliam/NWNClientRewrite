using System.Text.Json;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Alloy.Seam;
using CX.Services.Nui;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // No game pointer or network ID. The real world actor supplies the
    // installed root, and the session's equipment producer supplies sockets.
    internal static unsafe NuiModelView.IViewport OpenHandCheck(string model, int row, int width, int height,
        NewAurObjectFn factory, NuiItemIcons.WearModel? right, NuiItemIcons.WearModel? left) =>
        new ModelViewport(NuiModelSource(width, height, factory), model, row, width, height, factory, right, left);

    private sealed partial class ModelViewport
    {
        internal unsafe ModelViewport(IResourceSource source, string name, int row, int width, int height,
            NewAurObjectFn factory, NuiItemIcons.WearModel? right, NuiItemIcons.WearModel? left)
        {
            _source = source;
            try
            {
                using var inputs = JsonDocument.Parse(Environment.GetEnvironmentVariable("NWNANALOG_CHECK_HANDS")
                    ?? throw new InvalidDataException("Missing installed hand inputs."));
                (_scene, _camera) = MapScene(NuiModelDoll.ViewName);
                _body = new Body();
                AppendPiece(factory, _body, _scene.Value, _scene, SceneDb.SceneFacade[_scene.Index],
                    name, "", 1f, false, "", false, "", -1, false);
                _model = _body.Root;
                SceneDb.ObjFlags[_model.Index] |= ObjFlag.Gui;
                Attach(NuiModelGear.RightHand, right);
                Attach(NuiModelGear.LeftHand, left);
                foreach (var piece in _body.Pieces) DbAnim.ComposeFor(piece);
                DbCamera.SetViewPort(_camera, 0, 0, width, height);
                RequireLive();

                void Attach(uint slot, NuiItemIcons.WearModel? item)
                {
                    if (item == null) return;
                    var data = inputs.RootElement.GetProperty($"{row}/{slot}/{item.BaseItem}");
                    var anchor = data.GetProperty("anchor").GetString()!;
                    var rows = data.GetProperty("rows").EnumerateArray().Select(cell => cell.GetInt32()).ToArray();
                    if (data.GetProperty("both").GetBoolean() ||
                        rows.Length > 0 && item.Colors.Any(color => color != 1))
                        throw new InvalidDataException("Unexpected installed hand fixture.");
                    AttachNuiGear(factory, _body, _scene.Value, _scene, source, null, item,
                        (anchor, data.GetProperty("scale").GetSingle(), rows, data.GetProperty("kind").GetInt32() == 1, false));
                }
            }
            catch { Dispose(); throw; }
        }
    }
}