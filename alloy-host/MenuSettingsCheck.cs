using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Graphics;
using CX.Graphics.Rhi;
using CX.Rhi;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

// Offline MenuCheck only. Compare the same CX settings body over two
// different live pages. Only counts leave the process.
internal sealed class MenuSettingsCheck
{
    internal static MenuSettingsCheck? Start(string? profile)
    {
        if (Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_PRE_MAIN_DISPLAY_CHECK") != "1" ||
            Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_PRE_MAIN_CHECK") != "1") return null;
        if (profile == null || !Path.IsPathFullyQualified(profile) ||
            new DirectoryInfo(profile).Parent?.Name != "trial-profiles")
            throw new InvalidOperationException("A private CX profile is required for the offline menu check.");
        return new();
    }

    private int _count, _width, _height;
    private readonly byte[][] _frames = new byte[4][];
    private (int x, int y, int right, int bottom) _body;
    private object? _coverage;
    internal object Stats => new { count = _count, coverage = _coverage };

    // The trial hovers the gear over Controls, opens settings, then
    // repeats over Options after Controls and its view have retired.
    internal Sample? Next(VkBackend vk, bool keys)
    {
        if (_count == 4 || keys != (_count < 2)) return null;
        bool open = (_count & 1) != 0;
        if (KnobPanelService.IsOpen != open || (!open && !UiHostService.StandaloneGearHovered)) return null;
        return new Sample(this, vk);
    }

    internal sealed class Sample(MenuSettingsCheck check, VkBackend vk) : IDisposable
    {
        private BufferId _buffer;
        private byte[]? _pixels;

        internal void Append()
        {
#if NWNANALOG_STANDALONE
            if (!vk.HostFrameHeld || vk.ScreenNow.IsNull || vk.ScreenFormat != Format.Bgra8)
#else
            if (!vk.HostFrameHeld || !vk.AcquiredHostImage || vk.ScreenNow.IsNull || vk.ScreenFormat != Format.Bgra8)
#endif
                throw new InvalidOperationException("Expected CX's held BGRA menu frame.");
            int w = PresentTarget.Width, h = PresentTarget.Height;
            if (check._count == 0) (check._width, check._height) = (w, h);
            if (w != check._width || h != check._height)
                throw new InvalidDataException("Menu size changed during the settings check.");
            if ((check._count & 1) != 0)
            {
                if (!SpellbookCheck.SettingsBackdrop() || KnobPanelService.StandalonePanel is not { } panel)
                    throw new InvalidDataException("Missing CX settings skin.");
                var body = ((int)panel.X + 12, (int)panel.List.Y + 12,
                    (int)(panel.X + panel.W) - 12, (int)(panel.Y + panel.H) - 12);
                if (check._count == 1) check._body = body;
                if (check._body != body) throw new InvalidDataException("CX settings moved between samples.");
            }
            _pixels = new byte[checked(w * h * 4)];
            _buffer = vk.CreateBuffer(new BufferDesc(_pixels.Length, BufferUse.CopyDst, MemoryKind.Readback, "menu readback"));
            if (_buffer.IsNull) throw new InvalidOperationException("Missing menu readback buffer.");
            using var copy = new CommandList("inspect CX menu");
            copy.CopyImageToBuffer(new CopyToBufferCmd(vk.ScreenNow, default, w, h, _buffer, 0));
            if (!vk.HoldOrAppendForPresent(copy)) throw new InvalidOperationException("Menu copy failed.");
        }

        internal void Read()
        {
            if (_pixels == null || !vk.WaitSubmitted() || !vk.ReadMapped(_buffer, 0, _pixels))
                throw new InvalidOperationException("Menu readback failed.");
            check._frames[check._count++] = _pixels;
            if (check._count == 4) check.Compare();
        }

        public void Dispose()
        {
            if (!_buffer.IsNull) vk.Destroy(_buffer);
        }
    }

    private void Compare()
    {
        var (x0, y0, x1, y1) = _body;
        if (x0 < 0 || y0 < 0 || x1 > _width || y1 > _height || x1 - x0 < 32 || y1 - y0 < 20)
            throw new InvalidDataException("CX settings body outside the frame.");
        int changed = 0, leaks = 0;
        for (int y = 0; y < 20; y++)
        for (int x = 0; x < 32; x++)
        {
            int px = x0 + (2 * x + 1) * (x1 - x0) / 64;
            int py = y0 + (2 * y + 1) * (y1 - y0) / 40;
            int offset = (py * _width + px) * 4;
            if (Difference(0, 2, offset) < 32) continue;
            changed++;
            if (Difference(1, 3, offset) > 10) leaks++;
        }
        _coverage = new { changed, leaks };
        Array.Clear(_frames);
    }

    private int Difference(int a, int b, int offset)
    {
        int delta = 0;
        for (int i = offset; i < offset + 3; i++)
            delta = Math.Max(delta, Math.Abs(_frames[a][i] - _frames[b][i]));
        return delta;
    }
}
