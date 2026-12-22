using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int DesktopNotices(int generation, long owner, int width, int height,
                                     byte* target, byte* preparing, byte* font)
    {
        try
        {
            RequireOwner();
            if (_ui == 0 || _area is not { } area || area.Generation != generation)
                throw new InvalidOperationException("Stale desktop notice session.");
            if (owner == -1) area.ReleaseDesktopNotices();
            else area.UpdateDesktopNotices(owner, width, height, Text(target), Text(preparing), Text(font));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    // Desktop text spans the window, independently of the party strip and its art.
    private DbId _noticeScene, _noticeCamera, _targetNotice, _preparingNotice;
    private long _noticeOwner = -1;
    private int _noticePresents;
    private bool _noticeRequested;

    internal void UpdateDesktopNotices(long owner, int width, int height, string target, string preparing, string font)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        if (owner is < 0 or > uint.MaxValue || _noticeRequested)
            throw new InvalidOperationException("Invalid desktop notice owner or frame.");
        if (owner != _noticeOwner && !_noticeScene.IsNull) ReleaseDesktopNotices();
        if (target.Length == 0 && preparing.Length == 0)
        {
            ReleaseDesktopNotices();
            return;
        }
        try
        {
            if (width <= 0 || height <= 0 || string.IsNullOrWhiteSpace(font) || !GuiPass.Capturing)
                throw new InvalidDataException("Invalid desktop notice viewport, font or GUI lifetime.");
            if (_noticeScene.IsNull)
            {
                (_noticeScene, _noticeCamera) = MapScene("desktop_notices");
                _noticeOwner = owner;
            }
            if (!SceneDb.Scenes.Valid(_noticeScene) || !SceneDb.Cameras.Valid(_noticeCamera) ||
                SceneDb.CamScene[_noticeCamera.Index] != _noticeScene)
                throw new InvalidOperationException("Desktop notice camera retired.");
            int c = _noticeCamera.Index;
            bool resized = _noticePresents == 0 || SceneDb.CamViewW[c] != width || SceneDb.CamViewH[c] != height;
            if (resized)
            {
                DbCamera.SetViewPort(_noticeCamera, 0, 0, width, height);
                DbCamera.SetPosition(_noticeCamera, new Vector3(0, -height * TextObjects.UnitPerPixel, 10));
                DbAnim.ComposeFor(SceneDb.CamObj[c]);
            }
            Publish(ref _targetNotice, target, 20, 65, Vector3.One);
            Publish(ref _preparingNotice, preparing, 12, 40, new Vector3(1, .85f, .5f));

            void Publish(ref DbId text, string value, int x, int y, Vector3 colour)
            {
                if (value.Length == 0)
                {
                    if (!text.IsNull) TextObjects.Destroy(text);
                    text = default;
                    return;
                }
                bool fresh = text.IsNull;
                if (fresh)
                {
                    text = TextObjects.Create(_noticeScene, -1);
                    if (text.IsNull) throw new InvalidOperationException("CX could not admit desktop text.");
                    TextSlots.SetPosition(text, new Vector3(x, -y, 0) * TextObjects.UnitPerPixel);
                    TextSlots.SetColorDefault(text, colour.X, colour.Y, colour.Z, 1);
                }
                var doc = NoticeDocument(text);
                bool fontChanged = doc.Font?.Name != font;
                if (fontChanged && TextSlots.SetFont(text, font) < 0)
                    throw new InvalidDataException("CX could not load the desktop notice font.");
                if (fresh || resized)
                {
                    TextSlots.SetMaxWidth(text, Math.Max(1, width - x) * TextObjects.UnitPerPixel);
                    TextSlots.SetMaxHeight(text, Math.Max(1, height - y) * TextObjects.UnitPerPixel);
                }
                byte[] bytes = WindowInputs.EncodeChat(value);
                if (!resized && !fontChanged && EditSelect.Joined(doc).SequenceEqual(bytes)) return;
                TextSlots.SetText(text, bytes);
                if (!EditSelect.Joined(doc).SequenceEqual(bytes))
                    throw new InvalidDataException("CX did not retain the desktop notice.");
                TextSlots.RefreshDisplay(text);
                DbAnim.ComposeFor(text);
            }
        }
        catch { ReleaseDesktopNotices(); throw; }
    }

    private TextDoc NoticeDocument(DbId text)
    {
        if (TextObjects.Of(text) is not { } doc || SceneDb.ObjScene[text.Index] != _noticeScene)
            throw new InvalidOperationException("Desktop notice lost its text object.");
        return doc;
    }

    internal void RequestDesktopNotices()
    {
        if (_noticeScene.IsNull) return;
        // PreparePresentation establishes the current controlled actor after HUD publication.
        if (_noticeRequested || _noticeOwner != ControlledId || !GuiPass.Capturing)
            throw new InvalidOperationException("Stale desktop notice presentation.");
        if (!_targetNotice.IsNull) NoticeDocument(_targetNotice);
        if (!_preparingNotice.IsNull) NoticeDocument(_preparingNotice);
        RequestGuiView(_noticeScene, _noticeCamera);
        _noticeRequested = true;
    }

    internal void DesktopNoticesPresented()
    {
        if (_noticeScene.IsNull) return;
        if (!_noticeRequested || _noticeOwner != ControlledId)
            throw new InvalidOperationException("Missing desktop notice submission.");
        _noticeRequested = false;
        ++_noticePresents;
    }

    internal object? DesktopNoticeStats => _noticeScene.IsNull ? null : new
    {
        owner = _noticeOwner, scene = _noticeScene.Value, camera = _noticeCamera.Value, presents = _noticePresents,
        target = NoticeStats(_targetNotice), preparing = NoticeStats(_preparingNotice)
    };

    private object? NoticeStats(DbId text)
    {
        if (text.IsNull) return null;
        var doc = NoticeDocument(text);
        var bytes = EditSelect.Joined(doc);
        return new
        {
            text = text.Value, bytes = bytes.Length, vertices = doc.QuadVerts, atlas = doc.Font?.Atlas ?? 0,
            value = Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_FUNCTIONAL_CHECK") == "1"
                ? WindowInputs.Decode(bytes) : null
        };
    }

    internal void ReleaseDesktopNotices()
    {
        if (_noticeScene.IsNull) return;
        if (!_targetNotice.IsNull) TextObjects.Destroy(_targetNotice);
        if (!_preparingNotice.IsNull) TextObjects.Destroy(_preparingNotice);
        if (SceneDb.Cameras.Valid(_noticeCamera)) DestroySceneCamera(_noticeCamera);
        if (SceneDb.Scenes.Valid(_noticeScene)) DestroyScene(_noticeScene);
        _noticeScene = _noticeCamera = _targetNotice = _preparingNotice = default;
        _noticePresents = 0;
        _noticeOwner = -1;
        _noticeRequested = false;
    }
}
