using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Camera;
using CX.Services.Nameplate;
using CX.Ui;
#if NWNANALOG_STANDALONE
using unsafe TargetLabel = delegate* unmanaged[Cdecl]<ulong*, int, byte*, nuint, void>;
#endif

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    private sealed partial class InteractArea
    {
        internal delegate* unmanaged<long, uint, nint, float*, int> TabArea;
        internal TabTargetService.WindowObject[] TabObjects = [];
        internal bool ReadingTab, TabStarted;
        internal PlateIdentity? FrameMetadata;
#if NWNANALOG_STANDALONE
        internal delegate* unmanaged<long, uint, long, long, int> TabAttack;
        internal delegate* unmanaged<long, TargetQueueButton*, int, ulong*, TargetLabel, int> TabQueue;
        internal delegate* unmanaged<long, int, int, uint, long, int> TabCancel;
        internal bool SendingTabAttack, InTabQueue;
        internal uint[] TabParty = [];
        internal int TabPartyCount;
#endif
        internal int TabReads, TabRows, TabPresses, TabDefaultActions, TabColours;
        internal TargetMouseInput? TabMouseOver;
        internal uint Hilite;
        internal long NativeLifetime, KnownLifetime;
        internal Vector3 Colour;
        internal Exception? TabError;

        internal void CheckTab()
        {
            if (!TabStarted) throw new InvalidOperationException("No admitted CX target owner.");
            if (TabError != null) throw new InvalidOperationException("CX target input failed.", TabError);
        }

        // A numeric ID alone is not a lease. Borrow only the same disclosure
        // that CX retained on its lock channel for this presentation.
        internal PlateObject? TargetFrameSource(uint id)
        {
            if (_interact?.Active != this || !TabStarted || _area?.Generation != Generation ||
                Hilite != id) return null;
            return TargetDisclosure.Borrow(_plates, id, NativeLifetime, KnownLifetime, FrameMetadata);
        }

        // Observe CX's recorded portrait command without resolving or
        // acquiring another texture. A selected resource alone is not proof.
        private static bool FramePortraitDrawn(Window? window, TabTargetCore.FrameRects rect)
        {
            if (window == null || !rect.HasPortrait || TabTargetFrame.StandaloneVertices == 0) return false;
            var list = UiHostService.Windows(window.DrawBand);
            for (int i = 0; i < list.CmdN; ++i)
            {
                var cmd = list.Cmds[i];
                if (cmd.Kind != UiDrawKind.Portrait || cmd.Tex == 0) continue;
                for (int j = cmd.First; j < cmd.First + cmd.Count; ++j)
                {
                    int v = j * VertexBatch.Floats;
                    if (list.Verts[v] + cmd.OffX == rect.PortraitX && list.Verts[v + 1] + cmd.OffY == rect.PortraitY)
                        return true;
                }
            }
            return false;
        }

        internal object TargetStats()
        {
            var s = RustHost.TabTargetStats();
            var w = TabTargetFrame.StandaloneWindow;
            var r = TabTargetFrame.StandaloneRects;
            var target = TabTargetFrame.StandaloneIdentity;
            return new
            {
                frame = new
                {
                    registered = w != null && UiHost.Windows.Contains(w),
                    id = target.Id, native = target.NativeLifetime, known = target.KnownLifetime,
                    named = TabTargetFrame.StandaloneNamed, portrait = TabTargetFrame.StandalonePortrait,
                    portraitDrawn = FramePortraitDrawn(w, r),
                    vertices = TabTargetFrame.StandaloneVertices, moving = TabTargetFrame.Dragging,
                    x = r.X, y = r.Y, width = r.W, height = r.H,
                    closeX = r.CloseX, closeY = r.CloseY, closeSize = r.CloseSize
                },
                cycles = s.Cycles, clicks = s.Clicks, clears = s.Clears, drops = s.Drops,
                idleDrops = s.OutOfCombatDrops, pending = s.Pending != 0, cast = s.CastMode, aim = s.Aim,
                lockFires = s.LockFires, cursorFires = s.CursorFires, releaseFires = s.ReleaseFires,
                reads = TabReads, rows = TabRows, presses = TabPresses, defaults = TabDefaultActions,
                colours = TabColours, hilite = Hilite, native = NativeLifetime, known = KnownLifetime
            };
        }
    }

    [UnmanagedCallersOnly]
    private static TabTargetService.WindowObject* BorrowTargetObjects(int count
#if NWNANALOG_STANDALONE
        , int partyCount, uint** party
#endif
    )
    {
        try
        {
            if (count <= 0 || _interact?.Active is not { ReadingTab: true } input) return null;
#if NWNANALOG_STANDALONE
            if (partyCount < 0 || party == null) return null;
            if (input.TabParty.Length < partyCount)
                input.TabParty = GC.AllocateArray<uint>(partyCount, pinned: true);
            fixed (uint* ids = input.TabParty) *party = partyCount != 0 ? ids : null;
            input.TabPartyCount = partyCount;
#endif
            if (input.TabObjects.Length < count)
                input.TabObjects = GC.AllocateArray<TabTargetService.WindowObject>(count, pinned: true);
            fixed (TabTargetService.WindowObject* data = input.TabObjects) return data;
        }
        catch (Exception error)
        {
            if (_interact?.Active is { } input) input.TabError ??= error;
            return null;
        }
    }

    // CX requests the whole disclosed area for a cycle, or a specific ID
    // and the player. No candidate, visibility or combat decisions here.
    [UnmanagedCallersOnly(CallConvs = [typeof(System.Runtime.CompilerServices.CallConvCdecl)])]
    private static byte ReadTargetArea(uint id, TabTargetService.WindowArea* result)
    {
        var input = _interact?.Active;
        try
        {
            RequireOwner();
            if (input == null || !input.TabStarted || result == null || _area == null) return 0;
            CurrentInteract(input.Generation, input.View);
            if (input.ReadingTab) throw new InvalidOperationException("Recursive CX target query.");
            *result = default;
            input.ReadingTab = true;
            int count;
            try
            {
#if NWNANALOG_STANDALONE
                input.TabPartyCount = 0;
                delegate* unmanaged<int, int, uint**, TabTargetService.WindowObject*> borrow = &BorrowTargetObjects;
#else
                delegate* unmanaged<int, TabTargetService.WindowObject*> borrow = &BorrowTargetObjects;
#endif
                count = input.TabArea(input.View, id, (nint)borrow, result->Colours);
            }
            finally { input.ReadingTab = false; }
            if ((uint)count > (uint)input.TabObjects.Length || input != _interact?.Active)
                throw new InvalidDataException("Invalid live target input.");
            TargetAreaInput.SetView(ref *result, _area.Camera, _area.Scene, input.Player);
#if NWNANALOG_STANDALONE
            result->PartyCount = input.TabPartyCount;
            fixed (uint* party = input.TabParty)
                result->PartyIds = result->PartyCount == 0 ? null : party;
#endif
            result->Count = count;
            fixed (TabTargetService.WindowObject* objects = input.TabObjects)
                result->Objects = count != 0 ? objects : null;
            ++input.TabReads;
            if (id == 0) input.TabRows = count;
            return 1;
        }
        catch (Exception error)
        {
            if (input != null) input.TabError ??= error;
            return 0;
        }
    }

