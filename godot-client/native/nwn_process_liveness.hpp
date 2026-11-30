#pragma once

#include <cstdint>

#ifdef _WIN32
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#endif

namespace nwn_process_liveness {

enum class State : std::int64_t { unknown = -1, stopped = 0, running = 1 };

inline State query(std::int64_t pid) {
#ifdef _WIN32
	if (pid < 1 || pid > 0x7fffffff) return State::unknown;
	const HANDLE process = OpenProcess(SYNCHRONIZE, FALSE, static_cast<DWORD>(pid));
	if (!process) {
		return GetLastError() == ERROR_INVALID_PARAMETER ? State::stopped : State::unknown;
	}
	const DWORD wait = WaitForSingleObject(process, 0);
	CloseHandle(process);
	if (wait == WAIT_OBJECT_0) return State::stopped;
	if (wait == WAIT_TIMEOUT) return State::running;
#else
	(void)pid;
#endif
	return State::unknown;
}

} // namespace nwn_process_liveness
