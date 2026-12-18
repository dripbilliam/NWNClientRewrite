#pragma once

#include "core/math/transform_3d.h"
#include "core/math/vector4.h"
#include "core/object/ref_counted.h"
#include "core/templates/vector.h"
#include "core/variant/array.h"

class Node3D;

// Immutable physical links and weak IDs for one character model binding.
// Admission and the five-visit counter remain owned by the Gob in script.
class NwnRigCharacterBounds : public RefCounted {
	GDCLASS(NwnRigCharacterBounds, RefCounted);

	struct Part {
		ObjectID id;
		uint32_t child_slot = UINT32_MAX; // Hint only. Verify child generation on every use.
		int first = 0, count = 0, parent = -1;
		Vector4 mesh = Vector4(0, 0, 0, -1);
		Vector4 local, posed;
		Transform3D previous;
		Quaternion rotation;
		bool children_changed = false;
	};
	// Only Node3D::_bind_methods installs this local engine hook. No method
	// is registered on Node3D and neither its layout nor headers change.
	friend class Node3D;
	using Resolve = int (*)(Node3D *, Part *, int, Node3D **);
	static Resolve resolve;
	Vector<Part> parts;
	Vector<int> links;
	bool complete = false;
	static Vector4 merge(const Vector4 &p_start, const Vector4 &p_end);
	static Vector3 rotate(const Quaternion &p_rotation, const Vector3 &p_native);

protected:
	static void _bind_methods();

public:
	bool configure(const Array &p_definitions, const Array &p_refs, bool p_character);
	Vector4 evaluate(Node3D *p_actor);
};
