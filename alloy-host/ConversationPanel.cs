using System.Numerics;
using System.Text;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

// The game's PNL_DIALOG owner for entries returned to the game by DialogService.
// The panel, documents and any overflow viewports live independently of the HUD.
internal sealed partial class LiveArea
{
    private sealed class ConversationBlock
    {
        internal DbId Control, Text, Numbers, Scene, Camera;
        internal readonly SheetRail Rail = new();
        internal int Height, Step;
        internal float Travel, ThumbTime;
        internal TextDoc Document => TextObjects.Of(Text)
            ?? throw new InvalidOperationException("Missing conversation document.");

        internal void ReleaseView()
        {
            if (SceneDb.Cameras.Valid(Camera)) DestroySceneCamera(Camera);
            if (SceneDb.Scenes.Valid(Scene)) DestroyScene(Scene);
            Camera = Scene = default;
        }

        internal void Release()
        {
            if (SceneDb.Objects.Valid(Numbers)) TextObjects.Destroy(Numbers);
            if (SceneDb.Objects.Valid(Text)) TextObjects.Destroy(Text);
            Rail.Release();
            if (SceneDb.Objects.Valid(Control)) DestroyModelObject(Control);
            Numbers = Text = Control = default;
            ReleaseView();
        }
    }

    private DbId _conversationScene, _conversationCamera, _conversationPanel, _conversationName;
    private readonly ConversationBlock _conversationEntry = new(), _conversationReply = new();
    private readonly List<int> _conversationLines = new();
    private ConversationBlock? _conversationPressed;
    internal bool ConversationCaptured => _conversationPressed != null;
    private int _conversationButton, _conversationStart, _conversationTop;
    private int _conversationWidth, _conversationHeight;
    private bool _conversationRequested;
    internal int ConversationDraws { get; private set; }

    private static void ConversationCorners(DbId text, DbId obj, string prefix)
    {
        if (TextSlots.AttachCornersToObjects(text, obj, prefix + "0", prefix + "1") == 0 ||
            TextObjects.Of(text) is not { MaxWidth: > 0, MaxHeight: > 0 })
            throw new InvalidDataException($"Invalid conversation hooks for {prefix}.");
        DbAnim.ComposeFor(text);
    }

    private static DbId ConversationLabel(DbId scene, DbId model, string prefix)
    {
        bool title = prefix == "name";
        DbId id = TextObjects.Create(scene, title ? 1 : -1);
        if (id.IsNull) throw new InvalidOperationException("CX refused the conversation text.");
        try
        {
            if (TextSlots.SetFont(id, title ? "fnt_galahad14" : TextFonts.Default) < 0)
                throw new InvalidDataException("Missing conversation font.");
            ConversationCorners(id, model, prefix);
            TextSlots.SetAlignment(id, prefix == "indextext" ? 1 : 0);
            TextSlots.SetAlignmentVertical(id, title ? .5f : 0);
            TextSlots.SetColorDefault(id, .4f, .7f, 1, 1);
            TextSlots.SetColorSelected(id, 1, 1, 1, 1);
            TextSlots.SetTextWrapping(id, prefix == "text");
            return id;
        }
        catch { TextObjects.Destroy(id); throw; }
    }

    private static void SetConversationText(DbId text, ReadOnlySpan<byte> bytes)
    {
        TextSlots.SetText(text, bytes);
        if (!EditSelect.Joined(TextObjects.Of(text)!).SequenceEqual(bytes))
            throw new InvalidDataException("Incomplete CX conversation text.");
        TextSlots.RefreshDisplay(text);
    }

