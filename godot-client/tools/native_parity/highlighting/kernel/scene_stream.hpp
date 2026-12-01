// Retains one scene pass's membership and render buffers. Object IDs are
// resolved on the scene thread for each submission, never held as pointers.
GDExtensionInterfaceClassdbConstructObject3 construct_object;
GDExtensionInterfaceObjectSetInstance set_instance;
GDExtensionInterfaceGlobalGetSingleton global_singleton;
GDExtensionMethodBindPtr upload_vertices, upload_attributes, postinitialize, get_property;
bool stream_registered=false;

class StreamBytes {
 alignas(8) uint8_t raw_[16];
public:
 StreamBytes() { get_constructor(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, 0)(raw_, nullptr); }
 ~StreamBytes() { get_destructor(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY)(raw_); }
 StreamBytes(const StreamBytes&) = delete;
 void resize(int64_t size) {
  const GDExtensionConstTypePtr args[] = {&size};
  GDExtensionInt status=0;
  byte_resize(raw_, args, &status, 1);
  if (status) throw std::runtime_error("Unable to allocate the native highlight stream");
 }
 uint8_t* data() { return bytes_mutable(raw_, 0); }
 GDExtensionConstTypePtr ptr() const { return raw_; }
 Var capture() const { return Var::type(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, raw_); }
};

GDExtensionObjectPtr stream_node(uint64_t id) {
 const auto object=instance_from_id(id);
 const auto node=object ? cast_object(object,node3d_tag) : nullptr;
 if (!node) return nullptr;
 GDExtensionBool queued=0, inside=0;
 ptrcall(is_queued,node,nullptr,&queued);
 ptrcall(is_inside_tree,node,nullptr,&inside);
 return inside && !queued ? node : nullptr;
}

bool belongs_to(GDExtensionObjectPtr part, GDExtensionObjectPtr owner) {
 if (!part || !owner) return false;
 if (is_ancestor_of) {
  // Both Nodes were resolved for this submission. Compare their current
  // ancestry in the engine with one bound call instead of one per parent.
  const GDExtensionConstTypePtr args[]={&part};
  GDExtensionBool contains=0;
  ptrcall(is_ancestor_of,owner,args,&contains);
  return contains;
 }
 while (part) {
  GDExtensionObjectPtr parent=nullptr;
  ptrcall(get_parent,part,nullptr,&parent);
  if (parent==owner) return true;
  part=parent;
 }
 return false;
}

// Check live object state once per owner, even when several of its models glow.
struct HighlightOwner {
 uint64_t id;
 Var scope;
 bool checks_retired;
 GDExtensionObjectPtr live=nullptr;
 std::array<float,6> clip_box{};
 bool can_clip=false;
 bool clipped=false;
 Transform last_clip_pose{};
 bool clip_pose_cached=false;

 GDExtensionObjectPtr resolve(const Name& scope_key, const Name& retired_key) const {
  const auto owner=stream_node(id);
  if (!owner || get_type(scope.raw)==GDEXTENSION_VARIANT_TYPE_NIL) return owner;
  if (checks_retired) {
   const GDExtensionConstTypePtr args[]={retired_key.raw};
   Var retired;
   ptrcall(get_property,owner,args,retired.raw);
   if (input_bool(retired.raw,true)) return nullptr;
  }
  const auto actual=read_meta(owner,scope_key,scope);
  Var equal;
  destroy(equal.raw);
  GDExtensionBool valid=0;
  evaluate(GDEXTENSION_VARIANT_OP_EQUAL,actual.raw,scope.raw,equal.raw,&valid);
  return valid && input_bool(equal.raw,true) ? owner : nullptr;
 }
};

template<bool enabled>
struct HighlightPassTimings {
 using Clock=std::chrono::steady_clock;
 Clock::time_point previous{};
 std::array<std::pair<const char*,int64_t>,5> spans{};
 size_t count=0;

 HighlightPassTimings() {
  if constexpr(enabled) previous=Clock::now();
 }
 void mark(const char* name) {
  if constexpr(enabled) {
   const auto now=Clock::now();
   spans[count++]={name,std::chrono::duration_cast<std::chrono::nanoseconds>(now-previous).count()};
   previous=now;
  }
 }
 void write(Var& out) const {
  if constexpr(enabled) {
   auto values=Var::dictionary();
   for(size_t i=0;i<count;++i) {
    const double milliseconds=static_cast<double>(spans[i].second)/1000000.0;
    put(values,spans[i].first,Var::type(GDEXTENSION_VARIANT_TYPE_FLOAT,&milliseconds));
   }
   put(out,"timing_ms",values);
  }
 }
};

