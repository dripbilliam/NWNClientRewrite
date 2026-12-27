#if NWNANALOG_STANDALONE
using NWNAnalog.AlloyHost;

namespace CX.Services.Chat;

public sealed unsafe partial class ChatService
{
    private static (int Hour, int MinutesPerHour) WindowModuleClock => _session?.Clock ?? (-1, 0);

    internal static void SetStandaloneClock(ChatConnection input, int hour, int minutesPerHour)
    {
        if (_session is not { Area: true } session || input != session.Input)
            throw new InvalidOperationException("Retired chat clock.");

        session.Clock = (hour, minutesPerHour);
        // The pending chat lines arrive before the next UI frame.
        PollGameClock();
    }
}
#endif