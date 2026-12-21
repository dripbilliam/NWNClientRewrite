using System.Runtime.InteropServices;
using CX.Services.Camera;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    // The key lookup and the camera belong to the same controlled-player
    // admission as Interact. Never carry a capture across a player change.
    private static void StartMouseLook(InteractArea input, int alt)
    {
        MouseLookService.StartStandalone(_log!, input.Keys, alt);
        input.MouseActive = true;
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
            if (allowed == null || !CurrentInteract(generation, view).Active!.MouseActive)
                throw new InvalidOperationException("No CX pointer owner for walk.");
            *allowed = MouseLookService.WalkAllowed() ? 1 : 0;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}
