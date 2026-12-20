using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy.Db;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int SheetEntries(int generation, int view, int page)
    {
        try { SheetArea(generation, view).AddSheetEntries(page); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int SheetDescription(int generation, int view, int page, int entryId, int definitionId,
        byte* payload, int length)
    {
        try
        {
            if (length < 0 || length > 0 && payload == null) throw new ArgumentException("Invalid description bytes.");
            SheetArea(generation, view).SetSheetDescription(page, entryId, definitionId, new ReadOnlySpan<byte>(payload, length));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    private DbId _sheetEntries;
    private int _sheetEntryKind = -1, _sheetEntryId = -1, _sheetDefinition = -1;
    private int _descriptionHeight, _descriptionInset;

    private object? SheetEntriesStats() => _sheetEntries.IsNull ? null : new
    {
        page = _sheetEntries.Value, parent = SceneDb.ObjAttachTo[_sheetEntries.Index].Value,
        model = SceneDb.ObjModel[_sheetEntries.Index]?.Name, kind = _sheetEntryKind,
        entry = _sheetEntryId, definition = _sheetDefinition, description = SheetDetailStats()
    };

    internal void AddSheetEntries(int page)
    {
        if (_sheetPlaced || page is not (1 or 2) || !_sheetEntries.IsNull || !_sheetCharacter.IsNull || !_detailList.IsNull)
            throw new InvalidOperationException("Invalid or duplicate character entries page.");
        try
        {
            _sheetEntries = PartyControl("pnl_chrsht_skils", _sheetScene, _sheetPanel, "pages");
            _sheetEntryKind = page;
            AddSheetDocument(_sheetEntries, "description", "ctl_chrsht_desc", "fnt_galahad14", ReadOnlySpan<byte>.Empty);
            // Unlike the growing statistics list, the description stops at the
            // authored bottom corner just above the separate list of entries.
            float bottom = PanelHook(_detailList, "text1").Y;
            _descriptionHeight = (int)MathF.Round(DetailDocument.MaxHeight / TextObjects.UnitPerPixel);
            _descriptionInset = (int)MathF.Round((PanelHook(_detailList, "scrollmax").Y - bottom) / TextObjects.UnitPerPixel);
            if (_descriptionHeight <= 0 || _descriptionInset <= 0)
                throw new InvalidDataException("Invalid CX character description extent.");
        }
        catch { ReleaseSheetPage(); throw; }
    }

    private void RequireSheetEntries(int page)
    {
        if (page is not (1 or 2) || page != _sheetEntryKind || !_sheetCharacter.IsNull ||
            !SceneDb.Objects.Valid(_sheetEntries) || SceneDb.ObjScene[_sheetEntries.Index] != _sheetScene ||
            SceneDb.ObjAttachTo[_sheetEntries.Index] != _sheetPanel ||
            SceneDb.ObjAttachPart[_sheetEntries.Index] != SheetPart(_sheetPanel, "pages"))
            throw new InvalidOperationException("Stale or detached Skills or Feats page.");
    }

    internal void SetSheetDescription(int page, int entry, int definition, ReadOnlySpan<byte> payload)
    {
        RequireSheetEntries(page);
        if (entry < 0 || definition < 0 || payload.Contains((byte)0))
            throw new InvalidDataException("Invalid character sheet selection or description.");
        SetSheetDocument(payload);
        (_sheetEntryId, _sheetDefinition) = (entry, definition);
    }

    // The lower list belongs to the page, whereas the text and rail bounds
    // exposed for pointer input are relative to the entire panel.
    private Vector4 SheetEntryBounds()
    {
        RequireSheetEntries(_sheetEntryKind);
        Vector3 page = PanelHook(_sheetPanel, "pages") / TextObjects.UnitPerPixel;
        Vector3 list = PanelHook(_sheetEntries, "list") / TextObjects.UnitPerPixel;
        return new(list.X - page.X, page.Y - list.Y, _sheetWidth - list.X,
            Math.Max(0, _sheetHeight + list.Y - DetailFooterInset));
    }
}
