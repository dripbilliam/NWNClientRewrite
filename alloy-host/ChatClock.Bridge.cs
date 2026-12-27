#if NWNANALOG_STANDALONE
namespace NWNAnalog.AlloyHost;

internal sealed unsafe partial class ChatConnection
{
    internal (int Hour, int MinutesPerHour) ModuleClock { get; set; } = (-1, 0);
}
#endif