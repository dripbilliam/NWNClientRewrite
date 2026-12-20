using System.Numerics;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int JournalRow(int generation, int view, int page, int index, int expanded, int unread,
        byte* title, int titleSize, byte* detail, int detailSize)
    {
        try
        {
            if (expanded is not (0 or 1) || unread is not (0 or 1) ||
                titleSize < 0 || titleSize > 0 && title == null || detailSize < 0 || detailSize > 0 && detail == null)
                throw new ArgumentException("Invalid journal row flags or text buffers.");
            JournalArea(generation, view).AddJournalRow(page, index, expanded != 0, unread != 0,
                new ReadOnlySpan<byte>(title, titleSize), new ReadOnlySpan<byte>(detail, detailSize));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int JournalRows(int generation, int view, int page, int count, int requestedTop, int pressed,
        int hover, float* metrics)
    {
        try
        {
            if (metrics == null) throw new ArgumentNullException(nameof(metrics));
            JournalArea(generation, view).ShowJournalRows(page, count, requestedTop, pressed, hover)
                .CopyTo(new Span<float>(metrics, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    private sealed class JournalRowOwner(bool expanded, bool unread)
    {
        internal readonly bool Expanded = expanded, Unread = unread;
        internal DbId Button, Title, Detail, Text;
        internal DbId Last => Expanded ? Detail : Button;

        internal string Clip(bool pressed, bool hover) =>
            pressed ? (Expanded ? "checkeddown" : "uncheckeddown") :
            hover ? (Expanded ? "checkedhilite" : "hilite") :
            Unread ? "encouraged" : Expanded ? "checkedup" : "uncheckedup";

        internal void Release()
        {
            if (SceneDb.Objects.Valid(Text)) TextObjects.Destroy(Text);
            if (SceneDb.Objects.Valid(Detail)) DestroyModelObject(Detail);
            if (SceneDb.Objects.Valid(Title)) TextObjects.Destroy(Title);
            if (SceneDb.Objects.Valid(Button)) DestroyModelObject(Button);
        }
    }

    // Expanded entries add a second link to the same CX attachment chain.
    private const int JournalChain = SheetRowChain / 2, JournalStep = 36;
    private readonly List<JournalRowOwner> _journalRows = [];
    private DbId _journalRowScene, _journalRowCamera;
    private int _journalRowHeight, _journalTop;
    private bool _journalRowsReady;

    private void EnsureJournalList(int page)
    {
        RequireJournalPage();
        if (page != _journalPage || page is not (0 or 1 or 3))
            throw new InvalidOperationException("Stale journal row page.");
        if (_journalRowScene.IsNull)
            (_journalRowScene, _journalRowCamera) = MapScene("ctl_jnl_questbtn");
        if (!SceneDb.Scenes.Valid(_journalRowScene) || !SceneDb.Cameras.Valid(_journalRowCamera) ||
            SceneDb.CamScene[_journalRowCamera.Index] != _journalRowScene)
            throw new InvalidOperationException("Missing journal list camera.");
    }

    private static void JournalText(DbId text, DbId model, ReadOnlySpan<byte> payload, bool detail)
    {
        const float unit = TextObjects.UnitPerPixel;
        if (text.IsNull || TextSlots.SetFont(text, "fnt_galahad14") < 0 || TextObjects.Of(text) is not { } doc)
            throw new InvalidDataException("Missing journal text or font.");
        if (detail)
        {
            // text0 and text1 are level. CX gets the width and anchor from
            // the model, then the document supplies the wrapped height.
            if (TextSlots.AttachCornersToObjects(text, model, "text0", "text1") == 0 ||
                !(doc.MaxWidth > 0) || SceneDb.ObjAttachPart[text.Index] != SheetPart(model, "text0"))
                throw new InvalidDataException("Invalid journal detail hooks.");
        }
        else
        {
            TextSlots.AttachToPart(text, model, SheetPart(model, "text"), 1);
            if (TextSlots.SetPositionOffset(text, new(0, 13 * unit, 0)) == 0)
                throw new InvalidDataException("CX refused the journal row caption.");
            TextSlots.SetMaxWidth(text, 289 * unit);
            TextSlots.SetMaxHeight(text, 26 * unit);
        }
        TextSlots.SetAlignment(text, 0);
        TextSlots.SetAlignmentVertical(text, detail ? 0 : .5f);
        TextSlots.SetTextWrapping(text, detail);
        TextSlots.SetColorDefault(text, 1, 1, 1, 1);
        TextSlots.SetText(text, payload);
        if (!EditSelect.Joined(doc).SequenceEqual(payload))
            throw new InvalidDataException("Incomplete CX journal text.");
        TextSlots.RefreshDisplay(text);
        if (detail)
        {
            if (!float.IsFinite(doc.TotalHeight) || doc.TotalHeight <= 0)
                throw new InvalidDataException("Invalid CX journal detail height.");
            TextSlots.SetMaxHeight(text, doc.TotalHeight);
            TextObjects.ShowAsManyLines(doc);
            // Only the original background animation is capped at 1536 px.
            SetScrollClip(model, "textheight", MathF.Min(doc.TotalHeight / unit, 1536) / 30);
            DbAnim.ComposeFor(model);
        }
        DbAnim.ComposeFor(text);
    }

    internal void AddJournalRow(int page, int index, bool expanded, bool unread,
        ReadOnlySpan<byte> title, ReadOnlySpan<byte> detail)
    {
        if (_journalPlaced || index != _journalRows.Count || expanded == detail.IsEmpty)
            throw new InvalidDataException($"Invalid or out-of-order journal row {page}/{index}.");
        EnsureJournalList(page);
        var row = new JournalRowOwner(expanded, unread);
        try
        {
            const string model = "ctl_jnl_questbtn";
            if (index == 0)
            {
                row.Button = PartyControl(model, _journalScene, _journalBody, "treeview");
                ObjectSlots.JoinScene(row.Button, Facade.ObjectShell(row.Button), _journalRowScene,
                    SceneDb.SceneFacade[_journalRowScene.Index]);
            }
            else if (index % JournalChain == 0)
            {
                DbAnim.PartGetWorld(SheetPart(_journalRows[^1].Last, "nextlink"), out var position, out var rotation);
                row.Button = PartyControl(model, _journalRowScene);
                MapPose(row.Button, position, rotation);
            }
            else row.Button = PartyControl(model, _journalRowScene, _journalRows[^1].Last, "nextlink");
            SetScrollClip(row.Button, row.Clip(false, false));
            row.Title = TextObjects.Create(_journalRowScene, 1);
            JournalText(row.Title, row.Button, title, false);
            if (expanded)
            {
                row.Detail = PartyControl("ctl_jnl_entrytxt", _journalRowScene, row.Button, "nextlink");
                row.Text = TextObjects.Create(_journalRowScene, -1);
                JournalText(row.Text, row.Detail, detail, true);
            }
            _journalRows.Add(row);
        }
        catch { row.Release(); throw; }
    }

    private void PlaceJournalRows(int x, int y)
    {
        EnsureJournalList(_journalPage);
        _journalRowsReady = false;
        Vector4 rect = JournalPageBounds(16);
        int left = checked(x + (int)MathF.Round(rect.X));
        int bottom = checked(y + (int)_journalExtent.W - (int)MathF.Round(rect.Y + rect.W));
        _journalRowHeight = (int)MathF.Round(rect.W);
        DbCamera.SetViewPort(_journalRowCamera, left, bottom, (int)MathF.Round(rect.Z), _journalRowHeight);
        if (!_journalPlaced) HitFeed.Fold();
    }

    private int JournalRowExtent()
    {
        if (_journalRows.Count == 0) return 0;
        float size = PanelHook(_journalBody, "treeview").Y - PanelHook(_journalRows[^1].Last, "nextlink").Y;
        if (!float.IsFinite(size) || size <= 0) throw new InvalidDataException("Invalid journal list extent.");
        return checked((int)MathF.Round(size / TextObjects.UnitPerPixel));
    }

    internal Vector4 ShowJournalRows(int page, int count, int requestedTop, int pressed, int hover)
    {
        if (!_journalPlaced || page != _journalPage || _journalRowHeight <= 0 || count != _journalRows.Count ||
            requestedTop < 0 || pressed < -1 || pressed >= count || hover < -1 || hover >= count)
            throw new InvalidDataException("Invalid journal list, press or hover.");
        for (int i = 0; i < count; ++i)
        {
            var row = _journalRows[i];
            string clip = row.Clip(i == pressed, i == hover);
            if (DbAnim.CurrentAnimation(row.Button) != clip) SetScrollClip(row.Button, clip);
        }
        int total = JournalRowExtent();
        int top = Math.Clamp(requestedTop, 0, Math.Max(0, total - _journalRowHeight));
        if (!_journalRowsReady || top != _journalTop)
        {
            Vector3 bottom = PanelHook(_journalBody, "view0");
            DbCamera.SetPosition(_journalRowCamera, new(bottom.X, bottom.Y - top * TextObjects.UnitPerPixel, 10));
            DbAnim.ComposeFor(SceneDb.CamObj[_journalRowCamera.Index]);
        }
        _journalTop = top;
        _journalRowsReady = true;
        return new(total, top, JournalStep, _journalRowHeight);
    }

    private Vector4 JournalRowBounds(int index)
    {
        if (!_journalRowsReady || (uint)index >= _journalRows.Count)
            throw new ArgumentOutOfRangeException(nameof(index));
        HitFeed.Sync();
        int i = _journalRows[index].Button.Index;
        Vector4 box = SheetBox(SceneDb.HitObjBMin[i], SceneDb.HitObjBMax[i]);
        box.X -= _journalExtent.X;
        box.Y -= _journalExtent.Y + _journalTop;
        return box;
    }

    private bool JournalRowViewportHit(int x, int y)
    {
        if (!_journalRowsReady || !_journalPlaced || _journalPresents == 0) return false;
        SeamFrame.Viewport(out float vx, out float vy, out float vw, out float vh);
        GuiUpscale.Ask(_journalRowCamera, vx, vy, vw, vh, SeamFrame.GuiScale, out var up);
        return DbCamera.PickSegment(_journalRowCamera, x, y, vx, vy, vw, vh, in up, out _, out _);
    }

    private int PickJournalRow(int x, int y)
    {
        if (!_journalRowsReady || !_journalPlaced || _journalPresents == 0) return -1;
        DbId obj = CastPanel(_journalRowScene, _journalRowCamera, x, y, out _);
        if (obj.IsNull) return -1;
        for (int i = 0; i < _journalRows.Count; ++i)
        {
            var row = _journalRows[i];
            if (obj == row.Button || obj == row.Title) return i;
            if (obj == row.Detail || obj == row.Text) return -1;
        }
        throw new InvalidOperationException($"Unowned CX journal row hit {obj}.");
    }

    private void RequestJournalRows()
    {
        if (!_journalRowsReady) throw new InvalidOperationException("Journal list was not published.");
        for (int i = 0; i < _journalRows.Count; ++i)
        {
            var row = _journalRows[i];
            DbId parent = i == 0 ? _journalBody : i % JournalChain == 0 ? default : _journalRows[i - 1].Last;
            if (!Attached(row.Button, parent) || !Attached(row.Title, row.Button) ||
                row.Expanded && (!Attached(row.Detail, row.Button) || !Attached(row.Text, row.Detail)))
                throw new InvalidOperationException($"Detached CX journal row {i}.");
        }
        if (_journalRows.Count > 0) RequestGuiView(_journalRowScene, _journalRowCamera);

        bool Attached(DbId id, DbId parent) => SceneDb.Objects.Valid(id) &&
            SceneDb.ObjScene[id.Index] == _journalRowScene && SceneDb.ObjAttachTo[id.Index] == parent;
    }

    private object? JournalRowsStats => _journalRowScene.IsNull ? null : new
    {
        scene = _journalRowScene.Value, camera = _journalRowCamera.Value,
        viewport = _journalRowHeight, total = JournalRowExtent(), top = _journalTop, step = JournalStep,
        items = _journalRows.Select((row, index) =>
        {
            var title = TextObjects.Of(row.Title)!;
            var text = row.Expanded ? TextObjects.Of(row.Text) : null;
            return new
            {
                index, button = row.Button.Value, parent = SceneDb.ObjAttachTo[row.Button.Index].Value,
                model = SceneDb.ObjModel[row.Button.Index]?.Name, recipe = JournalRecipe(row.Button),
                clip = DbAnim.CurrentAnimation(row.Button), title = row.Title.Value,
                titleVertices = title.QuadVerts, titlePayload = Convert.ToBase64String(EditSelect.Joined(title)),
                expanded = row.Expanded, unread = row.Unread, detail = row.Detail.Value, text = row.Text.Value,
                textVertices = text?.QuadVerts ?? 0, textPayload = text == null ? "" : Convert.ToBase64String(EditSelect.Joined(text)),
                height = (text?.TotalHeight ?? 0) / TextObjects.UnitPerPixel,
                link = MathF.Round((SceneDb.ObjWorld[row.Button.Index].Translation.Y -
                    PanelHook(row.Last, "nextlink").Y) / TextObjects.UnitPerPixel)
            };
        }).ToArray()
    };

    private void ReleaseJournalRows()
    {
        _journalRowsReady = false;
        for (int i = _journalRows.Count - 1; i >= 0; --i) _journalRows[i].Release();
        _journalRows.Clear();
        if (SceneDb.Cameras.Valid(_journalRowCamera)) DestroySceneCamera(_journalRowCamera);
        if (SceneDb.Scenes.Valid(_journalRowScene)) DestroyScene(_journalRowScene);
        _journalRowScene = _journalRowCamera = default;
        _journalRowHeight = _journalTop = 0;
    }
}
