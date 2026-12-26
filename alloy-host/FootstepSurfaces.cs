#if NWNANALOG_STANDALONE
namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    // Three UTF-8 cells, owned by this call. CX reads at most 64 characters
    // per cell. Leave room for four bytes each and the terminator.
    private static string[] StepSurfaceRow(nint receiver, nint context, long actor, int surface)
    {
        const int stride = 4 * 64 + 1;
        byte* cells = stackalloc byte[3 * stride];
        var read = (delegate* unmanaged<nint, long, int, byte*, int, int>)receiver;
        if (read(context, actor, surface, cells, stride) != 1)
            throw new InvalidOperationException($"Footstep surface row {surface} unavailable for actor {actor}.");
        string[] result = new string[3];
        for (int i = 0; i < result.Length; ++i)
        {
            var cell = new ReadOnlySpan<byte>(cells + i * stride, stride);
            int n = cell.IndexOf((byte)0);
            if (n < 0) throw new InvalidDataException("Unterminated footstep material cell.");
            result[i] = System.Text.Encoding.UTF8.GetString(cell[..n]);
        }
        return result;
    }
}
#endif
