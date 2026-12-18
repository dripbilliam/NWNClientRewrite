#include "rig_character_bounds.h"
#include "core/object/class_db.h"
#include "core/os/thread.h"
#include "scene/3d/node_3d.h"
#include "core/os/os.h"
#include "core/string/print_string.h"

NwnRigCharacterBounds::Resolve NwnRigCharacterBounds::resolve = nullptr;

namespace {
struct BoundsOptions {
	bool live_tree = true;
	bool proof = false;
	BoundsOptions() {
		for (const String &arg : OS::get_singleton()->get_cmdline_user_args()) {
			if (arg == "--rig-tree-bounds=scalar") {
				live_tree = false;
			} else if (arg == "--rig-tree-bounds-proof") {
				proof = true;
			}
		}
	}
};
} // namespace

static_assert(sizeof(real_t) == 4 && sizeof(Transform3D) == 48 && sizeof(Vector4) == 16);

// Part 14008ef40 merges child into accumulator. TriMesh 14008f250
// then merges accumulator into mesh. Equal containment selects the end.
Vector4 NwnRigCharacterBounds::merge(const Vector4 &a, const Vector4 &b) {
	const float x = b.x - a.x, y = b.y - a.y, z = b.z - a.z;
	const float distance = Math::sqrt((x*x + y*y) + z*z);
	if (distance == 0 || distance + MIN(a.w, b.w) <= MAX(a.w, b.w)) {
		return a.w > b.w ? a : b;
	}
	const float left = a.w / distance, right = b.w / distance;
	const float t = ((1.0f - left) + right) * 0.5f;
	return Vector4(x*t + a.x, y*t + a.y, z*t + a.z, ((right + 1.0f) - t) * distance);
}

// 14022ae90 takes the live quaternion without a further normalization.
// The tree and mesh centers use NWN axes, while q is the Godot pose.
Vector3 NwnRigCharacterBounds::rotate(const Quaternion &q, const Vector3 &v) {
	const float w = q.w, x = q.x, y = -q.z, z = q.y;
	if (w == 1.0f || (x == 0 && y == 0 && z == 0)) {
		return v;
	}
	return Vector3(
			(1.0f - 2.0f*(z*z+y*y))*v.x + 2.0f*(x*y-w*z)*v.y + 2.0f*(w*y+x*z)*v.z,
			2.0f*(x*y+w*z)*v.x + (1.0f - 2.0f*(z*z+x*x))*v.y + 2.0f*(y*z-w*x)*v.z,
			2.0f*(x*z-w*y)*v.x + 2.0f*(w*x+z*y)*v.y + (1.0f - 2.0f*(y*y+x*x))*v.z);
}

bool NwnRigCharacterBounds::configure(const Array &p_definitions, const Array &p_refs, bool p_character) {
	const int count = p_definitions.size();
	if (!p_character || !parts.is_empty() || !Thread::is_main_thread() ||
			count < 1 || count > 1000000 || count != p_refs.size()) {
		return false;
	}
	Vector<Part> records;
	Vector<int> children;
	if (records.resize(count) != OK || children.resize(count - 1) != OK) {
		return false;
	}
	int cursor = 0;
	Part *entries = records.ptrw();
	int *edges = children.ptrw();
	for (int i = 0; i < count; ++i) {
		if (p_refs[i].get_type() != Variant::OBJECT || p_definitions[i].get_type() != Variant::DICTIONARY) {
			return false;
		}
		WeakRef *ref = Object::cast_to<WeakRef>(p_refs[i].get_validated_object());
		if (!ref) {
			return false;
		}
		const Variant target = ref->get_ref();
		if (target.get_type() != Variant::OBJECT) {
			return false;
		}
		Node3D *node = Object::cast_to<Node3D>(target.get_validated_object());
		const Dictionary definition = p_definitions[i];
		const Variant *list = definition.getptr("children"), *mesh = definition.getptr("mesh");
		if (!node || !list || list->get_type() != Variant::ARRAY ||
				!mesh || mesh->get_type() != Variant::DICTIONARY) {
			return false;
		}
		Part &part = entries[i];
		part.id = node->get_instance_id();
		const Array child_indices = *list;
		part.first = cursor;
		part.count = child_indices.size();
		if (part.count > count - 1 - cursor) {
			return false;
		}
		for (int j = 0; j < part.count; ++j) {
			if (child_indices[j].get_type() != Variant::INT) {
				return false;
			}
			const int64_t child = child_indices[j];
			if (child <= i || child >= count || entries[child].parent != -1) {
				return false;
			}
			entries[child].parent = i;
			edges[cursor++] = int(child);
		}
		const Dictionary shape = *mesh;
		if (!shape.is_empty()) {
			const Variant *center = shape.getptr("center"), *radius = shape.getptr("radius");
			if (!center || !radius || center->get_type() != Variant::VECTOR3 ||
					(radius->get_type() != Variant::FLOAT && radius->get_type() != Variant::INT)) {
				return false;
			}
			const Vector3 v = *center;
			part.mesh = Vector4(v.x, v.y, v.z, float(*radius));
			if (!part.mesh.is_finite() || part.mesh.w < 0) {
				return false;
			}
		}
	}
	if (cursor != count - 1) {
		return false;
	}
	parts = records;
	links = children;
	return true;
}