class HighlightStream {
 struct SurfacePart {
  uint64_t id;
  size_t model;
  std::array<float,6> shape;
  bool written=false;
  uint8_t invalid_shape=0;
 };
 struct Model {
  size_t owner;
  std::array<float,4> color{};
  float alpha=0;
  bool enabled=false;
 };
 static constexpr int64_t position_bytes_per_part=18*12;
 static constexpr int64_t color_bytes_per_part=18*4;
 std::vector<SurfacePart> parts_;
 std::vector<Model> models_;
 std::vector<HighlightOwner> owners_;
 std::unique_ptr<StreamBytes> positions_, attributes_;
 uint64_t mesh_=0;
 struct PoseRow {
  std::array<float,24> input{};
  Transform local_pose{};
 };
 std::vector<PoseRow> pose_rows_;
 std::unique_ptr<StreamBytes> pose_bytes_;
 std::array<float,6> conservative_bounds_{};
 size_t pose_available_=0;
 bool pose_invalid_=true;
 nwn_highlight::ClipFrustum last_clip_frustum_{};

 struct SceneBorrow {
  std::vector<HighlightOwner>& owners;
  ~SceneBorrow() { for (auto& owner:owners) owner.live=nullptr; }
 };

 void resolve_models(const Raw& alphas, const Raw& colors, const Raw& enabled) {
  const auto models=static_cast<int64_t>(models_.size());
  if (alphas.size()!=models || colors.size()!=models || enabled.size()!=models)
   throw std::runtime_error("Invalid highlight model state");
  const Name scope_key("native_selection_scope"), retired_key("retired");
  for (auto& owner:owners_) owner.live=owner.resolve(scope_key,retired_key);
  for (int64_t i=0;i<models;++i) {
   auto& model=models_[static_cast<size_t>(i)];
   model.enabled=*bytes_read(enabled.raw,i) && owners_[model.owner].live;
   if (!model.enabled) continue;
   model.alpha=*floats_read(alphas.raw,i);
   std::memcpy(model.color.data(),colors_read(colors.raw,i),sizeof(model.color));
  }
 }

 static float validate_pose(const Transform& p) {
  using namespace nwn_highlight;
  for (const float v:p) if (!std::isfinite(v)) return 0;
  const V3 x{p[0],p[3],p[6]}, y{p[1],p[4],p[7]}, z{p[2],p[5],p[8]};
  const float scale=std::sqrt(dot(x,x));
  if (scale<0.0000001f || std::abs(std::sqrt(dot(y,y))-scale)>scale*0.00001f ||
      std::abs(std::sqrt(dot(z,z))-scale)>scale*0.00001f) return 0;
  if (std::abs(dot(x,y))>scale*scale*0.00001f || std::abs(dot(x,z))>scale*scale*0.00001f ||
      std::abs(dot(y,z))>scale*scale*0.00001f) return 0;
  return dot(x,cross(y,z))<0 ? -scale : scale;
 }

 // Return false only when the old row still represents the current draw.
 bool read_pose_row(const SurfacePart& part, const PoseRow* previous, PoseRow& row, size_t* pose_reads) {
  const auto& model=models_[part.model];
  const auto owner=owners_[model.owner].live;
  const auto node=model.enabled ? stream_node(part.id) : nullptr;
  if (!node || !belongs_to(node,owner) || !std::isfinite(model.alpha)) return true;
  Transform pose;
  ptrcall(get_transform,node,nullptr,pose.data());
  if (pose_reads) ++*pose_reads;
  if (previous && previous->input[19] &&
      std::memcmp(previous->local_pose.data(),pose.data(),sizeof(pose))==0 &&
      std::memcmp(previous->input.data()+20,model.color.data(),3*sizeof(float))==0 &&
      std::memcmp(previous->input.data()+23,&model.alpha,sizeof(float))==0) return false;
  const float scale=validate_pose(pose);
  if (!scale) return true;
  for (size_t axis=0;axis<3;++axis) {
   if (part.invalid_shape & (1u<<axis)) return true;
   if (!std::isfinite(model.color[axis])) return true;
   const float tint=model.alpha<0.4f ? model.color[axis]*(model.alpha/0.4f) : model.color[axis];
   if (!std::isfinite(tint) || std::fabs(tint)>1000000.0f)
    throw std::runtime_error("Highlight tint outside the retained GPU domain");
  }
  row.local_pose=pose;
  row.input={pose[0],pose[1],pose[2],part.shape[0],
    pose[3],pose[4],pose[5],part.shape[1],
    pose[6],pose[7],pose[8],part.shape[2],
    pose[9],pose[10],pose[11],scale,
    part.shape[3],part.shape[4],part.shape[5],1,
    model.color[0],model.color[1],model.color[2],model.alpha};
  return true;
 }

