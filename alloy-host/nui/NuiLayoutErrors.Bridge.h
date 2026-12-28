#pragma once

// Included after the native Group and Box declarations in ServerNuiLayout.cpp.
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <type_traits>

namespace {
// Each Kiwi Variable holds its shared VariableData pointer. CX reads these
// identities directly from the group and the contiguous vector of child boxes.
static_assert(sizeof(kiwi::Variable) == sizeof(void*));
static_assert(std::is_standard_layout_v<Box> && sizeof(Box) == 4 * sizeof(void*));
static_assert(offsetof(Box, x) == 0 && offsetof(Box, y) == sizeof(void*) &&
              offsetof(Box, w) == 2 * sizeof(void*) && offsetof(Box, h) == 3 * sizeof(void*));

// The error handler can ask for the same group after Kiwi throws, while
// its constraint data is still alive. Nested calls restore the outer borrow.
struct LayoutErrorScope {
    static thread_local LayoutErrorScope* active;
    LayoutErrorScope* const previous;
    void* const context;
    Group* group = nullptr;

    explicit LayoutErrorScope(void* ctx) noexcept : previous(active), context(ctx) { active = this; }
    ~LayoutErrorScope() { active = previous; }
    LayoutErrorScope(const LayoutErrorScope&) = delete;
    LayoutErrorScope& operator=(const LayoutErrorScope&) = delete;
};
thread_local LayoutErrorScope* LayoutErrorScope::active = nullptr;

unsigned char read_layout_group(void* ctx, const GroupSolver* solver, void** area,
                                void** cells, size_t* count) noexcept {
    if (!area || !cells || !count) return 0;
    *area = nullptr;
    *cells = nullptr;
    *count = 0;
    const auto* scope = LayoutErrorScope::active;
    if (!scope || scope->context != ctx || !scope->group) return 0;
    auto& group = *scope->group;
    if (solver && solver != &group.solver) return 0;
    *area = &group.area;
    *cells = group.cells.data();
    *count = group.cells.size();
    return 1;
}

// Deduce the private Tag& parameter without changing Kiwi's declarations.
struct CreateRowInput { friend void* create_row_address(CreateRowInput); };
template<class Tag, auto Fn>
struct CreateRowEntry {
    friend void* create_row_address(Tag) {
        auto member = Fn;
        static_assert(std::is_member_function_pointer_v<decltype(member)> && sizeof(member) == sizeof(void*));
        void* address;
        std::memcpy(&address, &member, sizeof(address));
        return address;
    }
};
template struct CreateRowEntry<CreateRowInput, &GroupSolver::createRow>;
}

extern "C" __declspec(dllexport) int nwn_kiwi_error_inputs(void** createRow, void** readGroup) noexcept {
    if (!createRow || !readGroup) return 0;
    *createRow = create_row_address(CreateRowInput{});
    *readGroup = reinterpret_cast<void*>(&read_layout_group);
    return 1;
}
