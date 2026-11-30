#pragma once

#include "stock_shadow_admission.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <stdexcept>
#include <unordered_map>
#include <vector>

#include "particle_native_sort.hpp"

namespace nwn_stock_shadow {

using ShadowLightId = uint64_t;

// One physical PartLight identity, owned by the current scene. The ordinary
// illumination selector supplies the cached distance and score. A directional
// source retains those fields from its own lifetime, initially zero.
struct ShadowSelectionLight {
	ShadowLight light;
	Position color{};
	float score = 0;
	float distance = 0;
	int32_t kind = 0;
	int32_t source_priority = 5;
	bool shadow_enabled = false;
	bool ambient_only = false;
};

using ShadowLightTable = std::unordered_map<ShadowLightId, ShadowSelectionLight>;
using ShadowLightOrder = std::vector<ShadowLightId>;
using ShadowBuildFlags = std::unordered_map<ShadowLightId, bool>;

struct ShadowPassLight {
	ShadowLightId id = 0;
	ShadowLight light;
	float fade = 0;
};

struct ShadowPassLights {
	std::array<ShadowPassLight, 3> entries{};
	size_t count = 0;
};

struct ShadowFrameSelection {
	bool available = false;
	ShadowPassLights retained_pass; // Mode 1. The draw uses its first light.
	ShadowPassLights dynamic_pass; // Mode 0. The draw consumes this in reverse.
	ShadowLightId retained_builder_light = 0;
};

class ShadowLightSelection {
public:
	ShadowLightSelection() {
		for (auto &pass : history) {
			pass.reserve(3);
		}
		scratch.reserve(6);
	}

	// Call from the existing registered-light walk in its physical order.
	// The last qualifying light wins. A walk with no match retains the prior
	// identity, and physical removal explicitly clears it.
	void observe_registered_light(ShadowLightId id, const ShadowSelectionLight &source) {
		if (id != 0 && source.light.radius >= 1000.0f && !source.ambient_only) {
			diffuse_directional_id = id;
		}
	}

	// ordinary is the result of native illumination prioritization. cap is
	// the applied area value after transitions, not the saved preference.
	ShadowFrameSelection select_frame(const ShadowLightTable &lights, const ShadowLightOrder &ordinary,
			int cap, float delta, bool enabled = true) {
		ShadowFrameSelection frame;
		frame.retained_builder_light = retained_builder_id;
		if (cap < 1 || cap > 3 || !std::isfinite(delta) || delta < 0) {
			return frame;
		}
		frame.available = true;
		if (!enabled) {
			return frame;
		}

		prioritize(lights, ordinary);
		// RenderSinglePass 0x1400d111b then 0x1400d1135. Each call has its
		// own prior list, but both increment or reset the same light fades.
		update_pass(lights, static_pass, cap, delta);
		update_pass(lights, local_pass, cap, delta);
		frame.retained_pass = draw_list(lights, history[static_pass]);
		frame.dynamic_pass = draw_list(lights, history[local_pass]);
		return frame;
	}

	// BSPCreateStaticProjections supplies the full registration order to mode
	// 2. Its single result bypasses frame fade, range and cap. A finite kind-0
	// light can be selected here and then fail the retained geometry radius gate.
	ShadowLightId select_retained_builder(const ShadowLightTable &lights, const ShadowLightOrder &registered,
			const ShadowBuildFlags *build_flags = nullptr) {
		int32_t best_priority = 6;
		ShadowLightId winner = 0;
		for (const ShadowLightId id : registered) {
			const auto found = lights.find(id);
			if (id == 0 || found == lights.end()) {
				continue;
			}
			const auto &candidate = found->second;
			bool shadow_enabled = candidate.shadow_enabled;
			if (build_flags != nullptr) {
				const auto captured = build_flags->find(id);
				if (captured != build_flags->end()) shadow_enabled = captured->second;
			}
			if (shadow_enabled && !candidate.ambient_only && (candidate.light.radius >= 1000.0f || candidate.kind == 0)
					&& candidate.source_priority < best_priority) {
				best_priority = candidate.source_priority;
				winner = id;
			}
		}
		if (winner != 0) {
			retained_builder_id = winner;
		}
		return winner;
	}

