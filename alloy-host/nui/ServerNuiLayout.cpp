// Server-authored layout inputs. The constraints, variables and solver belong
// to this group until its children change or the server withdraws the group.
#include <kiwi/kiwi.h>
#include <cmath>
#include <memory>
#include <vector>
#define NK_INCLUDE_FIXED_TYPES
#include "nuklear.h"

using GroupSolver = kiwi::impl::SolverImpl;
namespace {
using namespace kiwi;
struct Size {
    float width, height;
    int stretch;
    bool operator==(const Size& other) const {
        return width == other.width && height == other.height && stretch == other.stretch;
    }
};
struct Box {
    Variable x, y, w, h;
};

struct Group {
    std::vector<Size> sizes;
    bool horizontal;
    struct nk_vec2 gap;
    Box area;
    Variable extent;
    std::vector<Box> cells;
    std::vector<Constraint> constraints;
    // Destroy the solver before releasing any constraint or variable it uses.
    GroupSolver solver;
    virtual ~Group() = default;
    virtual void position(size_t i) = 0;

    void require(Constraint constraint) {
        constraints.push_back(std::move(constraint));
        solver.addConstraint(constraints.back());
    }

    Group(const Size* input, int count, bool row, struct nk_vec2 spacing)
        : sizes(input, input + count), horizontal(row), gap(spacing), cells(count) {}

    void constrain() {
        for (auto* variable : {&area.x, &area.y, &area.w, &area.h})
            solver.addEditVariable(*variable, strength::strong);

        const Variable* flexible = nullptr;
        for (size_t i = 0; i < sizes.size(); ++i) {
            const auto& size = sizes[i];
            const auto& box = cells[i];
            position(i);

            if (horizontal && size.stretch) {
                require(box.w >= size.width);
                if (flexible) require((box.w == *flexible) | strength::medium);
                else flexible = &box.w;
            } else if (size.width > 0) require(box.w == size.width);
            else require(box.w == area.w);

            if (size.height > 0) require(box.h == size.height);
            else require(box.h == area.h);
            if (horizontal) require(extent >= box.h);
        }
        if (horizontal) require((extent == area.h) | strength::weak);
        else require(extent == cells.back().y + cells.back().h - area.y);
        if (flexible)
            require(cells.back().x + cells.back().w == area.x + area.w);
    }

    float solve(const struct nk_rect& bounds, struct nk_rect* out) {
        solver.suggestValue(area.x, bounds.x);
        solver.suggestValue(area.y, bounds.y);
        solver.suggestValue(area.w, bounds.w);
        solver.suggestValue(area.h, bounds.h);
        solver.updateVariables();
        for (const auto& cell : cells) {
            *out++ = {float(cell.x.value()), float(cell.y.value()),
                      float(cell.w.value()), float(cell.h.value())};
        }
        return float(extent.value());
    }
};

struct RowGroup final : Group {
    using Group::Group;

    void position(size_t i) override {
        const auto& cell = cells[i];
        if (i) require(cell.x == cells[i - 1].x + cells[i - 1].w + gap.x);
        else require(cell.x == area.x);
        require(cell.y == area.y);
    }
};

struct ColumnGroup final : Group {
    using Group::Group;

    void position(size_t i) override {
        const auto& cell = cells[i];
        require(cell.x == area.x);
        if (i) require(cell.y == cells[i - 1].y + cells[i - 1].h + gap.y);
        else require(cell.y == area.y);
    }
};
static_assert(sizeof(RowGroup) == sizeof(Group) && sizeof(ColumnGroup) == sizeof(Group));

using BindGroup = unsigned char (*)(void*, const Group*, const GroupSolver*, size_t);
}

// Catch at the native boundary. No exceptions through Rust or managed frames.
extern "C" __declspec(dllexport) int nwn_nui_solve(void* ctx, BindGroup bind, Group** handle,
    const struct nk_rect* bounds, struct nk_vec2 gap, int row, const Size* sizes,
    int count, struct nk_rect* out, float* extent) noexcept {
    if (!ctx || !handle || !bounds || !sizes || count <= 0 || !out || !extent ||
        !std::isfinite(bounds->x) || !std::isfinite(bounds->y) ||
        !std::isfinite(bounds->w) || !std::isfinite(bounds->h) ||
        !std::isfinite(gap.x) || !std::isfinite(gap.y)) return 0;
    for (int i = 0; i < count; ++i)
        if (!std::isfinite(sizes[i].width) || !std::isfinite(sizes[i].height)) return 0;
    try {
        auto*& group = *handle;
        if (!group || group->horizontal != (row != 0) || group->gap.x != gap.x ||
            group->gap.y != gap.y || group->sizes.size() != size_t(count) ||
            !std::equal(group->sizes.begin(), group->sizes.end(), sizes)) {
            std::unique_ptr<Group> next;
            if (row) next = std::make_unique<RowGroup>(sizes, count, true, gap);
            else next = std::make_unique<ColumnGroup>(sizes, count, false, gap);
            if (bind && !bind(ctx, next.get(), &next->solver, sizeof(Group))) return -2;
            next->constrain();
            delete group;
            group = next.release();
        }
        *extent = group->solve(*bounds, out);
        return 1;
    } catch (...) {
        delete *handle;
        *handle = nullptr;
        return -1;
    }
}

extern "C" __declspec(dllexport) void nwn_nui_group_release(Group* group) noexcept {
    delete group;
}
