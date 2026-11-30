#pragma once

#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <limits>
#include <mutex>

#ifdef _WIN32
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#endif

namespace stock_general_work {

enum class Operation : std::int64_t {
	worker_count, open, epoch, wake_one, wake_all, wait, set_wait, close,
};

inline std::int64_t worker_count(std::int64_t maximum) {
	if (maximum < 0 || maximum > 128) return -1;
#ifdef _WIN32
	SYSTEM_INFO system{};
	GetNativeSystemInfo(&system);
	const std::int64_t logical = system.dwNumberOfProcessors;
	const std::int64_t automatic = logical > 2 ? logical - 2 : 1;
	return maximum > 0 && maximum < automatic ? maximum : automatic;
#else
	return -1;
#endif
}

class IdleGate {
	std::mutex mutex_;
	std::condition_variable changed_;
	std::int64_t owner_ = 0;
	std::int64_t epoch_ = 0;
	std::int64_t next_wait_us_ = 5000;

	static bool valid_wait(std::int64_t value) {
		return value >= 100 && value <= 100000;
	}

	void change_epoch() {
		epoch_ = epoch_ == std::numeric_limits<std::int64_t>::max() ? 0 : epoch_ + 1;
	}

public:
	std::int64_t apply(Operation operation, std::int64_t owner, std::int64_t value) {
		if (operation == Operation::worker_count) return worker_count(value);
		if (owner == 0) return -1;

		std::unique_lock<std::mutex> lock(mutex_);
		if (operation == Operation::open) {
			if (owner_ != 0 || !valid_wait(value)) return -1;
			owner_ = owner;
			next_wait_us_ = value;
			change_epoch();
			return 1;
		}
		if (owner != owner_) return -1;

		switch (operation) {
			case Operation::epoch:
				return epoch_;
			case Operation::wake_one:
			case Operation::wake_all:
				change_epoch();
				lock.unlock();
				if (operation == Operation::wake_one) changed_.notify_one(); else changed_.notify_all();
				return 1;
			case Operation::wait: {
				const auto wait_us = std::chrono::microseconds(next_wait_us_);
				const bool woke = changed_.wait_for(lock, wait_us, [&] {
					return owner_ != owner || epoch_ != value;
				});
				return woke ? 1 : 0;
			}
			case Operation::set_wait:
				if (!valid_wait(value)) return -1;
				next_wait_us_ = value;
				return value;
			case Operation::close:
				owner_ = 0;
				change_epoch();
				lock.unlock();
				changed_.notify_all();
				return 1;
			default:
				return -1;
		}
	}
};

} // namespace stock_general_work