	// Mirrors physical RemoveLight. The saved mode-2 identity is deliberately
	// retained, as it is only an identity comparison after removal.
	void remove_light(ShadowLightId id) {
		if (id == diffuse_directional_id) {
			diffuse_directional_id = 0;
		}
		for (auto &pass : history) {
			pass.erase(std::remove(pass.begin(), pass.end(), id), pass.end());
		}
		fades.erase(id);
	}

private:
	static constexpr size_t local_pass = 0;
	static constexpr size_t static_pass = 1;
	ShadowLightId diffuse_directional_id = 0;
	ShadowLightId retained_builder_id = 0;
	std::unordered_map<ShadowLightId, float> fades;
	std::array<ShadowLightOrder, 2> history;
	ShadowLightOrder ranked;
	ShadowLightOrder scratch;

	void prioritize(const ShadowLightTable &lights, const ShadowLightOrder &ordinary) {
		ranked.clear();
		const auto directional = lights.find(diffuse_directional_id);
		if (diffuse_directional_id != 0 && directional != lights.end() && directional->second.shadow_enabled) {
			ranked.push_back(diffuse_directional_id);
		}
		for (const ShadowLightId id : ordinary) {
			const auto found = lights.find(id);
			if (id == 0 || found == lights.end()) {
				continue;
			}
			const auto &candidate = found->second;
			if (candidate.shadow_enabled && !candidate.ambient_only
					&& (candidate.color[0] > 0.1f || candidate.color[1] > 0.1f || candidate.color[2] > 0.1f)) {
				ranked.push_back(id);
			}
		}
		// Same score-only comparison and underlying unstable large-array sort
		// as the original. Equal scores do not depend on numeric identities.
		particle_native_sort::sort(ranked, [&lights](ShadowLightId lhs, ShadowLightId rhs) {
			return lights.at(lhs).score < lights.at(rhs).score;
		});
	}

	void update_pass(const ShadowLightTable &lights, size_t pass, size_t cap, float delta) {
		const auto &old = history[pass];
		scratch.clear();
		for (const ShadowLightId id : ranked) {
			const auto &candidate = lights.at(id);
			if ((pass == static_pass && candidate.kind == 0) || candidate.distance > candidate.light.projection_radius()) {
				continue;
			}
			scratch.push_back(id);
			if (std::find(old.begin(), old.end(), id) == old.end()) {
				fades[id] = 0.0f;
			}
			if (pass == static_pass || scratch.size() == cap) {
				break;
			}
		}

		const float decrease = (2.0f * delta) / 0.3f;
		for (size_t index = 0; index < std::min(old.size(), cap); ++index) {
			const ShadowLightId id = old[index];
			if (lights.find(id) == lights.end() || std::find(scratch.begin(), scratch.end(), id) != scratch.end()) {
				continue;
			}
			float &fade = fades.at(id);
			fade = std::max(fade - decrease, 0.0f);
			if (fade > 0.0f) {
				scratch.insert(scratch.begin(), id);
			}
		}
		if (scratch.size() > cap) {
			scratch.resize(cap);
		}
		const float increase = delta / 0.3f;
		for (const ShadowLightId id : scratch) {
			float &fade = fades.at(id);
			fade = std::min(fade + increase, 1.0f);
		}
		history[pass] = scratch;
	}

	ShadowPassLights draw_list(const ShadowLightTable &lights, const ShadowLightOrder &order) const {
		ShadowPassLights draw;
		for (const ShadowLightId id : order) {
			draw.entries[draw.count++] = { id, lights.at(id).light, fades.at(id) };
		}
		return draw;
	}
};

} // namespace nwn_stock_shadow