 void update_pose_bounds() {
  using namespace nwn_highlight;
  V3 lo{},hi{};
  size_t available=0;
  for (const auto& row : pose_rows_) {
   if (!row.input[19]) continue;
   const auto& words=row.input;
   const V3 minimum{words[3],words[7],words[11]}, maximum{words[16],words[17],words[18]};
   const auto center=transform(row.local_pose,to_godot(mul(add(minimum,maximum),0.5f)));
   const auto half=mul(sub(maximum,minimum),0.5f*3.0f);
   const V3 span{std::fabs(words[0])*half.x+std::fabs(words[1])*half.z+std::fabs(words[2])*half.y+0.002f,
     std::fabs(words[4])*half.x+std::fabs(words[5])*half.z+std::fabs(words[6])*half.y+0.002f,
     std::fabs(words[8])*half.x+std::fabs(words[9])*half.z+std::fabs(words[10])*half.y+0.002f};
   const auto low=sub(center,span), high=add(center,span);
   if (!available++) { lo=low; hi=high; }
   else {
    lo={std::min(lo.x,low.x),std::min(lo.y,low.y),std::min(lo.z,low.z)};
    hi={std::max(hi.x,high.x),std::max(hi.y,high.y),std::max(hi.z,high.z)};
   }
  }
  const auto size=sub(hi,lo);
  conservative_bounds_={lo.x,lo.y,lo.z,size.x,size.y,size.z};
  pose_available_=available;
 }

 static nwn_highlight::ClipFrustum read_clip_frustum(GDExtensionConstVariantPtr words,float pulse) {
  const Raw data(words,GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY);
  nwn_highlight::ClipFrustum frustum;
  if (data.size()!=24 || pulse>3.0f || pulse<=0.0f) return frustum;
  frustum.enabled=true;
  for(size_t i=0;i<frustum.planes.size();++i) {
   auto& plane=frustum.planes[i];
   std::copy_n(floats_read(data.raw,4*i),4,plane.begin());
   const nwn_highlight::V3 normal{plane[0],plane[1],plane[2]};
   const auto square=nwn_highlight::dot(normal,normal);
   if (!std::isfinite(square) || square<0.999f || square>1.001f || !std::isfinite(plane[3]))
    frustum.enabled=false;
  }
  return frustum;
 }

