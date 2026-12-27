using System.Runtime.InteropServices;
using CX.Services.Camera;
using CX.Alloy.Db;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    // The key lookup and the camera belong to the same controlled-player
    // admission as Interact. Never carry a capture across a player change.
    private static void StartMouseLook(InteractArea input)
    {
#if NWNANALOG_STANDALONE
        MouseLookService.StartStandalone(_log!, input.Keys);
#else
        MouseLookService.StartStandalone(_log!, input.Keys, checked((int)input.Keys.Alt), &ReadMouseAim, &FireMouseTarget,
            _feedbackMinors ?? throw new InvalidOperationException("Missing player request protocol for CX MouseLook."),
            &ReadMouseFeedback);
#endif
        input.MouseActive = true;
#if NWNANALOG_STANDALONE
        MouseLookService.BindWindowTarget(input.Generation, input.View, input.Player, &FireMouseTarget);
        input.MouseTargetBound = true;
        MouseLookService.BindWindowAim(input.Generation, input.View, input.Player, &ReadMouseAim);
        MouseLookService.BindWindowFeedback(input.Generation, input.View, input.Player, &ReadMouseFeedback);
#endif
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(System.Runtime.CompilerServices.CallConvCdecl)])]
    private static byte ReadMouseFeedback(MouseLookService.WindowFeedback* result)
    {
        var input = _interact?.Active;
        try
        {
            RequireOwner();
            if (input == null || !input.MouseActive || result == null || _area == null) return 0;
            CurrentInteract(input.Generation, input.View);
            MouseLookService.WindowFeedback facts = default;
            _area.MouseQueue(input.Player, out facts.HasPanel, out facts.HasCurrent, out facts.QueuedCount);
            int present = input.MouseActor(input.View, &facts.AiState, &facts.AiTarget);
            if ((uint)present > 1 || input != _interact?.Active)
                throw new InvalidDataException("Invalid CX mouse feedback actor.");
            facts.HasCreature = (byte)present;
            *result = facts;
            ++input.FeedbackReads;
            return 1;
        }
        catch (Exception error)
        {
            if (input != null) input.FeedbackError ??= error;
            return 0;
        }
    }

    [UnmanagedCallersOnly]
    public static int CxMouseRequest(int generation, long view, byte* bytes, int count)
    {
        try
        {
            var input = CurrentInteract(generation, view).Active!;
            if (!input.MouseActive || bytes == null || count < 3 || bytes[0] != 112 ||
#if NWNANALOG_STANDALONE
                !MouseLookService.RequestStandalone(generation, view, input.Player, bytes, count))
#else
                !MouseLookService.RequestStandalone(bytes, count))
#endif
                throw new InvalidOperationException("CX refused the player input.");
            ++input.RequestCount;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    // Return only the click requested by CX. The client must finish the
    // native call before using the CX scene again for a cursor pick.
    [UnmanagedCallersOnly(CallConvs = [typeof(System.Runtime.CompilerServices.CallConvCdecl)])]
    private static byte FireMouseTarget(int serial, uint forced)
    {
        var input = _interact?.Active;
        try
        {
            if (input is not { MouseActive: true, ActivatingTarget: true } ||
                serial != input.TargetSerial || input.TargetFire != -1) return 0;
            CurrentInteract(input.Generation, input.View);
            input.TargetFire = forced;
            ++input.TargetFires;
            return 1;
        }
        catch (Exception error)
        {
            if (input != null) input.AimError ??= error;
            return 0;
        }
    }

    [UnmanagedCallersOnly]
    public static int CxMouseActivate(int generation, long view, int serial, uint hovered,
#if NWNANALOG_STANDALONE
        int hoveredKind, int spell,
#endif
        int* types, int count, long* result)
    {
        try
        {
            var input = CurrentInteract(generation, view).Active!;
            if (!input.MouseActive || result == null || serial <= input.TargetSerial || input.ActivatingTarget ||
                count < 0 || (types == null && count != 0))
                throw new InvalidOperationException("Invalid or stale CX mouse target admission.");
#if NWNANALOG_STANDALONE
            var action = MouseLookService.WindowAction.Borrow(serial, input.Player, hovered, hoveredKind,
                spell, types, count, _spells?.Generation == generation ? _spells.Input : null);
#endif
            input.ActivatingTarget = true;
            int previous = input.TargetSerial;
            input.TargetSerial = serial;
            try
            {
#if NWNANALOG_STANDALONE
                if (!MouseLookService.ActivateStandalone(generation, view, ref action))
#else
                if (!MouseLookService.ActivateStandalone(serial, hovered, types, count))
#endif
                    throw new InvalidOperationException("CX refused mouse target admission.", input.AimError);
                ++input.TargetAdmissions;
#if NWNANALOG_STANDALONE
                input.TargetKinds = action.PairCount;
#else
                input.TargetKinds = count;
#endif
                input.TargetHover = hovered;
                *result = input.TargetFire;
            }
            catch
            {
                input.TargetSerial = previous;
                throw;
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

    // The buffer is borrowed synchronously by CX's PostPresent callback.
    // The pinned array stays rooted at the controlled player until it retires.
    [UnmanagedCallersOnly]
    private static MouseLookService.WindowObject* BorrowMouseObjects(int count)
    {
        try
        {
            if (count <= 0 || _interact?.Active is not { ReadingAim: true } input) return null;
            if (input.AimObjects.Length < count)
                input.AimObjects = GC.AllocateArray<MouseLookService.WindowObject>(count, pinned: true);
            fixed (MouseLookService.WindowObject* data = input.AimObjects) return data;
        }
        catch (Exception error)
        {
            if (_interact?.Active is { } input) input.AimError = error;
            return null;
        }
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(System.Runtime.CompilerServices.CallConvCdecl)])]
    private static byte ReadMouseAim(MouseLookService.WindowAim* result)
    {
        var input = _interact?.Active;
        try
        {
            RequireOwner();
            if (input == null || !input.MouseActive || result == null || _area == null) return 0;
            CurrentInteract(input.Generation, input.View);
            if (input.ReadingAim) throw new InvalidOperationException("Recursive CX mouse query.");
            input.ReadingAim = true;
            int count;
            try { count = input.AimArea(input.View, (nint)(delegate* unmanaged<int, MouseLookService.WindowObject*>)&BorrowMouseObjects); }
            finally { input.ReadingAim = false; }
            if ((uint)count > (uint)input.AimObjects.Length || input != _interact?.Active)
                throw new InvalidDataException("Invalid CX aim object list.");
            fixed (MouseLookService.WindowObject* objects = input.AimObjects)
                *result = MouseAimInput.Read(_area.Camera, _area.Scene, input.Player, objects, count);
            ++input.AimReads;
            input.AimCount = count;
            return 1;
        }
        catch (Exception error)
        {
            if (input != null) input.AimError ??= error;
            return 0;
        }
    }

    [UnmanagedCallersOnly]
    public static int CxMouseHide(int generation, long view, uint hit, int* hidden)
    {
        try
        {
            var input = CurrentInteract(generation, view).Active!;
            if (!input.MouseActive || hidden == null)
                throw new InvalidOperationException("No CX mouse owner for pick.");
#if NWNANALOG_STANDALONE
            *hidden = MouseLookService.HideStandalone(generation, view, input.Player, hit) ? 1 : 0;
#else
            *hidden = MouseLookService.HideStandalone(hit, input.Player) ? 1 : 0;
#endif
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxMouseWindow(int generation, long view, int* fields, int count, int* result, float* turns)
    {
        try
        {
            RequireOwner();
            if (fields == null || count != 14 || result == null || turns == null ||
                (uint)fields[0] > 6 || (uint)fields[2] > 1 || (uint)fields[3] > 1 ||
                fields[8] <= 0 || fields[9] <= 0 || (uint)fields[10] > 1 ||
                (uint)fields[11] > 1 || (uint)fields[12] > 1)
                throw new ArgumentException("Invalid CX pointer event.");
            // A final focus loss is also valid after the actor has retired,
            // but only the owner of this exact admission can release it.
            if (_interact?.Active is not { MouseActive: true } owner ||
                owner.Generation != generation || owner.View != view)
                throw new InvalidOperationException("Stale CX pointer owner.");
            if (fields[0] != 6) CurrentInteract(generation, view);
            var input = new MouseLookService.WindowInput
            {
                Kind = fields[0], Code = fields[1], Repeat = fields[2], Modifier = fields[3],
                X = fields[4], Y = fields[5], Dx = fields[6], Dy = fields[7],
                Width = fields[8], Height = fields[9], Focused = fields[10], Blocked = fields[11],
                GuiHit = fields[12], CursorId = fields[13]
            };
            result[0] = MouseLookService.Window(ref input);
            result[1] = input.X;
            result[2] = input.Y;
            result[3] = input.Captured;
            result[4] = input.Warp;
            result[5] = input.WarpX;
            result[6] = input.WarpY;
            result[7] = input.Replay;
            result[8] = input.ReplayX;
            result[9] = input.ReplayY;
            result[10] = MouseLookService.ActionHeld ? 1 : 0;
            turns[0] = input.Turn;
            turns[1] = input.Tilt;
            if (input.Kind != 0) ++owner.MouseEvents;
            owner.MouseFlags = result[0];
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxMouseWalk(int generation, long view, int* allowed)
    {
        try
        {
            var input = CurrentInteract(generation, view).Active!;
            if (allowed == null || !input.MouseActive)
                throw new InvalidOperationException("No CX pointer owner for walk.");
#if NWNANALOG_STANDALONE
            *allowed = MouseLookService.WalkAllowed(generation, view, input.Player) ? 1 : 0;
#else
            *allowed = MouseLookService.WalkAllowed() ? 1 : 0;
#endif
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}
