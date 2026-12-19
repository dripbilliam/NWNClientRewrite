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