    internal void OpenConversation(string body, string name, string portrait)
    {
        CloseConversation();
        try
        {
            (_conversationScene, _conversationCamera) = MapScene("PNL_DIALOG");
            _conversationPanel = PartyControl("pnl_dialog", _conversationScene);
            // CGuiPanelDialog's unnamed speaker portrait (0x1406fb560).
            string picture = portrait.Length == 0 ? "po_hu_m_99_m" : portrait;
            if (ObjectTex.Replace(_conversationPanel, "gui_replace01", picture, kind: TexKind.Plain) != 1 ||
                !SheetImage(SheetPart(_conversationPanel, "portrait")).Equals(picture, StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException($"CX refused the conversation portrait {picture}.");
            _conversationName = ConversationLabel(_conversationScene, _conversationPanel, "name");
            SetConversationText(_conversationName, PanelTextBytes(name));
            var entry = _conversationEntry;
            entry.Control = PartyControl("ctl_dialog_entry", _conversationScene, _conversationPanel, "entrytext");
            entry.Text = ConversationLabel(_conversationScene, entry.Control, "text");
            TextSlots.SetColorDefault(entry.Text, 1, 1, 1, 1);
            SetConversationText(entry.Text, Encoding.Latin1.GetBytes(body));
            _conversationReply.Control = PartyControl("ctl_dialog_reply", _conversationScene, _conversationPanel, "repliestext");
            SetConversationReplies(default);
        }
        catch { CloseConversation(); throw; }
    }

    internal void SetConversationReplies(CX.Services.Dialog.DialogService.StockReplyRows replies)
    {
        if (!SceneDb.Objects.Valid(_conversationPanel))
            throw new InvalidOperationException("Missing or inconsistent conversation page.");
        var reply = _conversationReply;
        try
        {
            CancelConversationPointer();
            _conversationRequested = false;
            ConversationDraws = _conversationWidth = 0;
            _conversationLines.Clear();
            if (SceneDb.Objects.Valid(reply.Text)) TextObjects.Destroy(reply.Text);
            if (SceneDb.Objects.Valid(reply.Numbers)) TextObjects.Destroy(reply.Numbers);
            DbId scene = SceneDb.ObjScene[reply.Control.Index];
            reply.Text = ConversationLabel(scene, reply.Control, "text");
            reply.Numbers = ConversationLabel(scene, reply.Control, "indextext");
            // Dialog's game-side StringGob display block input at +0x24.
            reply.Document.HitMargin = .099999994f;
            TextSlots.SyncDisplayInfo(reply.Text);
            // CGuiPanelDialog (0x14087db30) pairs every wrapped StringGob line
            // with exactly one index line and retains the source reply number.
            for (int row = 0; row < replies.Length; row++)
            {
                int first = reply.Document.LineCount;
                TextSlots.AddLine(reply.Text, Encoding.Latin1.GetBytes(replies.Text(row)));
                if (reply.Document.LineCount <= first)
                    throw new InvalidDataException($"Missing conversation reply {row}.");
                TextSlots.AddLine(reply.Numbers, Encoding.ASCII.GetBytes(FormattableString.Invariant($"{row + 1}.")));
                for (int line = first; line < reply.Document.LineCount; line++)
                {
                    if (line > first) TextSlots.AddLine(reply.Numbers, " "u8);
                    if (!replies.Selectable(row)) TextSlots.SetLineColor(reply.Text, line, 2);
                    _conversationLines.Add(row);
                }
            }
            if (TextSlots.GetTextLineCount(reply.Numbers) != _conversationLines.Count)
                throw new InvalidDataException("Mismatched CX conversation number column.");
            TextSlots.RefreshDisplay(reply.Text);
            TextSlots.RefreshDisplay(reply.Numbers);
        }
        catch { CloseConversation(); throw; }
    }

    private const float ConversationUnit = TextObjects.UnitPerPixel;
    private static int ConversationPixels(float units) => checked((int)MathF.Round(units / ConversationUnit));

    private static void SetConversationCamera(DbId camera, int x, int y, int width, int height, Vector3 corner)
    {
        if (width <= 0 || height <= 0) throw new InvalidDataException("Empty CX conversation viewport.");
        DbCamera.SetViewPort(camera, x, y, width, height);
        DbCamera.SetPosition(camera, new Vector3(corner.X, corner.Y, 10));
        DbAnim.ComposeFor(SceneDb.CamObj[camera.Index]);
    }

    // CGuiPanelDialog::Resize (0x14087dd00). Use the two StringGobs' measured
    // heights, the model's size animation and its animated indextextbottom.
    private void PlaceConversation(int width, int height)
    {
        CancelConversationPointer();
        var reply = _conversationReply;
        float entryHeight = _conversationEntry.Document.TotalHeight;
        float replyTop = MathF.Max(1.12f, MathF.Min(2, entryHeight) + .39999998f);
        float required = MathF.Max(2.54f, replyTop + reply.Document.TotalHeight + .049999997f);
        const int margin = 4, panelWidth = 360;
        float clearance = MathF.Max(4, (height - 3 * margin) * ConversationUnit);
        float size = MathF.Min(required, clearance);
        int panelHeight = ConversationPixels(size + .04f);
        int panelTop = height - margin;
        SetSheetHookY(_conversationPanel, "repliestext", -replyTop);
        SetScrollClip(_conversationPanel, "size", ((size - .64f) / ConversationUnit) / 30);
        DbAnim.ComposeFor(_conversationPanel);
        DbAnim.ComposeFor(reply.Control);
        float bottom = PanelHook(_conversationPanel, "indextextbottom").Y;
        SetSheetHookY(reply.Control, "text1", bottom);
        SetSheetHookY(reply.Control, "indextext1", bottom);
        SetSheetHookY(reply.Control, "scrollmax", bottom + .09f);
        ConversationCorners(reply.Text, reply.Control, "text");
        ConversationCorners(reply.Numbers, reply.Control, "indextext");
        SetConversationCamera(_conversationCamera, margin, panelTop - panelHeight, panelWidth, panelHeight,
            new Vector3(0, -panelHeight * ConversationUnit, 0));
        PlaceConversationBlock(_conversationEntry, entryHeight > 2, margin, panelTop);
        PlaceConversationBlock(reply, required > clearance, margin, panelTop);
        HitFeed.Fold();
        _conversationWidth = width;
        _conversationHeight = height;
    }

    private void PlaceConversationBlock(ConversationBlock block, bool overflow, int x, int top)
    {
        bool entry = block == _conversationEntry;
        TextDoc doc = block.Document;
        int previous = ConversationTop(block);
        block.Rail.Release();
        if (overflow && block.Scene.IsNull)
            (block.Scene, block.Camera) = MapScene(entry ? "Dialog_Viewport_Entry" : "Dialog_Viewport_Replies");
        DbId scene = overflow ? block.Scene : _conversationScene;
        if (SceneDb.ObjScene[block.Control.Index] != scene)
            ObjectSlots.JoinScene(block.Control, Facade.ObjectShell(block.Control), scene, SceneDb.SceneFacade[scene.Index]);
        // The model carries its riders. The game's StringGobs have no object
        // shells, so transfer their scene membership through DbScene as needed.
        JoinLabel(block.Text);
        if (!block.Numbers.IsNull) JoinLabel(block.Numbers);
        if (!overflow) block.ReleaseView();
        block.Height = ConversationPixels(doc.MaxHeight);
        block.Step = Math.Max(1, (int)MathF.Round(doc.FontHeight));
        if (overflow)
        {
            string hook = entry ? "entryviewport" : "repliesviewport";
            Vector3 lo = PanelHook(_conversationPanel, hook + "0"), hi = PanelHook(_conversationPanel, hook + "1");
            int clipHeight = ConversationPixels(hi.Y - lo.Y);
            SetConversationCamera(block.Camera, x + ConversationPixels(lo.X), top + ConversationPixels(lo.Y),
                ConversationPixels(hi.X - lo.X), clipHeight, lo);
            block.Height = Math.Min(block.Height, clipHeight);
            float length = block.Rail.Bounds(block.Control, 0).W;
            float span = block.Rail.Begin(scene, block.Control, ScrollSizeTime(length));
            float thumb = MathF.Max(3.01f, MathF.Floor(span * block.Height / ConversationPixels(doc.TotalHeight) + .5f));
            block.ThumbTime = (thumb - 3) / 30;
            block.Travel = MathF.Max(0, span - thumb);
        }
        MoveConversation(block, previous);

        void JoinLabel(DbId text)
        {
            DbId was = SceneDb.ObjScene[text.Index];
            if (was == scene) return;
            if (!DbScene.Leave(was, text)) throw new InvalidOperationException("Detached conversation label.");
            DbScene.Join(scene, text);
        }

        static float ScrollSizeTime(float length) => (MathF.Max(3.01f, MathF.Floor(length + .5f)) - 3) / 30;
    }

    private void MoveConversation(ConversationBlock block, int top)
    {
        var metrics = ScrollDocument(block.Text, block.Document, Math.Max(0, top), block.Step, block.Height);
        if (!block.Numbers.IsNull)
            ScrollDocument(block.Numbers, TextObjects.Of(block.Numbers)!, (int)MathF.Round(metrics.Y), block.Step, block.Height);
        if (block.Scene.IsNull) return;
        float limit = MathF.Max(0, MathF.Round(metrics.X) - block.Height);
        float offset = limit > 0 ? MathF.Floor(block.Travel * Math.Clamp(metrics.Y / limit, 0, 1) + .5f) : 0;
        int button = block == _conversationPressed ? _conversationButton : -1;
        block.Rail.Set(block.ThumbTime, offset, button == 2 ? "down" : "up", button == 3 ? "down" : "up");
    }

    internal void RequestConversationView()
    {
        _conversationRequested = false;
        if (_conversationScene.IsNull) return;
        try
        {
            SeamFrame.Viewport(out _, out _, out float w, out float h);
            float scale = SeamFrame.GuiScale;
            if (!(w > 0 && h > 0 && scale > 0)) throw new InvalidOperationException("Missing conversation window.");
            int width = checked((int)MathF.Round(w / scale)), height = checked((int)MathF.Round(h / scale));
            if (_conversationWidth != width || _conversationHeight != height)
            {
                ConversationDraws = 0;
                PlaceConversation(width, height);
            }
            RequestGuiView(_conversationScene, _conversationCamera);
            if (!_conversationEntry.Scene.IsNull) RequestGuiView(_conversationEntry.Scene, _conversationEntry.Camera);
            if (!_conversationReply.Scene.IsNull) RequestGuiView(_conversationReply.Scene, _conversationReply.Camera);
            _conversationRequested = true;
        }
        catch { CloseConversation(); throw; }
    }

    internal void ConversationPresented()
    {
        if (!_conversationRequested) return;
        _conversationRequested = false;
        // This owner submits last. LastIssued counts only its final native view.
        if (!GuiPass.Capturing || DbGui.LastIssued <= 0 || DbGui.LastWhy is not ('C' or 'd'))
            throw new InvalidOperationException($"CX refused the native conversation. {DbGui.Stats()}");
        ConversationDraws = DbGui.LastIssued;
    }

    // UiHost uses physical top-left coordinates. Only the stock GUI camera
    // casts use a bottom-left origin, as for the other native panels.
    private static int ConversationY(int y)
    {
        SeamFrame.Viewport(out _, out _, out _, out float height);
        return (int)height - y;
    }

#if NWNANALOG_STANDALONE
    internal (float X, float Y, float W, float H)? ConversationArea()
    {
        if (ConversationDraws == 0 || _conversationScene.IsNull) return null;
        var rect = WindowInputs.PanelRect(_conversationCamera, SeamFrame.GuiScale);
        if (!rect.Valid) return null;
        return (rect.X, ConversationY((int)(rect.Y + rect.H)), rect.W, rect.H);
    }
#endif

    private static bool InConversationView(DbId camera, int x, int py)
    {
        var rect = WindowInputs.PanelRect(camera, SeamFrame.GuiScale);
        return rect.Valid && x >= rect.X && x < rect.X + rect.W && py >= rect.Y && py < rect.Y + rect.H;
    }

    private ConversationBlock? ConversationBlockAt(int x, int y)
    {
        int py = ConversationY(y);
        if (!_conversationReply.Scene.IsNull && InConversationView(_conversationReply.Camera, x, py))
            return _conversationReply;
        if (!_conversationEntry.Scene.IsNull && InConversationView(_conversationEntry.Camera, x, py))
            return _conversationEntry;
        return null;
    }

    internal int ConversationHit(int x, int y)
    {
        if (ConversationDraws == 0 || _conversationScene.IsNull) return -2;
        int py = ConversationY(y);
        var block = ConversationBlockAt(x, y);
        DbId camera = block?.Camera ?? _conversationCamera;
        if (!InConversationView(camera, x, py)) return -2;
        DbId hit = CastPanel(block?.Scene ?? _conversationScene, camera, x, py, out _, out var point);
        if (hit.IsNull) return block == null ? -2 : -1;
        if (hit != _conversationReply.Text && hit != _conversationReply.Numbers) return -1;
        if (TextSlots.MoveCaretTo(hit, point) == 0) return -1;
        int line = TextSlots.GetCaretLinePos(hit);
        return (uint)line < (uint)_conversationLines.Count ? _conversationLines[line] : -1;
    }

    // Observed only by the isolated conversation test. Derive the wheel
    // points from the actual overflow cameras, including window scaling.
    internal object? ConversationViewport(bool entry)
    {
        var block = entry ? _conversationEntry : _conversationReply;
        if (ConversationDraws == 0 || block.Scene.IsNull) return null;
        var rect = WindowInputs.PanelRect(block.Camera, SeamFrame.GuiScale);
        if (!rect.Valid) return null;
        return new
        {
            scene = block.Scene.Value, text = block.Text.Value, vertices = block.Document.QuadVerts,
            top = ConversationTop(block), lines = block.Document.LineCount,
            x = (int)(rect.X + rect.W / 2), y = ConversationY((int)(rect.Y + rect.H / 2))
        };
    }

    // Observation for the ordinary live pointer test. A wrapped reply may
    // begin above the viewport, so use its first actually visible line.
    internal (int X, int Y) ConversationPoint(int row)
    {
        if (row < 0 || ConversationDraws == 0 || _conversationScene.IsNull) return (-1, -1);
        var block = _conversationReply;
        var doc = block.Document;
        var camera = block.Scene.IsNull ? _conversationCamera : block.Camera;
        var rect = WindowInputs.PanelRect(camera, SeamFrame.GuiScale);
        if (!rect.Valid) return (-1, -1);
        Vector3 origin = (PanelHook(block.Control, "text0") - DbCamera.PosOf(camera)) / ConversationUnit;
        float top = origin.Y + doc.SubLineScroll / ConversationUnit;
        for (int i = doc.TopLine; i < doc.TopLine + doc.VisibleLines && i < _conversationLines.Count; i++)
        {
            float bottom = top - TextSlots.GetLinePixelHeight(block.Text, i);
            if (_conversationLines[i] == row)
            {
                float high = Math.Min(origin.Y, top), low = Math.Max(origin.Y - block.Height, bottom);
                float width = TextSlots.GetLinePixelWidth(block.Text, i);
                if (high > low && width > 0)
                {
                    int x = (int)(rect.X + (origin.X + width * .5f) * rect.Scale);
                    int y = ConversationY((int)(rect.Y + (low + high) * .5f * rect.Scale));
                    if (ConversationHit(x, y) == row) return (x, y);
                }
            }
            top = bottom;
        }
        return (-1, -1);
    }

    private static int ConversationTop(ConversationBlock block) =>
        (int)MathF.Round(DocumentMetrics(block.Document, block.Step, block.Height).Y);

    internal void ScrollConversation(int x, int y, int steps)
    {
        if (ConversationDraws == 0 || steps == 0 || _conversationPressed != null) return;
        if (ConversationBlockAt(x, y) is { } block)
            MoveConversation(block, checked(ConversationTop(block) - steps * block.Step));
    }

    internal bool ConversationPointer(int x, int y, int button, bool down)
    {
        if (ConversationDraws == 0) return false;
        if (_conversationPressed is { } held)
        {
            if (button == 1 && !down)
            {
                CancelConversationPointer();
                return true;
            }
            if (button != 0) return false;
            if (_conversationButton == 1 && held.Travel > 0)
            {
                int end = Math.Max(0, ConversationPixels(held.Document.TotalHeight) - held.Height);
                float delta = (y - _conversationStart) / SeamFrame.GuiScale;
                MoveConversation(held, _conversationTop + (int)MathF.Round(end * delta / held.Travel));
            }
            return true;
        }
        if (button != 1 || !down || ConversationBlockAt(x, y) is not { } block) return false;
        DbId hit = CastPanel(block.Scene, block.Camera, x, ConversationY(y), out int part, out Vector3 point);
        int control = block.Rail.Pick(hit, part);
        if (control < 0) return false;
        _conversationPressed = block;
        _conversationButton = control;
        _conversationStart = y;
        _conversationTop = ConversationTop(block);
        int change = control switch
        {
            0 => -point.Y / ConversationUnit < block.Rail.Bounds(block.Control, 2).Y ? -block.Height : block.Height,
            2 => -block.Step,
            3 => block.Step,
            _ => 0
        };
        MoveConversation(block, _conversationTop + change);
        return true;
    }

    internal void CancelConversationPointer()
    {
        if (_conversationPressed is not { } held) return;
        _conversationPressed = null;
        MoveConversation(held, ConversationTop(held));
    }

    internal void CloseConversation()
    {
        _conversationRequested = false;
        _conversationPressed = null;
        _conversationLines.Clear();
        ConversationDraws = _conversationWidth = _conversationHeight = 0;
        _conversationReply.Release();
        _conversationEntry.Release();
        if (SceneDb.Objects.Valid(_conversationName)) TextObjects.Destroy(_conversationName);
        if (SceneDb.Objects.Valid(_conversationPanel)) DestroyModelObject(_conversationPanel);
        if (SceneDb.Cameras.Valid(_conversationCamera)) DestroySceneCamera(_conversationCamera);
        if (SceneDb.Scenes.Valid(_conversationScene)) DestroyScene(_conversationScene);
        _conversationName = _conversationPanel = _conversationCamera = _conversationScene = default;
    }
}