Vector4 NwnRigCharacterBounds::evaluate(Node3D *p_actor) {
	const Vector4 invalid(0, 0, 0, -1);
	if (!p_actor || !Thread::is_main_thread() || parts.is_empty()) {
		return invalid;
	}
	// A rejected visit may have modified children. The next successful
	// visit must rebuild all local spheres before trusting them again.
	const bool warm = complete;
	complete = false;
	Part *entries = parts.ptrw();
	const int *edges = links.ptr();
	static const BoundsOptions options;
	constexpr int max_parts = 256;
	// Scratch belongs to this call only. There is no signal, virtual Part
	// accessor or script invocation between resolution and the last getter.
	Node3D *current[max_parts];
	const int count = parts.size();
	const int direct = options.live_tree && resolve && count <= max_parts && p_actor->is_inside_tree() &&
			!p_actor->is_queued_for_deletion() ? resolve(p_actor, entries, count, current) : -1;
	for (int i = parts.size() - 1; i >= 0; --i) {
		Part &part = entries[i];
		Node3D *node;
		if (direct >= 0) {
			node = current[i];
		} else {
			node = ObjectDB::get_instance<Node3D>(part.id);
			if (!node || !p_actor->is_ancestor_of(node)) {
				return invalid;
			}
		}
		const Vector3 scale = node->get_scale();
		if (scale != Vector3(1, 1, 1) && !(Math::abs(scale.x - 1.0f) < 0.00001f &&
				Math::abs(scale.y - 1.0f) < 0.00001f && Math::abs(scale.z - 1.0f) < 0.00001f)) {
			return invalid;
		}
		const bool rebuild = !warm || part.children_changed;
		const bool rotated = warm && (part.local.x != 0 || part.local.y != 0 || part.local.z != 0);
		part.children_changed = false;
		if (rebuild) {
			Vector4 s;
			for (int j = 0; j < part.count; ++j) {
				s = merge(entries[edges[part.first + j]].posed, s);
			}
			if (part.mesh.w >= 0) {
				s = merge(s, part.mesh);
			}
			part.local = s;
		}
		Vector3 center(part.local.x, part.local.y, part.local.z);
		Vector3 origin;
		if (i != 0 && center != Vector3()) {
			const Transform3D pose = node->get_transform();
			const bool same_basis = rotated && !memcmp(&pose.basis, &part.previous.basis, sizeof(Basis));
			if (!rebuild && same_basis && !memcmp(&pose.origin, &part.previous.origin, sizeof(Vector3))) {
				continue;
			}
			if (!same_basis) {
				const Quaternion q = pose.basis.get_rotation_quaternion();
				if (!q.is_finite()) {
					return invalid;
				}
				part.rotation = q;
			}
			part.previous = pose;
			origin = pose.origin;
			center = rotate(part.rotation, center);
		} else {
			// Gob::GetMinimumSphere adds the root translation only.
			origin = node->get_position();
			if (!rebuild && !memcmp(&origin, &part.previous.origin, sizeof(Vector3))) {
				continue;
			}
			part.previous.origin = origin;
		}
		const Vector4 result(center.x + origin.x, center.y - origin.z, center.z + origin.y, part.local.w);
		if (!result.is_finite()) {
			return invalid;
		}
		if (i && (!warm || memcmp(&result, &part.posed, sizeof(result)))) {
			entries[part.parent].children_changed = true;
		}
		part.posed = result;
	}
	complete = true;
	const Vector4 result = entries[0].posed;
	if (options.proof && (direct > 0 || !options.live_tree)) {
		// An unhinted cold visit resolves every Part. In live mode wait
		// for the first actual child hit; off-tree checks cannot claim it.
		static bool reported = false;
		if (!reported) {
			reported = true;
			const int hits = MAX(direct, 0);
			print_line("RIG TREE BOUNDS mode=", options.live_tree ? "tree" : "scalar",
					" parts=", count, " direct=", hits, " checked=", count - hits);
		}
	}
	return result;
}

void NwnRigCharacterBounds::_bind_methods() {
	ClassDB::bind_method(D_METHOD("configure", "definitions", "refs", "character"), &NwnRigCharacterBounds::configure);
	ClassDB::bind_method(D_METHOD("evaluate", "actor"), &NwnRigCharacterBounds::evaluate);
}