 size_t clip_static_groups(const nwn_highlight::ClipFrustum& clip, size_t* reused_clips) {
  using namespace nwn_highlight;
  const bool same_frustum=clip.enabled && last_clip_frustum_.enabled &&
    std::memcmp(clip.planes.data(),last_clip_frustum_.planes.data(),sizeof(clip.planes))==0;
  size_t clipped=0;
  for(auto& owner:owners_) {
   if(!clip.enabled || !owner.live || !owner.can_clip) {
    owner.clipped=false;
    owner.clip_pose_cached=false;
    continue;
   }
   Transform transform;
   ptrcall(get_transform,owner.live,nullptr,transform.data());
   if (same_frustum && owner.clip_pose_cached &&
       std::memcmp(owner.last_clip_pose.data(),transform.data(),sizeof(transform))==0) {
    if (reused_clips) ++*reused_clips;
   } else {
    owner.clipped=false;
    if (validate_pose(transform)) {
     const auto& box=owner.clip_box;
     const V3 half{box[3]*0.5f,box[4]*0.5f,box[5]*0.5f};
     owner.clipped=clip.excludes_box(transform,add(V3{box[0],box[1],box[2]},half),half);
    }
    owner.last_clip_pose=transform;
    owner.clip_pose_cached=true;
   }
   if (owner.clipped) ++clipped;
  }
  last_clip_frustum_=clip;
  return clipped;
 }

public:
 Var configure(const GDExtensionConstVariantPtr* args) {
  const Raw shapes(args[0],GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY);
  const Raw bindings(args[1],GDEXTENSION_VARIANT_TYPE_PACKED_INT64_ARRAY);
  if (get_type(args[2])!=GDEXTENSION_VARIANT_TYPE_RID)
   throw std::runtime_error("Highlight stream requires a mesh RID");
  if (get_type(args[3])!=GDEXTENSION_VARIANT_TYPE_DICTIONARY)
   throw std::runtime_error("Highlight stream requires owner rules");
  const int64_t count=shapes.size()/6;
  if (count<0 || count>65536 || shapes.size()!=count*6 || bindings.size()!=count*3)
   throw std::runtime_error("Invalid retained highlight Part layout");
  uint64_t mesh=0;
  to[GDEXTENSION_VARIANT_TYPE_RID](&mesh,const_cast<void*>(args[2]));
  std::vector<SurfacePart> parts;
  std::vector<Model> models;
  std::vector<HighlightOwner> owners;
  std::unordered_map<uint64_t,size_t> owner_indices;
  parts.reserve(static_cast<size_t>(count));
  for (int64_t i=0;i<count;++i) {
   const auto id=static_cast<uint64_t>(*integers_read(bindings.raw,i*3));
   const auto owner=static_cast<uint64_t>(*integers_read(bindings.raw,i*3+1));
   const auto model=*integers_read(bindings.raw,i*3+2);
   if (!id || !owner || model<0 || static_cast<size_t>(model)>models.size())
    throw std::runtime_error("Invalid retained highlight model ordering");
   if (static_cast<size_t>(model)==models.size()) {
    const auto [slot, inserted]=owner_indices.try_emplace(owner,owners.size());
    if (inserted) {
     const auto rule_value=read_key(args[3],Var::integer(static_cast<int64_t>(owner)));
     if (get_type(rule_value.raw)==GDEXTENSION_VARIANT_TYPE_NIL) owners.push_back({owner,Var(),false});
     else {
      const Raw rule(rule_value.raw,GDEXTENSION_VARIANT_TYPE_ARRAY);
      if (rule.size()!=2) throw std::runtime_error("Invalid highlight owner rule");
      owners.push_back({owner,Var(field(rule,0,GDEXTENSION_VARIANT_TYPE_ARRAY)),
       input_bool(field(rule,1,GDEXTENSION_VARIANT_TYPE_BOOL),true)});
     }
    }
    models.push_back({slot->second});
   }
   if (owners[models[static_cast<size_t>(model)].owner].id!=owner)
    throw std::runtime_error("Highlight model parts have inconsistent owners");
   SurfacePart part{id,static_cast<size_t>(model),{}};
   std::copy_n(floats_read(shapes.raw,i*6),6,part.shape.begin());
   for (size_t axis=0;axis<3;++axis) {
    if (!std::isfinite(part.shape[axis]) || !std::isfinite(part.shape[axis+3]) ||
        part.shape[axis]>part.shape[axis+3]) part.invalid_shape|=static_cast<uint8_t>(1u<<axis);
   }
   parts.push_back(part);
  }
  if (positions_ && attributes_ && parts.size()==parts_.size()) {
   for (size_t i=0;i<parts.size();++i) parts[i].written=parts_[i].written;
  } else {
   auto positions=std::make_unique<StreamBytes>(),attributes=std::make_unique<StreamBytes>();
   positions->resize(count*position_bytes_per_part);
   attributes->resize(count*color_bytes_per_part);
   if (count>0) {
    std::memset(positions->data(),0,static_cast<size_t>(count*position_bytes_per_part));
    std::memset(attributes->data(),0,static_cast<size_t>(count*color_bytes_per_part));
   }
   positions_=std::move(positions);
   attributes_=std::move(attributes);
  }
  parts_=std::move(parts);
  models_=std::move(models);
  owners_=std::move(owners);
  mesh_=mesh;
  pose_invalid_=true;
  auto out=Var::dictionary();
  put(out,"ready",Var::boolean(true));
  return out;
 }