#if NWNANALOG_STANDALONE
    [UnmanagedCallersOnly(CallConvs = [typeof(System.Runtime.CompilerServices.CallConvCdecl)])]
    private static int ReadTargetQueue(TargetQueueButton* rows, int capacity, ulong* context, TargetLabel label)
    {
        var input = _interact?.Active;
        try
        {
            RequireOwner();
            if (input == null || !input.TabStarted || _area == null) return 0;
            CurrentInteract(input.Generation, input.View);
            if (input.InTabQueue || rows == null || capacity <= 0 || context == null || label == null)
                throw new InvalidOperationException("Invalid or recursive CX queue read.");
            _area.MouseQueue(input.Player, out var panel, out var current, out int queued);
            if (panel == 0 || current == 0) return 0;
            input.InTabQueue = true;
            int count;
            try { count = input.TabQueue(input.View, rows, capacity, context, label); }
            finally { input.InTabQueue = false; }
            if ((uint)count > (uint)capacity || _interact?.Active != input)
                throw new InvalidOperationException("CX action queue reader failed.");
            if (count != Math.Min(capacity, 1 + queued)) return 0;
            return _area.TargetButtonsCurrent(input.Player, new ReadOnlySpan<TargetQueueButton>(rows, count)) ? count : 0;
        }
        catch (Exception error)
        {
            if (input != null) input.TabError ??= error;
            return -1;
        }
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(System.Runtime.CompilerServices.CallConvCdecl)])]
    private static int CancelTargetAction(int action, int group, uint target, long serial)
    {
        var input = _interact?.Active;
        try
        {
            RequireOwner();
            if (input == null || !input.TabStarted) return 0;
            CurrentInteract(input.Generation, input.View);
            if (input.InTabQueue || serial < 0)
                throw new InvalidOperationException("Invalid or recursive CX queue cancellation.");
            input.InTabQueue = true;
            try
            {
                bool sent = input.Sent(input.TabCancel(input.View, action, group, target, serial));
                if (input != _interact?.Active) throw new InvalidOperationException("CX queue owner changed.");
                return sent ? 1 : 0;
            }
            finally { input.InTabQueue = false; }
        }
        catch (Exception error)
        {
            if (input != null) input.TabError ??= error;
            return -1;
        }
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(System.Runtime.CompilerServices.CallConvCdecl)])]
    private static int TargetAttack(uint id, long native, long known)
    {
        var input = _interact?.Active;
        try
        {
            RequireOwner();
            if (input == null || !input.TabStarted) return 0;
            CurrentInteract(input.Generation, input.View);
            if (input.SendingTabAttack || id == 0 || native <= 0 || known <= 0)
                throw new InvalidOperationException("Invalid or recursive CX attack.");
            input.SendingTabAttack = true;
            try
            {
                bool sent = input.Sent(input.TabAttack(input.View, id, native, known));
                if (input != _interact?.Active) throw new InvalidOperationException("CX attack owner changed.");
                return sent ? 1 : 0;
            }
            finally { input.SendingTabAttack = false; }
        }
        catch (Exception error)
        {
            if (input != null) input.TabError ??= error;
            return -1;
        }
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(System.Runtime.CompilerServices.CallConvCdecl)])]
    private static int ReadTargetActor(byte* state, uint* target)
    {
        var input = _interact?.Active;
        try
        {
            RequireOwner();
            if (input == null || !input.TabStarted || state == null || target == null) return -1;
            CurrentInteract(input.Generation, input.View);
            int present = input.MouseActor(input.View, state, target);
            if ((uint)present > 1 || input != _interact?.Active)
                throw new InvalidDataException("Invalid CX target actor.");
            return present;
        }
        catch (Exception error)
        {
            if (input != null) input.TabError ??= error;
            return -1;
        }
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(System.Runtime.CompilerServices.CallConvCdecl)])]
    private static byte TargetMouse(uint id, long native, long known, byte over)
    {
        var input = _interact?.Active;
        try
        {
            RequireOwner();
            if (input == null || !input.TabStarted) return 0;
            TargetMouseInput.Write(ref input.TabMouseOver, id, native, known, over);
            return 1;
        }
        catch (Exception error)
        {
            if (input != null) input.TabError ??= error;
            return 0;
        }
    }
