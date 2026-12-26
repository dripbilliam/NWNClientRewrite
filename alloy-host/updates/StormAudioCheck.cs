using System.Diagnostics;
using CX.Alloy;
using CX.Framework;
using NWNAnalog.AlloyHost;

namespace CX.Alloy
{
    // Test-only receipts from the actual queue. Never write storm state or
    // advance its clock from the fixture.
    internal static unsafe partial class Weather
    {
        internal static (int Count, long Due, int Rolling) ObserveThunder()
        {
            var s = _storm;
            foreach (ref var pending in s.Thunders.AsSpan())
                if (pending.Active != 0)
                    return (s.ThunderCount, pending.DueTicks, pending.Rolling);
            return (s.ThunderCount, 0, -1);
        }
    }
}

namespace NWNAnalog.Upgrade
{
    internal sealed class StormAudioCheck
    {
        private long _due;
        private int _expected, _calls;

        internal void Play(int rolling)
        {
            if (++_calls != 1 || _due <= 0 || Stopwatch.GetTimestamp() < _due || rolling != _expected)
                throw new InvalidDataException("Premature, duplicate or incorrect CX thunder.");
            (LiveClient.InstalledThunder ?? throw new InvalidDataException("No area sound device."))(rolling);
            Console.WriteLine($"CX thunder delivered once after deadline rolling={rolling}");
        }

        internal void Before(int frame, bool mute)
        {
            if (frame != 4) return;
            if (mute)
            {
                if (!ServerPolicy.Set("weather.stormthunder", "false") || Weather.StormThunder.V)
                    throw new InvalidDataException("Cannot mute CX thunder.");
                return;
            }
            if (_due > Stopwatch.GetTimestamp() + 3 * Stopwatch.Frequency)
                throw new InvalidDataException("Unexpected CX thunder deadline.");
            // Let the real CX clock reach the observed deadline before the
            // next ordinary game-thread update. Only CX can dequeue the event.
            while (Stopwatch.GetTimestamp() < _due) Thread.Sleep(2);
        }

        internal void After(int frame, bool mute)
        {
            var queued = Weather.ObserveThunder();
            if (frame == 1 && (queued.Count != 0 || _calls != 0))
                throw new InvalidDataException("Silent lightning played thunder.");
            if (frame == 3)
            {
                if (queued.Count != 1 || queued.Due <= 0 || queued.Rolling is < 0 or > 1 || _calls != 0)
                    throw new InvalidDataException("CX did not schedule one requested sound.");
                (_due, _expected) = (queued.Due, queued.Rolling);
            }
            if (frame != 4) return;
            if (queued.Count != 0 || _calls != (mute ? 0 : 1))
                throw new InvalidDataException("The current CX thunder output was lost or leaked.");
            if (mute) Console.WriteLine("CX thunder disabled while pending, no playback");
        }

        internal static void ReleaseMute()
        {
            if (!ServerPolicy.Set("weather.stormthunder", "") || !Weather.StormThunder.V)
                throw new InvalidDataException("CX retained the thunder override.");
        }
    }
}
