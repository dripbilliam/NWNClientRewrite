// Bind the unmodified Kiwi methods and CX's native exception frames.
// Built for the x64 MSVC release ABI. No C++ exception may reach a managed caller.
#include <kiwi/kiwi.h>
#include <cstring>
#include <type_traits>

using Solver = kiwi::impl::SolverImpl;
using Row = kiwi::impl::Row;
using Symbol = kiwi::impl::Symbol;
static_assert(sizeof(Solver) == 0xb0 && sizeof(Row) == 0x28 && sizeof(Symbol) == 16);
static_assert(sizeof(kiwi::Term) == 16 && sizeof(kiwi::Variable) == 8 && sizeof(kiwi::Constraint) == 8);
static_assert(sizeof(std::pair<Symbol, Row*>) == 24 && sizeof(std::pair<kiwi::Variable, Symbol>) == 24);
static_assert(sizeof(std::vector<kiwi::Term>) == 24 && sizeof(kiwi::Expression) == 32);

// Explicit instantiation binds the two private member addresses without
// changing visibility or rewriting the Kiwi headers.
namespace {
struct Substitute {
    using Method = void (Solver::*)(const Symbol&, const Row&);
    friend Method method(Substitute);
};
struct Optimize {
    using Method = void (Solver::*)(const Row&);
    friend Method method(Optimize);
};
template<class Tag, typename Tag::Method Fn>
struct Entry { friend typename Tag::Method method(Tag) { return Fn; } };
template struct Entry<Substitute, &Solver::substitute>;
template struct Entry<Optimize, &Solver::optimize>;

template<class T> void* address(T member) {
    static_assert(std::is_member_function_pointer_v<T> && sizeof(member) == sizeof(void*));
    void* code;
    std::memcpy(&code, &member, sizeof(code));
    return code;
}
}

extern "C" void cx_kiwi_get_thunks(void**);
// The compiler calls this complete destructor for the embedded member.
extern "C" void nwn_kiwi_destroy(Solver*);
#pragma comment(linker, "/alternatename:nwn_kiwi_destroy=??1SolverImpl@impl@kiwi@@QEAA@XZ")

struct Inputs {
    void* substitute;
    void* optimize;
    void* destroy;
    void* methods[5];
    void* thunks[5];
};

extern "C" __declspec(dllexport) int nwn_kiwi_inputs(Inputs* out, size_t size) {
    if (!out || size != sizeof(Inputs)) return 0;
    *out = { address(method(Substitute{})), address(method(Optimize{})),
        reinterpret_cast<void*>(&nwn_kiwi_destroy),
        { address(&Solver::addConstraint), address(&Solver::removeConstraint),
          address(&Solver::addEditVariable), address(&Solver::removeEditVariable),
          address(&Solver::suggestValue) }, {} };
    cx_kiwi_get_thunks(out->thunks);
    return 1;
}
