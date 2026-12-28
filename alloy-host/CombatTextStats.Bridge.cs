#if NWNANALOG_STANDALONE
using CX.Services.Nameplate;
using CX.Ui;

namespace CX.Services.CombatText;

public sealed partial class FloatyTable
{
    public sealed partial class Slot
    {
        internal int RecordedFrame, RecordedVertices;
        internal long RecordedSeq;
    }

    // The area thread publishes and retires between draws. Read the ring
    // across one synchronous callback without changing the queue or its lock.
    internal int CaptureCursor { get { lock (_lock) return _head; } }

    internal FloatyKind? AcceptedAt(int cursor, PlateIdentity key)
    {
        lock (_lock)
            return _head == (cursor + 1) % Ring && _ring[cursor].Identity == key
                ? _ring[cursor].Kind : null;
    }
}

public sealed unsafe partial class CombatTextService
{
    private sealed class CombatRecording
    {
        internal readonly long InitialOverflow = _table.Overflow, InitialExpired = _table.Expired;
        internal long Damage, Banners, Withdrawn, Draws, SubmittedDamage, SubmittedBanners;
        internal int Start, Cursor, Frame, End, DamageVertices, BannerVertices;
        internal UiDrawList? Band;

        internal void Accepted(FloatyKind? kind)
        {
            if (kind == FloatyKind.Damage) ++Damage;
            if (kind == FloatyKind.Banner) ++Banners;
        }

        // CX batches several slots into one command. n is the actual end
        // after glyph emission, including any omissions and halo passes.
        internal void Emitted(FloatyTable.Slot slot, int n)
        {
            int vertices = (n - Cursor) / VertexBatch.Floats;
            Cursor = n;
            slot.RecordedFrame = Frame;
            slot.RecordedSeq = slot.Seq;
            slot.RecordedVertices = vertices;
            if (slot.Kind == FloatyKind.Damage) DamageVertices += vertices;
            else BannerVertices += vertices;
        }

        internal bool Submitted => Band != null && Frame == UiHost.DrawFrameNo && Band.VertN >= End;
    }

    private static CombatRecording? _recording;

    internal static void ObserveStandalone()
    {
        if (_window is not { DrawContent: { } draw } window || _recording != null)
            throw new InvalidOperationException("Expected an unobserved combat window.");
        _recording = new CombatRecording();
        window.DrawContent = (Action)BeginObservation + draw + EndObservation;
    }

    private static void BeginObservation()
    {
        var sample = _recording!;
        var band = UiHostService.Windows(_window!.DrawBand);
        sample.Band = TextRig.RecordingInto(band) ? band : null;
        sample.Frame = UiHost.DrawFrameNo;
        sample.Start = band.VertN;
        sample.Cursor = sample.DamageVertices = sample.BannerVertices = 0;
    }

    private static void EndObservation()
    {
        var sample = _recording!;
        if (sample.Band is not { } band || sample.Cursor <= 0 || band.VertN - sample.Start != sample.Cursor)
        {
            sample.Band = null;
            return;
        }
        sample.End = band.VertN;
        ++sample.Draws;
        sample.SubmittedDamage += sample.DamageVertices;
        sample.SubmittedBanners += sample.BannerVertices;
    }

    internal static object? StandaloneStats()
    {
        if (_recording is not { } sample || !StandaloneActive) return null;
        var rows = new List<object>(_table.LiveCount);
        bool recorded = sample.Submitted;
        int damageVertices = 0, bannerVertices = 0;
        for (int i = 0; i < _table.LiveCount; ++i)
        {
            var slot = _table.Live[i];
            if (slot.Identity is not { } key) continue;
            int vertices = recorded && slot.RecordedFrame == sample.Frame && slot.RecordedSeq == slot.Seq
                ? slot.RecordedVertices : 0;
            if (slot.Kind == FloatyKind.Damage) damageVertices += vertices;
            else bannerVertices += vertices;
            rows.Add(new
            {
                id = slot.Id, nativeLifetime = key.NativeLifetime, knownLifetime = key.KnownLifetime,
                kind = slot.Kind.ToString(), stack = slot.Stack, vertices
            });
        }
        return new
        {
            window = _window != null, enabled = NameplateService.Suppressing && CombatTextKnobs.Enabled.V,
            damage = sample.Damage, banners = sample.Banners, live = _table.LiveCount, pending = _table.PendingCount,
            expired = _table.Expired - sample.InitialExpired, withdrawn = sample.Withdrawn,
            overflow = _table.Overflow - sample.InitialOverflow, draws = sample.Draws,
            vertices = damageVertices + bannerVertices, damageVertices, bannerVertices,
            submittedDamage = sample.SubmittedDamage, submittedBanners = sample.SubmittedBanners, rows
        };
    }
}
#endif
