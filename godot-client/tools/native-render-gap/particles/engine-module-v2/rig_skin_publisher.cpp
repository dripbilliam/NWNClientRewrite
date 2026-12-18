#include "rig_skin_publisher.h"
#include "core/object/class_db.h"
#include "core/os/thread.h"
#include "scene/3d/node_3d.h"
#include "scene/3d/skeleton_3d.h"

namespace {
// Unsupported/custom shapes fall back before the first write. These checks
// do not substitute a pose, omit a setter, or change an animation clock.
const Variant *array_field(const Dictionary &p_record,const Variant &p_name) {
 const Variant *value=p_record.getptr(p_name);
 return value && value->get_type()==Variant::ARRAY ? value : nullptr;
}
Node3D *plain_node(const Variant &p_value) {
 if(p_value.get_type()!=Variant::OBJECT)return nullptr;
 Node3D *node=Object::cast_to<Node3D>(p_value.get_validated_object());
 if(!node||node->get_script_instance()||!node->is_effective_process_thread_group_main_thread())return nullptr;
 return node;
}
// Borrow these fields only until the first setter. Retain the bones separately
// while running the force callback, even if it replaces the skin Dictionary.
struct SkinFields {
 int64_t part;
 Skeleton3D *skeleton;
 const Variant *bones;
};
}

