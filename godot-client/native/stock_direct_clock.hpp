#pragma once

#include <cstdint>
#include <emmintrin.h>
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

namespace stock_direct_clock {

enum class Branch { unavailable, qpc_f64, qpc_integer, tick32 };

struct Sample {
    Branch branch = Branch::unavailable;
    uint64_t microseconds = 0;
};

// Stock constructor 0x14016dd60 latches the raw BOOL and its selected divisor.
class Conversion {
    Branch branch_ = Branch::unavailable;
    double f64_divisor_ = 0.0;
    uint64_t integer_divisor_ = 0;

public:
    Conversion(int32_t qpf_result, int64_t frequency) {
        if (qpf_result != 1) {
            branch_ = Branch::tick32;
        } else if (frequency > 0 && frequency < 200000000) {
            branch_ = Branch::qpc_f64;
            f64_divisor_ = static_cast<double>(frequency) / 1000000.0;
        } else if (frequency >= 200000000) {
            branch_ = Branch::qpc_integer;
            integer_divisor_ = static_cast<uint64_t>(frequency / 1000000);
        }
    }

    Branch branch() const { return branch_; }

    // Stock Real 0x14016e110. The SSE conversion preserves the original
    // indefinite int64 result when the truncated binary64 value overflows.
    Sample sample(bool qpc_ok, int64_t qpc, uint32_t tick_ms) const {
        switch (branch_) {
        case Branch::qpc_f64:
            if (qpc_ok) {
                const double value = static_cast<double>(qpc) / f64_divisor_;
                return { branch_, static_cast<uint64_t>(_mm_cvttsd_si64(_mm_set_sd(value))) };
            }
            break;
        case Branch::qpc_integer:
            if (qpc_ok) {
                return { branch_, static_cast<uint64_t>(qpc) / integer_divisor_ };
            }
            break;
        case Branch::tick32:
            return { branch_, uint64_t(tick_ms) * 1000 };
        case Branch::unavailable:
            break;
        }
        return {};
    }
};

inline const Conversion& conversion() {
    static const Conversion conversion = [] {
        LARGE_INTEGER frequency{};
        const BOOL result = QueryPerformanceFrequency(&frequency);
        return Conversion(result, frequency.QuadPart);
    }();
    return conversion;
}

inline Sample read(const Conversion& conversion) {
    if (conversion.branch() == Branch::tick32) {
        return conversion.sample(false, 0, GetTickCount());
    }
    if (conversion.branch() == Branch::unavailable) {
        return {};
    }
    LARGE_INTEGER counter{};
    const BOOL result = QueryPerformanceCounter(&counter);
    return conversion.sample(result != 0, counter.QuadPart, 0);
}

inline Sample read() { return read(conversion()); }

} // namespace stock_direct_clock