 template<bool profile=false,bool use_frustum=false>
 Var submit(const GDExtensionConstVariantPtr* args) {
  HighlightPassTimings<profile> timings;
  if (!positions_ || !attributes_ || get_type(args[0])!=GDEXTENSION_VARIANT_TYPE_VECTOR3)
   throw std::runtime_error("Highlight stream has no scene configuration");
  nwn_highlight::V3 camera;
  to[GDEXTENSION_VARIANT_TYPE_VECTOR3](&camera,const_cast<void*>(args[0]));
  const float pulse=scalar(args[1]), intensity=scalar(args[2]);
  const Raw alphas(args[3],GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY);
  const Raw colors(args[4],GDEXTENSION_VARIANT_TYPE_PACKED_COLOR_ARRAY);
  const Raw enabled(args[5],GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY);
  const auto models=static_cast<int64_t>(models_.size());
  if (alphas.size()!=models || colors.size()!=models || enabled.size()!=models ||
    !nwn_highlight::finite(camera) || !std::isfinite(pulse) || pulse<=0 ||
    !std::isfinite(intensity) || intensity<0)
   throw std::runtime_error("Invalid highlight scene or display state");
  SceneBorrow scene_borrow{owners_};
  resolve_models(alphas,colors,enabled);
  timings.mark("selection_cpu_model_resolve");

  nwn_highlight::FrameExtent frame;
  nwn_highlight::ClipFrustum frustum;
  size_t culled=0;
  if constexpr(use_frustum) frustum=read_clip_frustum(args[6],pulse);
  if (!parts_.empty()) {
   auto* positions=positions_->data();
   auto* attributes=attributes_->data();
   for (size_t i=0;i<parts_.size();++i) {
    auto& row=parts_[i];
    const auto& model=models_[row.model];
    const auto owner=owners_[model.owner].live;
    const auto node=model.enabled ? stream_node(row.id) : nullptr;
    const bool previously_written=row.written;
    // A failed emission may have touched part of this row.
    row.written=true;
    bool written=false,clipped=false;
    if (node && belongs_to(node,owner)) {
     nwn_highlight::Part part;
     part.shape=row.shape;
     part.alpha=model.alpha;
     part.color=model.color;
     ptrcall(get_transform,node,nullptr,part.pose.data());
     if constexpr(use_frustum)
      written=nwn_highlight::emit<4>(part,camera,pulse,intensity,i,positions,attributes,frame,&frustum,&clipped);
     else written=nwn_highlight::emit<4>(part,camera,pulse,intensity,i,positions,attributes,frame);
    }
    if (written) ++frame.available;
    else {
     if (clipped) ++culled;
     else ++frame.unavailable;
     if (previously_written) {
      std::memset(positions+i*position_bytes_per_part,0,position_bytes_per_part);
      std::memset(attributes+i*color_bytes_per_part,0,color_bytes_per_part);
     }
    }
    row.written=written;
   }
   timings.mark("selection_cpu_geometry_emit");
   if (mesh_ && frame.bounds) {
    const Name server_name("RenderingServer");
    const auto server=global_singleton(server_name.raw);
    if (!server) throw std::runtime_error("Highlight rendering server unavailable");
    const int64_t zero=0;
    const GDExtensionConstTypePtr vertex_args[]={&mesh_,&zero,&zero,positions_->ptr()};
    const GDExtensionConstTypePtr attribute_args[]={&mesh_,&zero,&zero,attributes_->ptr()};
    ptrcall(upload_vertices,server,vertex_args,nullptr);
    ptrcall(upload_attributes,server,attribute_args,nullptr);
   }
  }
  timings.mark("selection_cpu_mesh_upload");
  const std::array<float,6> bounds{frame.minimum.x,frame.minimum.y,frame.minimum.z,
   frame.maximum.x-frame.minimum.x,frame.maximum.y-frame.minimum.y,frame.maximum.z-frame.minimum.z};
  auto out=Var::dictionary();
  put(out,"bounds",Var::type(GDEXTENSION_VARIANT_TYPE_AABB,bounds.data()));
  put(out,"has_bounds",Var::boolean(frame.bounds));
  put(out,"available_parts",Var::integer(frame.available+culled));
  put(out,"unavailable_parts",Var::integer(frame.unavailable));
  put(out,"attribute_upload_bytes",Var::integer(mesh_ && frame.bounds ? parts_.size()*color_bytes_per_part : 0));
  if constexpr(use_frustum) {
   put(out,"culled_parts",Var::integer(culled));
   put(out,"frustum_active",Var::boolean(frustum.enabled));
  }
  timings.mark("selection_cpu_result_pack");
  timings.write(out);
  return out;
 }


