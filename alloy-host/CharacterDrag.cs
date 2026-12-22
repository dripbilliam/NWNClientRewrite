using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int SheetDrag(int generation, int view, int page, int entry, int x, int y, int width, int height)
    {
        try { SheetArea(generation, view).MoveSheetDrag(page, entry, x, y, width, height); return 0; }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    private DbId _dragScene, _dragCamera, _dragImage, _dragText, _dragRow;
    private int _dragEntry = -1, _dragPresents;
    private bool _dragRequested;

    internal void MoveSheetDrag(int page, int entry, int x, int y, int width, int height)
    {
        RequireSheetEntries(page);
        if (entry == -1) { ReleaseSheetDrag(); return; }
        if (_sheetSubject != _sheetOwner)
            throw new InvalidOperationException("A companion record is read-only.");
        RequireRows(page, true);
        if ((uint)entry >= _sheetRows.Count || width < 1 || height < 1 ||
            (uint)x >= width || (uint)y >= height || (_dragScene.IsNull ? _sheetPresents == 0 : entry != _dragEntry))
            throw new InvalidOperationException("Invalid or stale character row drag.");

        SheetRowOwner row = _sheetRows[entry];
        try
        {
            if (_dragScene.IsNull)
            {
                (_dragScene, _dragCamera) = MapScene("MouseOverlay");
                _dragEntry = entry;
                _dragRow = row.Button;
                if (row.Resource.Length == 0)
                    DragSheetCaption(row.Name);
                else
                {
                    if (!SceneDb.Objects.Valid(row.Image) || SceneDb.ObjAttachTo[row.Image.Index] != _dragRow)
                        throw new InvalidOperationException("Detached character row image.");
                    int source = SheetPart(row.Image, "icon");
                    string icon = SheetImage(source);
                    if (!icon.Equals(row.Resource, StringComparison.OrdinalIgnoreCase))
                        throw new InvalidOperationException("Unbound character row icon.");
                    SetDragIcon(_dragScene, ref _dragImage, icon);
                }
            }
            RequireSheetDrag();
            PositionDragCamera(_dragCamera, x, y, width, height);
        }
        catch { ReleaseSheetDrag(); throw; }
    }

    private static void SetDragIcon(DbId scene, ref DbId image, string icon)
    {
        image = PartyControl("gui_icon_1x1l", scene);
        if (ObjectTex.Replace(image, "gui_replace01", icon, kind: TexKind.Plain) != 1)
            throw new InvalidDataException($"CX refused the dragged image {icon}.");
    }

    private static void PositionDragCamera(DbId camera, int x, int y, int width, int height)
    {
        // MouseOverlay's icon is centered on its own origin. The viewport
        // and cursor use the same logical screen coordinates as tooltips.
        DbCamera.SetViewPort(camera, 0, 0, width, height);
        DbCamera.SetPosition(camera, new Vector3(-x * TextObjects.UnitPerPixel,
            (y - height) * TextObjects.UnitPerPixel, 10));
        DbAnim.ComposeFor(SceneDb.CamObj[camera.Index]);
    }

    private void DragSheetCaption(DbId label)
    {
        // Only an absent image cell uses the row's caption. A missing named
        // image or failed texture request is an error.
        TextDoc source = TextObjects.Of(label) ?? throw new InvalidOperationException("Missing character row label.");
        string font = source.Font?.Name ?? throw new InvalidOperationException("Missing character row font.");
        _dragText = TextObjects.Create(_dragScene, 1);
        if (_dragText.IsNull || TextSlots.SetFont(_dragText, font) < 0)
            throw new InvalidDataException("CX refused the character drag caption.");
        TextSlots.SetTextWrapping(_dragText, false);
        TextSlots.SetMaxWidth(_dragText, source.MaxWidth);
        TextSlots.SetMaxHeight(_dragText, source.MaxHeight);
        TextSlots.SetPosition(_dragText, new Vector3(-source.MaxWidth * .5f, source.MaxHeight * .5f, 0));
        TextSlots.SetAlignment(_dragText, .5f);
        TextSlots.SetAlignmentVertical(_dragText, .5f);
        TextSlots.SetColorDefault(_dragText, source.Colours[0], source.Colours[1], source.Colours[2], source.Colours[3]);
        TextSlots.SetText(_dragText, EditSelect.Joined(source));
        TextSlots.RefreshDisplay(_dragText);
        DbAnim.ComposeFor(_dragText);
    }

    private SheetRowOwner RequireSheetDrag()
    {
        if ((uint)_dragEntry >= _sheetRows.Count || _sheetRows[_dragEntry].Button != _dragRow ||
            !SceneDb.Objects.Valid(_dragRow) || SceneDb.ObjScene[_dragRow.Index] != _rowScene ||
            !SceneDb.Scenes.Valid(_dragScene) || !SceneDb.Cameras.Valid(_dragCamera) ||
            SceneDb.CamScene[_dragCamera.Index] != _dragScene || SceneDb.SceneName[_dragScene.Index] != "sceneGUI_MouseOverlay")
            throw new InvalidOperationException("Detached character row drag.");
        SheetRowOwner row = _sheetRows[_dragEntry];
        DbId source = row.Resource.Length == 0 ? row.Name : row.Image;
        DbId control = row.Resource.Length == 0 ? _dragText : _dragImage;
        if (!SceneDb.Objects.Valid(source) || SceneDb.ObjAttachTo[source.Index] != _dragRow ||
            SceneDb.ObjScene[source.Index] != _rowScene || !SceneDb.Objects.Valid(control) || SceneDb.ObjScene[control.Index] != _dragScene)
            throw new InvalidOperationException("Missing CX character drag control.");
        return row;
    }

    private void RequestSheetDrag()
    {
        if (_dragScene.IsNull) return;
        RequireSheetDrag();
        RequestDragView(_dragScene, _dragCamera);
        _dragRequested = true;
    }

    private static void RequestDragView(DbId scene, DbId camera)
    {
        var frame = RenderSnapshot.Building;
        int index = frame.ViewCount;
        RequestGuiView(scene, camera);
        ref var view = ref frame.Views[index];
        // GuiCapture.Partition moves the cursor after panels and NUI. Check
        // the recorded CX depth slice and leave that order entirely to CX.
        if (view.DepthNear != DbCamera.GuiFrontNear || view.DepthFar != DbCamera.GuiFrontFar ||
            view.CamPos != DbCamera.PosOf(camera))
            throw new InvalidOperationException("CX did not admit the drag to the front overlay.");
    }

    private void CheckSheetDrag(bool presented)
    {
        if (_dragScene.IsNull) return;
        SheetRowOwner row = RequireSheetDrag();
        if (!_dragImage.IsNull)
        {
            CheckSheetImage(_dragImage, "icon", row.Resource, presented);
            if (SceneDb.PartTexId[SheetPart(_dragImage, "icon") * 4] != SceneDb.PartTexId[SheetPart(row.Image, "icon") * 4])
                throw new InvalidOperationException("Dragged icon does not share the source row texture.");
        }
        else if (presented && TextObjects.Of(_dragText) is not { QuadVerts: > 0 })
            throw new InvalidOperationException("CX did not issue the character drag caption.");
        if (!presented) return;
        if (!_dragRequested) throw new InvalidOperationException("Presented without the active character drag view.");
        _dragRequested = false;
        ++_dragPresents;
    }

    private object? SheetDragStats()
    {
        if (_dragScene.IsNull) return null;
        SheetRowOwner row = RequireSheetDrag();
        Vector3 eye = DbCamera.PosOf(_dragCamera);
        TextDoc? text = TextObjects.Of(_dragText);
        int part = _dragImage.IsNull ? -1 : SheetPart(_dragImage, "icon");
        return new
        {
            entry = _dragEntry, definition = row.Definition, row = _dragRow.Value,
            scene = _dragScene.Value, camera = _dragCamera.Value, sceneName = SceneDb.SceneName[_dragScene.Index],
            front = _dragPresents > 0, presents = _dragPresents,
            x = (int)MathF.Round(-eye.X / TextObjects.UnitPerPixel),
            y = (int)MathF.Round(SceneDb.CamViewH[_dragCamera.Index] + eye.Y / TextObjects.UnitPerPixel),
            image = _dragImage.Value, model = _dragImage.IsNull ? "" : SceneDb.ObjModel[_dragImage.Index]?.Name,
            icon = part < 0 ? "" : SheetImage(part), recipe = part < 0 ? -1 : SceneDb.PartRecipe[part],
            text = _dragText.Value, caption = text == null ? "" : PanelTextString(EditSelect.Joined(text)),
            vertices = text?.QuadVerts ?? 0
        };
    }

    private void ReleaseSheetDrag()
    {
        if (SceneDb.Objects.Valid(_dragText)) TextObjects.Destroy(_dragText);
        if (SceneDb.Objects.Valid(_dragImage)) DestroyModelObject(_dragImage);
        if (SceneDb.Cameras.Valid(_dragCamera)) DestroySceneCamera(_dragCamera);
        if (SceneDb.Scenes.Valid(_dragScene)) DestroyScene(_dragScene);
        _dragScene = _dragCamera = _dragImage = _dragText = _dragRow = default;
        _dragRequested = false;
        _dragEntry = -1;
        _dragPresents = 0;
    }
}
