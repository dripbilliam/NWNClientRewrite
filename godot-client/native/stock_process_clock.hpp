#pragma once

#include "stock_direct_clock.hpp"
#include <atomic>
#include <future>
#include <mutex>
#include <thread>
#include <time.h>

// Absolute deadline helper paired with the MSVC _Xtime_get_ticks declaration.
extern "C" __declspec(dllimport) void __cdecl _Thrd_sleep(const _timespec64*) noexcept;

namespace stock_process_clock {

struct View {
    bool threaded = false;
    int32_t resolution = 0;
    int32_t last_wait = 0;
    uint64_t completed = 0;
    uint32_t tick_ms = 0;
    bool unix_known = false;
    int64_t unix_seconds = 0;
};

class Owner {
    std::mutex configuration_;
    std::thread worker_;
    std::atomic<int64_t> owner_{0};
    std::atomic<bool> stop_{true};
    std::atomic<bool> threaded_{true};
    std::atomic<int32_t> resolution_{100};
    std::atomic<int32_t> last_wait_{0};
    std::atomic<uint64_t> completed_{0};
    std::atomic<uint32_t> tick_ms_{0};
    std::atomic<uint64_t> microseconds_{0};
    std::atomic<bool> microseconds_known_{false};
    std::atomic<int64_t> unix_seconds_{0};
    std::atomic<bool> unix_known_{false};

    void publish_microseconds(stock_direct_clock::Sample sample) {
        const bool ready = sample.branch != stock_direct_clock::Branch::unavailable;
        if (ready) {
            microseconds_.store(sample.microseconds, std::memory_order_relaxed);
        }
        microseconds_known_.store(ready, std::memory_order_release);
    }

    void run(const stock_direct_clock::Conversion& conversion) {
        SetThreadDescription(GetCurrentThread(), L"CExoTimer");
        while (!stop_.load(std::memory_order_acquire)) {
            tick_ms_.store(GetTickCount(), std::memory_order_release);
            publish_microseconds(stock_direct_clock::read(conversion));
            const int64_t unix_seconds = _time64(nullptr);
            unix_seconds_.store(unix_seconds, std::memory_order_relaxed);
            unix_known_.store(unix_seconds != -1, std::memory_order_release);

            const int32_t wait = resolution_.load(std::memory_order_acquire);
            last_wait_.store(wait, std::memory_order_relaxed);
            completed_.fetch_add(1, std::memory_order_release);
            const int64_t deadline_ns = _Xtime_get_ticks() * 100 + int64_t(wait) * 1000;
            const _timespec64 deadline{ deadline_ns / 1000000000, static_cast<long>(deadline_ns % 1000000000) };
            _Thrd_sleep(&deadline);
        }
    }

    void join() {
        owner_.store(0, std::memory_order_release);
        stop_.store(true, std::memory_order_release);
        if (worker_.joinable()) {
            worker_.join();
        }
    }

    bool owns(int64_t owner) const {
        return owner != 0 && owner_.load(std::memory_order_acquire) == owner;
    }

public:
    bool configure(int64_t owner, bool threaded, int64_t resolution) {
        if (owner == 0 || resolution < 1 || resolution > 1000) {
            return false;
        }
        const std::lock_guard<std::mutex> lock(configuration_);
        if (owns(owner)) {
            resolution_.store(static_cast<int32_t>(resolution), std::memory_order_release);
            threaded_.store(threaded, std::memory_order_release);
            return true;
        }
        if (owner_.load(std::memory_order_acquire) != 0) {
            return false;
        }
        const auto& conversion = stock_direct_clock::conversion();
        tick_ms_.store(GetTickCount(), std::memory_order_relaxed);
        const auto first = stock_direct_clock::read(conversion);
        if (first.branch == stock_direct_clock::Branch::unavailable) {
            return false;
        }
        publish_microseconds(first);
        unix_known_.store(false, std::memory_order_relaxed);
        completed_.store(0, std::memory_order_relaxed);
        last_wait_.store(0, std::memory_order_relaxed);
        resolution_.store(static_cast<int32_t>(resolution), std::memory_order_relaxed);
        threaded_.store(threaded, std::memory_order_relaxed);
        stop_.store(false, std::memory_order_release);
        try {
            std::promise<void> launched;
            auto startup = launched.get_future();
            worker_ = std::thread([this, &conversion, signal = std::move(launched)]() mutable {
                signal.set_value();
                run(conversion);
            });
            startup.get();
        } catch (const std::exception&) {
            join();
            return false;
        }
        owner_.store(owner, std::memory_order_release);
        return true;
    }

    stock_direct_clock::Sample sample(int64_t owner, bool& threaded) const {
        if (!owns(owner)) {
            return {};
        }
        threaded = threaded_.load(std::memory_order_acquire);
        stock_direct_clock::Sample sample;
        if (!threaded) {
            sample = stock_direct_clock::read();
        } else if (microseconds_known_.load(std::memory_order_acquire)) {
            sample = {stock_direct_clock::conversion().branch(), microseconds_.load(std::memory_order_relaxed)};
        }
        return owns(owner) ? sample : stock_direct_clock::Sample{};
    }

    bool view(int64_t owner, View& view) const {
        if (!owns(owner)) {
            return false;
        }
        view.completed = completed_.load(std::memory_order_acquire);
        view.threaded = threaded_.load(std::memory_order_acquire);
        view.resolution = resolution_.load(std::memory_order_acquire);
        view.last_wait = last_wait_.load(std::memory_order_relaxed);
        view.tick_ms = tick_ms_.load(std::memory_order_acquire);
        view.unix_known = unix_known_.load(std::memory_order_acquire);
        if (view.unix_known) {
            view.unix_seconds = unix_seconds_.load(std::memory_order_relaxed);
        }
        return owns(owner);
    }

    bool close(int64_t owner) {
        const std::lock_guard<std::mutex> lock(configuration_);
        if (owner != 0 && !owns(owner)) {
            return false;
        }
        join();
        return true;
    }
};

} // namespace stock_process_clock