 template<bool profile=false,bool static_clip=false>
 Var prepare_rows(const GDExtensionConstVariantPtr* args) {
  HighlightPassTimings<profile> timings;
  const Raw alphas(args[0],GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY);
  const Raw colors(args[1],GDEXTENSION_VARIANT_TYPE_PACKED_COLOR_ARRAY);
  const Raw enabled(args[2],GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY);
  SceneBorrow borrow{owners_};
  resolve_models(alphas,colors,enabled);
  timings.mark("selection_gpu_model_resolve");
  size_t changed=0,skipped_owners=0,skipped_parts=0,pose_reads=0,reused_pose_rows=0,reused_clips=0;
  if constexpr(static_clip)
   skipped_owners=clip_static_groups(read_clip_frustum(args[3],3.0f),profile ? &reused_clips : nullptr);
  if constexpr(static_clip) timings.mark("selection_gpu_owner_clip");
  const size_t height=(parts_.size()+127)/128;
  if (pose_invalid_) {
   pose_rows_.resize(parts_.size());
   if (height) {
    pose_bytes_=std::make_unique<StreamBytes>();
    pose_bytes_->resize(128*height*sizeof(PoseRow::input));
    std::memset(pose_bytes_->data(),0,128*height*sizeof(PoseRow::input));
   }
  }
  uint8_t* buffer=nullptr;
  for (size_t i=0;i<parts_.size();++i) {
   const auto& part=parts_[i];
   bool clipped=false;
   if constexpr(static_clip) {
    const auto& model=models_[part.model];
    clipped=model.enabled && owners_[model.owner].clipped;
    if (clipped) {
     ++skipped_parts;
     if (!pose_invalid_ && !pose_rows_[i].input[19]) continue;
    }
   }
   const PoseRow* previous=pose_invalid_ ? nullptr : &pose_rows_[i];
   PoseRow next;
   if (!clipped && !read_pose_row(part,previous,next,profile ? &pose_reads : nullptr)) {
    if constexpr(profile) ++reused_pose_rows;
    continue;
   }
   if (!pose_invalid_ && std::memcmp(next.input.data(),pose_rows_[i].input.data(),sizeof(next.input))==0) continue;
   pose_rows_[i]=next;
   if (!buffer) buffer=pose_bytes_->data();
   std::memcpy(buffer+i*sizeof(next.input),next.input.data(),sizeof(next.input));
   ++changed;
  }
  timings.mark("selection_gpu_pose_rows");
  if (changed || pose_invalid_) update_pose_bounds();
  timings.mark("selection_gpu_bounds");
  auto out=Var::dictionary();
  put(out,"bounds",Var::type(GDEXTENSION_VARIANT_TYPE_AABB,conservative_bounds_.data()));
  put(out,"has_bounds",Var::boolean(pose_available_>0));
  put(out,"available_parts",Var::integer(pose_available_+skipped_parts));
  put(out,"unavailable_parts",Var::integer(parts_.size()-pose_available_-skipped_parts));
  put(out,"attribute_upload_bytes",Var::integer(changed ? 128*height*sizeof(PoseRow::input) : 0));
  put(out,"changed_pose_rows",Var::integer(changed));
  if constexpr(profile) {
   put(out,"part_pose_reads",Var::integer(pose_reads));
   put(out,"reused_pose_rows",Var::integer(reused_pose_rows));
   if constexpr(static_clip) put(out,"reused_clip_groups",Var::integer(reused_clips));
  }
  if constexpr(static_clip) {
   put(out,"culled_owners",Var::integer(skipped_owners));
   put(out,"culled_parts",Var::integer(skipped_parts));
  }
  if (height && (changed || pose_invalid_)) put(out,"pose_texture",pose_bytes_->capture());
  pose_invalid_=false;
  timings.mark("selection_gpu_payload_pack");
  timings.write(out);
  return out;
 }
 Var configure_static_clips(const GDExtensionConstVariantPtr* args) {
  if(get_type(args[0])!=GDEXTENSION_VARIANT_TYPE_DICTIONARY)
   throw std::runtime_error("Invalid retained highlight groups");
  for(auto& owner:owners_) {
   owner.can_clip=false;
   owner.clipped=false;
   owner.clip_pose_cached=false;
   const auto value=read_key(args[0],Var::integer(static_cast<int64_t>(owner.id)));
   if (get_type(value.raw)!=GDEXTENSION_VARIANT_TYPE_AABB) continue;
   auto& box=owner.clip_box;
   to[GDEXTENSION_VARIANT_TYPE_AABB](box.data(),const_cast<void*>(static_cast<GDExtensionConstVariantPtr>(value.raw)));
   owner.can_clip=std::all_of(box.begin(),box.end(),[](float word){return std::isfinite(word);})
     && box[3]>=0 && box[4]>=0 && box[5]>=0;
  }
  return Var::dictionary();
 }

 Var invalidate_static_clip(const GDExtensionConstVariantPtr* args) {
  int64_t id=0;
  if(get_type(args[0])!=GDEXTENSION_VARIANT_TYPE_INT)
   throw std::runtime_error("Invalid retained highlight owner ID");
  to[GDEXTENSION_VARIANT_TYPE_INT](&id,const_cast<void*>(args[0]));
  for(auto& owner:owners_) if(owner.id==static_cast<uint64_t>(id)) {
   owner.can_clip=false;
   owner.clipped=false;
   owner.clip_pose_cached=false;
   break;
  }
  return Var::dictionary();
 }

