# Full-window world views use the Vulkan presentation target in physical pixels.
# The ordinary client UI owns its own scale. No nwmain viewport is attached.
Write-CxResourceBinding 'Seam/SeamFrame.cs' 'D7FDE043FEDFF6ED32AA759C175CD5ED2424C1D389419740E93278589F25EA51' ([ordered]@{
    '    private static int* _viewport, _screenW, _screenH;' = @('        TextFontBake.FollowContent();', '    private static float _vx, _vy, _vw, _vh;
    internal static float GuiScale => 1f;
    internal static int ScreenW => PresentTarget.Width;
    internal static int ScreenH => PresentTarget.Height;

    internal static void Attach(ExtenderLog log)
        => log.Info("SeamFrame: NWNAnalog uses the full Vulkan presentation target.");

    internal static void Latch()
    {
        if (ScreenW <= 0 || ScreenH <= 0)
            throw new InvalidOperationException("Alloy has no sized presentation target.");
        _vx = _vy = 0f;
        _vw = ScreenW;
        _vh = ScreenH;
')
})

# Supply authoritative area data before RenderSnapshot folds each view and
# extends its projection. Standalone scenes retain the original CX fold.
Write-CxResourceBinding 'Db/FrameHoist.cs' 'AEE7751915445711A325113F5FC48700CD148941A56E3E0818967512E347A542' ([ordered]@{
    'h.RadiusMult = SceneInputs.LatchAtten();' = 'if (NWNAnalog.AlloyHost.LiveClient.FrameArea is { } area)
        {
            area.FoldLighting(ref h);
            return;
        }
        h.RadiusMult = SceneInputs.LatchAtten();'
})

# Keep the minimum step each CX caller asks for. The clock is in seconds.
Write-CxResourceBinding 'Scene/FrameDelta.cs' 'D72F8A2A1E08AFF35A857BD5D7C2FBA1C8C47CEF2F547E66F3AF25F93B9A6426' ([ordered]@{
    '    private static float* _deltaT;' = @('    internal static string Describe()', '    internal static bool Ready => float.IsFinite(AlloyRenderer.HostDelta) && AlloyRenderer.HostDelta >= 0f;
    internal static string? Missing => Ready ? null : "NWNAnalog frame delta";

    internal static void Resolve(ExtenderLog log)
    {
        if (!Ready) throw new InvalidOperationException("Invalid NWNAnalog frame delta.");
    }

    internal static float Delta(float floor)
    {
        if (!Ready) throw new InvalidOperationException("Invalid NWNAnalog frame delta.");
        return MathF.Max(AlloyRenderer.HostDelta, floor);
    }

')
})
