	// The existing engine owns this live child array. It is intentionally
	// unordered; removal exchanges the last child with the removed slot.
	// Never infer identity from slot, order, name or the authored parent.
	NwnRigCharacterBounds::resolve = +[](Node3D *p_actor, NwnRigCharacterBounds::Part *p_parts,
			int p_count, Node3D **r_current) -> int {
		int direct = 0;
		for (int i = 0; i < p_count; ++i) {
			auto &part = p_parts[i];
			// configure() proves every non-root parent precedes its child.
			Node3D *parent = i > 0 ? r_current[part.parent] : nullptr;
			if (parent && part.child_slot < parent->data.node3d_children.size()) {
				Node3D *child = parent->data.node3d_children[part.child_slot];
				// The parent has already proved strict descent from p_actor.
				// Test the current physical edge as well as the 3D cache.
				if (child && child->get_instance_id() == part.id && child->data.parent == parent &&
						child->get_parent() == parent && child->is_inside_tree() && !child->is_queued_for_deletion()) {
					r_current[i] = child;
					++direct;
					continue;
				}
			}
			// Root, non-3D intermediary, reparent, slot swap, or a cold edge.
			// An admitted reparent changes the live local transform, never
			// the ordered authored links used by the sphere merge.
			Node3D *node = ObjectDB::get_instance<Node3D>(part.id);
			if (!node || !p_actor->is_ancestor_of(node)) {
				// Preserve the extent of prior lazy reads on a failed visit.
				// The caller retries the original reverse traversal from scratch.
				return -1;
			}
			r_current[i] = node;
			part.child_slot = parent && node->data.parent == parent ? node->data.index_in_parent : UINT32_MAX;
		}
		return direct;
	};