#endif

    // The CX frame callback supplies the lock-channel write for the next
    // presentation. Retire only that same disclosure when CX releases it.
    [UnmanagedCallersOnly(CallConvs = [typeof(System.Runtime.CompilerServices.CallConvCdecl)])]
    private static byte TargetHilite(uint id, long native, long known, float* rgb)
    {
        var input = _interact?.Active;
        try
        {
            RequireOwner();
            if (input == null || !input.TabStarted || id == 0) return 0;
            if (rgb == null)
            {
                if (input.Hilite == id && input.NativeLifetime == native && input.KnownLifetime == known)
                {
                    input.FrameMetadata = null;
                    input.Hilite = 0;
                    input.NativeLifetime = input.KnownLifetime = 0;
                    input.Colour = default;
                }
            }
            else
            {
                if (!float.IsFinite(rgb[0] + rgb[1] + rgb[2]) || native <= 0 || known <= 0)
                    throw new InvalidDataException("Invalid CX target highlight.");
                if (input.Hilite != id || input.NativeLifetime != native || input.KnownLifetime != known)
                    input.FrameMetadata = null;
                input.Hilite = id;
                input.NativeLifetime = native;
                input.KnownLifetime = known;
                input.Colour = new(rgb[0], rgb[1], rgb[2]);
                ++input.TabColours;
            }
            return 1;
        }
        catch (Exception error)
        {
            if (input != null) input.TabError ??= error;
            return 0;
        }
    }

    [UnmanagedCallersOnly]
    public static int CxTabKey(int generation, long view, int* fields, int count,
#if NWNANALOG_STANDALONE
        int keyboardMode, uint hovered, int hoveredKind, int spell, int* pairs, int pairWords,
#endif
        int* used, long* fire)
    {
        try
        {
            var input = CurrentInteract(generation, view).Active!;
            input.CheckTab();
            if (fields == null || count != 9 || used == null || fire == null || input.ActivatingTarget ||
                fields[0] < 0 || fields[7] <= 0 || fields[8] < 0)
                throw new InvalidDataException("Invalid CX target key.");
            for (int i = 1; i <= 6; ++i)
                if ((uint)fields[i] > 1) throw new InvalidDataException("Invalid target key flags.");
            var key = *(TabTargetService.WindowKey*)fields;
            if (UiHost.AnyKeyboardOwner || UiHost.AnySuppressChords) key.Blocked = 1;
            input.ActivatingTarget = key.Serial > 0 && key.Serial == input.TargetSerial;
            try
            {
#if NWNANALOG_STANDALONE
                if ((uint)keyboardMode > 1)
                    throw new InvalidDataException("Invalid window keyboard mode.");
                MouseLookService.WindowAction action = default;
                bool reading = input.ActivatingTarget && key.Code != 0 && key.Down == 0;
                if (reading)
                    action = MouseLookService.WindowAction.Borrow(key.Serial, input.Player, hovered, hoveredKind,
                        spell, pairs, pairWords, _spells?.Generation == generation ? _spells.Input : null);
                *used = TabTargetService.KeyStandalone(generation, view, input.Player, key, keyboardMode,
                    _nui?.Editing == true, CX.Services.Dialog.DialogService.StandaloneVisible ||
                    CX.Services.Dialog.DialogService.StandaloneStock, reading ? &action : null) ? 1 : 0;
#else
                *used = TabTargetService.KeyStandalone(key) ? 1 : 0;
#endif
                input.CheckTab();
                if (input.AimError != null) throw new InvalidOperationException("Target release failed.", input.AimError);
                *fire = input.TargetFire;
                if (key.Down != 0 && key.Repeat == 0) ++input.TabPresses;
            }
            finally
            {
                input.TargetFire = -1;
                input.ActivatingTarget = false;
            }
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxTabClick(int generation, long view, uint id,
#if NWNANALOG_STANDALONE
        long native, long known, int portrait, int ctrl,
#endif
        int* used)
    {
        try
        {
            var input = CurrentInteract(generation, view).Active!;
            input.CheckTab();
            if (used == null || id == 0 || id == CX.Services.Chat.Core.TypingSignal.ObjectInvalid)
                throw new InvalidDataException("Invalid CX default action.");
#if NWNANALOG_STANDALONE
            *used = TabTargetService.ClickStandalone(generation, view, input.Player,
                id, native, known, portrait, ctrl) ? 1 : 0;
#else
            *used = TabTargetService.ClickStandalone(id) ? 1 : 0;
#endif
            input.CheckTab();
#if NWNANALOG_STANDALONE
            if (portrait == 0)
#endif
                ++input.TabDefaultActions;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxTabState(int generation, long view, long* output, int count, float* rgb)
    {
        try
        {
            var input = CurrentInteract(generation, view).Active!;
            input.CheckTab();
#if NWNANALOG_STANDALONE
            const int fields = 9;
#else
            const int fields = 6;
#endif
            if (output == null || count != fields || rgb == null)
                throw new InvalidDataException("Invalid CX target output.");
            output[0] = TabTargetService.Lock;
            output[1] = TabTargetService.Active ? 1 : 0;
            output[2] = TabTargetService.LockedOn ? 1 : 0;
            output[3] = input.Hilite;
            output[4] = input.NativeLifetime;
            output[5] = input.KnownLifetime;
#if NWNANALOG_STANDALONE
            output[6] = input.TabMouseOver?.Id ?? 0;
            output[7] = input.TabMouseOver?.Native ?? 0;
            output[8] = input.TabMouseOver?.Known ?? 0;
#endif
            rgb[0] = input.Colour.X;
            rgb[1] = input.Colour.Y;
            rgb[2] = input.Colour.Z;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}