int64_t NwnRigSkinPublisher::abi_version(){return 2;}
void NwnRigSkinPublisher::resolve_rigid(int64_t p_index,PendingNode *p_nodes,Transform3D *p_matrices) {
 // Parents precede children. Thread the unresolved chain through scratch
 // instead of recursing (deep custom rigs) or allocating per palette slot.
 int64_t child=-1;
 while(p_index>=0&&p_nodes[p_index].parent!=RESOLVED){
  p_nodes[p_index].next=child;
  child=p_index;
  p_index=p_nodes[p_index].parent;
 }
 while(child>=0){
  PendingNode &node=p_nodes[child];
  Transform3D &matrix=p_matrices[child];
  // Same scale removal and operation order as Node3D::get_quaternion()
  // followed by Basis(rotation), then parent * local.
  matrix.basis=Basis(matrix.basis.get_rotation_quaternion());
  if(node.parent>=0)matrix=p_matrices[node.parent]*matrix;
  node.parent=RESOLVED;
  ++rigid_compositions;
  child=node.next;
 }
}
int64_t NwnRigSkinPublisher::continue_legacy(int64_t p_start,const Array &p_skins) {
 continuation_start=p_start;continuation_skins=p_skins;++continuations;return PARTIAL_FAILURE;
}
bool NwnRigSkinPublisher::configure(const Dictionary &p_entry) {
 if(configured||running||!Thread::is_main_thread()||sizeof(real_t)!=4)return false;
 // Do not put this owner back into p_entry: that would create a RefCounted /
 // Dictionary cycle. ModelRigs owns publishers in a separate id-keyed table.
 const Variant *nodes=array_field(p_entry,nodes_key);
 if(!nodes||!array_field(p_entry,parents_key)||!array_field(p_entry,skins_key))return false;
 const int64_t count=static_cast<Array>(*nodes).size();
 if(rigid.resize(count)!=OK||pending.resize(count)!=OK)return false;
 entry=p_entry;configured=true;return true;
}
// The first unprocessed row is the script continuation. Hold the original
// entry and outer Array like GDScript's for loop. Re-read the current nodes
// and row after every setter, including when a callback re-enters this method.
int64_t NwnRigSkinPublisher::sync_attachments(const Dictionary &p_entry,const Array &p_rows,double p_wearer_scale) {
 if(!Thread::is_main_thread()||sizeof(real_t)!=4)return 0;
 Ref<NwnRigSkinPublisher> keep_alive(this);
 const Dictionary owner=p_entry;
 const Array rows=p_rows;
 int64_t index=0;
 while(index<rows.size()){
  if(rows[index].get_type()!=Variant::DICTIONARY)break;
  const Dictionary row=rows[index];
  // A visibility change on an external reference can call user code before
  // the pose read. Leave the whole row and the remaining suffix to script.
  if(row.has(external_key))break;
  const Variant *values=array_field(owner,nodes_key);
  const Variant *item=row.getptr(node_key),*parent=row.getptr(anchor_key);
  const Variant *size=array_field(row,scale_key),*flags=row.getptr(flags_key);
  if(!values||!item||!parent||!size||item->get_type()!=Variant::INT||parent->get_type()!=Variant::INT||
     (flags&&flags->get_type()!=Variant::INT))break;
  const Array nodes=*values,components=*size;
  const int64_t held_idx=*item,anchor_idx=*parent;
  if(held_idx<0||held_idx>=nodes.size()||anchor_idx<0||anchor_idx>=nodes.size()||components.size()!=3)break;
  Node3D *held=plain_node(nodes[held_idx]),*anchor=plain_node(nodes[anchor_idx]);
  if(!held||!anchor||anchor->is_queued_for_deletion()||!held->is_inside_tree()||!anchor->is_inside_tree())break;
  Vector3 scale;
  for(int axis=0;axis<3;++axis){
   const Variant &value=components[axis];
   if(value.get_type()!=Variant::FLOAT&&value.get_type()!=Variant::INT)return index;
   scale[axis]=static_cast<real_t>(static_cast<double>(value));
  }
  if(p_wearer_scale!=1.0)scale*=static_cast<real_t>(p_wearer_scale);
  const Transform3D pose=anchor->get_global_transform();
  const Transform3D current=held->get_global_transform();
  const Basis &source=(flags&&int64_t(*flags)==3)?current.basis:pose.basis;
  const Quaternion rotation=source.orthonormalized().get_rotation_quaternion();
  const Transform3D target(Basis(rotation).scaled(scale),pose.origin);
  ++index;
  if(current!=target)held->set_global_transform(target);
 }
 return index;
}
int64_t NwnRigSkinPublisher::publish() {
 ++calls;
 if(running)return REENTRANT;
 if(continuation_start>=0){continuation_start=-1;continuation_skins=Array();}
 if(!configured||!Thread::is_main_thread()||sizeof(real_t)!=4){++fallbacks;return FALLBACK;}
 // A force_update callback may remove the last script-side reference. Match
 // the ordinary local entry's lifetime through this complete synchronous call.
 Ref<NwnRigSkinPublisher> keep_alive(this);
 running=true;
 struct RunningGuard{bool &running;~RunningGuard(){running=false;}}guard{running};
 const Variant *node_list=array_field(entry,nodes_key);
 const Variant *parent_list=array_field(entry,parents_key);
 const Variant *skin_list=array_field(entry,skins_key);
 if(!node_list||!parent_list||!skin_list){++fallbacks;return FALLBACK;}
 // Direct initialization shares the live arrays. Default construction and
 // assignment would allocate and immediately drop an empty owner for each.
 const Array nodes=*node_list,parents=*parent_list,skins=*skin_list;
 const int64_t count=nodes.size();
 if(parents.size()!=count){++fallbacks;return FALLBACK;}
 // Preflight all current inputs before the first Skeleton write. Node reads
 // and Transform3D arithmetic below call no script or user callback.
 if(pending.resize(count)!=OK||rigid.resize(count)!=OK){++fallbacks;return FALLBACK;}
 PendingNode *work=pending.ptrw();
 for(int64_t index=0;index<count;++index){
  Node3D *node=plain_node(nodes[index]);
  if(!node||parents[index].get_type()!=Variant::INT){++fallbacks;return FALLBACK;}
  const int64_t parent=parents[index];if(parent< -1||parent>=index){++fallbacks;return FALLBACK;}
  work[index].source=node;
  work[index].parent=parent;
 }
 const auto inspect_skin=[&](const Dictionary &p_skin,SkinFields &r_fields)->bool{
  const Variant *part=p_skin.getptr(part_key);
  if(!part||part->get_type()!=Variant::INT)return false;
  r_fields.part=*part;
  if(r_fields.part<0||r_fields.part>=count)return false;
  // The previous force can free a node without replacing the Variant.
  // Validate its current ObjectID generation before inspecting its type.
  const Variant *object=p_skin.getptr(skeleton_key);
  if(!object||object->get_type()!=Variant::OBJECT)return false;
  Skeleton3D *skeleton=Object::cast_to<Skeleton3D>(object->get_validated_object());
  if(!skeleton||skeleton->get_script_instance()||!skeleton->is_effective_process_thread_group_main_thread())return false;
  r_fields.skeleton=skeleton;
  r_fields.bones=array_field(p_skin,bones_key);
  if(!r_fields.bones)return false;
  const Array bones=*r_fields.bones;
  if(bones.size()>skeleton->get_bone_count())return false;
  for(int64_t slot=0;slot<bones.size();++slot){
   if(bones[slot].get_type()!=Variant::INT||static_cast<int64_t>(bones[slot])>=count)return false;
  }
  return true;
 };
 SkinFields first{};
 for(int64_t index=0;index<skins.size();++index){
  SkinFields scratch;
  if(skins[index].get_type()!=Variant::DICTIONARY||!inspect_skin(skins[index],index==0?first:scratch)){
   ++fallbacks;return FALLBACK;
  }
 }
 Transform3D *matrices=rigid.ptrw();
 for(int64_t index=0;index<count;++index){
  matrices[index]=work[index].source->get_transform();
  work[index].source=nullptr;
  ++node_reads;
 }
 // Match the live Array iteration. A force-update signal may replace/mutate a
 // later skin Dictionary or its bones; read it again at its actual boundary.
 for(int64_t skin_index=0;skin_index<skins.size();++skin_index){
  if(skins[skin_index].get_type()!=Variant::DICTIONARY)return continue_legacy(skin_index,skins);
  const Dictionary skin=skins[skin_index];
  // Only the first preflight is still valid. Later callbacks can replace
  // the next record, its skeleton, or even its bone list in place.
  SkinFields fields;
  if(skin_index==0)fields=first;
  else if(!inspect_skin(skin,fields))return continue_legacy(skin_index,skins);
  const int64_t part=fields.part;
  resolve_rigid(part,work,matrices);
  const Transform3D inverse=matrices[part].affine_inverse();
  Skeleton3D *skeleton=fields.skeleton;
  const Array bones=*fields.bones;
  const int64_t slots=bones.size();
  for(int64_t slot=0;slot<slots;++slot){
   const int64_t index=bones[slot];
   if(index>=0)resolve_rigid(index,work,matrices);
   const Transform3D transform=index<0?Transform3D():inverse*matrices[index];
   skeleton->set_bone_pose_position(int(slot),transform.origin);
   skeleton->set_bone_pose_rotation(int(slot),transform.basis.get_rotation_quaternion());
   skeleton->set_bone_pose_scale(int(slot),Vector3(1,1,1));
   ++bone_writes;
  }
  // Do not replace this with deferred publication or skip unchanged writes.
  // Force-update signals remain between skins, in the same order as before.
  skeleton->force_update_all_bone_transforms();++force_calls;
 }
 ++completed;return COMPLETE;
}
Dictionary NwnRigSkinPublisher::take_continuation() {
 Dictionary out;if(running||continuation_start<0)return out;
 // Only the uncommon after-force fallback allocates this detached matrix
 // Array. Later reentrant updates may reuse native scratch, never this copy.
 Array matrices;matrices.resize(rigid.size());
 PendingNode *work=pending.ptrw();
 Transform3D *snapshot=rigid.ptrw();
 for(int64_t index=0;index<rigid.size();++index){
  // A script continuation may remap any later skin to any original node.
  resolve_rigid(index,work,snapshot);
  matrices[index]=snapshot[index];
 }
 out["rigid"]=matrices;out["skins"]=continuation_skins;out["start"]=continuation_start;
 continuation_start=-1;continuation_skins=Array();return out;
}
Dictionary NwnRigSkinPublisher::inspect() const {
 Dictionary out;out["configured"]=configured;out["running"]=running;out["calls"]=calls;out["completed"]=completed;out["fallbacks"]=fallbacks;out["partial_failures"]=partial_failures;out["continuations"]=continuations;out["node_reads"]=node_reads;out["rigid_compositions"]=rigid_compositions;out["bone_writes"]=bone_writes;out["force_calls"]=force_calls;out["continuation_pending"]=continuation_start>=0;return out;
}
void NwnRigSkinPublisher::_bind_methods() {
 ClassDB::bind_static_method("NwnRigSkinPublisher",D_METHOD("abi_version"),&NwnRigSkinPublisher::abi_version);
 ClassDB::bind_method(D_METHOD("configure","entry"),&NwnRigSkinPublisher::configure);
 ClassDB::bind_method(D_METHOD("sync_attachments","entry","rows","wearer_scale"),&NwnRigSkinPublisher::sync_attachments);
 ClassDB::bind_method(D_METHOD("publish"),&NwnRigSkinPublisher::publish);
 ClassDB::bind_method(D_METHOD("take_continuation"),&NwnRigSkinPublisher::take_continuation);
 ClassDB::bind_method(D_METHOD("inspect"),&NwnRigSkinPublisher::inspect);
}
