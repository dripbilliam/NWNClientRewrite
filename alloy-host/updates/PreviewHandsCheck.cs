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
        NuiItemIcons.WearModel? helmet = null, bool blank = false, NuiModelGear.Dressing? armor = null) =>
        new ModelViewport(NuiModelSource(width, height, factory), model, row, width, height, factory, right, left, helmet, blank, armor);

    private static unsafe void AppendCheckModels(NewAurObjectFn factory, Body body, DbId scene, JsonElement models, bool gui)
    {
        foreach (var part in models.EnumerateArray())
        {
            AppendPiece(factory, body, scene.Value, scene, SceneDb.SceneFacade[scene.Index],
                part.GetProperty("model").GetString()!, part.GetProperty("anchor").GetString()!,
                part.TryGetProperty("scale", out var scale) ? scale.GetSingle() : 1f,
                part.GetProperty("follow").GetBoolean(), part.GetProperty("bitmap").GetString()!,
                part.GetProperty("is_plt").GetBoolean(),
                part.TryGetProperty("reflectionMap", out var map) ? map.GetString()! : "",
                part.GetProperty("parent_model").GetInt32(), part.TryGetProperty("graft", out var graft) && graft.GetBoolean());
            var piece = body.Pieces[^1];
            if (gui) SceneDb.ObjFlags[piece.Index] |= ObjFlag.Gui;
            SetDyeRows(piece, part.GetProperty("plt_rows").EnumerateArray().Select(v => v.GetInt32()).ToArray());
        }
    }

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
            NuiItemIcons.WearModel? helmet, bool blank, NuiModelGear.Dressing? armor)
        {
            _source = source;
            try
            {
                var inputs = CheckAppearanceData();
                (_scene, _camera) = MapScene(NuiModelDoll.ViewName);
                _body = new Body();
                if (armor == null)
                    AppendPiece(factory, _body, _scene.Value, _scene, SceneDb.SceneFacade[_scene.Index],
                        name, "", 1f, false, "", false, "", -1, false);
                else
                {
                    // Take only the output of the actual installed producer for this exact dressing.
                    var chest = inputs.GetProperty("armor");
                    var cloak = inputs.GetProperty(row == 3 ? "halfling" : "cloak");
                    bool dyed = armor.Armor && armor.ArmorPartColors.SequenceEqual(
                        chest.GetProperty("channels").EnumerateArray().Select(v => v.GetByte()));
                    if (!blank || (row != 6 && (row != 3 || armor.Armor)) || (!armor.Armor && !armor.Cloak) ||
                        armor.Armor && (!armor.ArmorParts.SequenceEqual(chest.GetProperty("parts").EnumerateArray().Select(p => p.GetUInt16())) ||
                            !armor.ArmorColors.SequenceEqual(chest.GetProperty("colors").EnumerateArray().Select(c => c.GetByte())) ||
                            !dyed && armor.ArmorPartColors.Any(c => c != 255)) ||
                        armor.Cloak && (dyed || armor.CloakModel != cloak.GetProperty("row").GetUInt16() ||
                            !armor.CloakColors.SequenceEqual(cloak.GetProperty("colors").EnumerateArray().Select(c => c.GetUInt16()))))
                        throw new InvalidDataException("Unexpected CX dressing.");
                    var models = armor.Cloak ? cloak.GetProperty(armor.Armor ? "together" : "models")
                        : chest.GetProperty(dyed ? "dyed" : "models");
                    AppendCheckModels(factory, _body, _scene, models, gui: true);
                }
                _model = _body.Root;
                SceneDb.ObjFlags[_model.Index] |= ObjFlag.Gui;
                if (blank && armor == null)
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