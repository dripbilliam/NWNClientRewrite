using System.Text.Json;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Alloy.Seam;
using CX.Services.Nui;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // Inputs from the installed appearance and animation producers. These
    // are fixture data only, never a network identity or a runtime table.
    internal static JsonElement CheckAppearanceData() =>
        JsonSerializer.Deserialize<JsonElement>(Environment.GetEnvironmentVariable("NWNANALOG_CHECK_HANDS")
            ?? throw new InvalidDataException("Missing installed equipment data."));
    internal static unsafe NuiModelView.IViewport OpenHandCheck(string model, int row, int width, int height,
        NewAurObjectFn factory, NuiItemIcons.WearModel? right, NuiItemIcons.WearModel? left,
        NuiItemIcons.WearModel? helmet = null, bool blank = false) =>
        new ModelViewport(NuiModelSource(width, height, factory), model, row, width, height, factory, right, left, helmet, blank);

    private sealed partial class ModelViewport
    {
        private readonly DbId _head;
        public nint Head
        {
            get
            {
                RequireLive();
                return _head.IsNull ? 0 : Facade.ObjectShell(_head);
            }
        }

        internal unsafe ModelViewport(IResourceSource source, string name, int row, int width, int height,
            NewAurObjectFn factory, NuiItemIcons.WearModel? right, NuiItemIcons.WearModel? left,
            NuiItemIcons.WearModel? helmet, bool blank)
        {
            _source = source;
            try
            {
                var inputs = CheckAppearanceData();
                (_scene, _camera) = MapScene(NuiModelDoll.ViewName);
                _body = new Body();
                AppendPiece(factory, _body, _scene.Value, _scene, SceneDb.SceneFacade[_scene.Index],
                    name, "", 1f, false, "", false, "", -1, false);
                _model = _body.Root;
                SceneDb.ObjFlags[_model.Index] |= ObjFlag.Gui;
                if (blank)
                {
                    var root = inputs.GetProperty(row.ToString());
                    if (root.GetProperty("body").GetString() != name)
                        throw new InvalidDataException("The dressed row changed the root.");
                    SetDyeRows(_model, root.GetProperty("rows").EnumerateArray().Select(v => v.GetInt32()).ToArray());
                }
                _head = Attach(NuiModelGear.HeadSlot, helmet);
                Attach(NuiModelGear.RightHand, right);
                Attach(NuiModelGear.LeftHand, left);
                foreach (var piece in _body.Pieces) DbAnim.ComposeFor(piece);
                DbCamera.SetViewPort(_camera, 0, 0, width, height);
                RequireLive();

                DbId Attach(uint slot, NuiItemIcons.WearModel? item)
                {
                    if (item == null) return default;
                    var data = inputs.GetProperty($"{row}/{slot}/{item.BaseItem}");
                    var anchor = data.GetProperty("anchor").GetString()!;
                    var rows = data.GetProperty("rows").EnumerateArray().Select(cell => cell.GetInt32()).ToArray();
                    if (data.GetProperty("both").GetBoolean() ||
                        rows.Length > 0 && !item.Colors.SequenceEqual(data.GetProperty("colors").EnumerateArray().Select(v => v.GetByte())))
                        throw new InvalidDataException("Unexpected installed equipment fixture.");
                    return AttachNuiGear(factory, _body, _scene.Value, _scene, source, null, item,
                        (anchor, data.GetProperty("scale").GetSingle(), rows, data.GetProperty("kind").GetInt32() == 1, false),
                        helmet: slot == NuiModelGear.HeadSlot);
                }
            }
            catch { Dispose(); throw; }
        }
    }
}