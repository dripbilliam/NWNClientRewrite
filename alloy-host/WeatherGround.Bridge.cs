#if NWNANALOG_STANDALONE
using System;
using System.Numerics;

namespace CX.Alloy;

internal static unsafe partial class Weather
{
    // A synchronous loan from the current scene. A world may be retired as
    // soon as the notification returns. The sound callback never holds it.
    [ThreadStatic] private static StepGround? _contactGround;

    internal readonly record struct StepGround(Func<Vector3, int> MaterialAt, Func<int, string[]> ReadRow)
    {
        internal PrintKind SurfaceKind(int surface)
        {
            string[] row = ReadRow(surface);
            if (row.Length != 3) throw new InvalidOperationException("Missing surface material cells.");
            // Match the three original C2DA read buffers in SurfacePrintKind.
            return ClassifySurfaceText(Cell(row[0], 64), Cell(row[1], 64), Cell(row[2], 16));

            static ReadOnlySpan<char> Cell(string text, int capacity) =>
                text.AsSpan(0, Math.Min(text.Length, capacity));
        }
    }
}
#endif