 Var capture() const {
  auto out=Var::dictionary();
  if (positions_ && attributes_) {
   put(out,"positions",positions_->capture());
   put(out,"attributes",attributes_->capture());
  }
  return out;
 }
};

GDExtensionObjectPtr make_stream(void*,GDExtensionBool notify) {
 const Name base("RefCounted"), name("NwnHighlightStream");
 const auto object=construct_object(base.raw);
 if (!object) return nullptr;
 set_instance(object,name.raw,new HighlightStream);
 if (notify) {
  const int64_t what=0;
  const GDExtensionBool reversed=0;
  const GDExtensionConstTypePtr args[]={&what,&reversed};
  ptrcall(postinitialize,object,args,nullptr);
 }
 return object;
}

void free_stream(void*,GDExtensionClassInstancePtr instance) {
 delete static_cast<HighlightStream*>(instance);
}

enum class StreamOperation { configure, submit, submit_profiled, submit_clipped, submit_clipped_profiled, prepare_rows, prepare_rows_profiled, prepare_rows_clipped, prepare_rows_clipped_profiled, configure_static_clips, invalidate_static_clip, capture };

template<StreamOperation operation>
void call_stream(void*,GDExtensionClassInstancePtr instance,const GDExtensionConstVariantPtr* args,
 GDExtensionInt count,GDExtensionVariantPtr result,GDExtensionCallError* error) {
 error->error=GDEXTENSION_CALL_OK;
 try {
  if (std::this_thread::get_id()!=scene_thread)
   throw std::runtime_error("Highlight stream requires the scene thread");
  constexpr bool clipped=operation==StreamOperation::submit_clipped || operation==StreamOperation::submit_clipped_profiled;
  constexpr bool cpu=operation==StreamOperation::submit || operation==StreamOperation::submit_profiled || clipped;
  constexpr bool gpu_clipped=operation==StreamOperation::prepare_rows_clipped || operation==StreamOperation::prepare_rows_clipped_profiled;
  constexpr bool gpu=operation==StreamOperation::prepare_rows || operation==StreamOperation::prepare_rows_profiled || gpu_clipped;
  constexpr bool configuring_clips=operation==StreamOperation::configure_static_clips;
  constexpr bool invalidating=operation==StreamOperation::invalidate_static_clip;
  constexpr int arguments=operation==StreamOperation::configure || gpu_clipped ? 4 : clipped ? 7 : cpu ? 6 : gpu ? 3 : (invalidating || configuring_clips) ? 1 : 0;
  if (count!=arguments)
   throw std::runtime_error("Unexpected highlight stream argument count");
  auto& stream=*static_cast<HighlightStream*>(instance);
  if constexpr (operation==StreamOperation::configure) {
   const auto out=stream.configure(args);
   new_copy(result,out.raw);
  } else if constexpr (cpu) {
   const auto out=stream.submit<operation==StreamOperation::submit_profiled || operation==StreamOperation::submit_clipped_profiled,clipped>(args);
   new_copy(result,out.raw);
  } else if constexpr (gpu) {
   const auto out=stream.prepare_rows<operation==StreamOperation::prepare_rows_profiled || operation==StreamOperation::prepare_rows_clipped_profiled,gpu_clipped>(args);
   new_copy(result,out.raw);
  } else if constexpr (configuring_clips) {
   const auto out=stream.configure_static_clips(args);
   new_copy(result,out.raw);
  } else if constexpr (invalidating) {
   const auto out=stream.invalidate_static_clip(args);
   new_copy(result,out.raw);
  } else {
   const auto out=stream.capture();
   new_copy(result,out.raw);
  }
 } catch (const std::exception& failure) {
  auto out=Var::dictionary();
  put(out,"error",Var::text(failure.what()));
  new_copy(result,out.raw);
 }
}

