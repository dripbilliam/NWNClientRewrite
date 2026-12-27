#if NWNANALOG_STANDALONE
using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Camera;

namespace NWNAnalog.AlloyHost;

internal static unsafe class PhotoInput
{
    [StructLayout(LayoutKind.Sequential)]
    internal struct Event
    {
        internal int Kind, Code, Symbol, Repeat, Modifiers, KeyboardOwner;
        internal int X, Y, Dx, Dy, Width, Height, GuiHit, Wheel;
        internal int Escape, Shift, Z, YKey;
        internal fixed int Drive[7];
        internal int Captured, Warp, WarpX, WarpY;
    }

    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    internal static extern int cxrs_photo_window_event(uint camera, uint player, ref Event input, int* table, int count);

    internal static bool Deliver(DbId camera, uint player, KeyNames.WindowKeys keys,
        ReadOnlySpan<int> fields, Vector3 position, float maximum, out Event ev)
    {
        PhotoKeys.Require(keys);
        if (sizeof(Event) != 116 || fields.IsEmpty || (uint)fields[0] > 9)
            throw new InvalidDataException("Missing Photo Mode event.");
        int kind = fields[0];
        if (kind is 6 or 9)
        {
            if (fields.Length != 1) throw new InvalidDataException("Unexpected Photo Mode poll data.");
            ev = new() { Kind = kind == 9 ? 0 : kind };
        }
        else
        {
            if (kind == 8 || fields.Length != (kind switch { 1 => 137, 2 => 25, _ => 21 }) ||
                !float.IsFinite(position.LengthSquared()) || !float.IsFinite(maximum) ||
                fields[7] <= 0 || fields[8] <= 0 ||
                (uint)(fields[2] | fields[9] | fields[10] | fields[12] | fields[13]) > 1)
                throw new InvalidDataException("Invalid Photo Mode input.");
            ev = new()
            {
                Kind = kind, Code = fields[1], Repeat = fields[2], X = fields[3], Y = fields[4],
                Dx = fields[5], Dy = fields[6], Width = fields[7], Height = fields[8],
                GuiHit = fields[10], Wheel = fields[11]
            };
            if (kind is 1 or 2)
            {
                if ((uint)(fields[22] | fields[23] | fields[24]) > 1) throw new InvalidDataException("Invalid Photo Mode modifiers.");
                ev.Symbol = fields[21];
                ev.KeyboardOwner = fields[24];
                ev.Modifiers = WindowFieldKeys.Modifiers(fields[22] != 0, fields[23] != 0, false);
                ev.Escape = keys.Code("Escape");
                ev.Shift = checked((int)keys.Shift);
                ev.Z = keys.Code("Z");
                ev.YKey = keys.Code("Y");
                if (kind == 1)
                    for (int i = 0; i < 7; ++i) ev.Drive[i] = fields[25 + i];
            }
            ref var world = ref CameraWindow.StandaloneInputs(camera);
            PhotoWindow.Sync(camera, new PhotoWindow.Inputs
            {
                Camera = camera.Value, Controlled = player, CreatureType = world.CreatureType,
                Position = position, Combat = fields[12], ServerMax = maximum, HudVisible = fields[13],
                Forward = fields[14], Back = fields[15], TurnLeft = fields[16], TurnRight = fields[17],
                StrafeLeft = fields[18], StrafeRight = fields[19], Walk = fields[20]
            });
            if (fields[9] == 0) ev.Kind = 6;
        }
        ReadOnlySpan<int> table = kind == 1 ? fields[32..] : [];
        fixed (int* data = table)
        {
            int handled = cxrs_photo_window_event(camera.Value, player, ref ev, data, table.Length);
            if ((uint)handled > 1) throw new InvalidOperationException("CX refused the Photo Mode window event.");
            return handled != 0;
        }
    }
}
#endif