// A small Node-API bridge with opaque handles and no version-specific C++ ABI.
// Clear only inherited GP-fault suppression; preserve all other process error modes.
#include <windows.h>

static HANDLE reporting_job = nullptr;

// Resolve the two stable Node-API property functions from the hosting Node EXE.
// No Node import library or version-specific C++ ABI is needed.
using create_uint32 = int (__cdecl*)(void*, unsigned int, void**);
using set_property = int (__cdecl*)(void*, void*, const char*, void*);

static void property(void* environment, void* exports, const char* name, DWORD number) {
    const HMODULE host = GetModuleHandleW(nullptr);
    const auto create = reinterpret_cast<create_uint32>(GetProcAddress(host, "napi_create_uint32"));
    const auto set = reinterpret_cast<set_property>(GetProcAddress(host, "napi_set_named_property"));
    void* value = nullptr;
    if (create && set && create(environment, number, &value) == 0) {
        set(environment, exports, name, value);
    }
}

extern "C" __declspec(dllexport) int node_api_module_get_api_version_v1() {
    return 8;
}

extern "C" __declspec(dllexport) void* napi_register_module_v1(void* environment, void* exports) {
    SetErrorMode(GetErrorMode() & ~SEM_NOGPFAULTERRORBOX);
    // Detached uv_spawn skips libuv's DIE_ON_UNHANDLED_EXCEPTION job, which
    // suppresses WER. This inherited job keeps host-exit cleanup without that flag.
    DWORD job_error = 0;
    if (!reporting_job) {
        HANDLE job = CreateJobObjectW(nullptr, nullptr);
        JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits = {};
        limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
        if (job && SetInformationJobObject(job, JobObjectExtendedLimitInformation, &limits, sizeof(limits)) &&
                AssignProcessToJobObject(job, GetCurrentProcess())) {
            reporting_job = job; // OS closes it on host exit, terminating remaining children.
        } else {
            job_error = GetLastError();
            if (job) CloseHandle(job);
        }
    }
    property(environment, exports, "errorMode", GetErrorMode());
    property(environment, exports, "jobGuard", reporting_job ? 1 : 0);
    property(environment, exports, "jobError", job_error);
    return exports;
}