template<class Property>
void register_stream(Property property) {
 Name server("RenderingServer"), vertex("mesh_surface_update_vertex_region"), attribute("mesh_surface_update_attribute_region");
 Name object("Object"), notification("notification"), property_name("get");
 get_property=class_method(object.raw,property_name.raw,2760726917);
 upload_vertices=class_method(server.raw,vertex.raw,2900195149);
 upload_attributes=class_method(server.raw,attribute.raw,2900195149);
 postinitialize=class_method(object.raw,notification.raw,4023243586);
 if (!upload_vertices || !upload_attributes || !postinitialize || !get_property) return;
 Name owner("NwnHighlightStream"), base("RefCounted"), empty("");
 GDExtensionClassCreationInfo6 info{};
 info.is_exposed=true;
 info.is_runtime=true;
 info.create_instance_func=make_stream;
 info.free_instance_func=free_stream;
 register_class(library,owner.raw,base.raw,&info);
 stream_registered=true;
 auto ret=property(GDEXTENSION_VARIANT_TYPE_DICTIONARY,empty);
 GDExtensionClassMethodArgumentMetadata metadata[7]{};
 const auto bind=[&](const char* name,GDExtensionClassMethodCall call,GDExtensionPropertyInfo* args,uint32_t count) {
  Name method(name);
  GDExtensionClassMethodInfo m{};
  m.name=method.raw;
  m.call_func=call;
  m.method_flags=GDEXTENSION_METHOD_FLAG_NORMAL;
  m.has_return_value=true;
  m.return_value_info=&ret;
  m.argument_count=count;
  m.arguments_info=args;
  m.arguments_metadata=count ? metadata : nullptr;
  register_method(library,owner.raw,&m);
 };
 Name shapes("shapes"), bindings("bindings"), mesh("mesh"), rules("rules");
 GDExtensionPropertyInfo configure_args[]={
  property(GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY,shapes),
  property(GDEXTENSION_VARIANT_TYPE_PACKED_INT64_ARRAY,bindings),
  property(GDEXTENSION_VARIANT_TYPE_RID,mesh),
  property(GDEXTENSION_VARIANT_TYPE_DICTIONARY,rules)
 };
 bind("configure",call_stream<StreamOperation::configure>,configure_args,4);
 Name camera("camera"), pulse("pulse"), intensity("intensity"), alphas("alphas"), colors("colors"), enabled("enabled");
 GDExtensionPropertyInfo submit_args[]={
  property(GDEXTENSION_VARIANT_TYPE_VECTOR3,camera),
  property(GDEXTENSION_VARIANT_TYPE_FLOAT,pulse),
  property(GDEXTENSION_VARIANT_TYPE_FLOAT,intensity),
  property(GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY,alphas),
  property(GDEXTENSION_VARIANT_TYPE_PACKED_COLOR_ARRAY,colors),
  property(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,enabled)
 };
 bind("submit",call_stream<StreamOperation::submit>,submit_args,6);
 bind("prepare_rows",call_stream<StreamOperation::prepare_rows>,submit_args+3,3);
 bind("submit_profiled",call_stream<StreamOperation::submit_profiled>,submit_args,6);
 Name frustum("camera_frustum");
 auto clipped_args=std::array<GDExtensionPropertyInfo,7>{
  submit_args[0],submit_args[1],submit_args[2],submit_args[3],submit_args[4],submit_args[5],
  property(GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY,frustum)
 };
 bind("submit_clipped",call_stream<StreamOperation::submit_clipped>,clipped_args.data(),7);
 bind("submit_clipped_profiled",call_stream<StreamOperation::submit_clipped_profiled>,clipped_args.data(),7);
 bind("prepare_rows_profiled",call_stream<StreamOperation::prepare_rows_profiled>,submit_args+3,3);
 auto clipped_pose_args=std::array<GDExtensionPropertyInfo,4>{
  submit_args[3],submit_args[4],submit_args[5],clipped_args[6]
 };
 bind("prepare_rows_clipped",call_stream<StreamOperation::prepare_rows_clipped>,clipped_pose_args.data(),4);
 bind("prepare_rows_clipped_profiled",call_stream<StreamOperation::prepare_rows_clipped_profiled>,clipped_pose_args.data(),4);
 Name owner_id_name("owner_id");
 auto invalidate_arg=property(GDEXTENSION_VARIANT_TYPE_INT,owner_id_name);
 bind("invalidate_static_clip",call_stream<StreamOperation::invalidate_static_clip>,&invalidate_arg,1);
 Name static_groups("static_groups");
 auto group_arg=property(GDEXTENSION_VARIANT_TYPE_DICTIONARY,static_groups);
 bind("configure_static_clips",call_stream<StreamOperation::configure_static_clips>,&group_arg,1);
 bind("capture",call_stream<StreamOperation::capture>,nullptr,0);
}

void unregister_stream() {
 if (!stream_registered) return;
 Name owner("NwnHighlightStream");
 unregister_class(library,owner.raw);
 stream_registered=false;
}
