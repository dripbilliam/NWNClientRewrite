// One process-local SDK instance. Construct it outside the Windows loader lock.
#include <cstdint>
#include <cstdio>
#include <optional>
#include <tracy/Tracy.hpp>
#include <common/TracyVersion.hpp>

#if !defined(TRACY_ENABLE) || !defined(TRACY_ON_DEMAND) || !defined(TRACY_ONLY_LOCALHOST) || !defined(TRACY_NO_BROADCAST) || !defined(TRACY_NO_SYSTEM_TRACING)
#error The optional NWNAnalog profiler requires local-only, on-demand Tracy without broadcast or system tracing.
#endif
static_assert(tracy::Version::Major == 0 && tracy::Version::Minor == 13 && tracy::Version::Patch == 0);

namespace {
struct Slot {
    std::optional<tracy::ScopedZone> zone;
    int64_t id = 0;
};
// Managed WorkTrace scopes also have a maximum nesting depth of 128.
thread_local Slot slots[128];
thread_local unsigned depth = 0;
}

extern "C" __declspec(dllexport) int NwnWorkTracyStart() noexcept
{
    try {
        static const bool started = [] {
            tracy::StartupProfiler();
            return tracy::IsProfilerStarted();
        }();
        return started ? 1 : 0;
    } catch (...) { return 0; }
}

extern "C" __declspec(dllexport) int64_t NwnWorkTracyBegin(
    const wchar_t* op, int length, int64_t id, int64_t entity, int64_t source) noexcept
{
    if (!op || length < 1 || length > 128 || id <= 0 || depth >= 128 || !TracyIsStarted || !TracyIsConnected)
        return 0;
    // Copy only the instrumentation key. No game strings, paths or managed pointers
    // are retained. The transient source-location constructor copies the bytes.
    char name[128];
    for (int i = 0; i < length; ++i) {
        if (op[i] < 0x21 || op[i] > 0x7e) return 0;
        name[i] = static_cast<char>(op[i]);
    }
    constexpr char file[] = "WorkTrace.cs", function[] = "WorkTrace.Begin";
    auto& slot = slots[depth];
    try {
        auto& zone = slot.zone.emplace(0u, file, sizeof(file) - 1, function, sizeof(function) - 1,
                                       name, static_cast<size_t>(length), 0u, 0, true);
        if (!zone.IsActive()) { slot.zone.reset(); return 0; }
        zone.Value(static_cast<uint64_t>(id));
        if (entity >= 0 || source >= 0) {
            char text[80];
            int n = std::snprintf(text, sizeof(text), "entity=%lld source=%lld", entity, source);
            if (n > 0 && n < static_cast<int>(sizeof(text))) zone.Text(text, static_cast<size_t>(n));
        }
        slot.id = id;
        ++depth;
        return id;
    } catch (...) { slot.zone.reset(); return 0; }
}

extern "C" __declspec(dllexport) void NwnWorkTracyEnd(int64_t token) noexcept
{
    if (depth && token > 0 && slots[depth - 1].id == token)
        slots[--depth].zone.reset();
}

extern "C" __declspec(dllexport) void NwnWorkTracyPresented() noexcept
{
    if (TracyIsStarted && TracyIsConnected) { FrameMark; }
}
