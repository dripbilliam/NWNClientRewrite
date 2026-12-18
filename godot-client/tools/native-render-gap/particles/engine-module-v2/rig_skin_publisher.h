#pragma once
#include "core/object/ref_counted.h"
#include "core/math/transform_3d.h"
#include "core/variant/dictionary.h"
#include "core/variant/variant.h"
#include "core/variant/array.h"
#include "core/templates/vector.h"

class Node3D;

// Consumes the existing live ModelRigs entry after animation/manual/events and
// attachments. Scratch matrices are private; this owns no authoritative pose.
class NwnRigSkinPublisher : public RefCounted {
 GDCLASS(NwnRigSkinPublisher, RefCounted);
 Dictionary entry;
 // Keep field keys only. A live entry can replace any Array or Dictionary
 // in a callback, so no container or object lookup survives publication.
 const Variant node_key="node",anchor_key="anchor",external_key="external_anchor",flags_key="flags",scale_key="scale";
 const Variant nodes_key="nodes",parents_key="parents",skins_key="skins";
 const Variant part_key="part",skeleton_key="skeleton",bones_key="bones";
 // Before the first signal, capture every current local matrix and parent.
 // Conversion to the rigid hierarchy is on demand within this publish only.
 struct PendingNode {
  Node3D *source=nullptr;
  int64_t parent=-1;
  int64_t next=-1;
 };
 Vector<PendingNode> pending;
 Vector<Transform3D> rigid;
 int64_t rigid_compositions=0;
 static constexpr int64_t RESOLVED=-2;
 void resolve_rigid(int64_t p_index,PendingNode *p_nodes,Transform3D *p_matrices);
 Array continuation_skins;
 int64_t continuation_start=-1;
 bool configured=false,running=false;
 int64_t calls=0,completed=0,fallbacks=0,partial_failures=0,continuations=0,node_reads=0,bone_writes=0,force_calls=0;
 int64_t continue_legacy(int64_t p_start,const Array &p_skins);
protected:
 static void _bind_methods();
public:
 enum Result : int64_t { COMPLETE=0, FALLBACK=1, PARTIAL_FAILURE=2, REENTRANT=3 };
 static int64_t abi_version();
 bool configure(const Dictionary &p_entry);
 int64_t publish();
 int64_t sync_attachments(const Dictionary &p_entry,const Array &p_rows,double p_wearer_scale);
 Dictionary take_continuation();
 Dictionary inspect() const;
};
