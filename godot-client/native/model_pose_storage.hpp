// Opt-in main-thread fixed Part state and pose publication. Snapshots allocate
// only on explicit reads. Nodes are weak IDs; material resources are retained.
namespace model_pose_storage {
bool registered=false;
GDExtensionMethodBindPtr set_position=nullptr,set_quaternion=nullptr,set_scale=nullptr,set_albedo=nullptr,set_emission=nullptr,set_feature=nullptr,set_transparency=nullptr;
struct Material {Var retained;std::array<float,4> color{};bool hint=false,native_shader=false;};
struct Part {
 std::array<uint8_t,0x240> values{},fields{};std::vector<uint32_t> children;std::vector<Material> materials;Var rig_key;
 int64_t id=0,rig=0,dynamic=0;uint64_t object=0,light=0;int kind=0;bool manual=false;
 void field(int64_t offset,int64_t count)const{if(offset<0||offset>=0x240||count<1||count>4||offset+count*4>0x240||fields[static_cast<size_t>(offset)]!=count)throw std::runtime_error("Native pose field does not match its private storage");}
};
struct EmitterField {int64_t offset=0,width=0;bool byte=false;std::string name;};
enum TransformChannel : uint8_t {position_channel=1,rotation_channel=2,scale_channel=4,all_channels=7};
// Typed rows are private to a bound body clip. Only plain, fully in-range
// channels qualify. The sampler still searches and blends every row.
struct BodyRow {
 const uint8_t* pool;
 uint16_t rows,times,first;
 uint8_t width,offset;
 // Immutable keys let successive samples of one interval share the two
 // constant transcendental results in 0x140231cd0. Never share the previous
 // Part rotation, the blend or the sampled pose. Zero is not an inner index.
 struct Segment {
  Q4 left{},right{};
  float angle=0.0f,denominator=1.0f;
  uint16_t index=0;
 };
 mutable Segment segment{};
 float value(int64_t index)const{
  float key;
  std::memcpy(&key,pool+static_cast<size_t>(index)*sizeof(float),sizeof(key));
  return key;
 }
 Q4 sample_rotation(const model_control::Controller& c,float time)const{
  const auto range=model_control::interval(c,time,*this);
  const auto at=c.first+range.index*4;
  if(range.index==0)return model_control::quaternion_at(*this,c.first);
  if(range.index==c.rows)return model_control::quaternion_at(*this,at-4);
  if(range.t==1.0f||!std::isfinite(range.t))
   return model_control::slerp(model_control::quaternion_at(*this,at-4),
                               model_control::quaternion_at(*this,at),range.t);
  if(segment.index!=range.index){
   const auto source=model_control::quaternion_at(*this,at-4);
   const auto right=model_control::quaternion_at(*this,at);
   auto left=source;
   if(model_control::dot(left,right)<0.0f)for(auto& component:left)component=-component;
   const float cosine=model_control::dot(left,right);
   if(!std::isfinite(cosine))return model_control::slerp(source,right,range.t);
   const float angle=std::abs(cosine)>=1.0f?0.0f:
       static_cast<float>(std::acos(static_cast<double>(cosine)));
   segment.left=left;
   segment.right=right;
   segment.angle=angle;
   segment.denominator=angle==0.0f?1.0f:static_cast<float>(std::sin(static_cast<double>(angle)));
   segment.index=static_cast<uint16_t>(range.index);
  }
  if(segment.angle==0.0f)return segment.left;
  const float scaled=segment.angle*range.t;
  const float b=static_cast<float>(std::sin(static_cast<double>(scaled)))/segment.denominator;
  const float a=static_cast<float>(std::sin(static_cast<double>(segment.angle-scaled)))/segment.denominator;
  Q4 sampled{};
  for(size_t axis=0;axis<4;++axis)sampled[axis]=segment.right[axis]*b+segment.left[axis]*a;
  return sampled;
 }
 void apply(uint8_t* output,float time,float weight,float scale)const{
  const model_control::Controller c(rows,width,times,first,offset);
  if(width==4&&rows>1){
   Q4 previous{};
   std::memcpy(previous.data(),output+offset,sizeof(previous));
   const auto blended=model_control::slerp(previous,sample_rotation(c,time),weight);
   std::memcpy(output+offset,blended.data(),sizeof(blended));
   return;
  }
  model_plan::update_channel(c,*this,output,time,weight,scale);
 }
};
struct BoundControl {
 uint32_t part;
 model_plan::Node animation;
 bool transform_only;
 uint32_t body_first;
};
struct Publication {
 uint32_t part;
 uint8_t channels;
};
struct BoundClip {
 mutable std::unique_ptr<WritableBytes> batch;
 mutable int64_t batch_writes=0;
 // Keep the immutable byte array alive while View borrows its tables.
 Var source;
 model_plan::View plan;
 std::vector<BoundControl> controls;
 std::vector<BodyRow> body_rows;
 std::vector<Publication> publications;
 explicit BoundClip(const Var& bytes):source(bytes),plan(source){}
};
uint64_t object_id(Var object){return static_cast<uint64_t>(method(object,"get_instance_id").integer());}
GDExtensionObjectPtr node(uint64_t id){auto object=instance_from_id(id);if(!object||!cast_object(object,node_tag))throw std::runtime_error("Native pose scene binding is no longer alive");return object;}
// configure() type-checks the native Node3D once. ObjectIDs include the
// generation, so a replacement cannot acquire this binding. Resolve it anew
// for each setter, as the previous notification can free the bound node.
GDExtensionObjectPtr bound_node(uint64_t id){
 auto object=instance_from_id(id);
 if(!object)throw std::runtime_error("Native pose scene binding is no longer alive");
 return object;
}
GDExtensionObjectPtr material(const Var& value){GDExtensionObjectPtr object=nullptr;to[GDEXTENSION_VARIANT_TYPE_OBJECT](&object,const_cast<uint8_t*>(value.data));if(!object)throw std::runtime_error("Native pose material is absent");return object;}
double srgb(double value){return value<0.04045?value*0.0773993808:std::pow(value*0.9478672986+0.0521327014,2.4);}
Var color_variant(const std::array<float,4>& value){auto copy=value;Var out;destroy(out.data);from[GDEXTENSION_VARIANT_TYPE_COLOR](out.data,copy.data());return out;}
struct Owner {
 std::vector<Part> parts;std::vector<EmitterField> emitter_fields;uint32_t root=0;bool configured=false,closed=false,running=false,close_requested=false;
 std::unordered_map<const uint8_t*,std::unique_ptr<BoundClip>> bound_clips;
 bool sparse_channels=false,has_manual=false,full_publish_pending=false,has_publication_callbacks=false;
 bool errors_only=false;
 GDExtensionMethodBindPtr apply_body_pose=nullptr,apply_body_batch=nullptr;
 int64_t batch_calls=0,batched_poses=0;
 int64_t combined_poses=0;
 int64_t binding_builds=0,transform_writes=0,compact_controls=0,typed_controls=0;
 int64_t revision=0,apply_calls=0,publish_calls=0,snapshot_arrays=0,read_arrays=0,writes=0,controls=0,empty=0;float scale=1,time_value=0,weight_value=1;
 std::vector<std::string> diagnostics;
 void diagnose(const char* value){if(std::find(diagnostics.begin(),diagnostics.end(),value)==diagnostics.end())diagnostics.emplace_back(value);}
 void configure(const Var& input){
  if(configured||closed)throw std::runtime_error("Native pose storage configures once");auto records=get(input,"parts"),binding=get(input,"binding");const auto count=size(records),root_index=i(input,"root");
  if(count<=0||count>1000000||size(binding)!=count||root_index<0||root_index>=count)throw std::runtime_error("Native pose topology is invalid");std::vector<Part> next;next.reserve(static_cast<size_t>(count));
  for(int64_t index=0;index<count;++index){auto record=at(records,index);Part part;part.id=static_cast<int64_t>(get(record,"id30").number());part.rig_key=at(binding,index);part.rig=part.rig_key.integer();part.dynamic=i(record,"field8c");part.manual=i(record,"dirty60")!=0;part.object=object_id(get(record,"object"));node(part.object);
   auto source=get(record,"source");const auto kind=engine_string(get(source,"type"));part.kind=kind=="trimesh"?1:kind=="light"?2:kind=="emitter"?3:0;
   auto light=has(record,"light")?get(record,"light"):Var();if(part.kind==2&&!light.nil()&&method(light,"has_method",{Var::text("publish_native_light")}).boolean())part.light=object_id(light);
   const auto view=get(record,"view");if(view.type()!=GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY)throw std::runtime_error("Native pose initial Part is not packed storage");raster_conversion::Bytes bytes(view.data);if(bytes.size()!=part.values.size())throw std::runtime_error("Native pose initial Part size is invalid");std::memcpy(part.values.data(),bytes.data(),part.values.size());
   auto fields=get(record,"fields"),field_keys=method(fields,"keys");for(int64_t n=0;n<size(field_keys);++n){const auto key_value=at(field_keys,n);const auto offset=key_value.integer();Var width;destroy(width.data);GDExtensionBool valid=0;get_keyed(fields.data,key_value.data,width.data,&valid);const auto components=width.integer();if(!valid||offset<0||offset>=0x240||components<1||components>4||offset+components*4>0x240)throw std::runtime_error("Native pose field layout is invalid");part.fields[static_cast<size_t>(offset)]=static_cast<uint8_t>(components);}
   auto children=get(source,"children");for(int64_t n=0;n<size(children);++n){const auto child=at(children,n).integer();if(child<0||child>=count)throw std::runtime_error("Native pose physical child is invalid");part.children.push_back(static_cast<uint32_t>(child));}
   auto materials=get(record,"materials");for(int64_t n=0;n<size(materials);++n){const auto row=at(materials,n);Material m;m.retained=get(row,"material");material(m.retained);const auto color=get(row,"color");to[GDEXTENSION_VARIANT_TYPE_COLOR](m.color.data(),const_cast<uint8_t*>(color.data));m.hint=get(row,"hint").boolean();m.native_shader=method(m.retained,"has_method",{Var::text("publish_native_pose")}).boolean();part.materials.push_back(std::move(m));}next.push_back(std::move(part));
  }
  auto emitters=get(input,"emitter_fields"),emitter_keys=method(emitters,"keys");for(int64_t n=0;n<size(emitter_keys);++n){const auto key_value=at(emitter_keys,n);Var name;destroy(name.data);GDExtensionBool valid=0;get_keyed(emitters.data,key_value.data,name.data,&valid);if(!valid)throw std::runtime_error("Native pose emitter mapping is invalid");EmitterField f;f.name=engine_string(name);f.offset=key_value.type()==GDEXTENSION_VARIANT_TYPE_INT?key_value.integer():std::stoll(engine_string(key_value));f.byte=f.name.rfind("percent",0)==0||f.name=="detonate";f.width=f.name.rfind("color",0)==0?3:1;if(f.offset<0||f.offset+f.width*4>0x240)throw std::runtime_error("Native pose emitter offset is invalid");emitter_fields.push_back(std::move(f));}
  finish_configure(input,std::move(next),static_cast<uint32_t>(root_index),
    has(input,"sparse_channels")&&get(input,"sparse_channels").boolean(),
    has(input,"errors_only")&&get(input,"errors_only").boolean());
 }
 // Body-only startup. One row per physical Part, with a generational
 // ObjectID, rig index, parent slot and the existing native +10..+2f
 // seed bytes. Children are appended in binding order as in configure().
 // Neither the packet nor a live Node pointer survives this call.
 void configure_body(const Var& input){
  if(configured||closed)throw std::runtime_error("Native pose storage configures once");
  for(const auto* key:{"body_batch","combined_pose"})
   if(has(input,key)&&get(input,key).type()!=GDEXTENSION_VARIANT_TYPE_BOOL)
    throw std::runtime_error("Invalid body binding flag");
  auto packet=get(input,"rows"),manual=get(input,"manual");
  if(packet.type()!=GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY||
     manual.type()!=GDEXTENSION_VARIANT_TYPE_DICTIONARY)
   throw std::runtime_error("Invalid body binding input");
  const raster_conversion::Bytes bytes(packet.data);
  constexpr size_t stride=48;
  const auto length=bytes.size();
  if(length<stride||length>1000000*stride||length%stride)
   throw std::runtime_error("Invalid body binding length");
  const auto count=length/stride;
  std::vector<Part> next(count);
  std::unordered_set<int32_t> seen;
  seen.reserve(count);
  const bool use_manual=size(manual)>0;
  for(size_t index=0;index<count;++index){
   const auto* row=bytes.data()+stride*index;
   auto& part=next[index];
   int32_t rig,parent;
   std::memcpy(&part.object,row,8);
   std::memcpy(&rig,row+8,4);
   std::memcpy(&parent,row+12,4);
   if(rig<0||!seen.insert(rig).second||(index==0?parent!=-1:parent<0||static_cast<size_t>(parent)>=index))
    throw std::runtime_error("Invalid body binding topology");
   node(part.object);
   part.id=static_cast<int64_t>(index);
   part.rig=rig;
   part.rig_key=Var::integer(rig);
   part.manual=use_manual&&manually_owned(manual,part);
   part.fields[16]=3;
   part.fields[28]=4;
   part.fields[44]=1;
   std::memcpy(part.values.data()+16,row+16,32);
   float seed[8];
   std::memcpy(seed,row+16,sizeof(seed));
   for(float value:seed)if(!std::isfinite(value))throw std::runtime_error("Non-finite body binding pose");
   if(seed[3]==0&&seed[4]==0&&seed[5]==0&&seed[6]==0)
    throw std::runtime_error("Invalid body binding quaternion");
   if(index)next[static_cast<size_t>(parent)].children.push_back(static_cast<uint32_t>(index));
  }
  finish_configure(input,std::move(next),0,true,true);
 }
 void finish_configure(const Var& input,std::vector<Part>&& next,uint32_t root_index,bool sparse,bool silent){
  const bool batch=sparse&&silent&&has(input,"body_batch")&&get(input,"body_batch").boolean();
  const bool combined=sparse&&has(input,"combined_pose")&&get(input,"combined_pose").boolean();
  parts=std::move(next);root=root_index;configured=true;revision=1;
  sparse_channels=sparse;
  errors_only=silent;
  if(batch){
   Name cls("Node3D"),fn("nwn_try_apply_body_batch");
   apply_body_batch=class_method(cls.data,fn.data,114037665);
  }
  if(combined){
   Name cls("Node3D"),fn("nwn_try_apply_body_pose");
   apply_body_pose=class_method(cls.data,fn.data,691235219);
  }
  full_publish_pending=true;
  has_manual=std::any_of(parts.begin(),parts.end(),[](const Part& part){return part.manual;});
  has_publication_callbacks=std::any_of(parts.begin(),parts.end(),[](const Part& part){return part.kind==2||!part.materials.empty();});
 }
 void open()const{if(!configured||closed)throw std::runtime_error("Native pose storage is closed or unconfigured");}
 static bool manually_owned(const Var& manual,const Part& part){
  Var value;destroy(value.data);GDExtensionBool valid=0;
  get_keyed(manual.data,part.rig_key.data,value.data,&valid);
  return valid!=0;
 }
 void mark(const Var& manual,bool manual_empty){
  if(manual_empty&&!has_manual)return;
  has_manual=false;
  for(auto& part:parts){
   const bool was_manual=part.manual;
   part.manual=!manual_empty&&manually_owned(manual,part);
   full_publish_pending|=was_manual&&!part.manual;
   has_manual|=part.manual;
  }
 }
 __declspec(noinline) void control(Part& part,const BoundClip& clip,const BoundControl& bound){
  const auto& plan=clip.plan;
  const auto& animation=bound.animation;
  if(animation.flags&128){diagnose("native animated-vertex solver unavailable");return;}++controls;
  if(!animation.control_count)++empty;
  else if(bound.transform_only){
   // The immutable binding proves all accesses are within [16,48). Keep
   // authored byte offsets and stage the entire Part's changes until success.
   // A bad key in the final channel must leave even the first one untouched.
   std::array<uint8_t,48> next;
   std::memcpy(next.data()+16,part.values.data()+16,32);
   if(bound.body_first!=UINT32_MAX){
    const auto* row=clip.body_rows.data()+bound.body_first;
    for(uint32_t n=0;n<animation.control_count;++n)row[n].apply(next.data(),time_value,weight_value,scale);
    ++typed_controls;
   }else{
    model_plan::update(plan,animation,next.data(),time_value,weight_value,scale,[&](int64_t offset,int64_t width){part.field(offset,width);});
   }
   std::memcpy(part.values.data()+16,next.data()+16,32);
   ++compact_controls;
  }else{
   auto next=part.values;
   model_plan::update(plan,animation,next.data(),time_value,weight_value,scale,[&](int64_t offset,int64_t width){part.field(offset,width);});
   part.values=next;
  }
  if(animation.flags&256)diagnose("native dangly solver unavailable");
 }
 void bind_node(BoundClip& clip,uint32_t index,uint32_t animation_index,uint32_t depth,std::vector<uint8_t>& channels)const{
  const auto& part=parts.at(index);
  const auto animation=clip.plan.node(animation_index);
  bool transform_only=sparse_channels;
  const auto first=static_cast<uint32_t>(clip.body_rows.size());
  model_plan::Keys pool{};
  // The body builder emits dummy nodes with flags98 == 1. Do not eagerly
  // reject bad pools or fields: a manual mask can suppress this entire node.
  bool typed=sparse_channels&&part.kind==0&&part.materials.empty()&&animation.flags==1
    &&animation.control_count&&animation.control_count<=model_plan::record_limit-first
    &&clip.plan.try_keys(animation.pool,pool);
  if(sparse_channels&&!(animation.flags&128)){
   for(uint32_t n=0;n<animation.control_count;++n){
    const auto c=clip.plan.controller(animation.control_first+n);
    const auto width=c.flags&15;
    if(c.offset==16&&width==3)channels[index]|=position_channel;
    else if(c.offset==28&&width==4)channels[index]|=rotation_channel;
    else if(c.offset==44&&width==1)channels[index]|=scale_channel;
    else transform_only=false;
    if(!typed)continue;
    // For plain rows, interval reads [times,times+rows) and the value
    // samplers read [first,first+rows*width). Leave Bezier, zero-row,
    // wrapped 16-bit vector offsets and every bad span on the checked path.
    const auto end=c.first+c.rows*width;
    if(!transform_only||c.flags!=width||!c.rows||c.times+c.rows>pool.length
        ||end>pool.length||end>65536||part.fields[static_cast<size_t>(c.offset)]!=width){
     typed=false;
     clip.body_rows.resize(first);
     continue;
    }
    clip.body_rows.push_back({pool.bytes,static_cast<uint16_t>(c.rows),static_cast<uint16_t>(c.times),
      static_cast<uint16_t>(c.first),static_cast<uint8_t>(width),static_cast<uint8_t>(c.offset)});
   }
  }
  clip.controls.push_back({index,animation,transform_only,typed?first:UINT32_MAX});
  // Preserve stock sibling lookup order, including duplicate controller IDs.
  if(depth>=1000||!animation.child_count)return;
  for(size_t n=0;n<part.children.size();++n){
   const auto child=part.children[n];
   for(uint32_t offset=0;offset<animation.child_count;++offset){
    const auto candidate=clip.plan.child(animation.child_first+static_cast<uint32_t>((n+offset)%animation.child_count));
    if(parts[child].id!=clip.plan.node(candidate).id)continue;
    bind_node(clip,child,candidate,depth+1,channels);
    break;
   }
  }
 }
 const BoundClip& binding(const Var& bytes){
  if(bytes.type()!=GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY)throw std::runtime_error("Native pose requires prepared numeric keys");
  const raster_conversion::Bytes storage(bytes.data);
  const auto* identity=storage.data();
  const auto found=bound_clips.find(identity);
  if(found!=bound_clips.end())return *found->second;
  auto clip=std::make_unique<BoundClip>(bytes);
  std::vector<uint8_t> channels(sparse_channels?parts.size():0);
  bind_node(*clip,root,0,1,channels);
  if(sparse_channels){
   for(size_t index=0;index<parts.size();++index){
    const auto& part=parts[index];
    auto mask=channels[index];
    // Godot reconstructs the local basis through the quaternion setter and
    // the stored scale. Keep their publication order when either is animated.
    if(mask&(rotation_channel|scale_channel))mask|=rotation_channel|scale_channel;
    if(mask||part.kind==2||!part.materials.empty())clip->publications.push_back({static_cast<uint32_t>(index),mask});
   }
  }
  ++binding_builds;
  return *bound_clips.emplace(identity,std::move(clip)).first->second;
 }
 void evaluate(const BoundClip& clip){
  ++apply_calls;
  for(const auto& entry:clip.controls){
   auto& part=parts[entry.part];
   if(part.manual)continue;
   control(part,clip,entry);
   if(part.kind==2&&!part.dynamic&&!part.light)diagnose("native static-light invalidation unavailable");
  }
 }
 // LookAtAnimation::Control (0x140050650), before the body is advanced.
 // Inputs are Godot vectors. The Part and all intermediate rotations are
 // NWN Z-up, wxyz. No node or mutable clip is retained by this calculation.
 static V3 look_vector(const Var& input,const char* field){
  const auto value=get(input,field);
  if(value.type()!=GDEXTENSION_VARIANT_TYPE_VECTOR3)throw std::runtime_error("Look input must be a Vector3");
  V3 v{};
  to[GDEXTENSION_VARIANT_TYPE_VECTOR3](v.data(),const_cast<uint8_t*>(value.data));
  for(float component:v)if(!std::isfinite(component))throw std::runtime_error("Look vector is invalid");
  return {v[0],-v[2],v[1]};
 }
 static V3 look_unit(V3 v){
  const float squared=(v[0]*v[0]+v[1]*v[1])+v[2]*v[2];
  if(squared==0.0f)return {1.0f,0.0f,0.0f};
  if(squared>=0.9999899864196777f&&squared<=1.0000100135803223f)return v;
  const float factor=static_cast<float>(std::sqrt(static_cast<double>(1.0f/squared)));
  for(float& coordinate:v)coordinate*=factor;
  return v;
 }
 static float look_limit(const Var& input,const char* field){
  const double degrees=get(input,field).number();
  if(!std::isfinite(degrees))throw std::runtime_error("Look angle limit is invalid");
  return static_cast<float>(std::min(89.0,std::abs(degrees)));
 }
 static Q4 look_target(const Q4& local,const Var& input){
  constexpr float to_degrees=57.2957763671875f,to_radians=0.01745329238474369f;
  const auto forward=look_vector(input,"forward");
  const auto delta=look_vector(input,"delta");
  const auto horizontal=look_limit(input,"horizontal");
  const auto vertical=look_limit(input,"vertical");
  const auto a=look_unit({forward[0],forward[1],0.0f});
  const auto b=look_unit({delta[0],delta[1],0.0f});
  const float alignment=a[0]*b[0]+a[1]*b[1];
  Q4 arc{0.0f,1.0f,0.0f,0.0f};
  if(alignment>-1.0f){
   const float divisor=static_cast<float>(std::sqrt(static_cast<double>((1.0f+alignment)*2.0f)));
   arc={divisor*0.5f,0.0f,0.0f,cross(a,b)[2]/divisor};
  }
  const auto direction=axis_y(multiply(arc,local));
  const float yaw_degrees=(direction[0]==0.0f&&direction[1]==0.0f)?0.0f:
   static_cast<float>(std::atan2(-static_cast<double>(direction[0]),static_cast<double>(direction[1])))*to_degrees;
  // Pitch uses the original 3-D direction independently of horizontal yaw.
  const auto unit=look_unit(delta);
  const float half=static_cast<float>(std::asin(static_cast<double>(std::clamp(unit[2],-1.0f,1.0f))))*0.5f;
  const float x=static_cast<float>(std::sin(static_cast<double>(half)));
  const float w=static_cast<float>(std::cos(static_cast<double>(half)));
  const float pitch_degrees=static_cast<float>(std::atan2(static_cast<double>((w*x)*2.0f),
   static_cast<double>(std::abs(1.0f-(x*x)*2.0f))))*to_degrees;
  const float yaw=std::clamp(yaw_degrees,-horizontal,horizontal)*to_radians*0.5f;
  const float pitch=std::clamp(pitch_degrees,-vertical,vertical)*to_radians*0.5f;
  return multiply({std::cos(yaw),0.0f,0.0f,std::sin(yaw)},{std::cos(pitch),std::sin(pitch),0.0f,0.0f});
 }
 __declspec(noinline) Var look_key_pair(const Var& input)const{
  const auto index=get(input,"index").integer();
  if(index<0||static_cast<size_t>(index)>=parts.size())throw std::runtime_error("Look rotation Part is invalid");
  const auto& part=parts[static_cast<size_t>(index)];
  part.field(28,4);
  const auto ending=get(input,"ending");
  if(ending.type()!=GDEXTENSION_VARIANT_TYPE_BOOL)throw std::runtime_error("Look ending flag must be boolean");
  Q4 local{};
  for(int64_t n=0;n<4;++n)local[static_cast<size_t>(n)]=model_control::read(part.values.data(),28+n*4);
  for(float component:local)if(!std::isfinite(component))throw std::runtime_error("Look source pose is invalid");
  const auto target=ending.boolean()?local:look_target(local,input);
  for(float component:target)if(!std::isfinite(component))throw std::runtime_error("Look target pose is invalid");
  // The only published data is this private packed pool, ready for op 9.
  const std::array<float,10> pool{0.0f,0.25f,local[1],local[2],local[3],local[0],
                                target[1],target[2],target[3],target[0]};
  Var packed;
  destroy(packed.data);
  GDExtensionCallError error{};
  construct(GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY,packed.data,nullptr,0,&error);
  if(error.error!=GDEXTENSION_CALL_OK||method(packed,"resize",{Var::integer(10)}).integer()!=0)
   throw std::runtime_error("Look rotation key allocation failed");
  for(size_t n=0;n<pool.size();++n)put_index(packed,static_cast<int64_t>(n),Var::number(pool[n]));
  auto out=Var::dictionary();
  set(out,"values88",packed);
  return out;
 }
 // LookAtAnimation::BuildAnimation (0x140050230) has one changing
 // quaternion controller. Its keys belong to this call, never to the
 // retained immutable plan cache. The run supplies the phase and weight.
 __declspec(noinline) Var look_rotation(const Var& input){
  diagnostics.clear();
  const bool profile=has(input,"profile")&&get(input,"profile").boolean();
  using Clock=std::chrono::steady_clock;
  const auto start=profile?Clock::now():Clock::time_point{};
  const auto slot=get(input,"index");
  if(slot.type()!=GDEXTENSION_VARIANT_TYPE_INT)throw std::runtime_error("Look rotation requires a Part index");
  const auto index=slot.integer();
  if(index<0||static_cast<size_t>(index)>=parts.size())throw std::runtime_error("Look rotation Part is invalid");
  auto& part=parts[static_cast<size_t>(index)];
  part.field(28,4);
  part.field(44,1);
  const auto manual=get(input,"manual");
  if(manual.type()!=GDEXTENSION_VARIANT_TYPE_DICTIONARY)throw std::runtime_error("Look rotation requires live manual poses");
  // The base run may have delivered a cue that changed ownership. Consult
  // the current rig key without consuming other Parts' pending publications.
  const bool masked=manually_owned(manual,part);
  const auto sampled=profile?Clock::now():Clock::time_point{};
  const auto phase=static_cast<float>(get(input,"time").number());
  const auto weight=static_cast<float>(get(input,"weight").number());
  if(!std::isfinite(phase)||phase<0.0f||!std::isfinite(weight)||weight<0.0f||weight>1.0f)
   throw std::runtime_error("Look rotation phase or weight is invalid");
  const model_control::Pool look_keys(input);
  if(look_keys.length!=10||look_keys.value(0)!=0.0f||look_keys.value(1)!=0.25f)
   throw std::runtime_error("Look rotation requires two xyzw keys at 0 and 0.25");
  for(int64_t n=2;n<10;++n)if(!std::isfinite(look_keys.value(n)))
   throw std::runtime_error("Look rotation key is invalid");
  if(!masked){
   // Read the retained local Part after earlier runs, not the first key
   // captured before the base advanced. Both interpolations use stock math.
   const model_control::Controller controller(2,4,0,2,28);
   Q4 previous{};
   for(int64_t n=0;n<4;++n)previous[static_cast<size_t>(n)]=model_control::read(part.values.data(),28+n*4);
   const auto value=model_control::slerp(previous,model_control::quaternion(controller,phase,look_keys),weight);
   for(float component:value)if(!std::isfinite(component))throw std::runtime_error("Look rotation result is invalid");
   bound_node(part.object);
   for(int64_t n=0;n<4;++n)model_control::write(part.values.data(),28+n*4,value[static_cast<size_t>(n)]);
   ++revision;
   ++controls;
   ++compact_controls;
  }
  ++apply_calls;
  const auto evaluated=profile?Clock::now():Clock::time_point{};
  ++publish_calls;
  if(!masked)publish_transform(part,rotation_channel|scale_channel);
  if(errors_only&&!profile&&!close_requested)return Var::dictionary();
  const auto published=profile?Clock::now():Clock::time_point{};
  auto out=result(false);
  set(out,"controls",Var::integer(masked?0:1));
  set(out,"empty_controls",Var::integer(0));
  if(profile){
   set(out,"manual_ms",Var::number(std::chrono::duration<double,std::milli>(sampled-start).count()));
   set(out,"evaluate_ms",Var::number(std::chrono::duration<double,std::milli>(evaluated-sampled).count()));
   set(out,"publish_ms",Var::number(std::chrono::duration<double,std::milli>(published-evaluated).count()));
  }
  return out;
 }
 void publish_transform(const Part& part,uint8_t channels){
  if(channels==0)return;
  const auto* p=part.values.data();
  // This optional engine method performs the same quaternion -> Euler
  // conversion, then dirties the hierarchy once. It declines without
  // mutation when ordered notifications or physics interpolation apply.
  if(apply_body_pose&&(channels&(rotation_channel|scale_channel))==(rotation_channel|scale_channel)){
   auto object=bound_node(part.object);
   const std::array<float,3> pos{model_control::read(p,16),model_control::read(p,24),-model_control::read(p,20)};
   const std::array<float,4> quat{model_control::read(p,32),model_control::read(p,40),-model_control::read(p,36),model_control::read(p,28)};
   const auto s=model_control::read(p,44);
   const std::array<float,3> scaling{s,s,s};
   GDExtensionBool move=(channels&position_channel)!=0,applied=0;
   const GDExtensionConstTypePtr args[]={&object,pos.data(),quat.data(),scaling.data(),&move};
   ptrcall(apply_body_pose,nullptr,args,&applied);
   if(applied){++combined_poses;transform_writes+=move?3:2;return;}
  }
  if(channels&position_channel){
   const std::array<float,3> value{model_control::read(p,16),model_control::read(p,24),-model_control::read(p,20)};
   const GDExtensionConstTypePtr args[]={value.data()};
   ptrcall(set_position,bound_node(part.object),args,nullptr);++transform_writes;
   if(close_requested)return;
  }
  if(channels&rotation_channel){
   const std::array<float,4> value{model_control::read(p,32),model_control::read(p,40),-model_control::read(p,36),model_control::read(p,28)};
   const GDExtensionConstTypePtr args[]={value.data()};
   ptrcall(set_quaternion,bound_node(part.object),args,nullptr);++transform_writes;
   if(close_requested)return;
  }
  if(channels&scale_channel){
   const auto scale_value=model_control::read(p,44);
   const std::array<float,3> value{scale_value,scale_value,scale_value};
   const GDExtensionConstTypePtr args[]={value.data()};
   ptrcall(set_scale,bound_node(part.object),args,nullptr);++transform_writes;
  }
 }
 bool publish_body_batch(const BoundClip& clip){
  // Every call gets a fresh main-thread preflight by the engine. Only
  // immutable IDs and ordered channels are retained with the clip. The
  // packet is private to this owner, never published as a Variant.
  const auto count=clip.publications.size();
  if(count<2||count>256)return false;
  constexpr size_t stride=48;
  if(!clip.batch){
   auto packet=std::make_unique<WritableBytes>(count*stride);
   int64_t packet_writes=0;
   for(size_t n=0;n<count;++n){
    const auto& row=clip.publications[n];
    const auto& part=parts[row.part];
    const uint32_t mask=row.channels;
    auto* bytes=packet->data+n*stride;
    std::memcpy(bytes,&part.object,sizeof(part.object));
    std::memcpy(bytes+8,&mask,sizeof(mask));
    std::memset(bytes+44,0,4);
    packet_writes+=((mask&position_channel)?1:0)+((mask&rotation_channel)?2:0);
   }
   clip.batch_writes=packet_writes;
   clip.batch=std::move(packet);
  }
  for(size_t n=0;n<count;++n){
   const auto& part=parts[clip.publications[n].part];
   std::memcpy(clip.batch->data+n*stride+12,part.values.data()+16,32);
  }
  GDExtensionBool applied=0;
  const GDExtensionConstTypePtr args[]={clip.batch->raw};
  ptrcall(apply_body_batch,nullptr,args,&applied);
  if(!applied)return false;
  ++batch_calls;
  batched_poses+=static_cast<int64_t>(count);
  transform_writes+=clip.batch_writes;
  return true;
 }
 void publish(const Var& input,const Var& manual,bool manual_empty,const BoundClip* clip){
  ++publish_calls;const auto scope=input.nil()?Var():get(input,"scope");std::array<double,3> tint{};const bool scoped=!scope.nil();if(scoped)for(size_t n=0;n<3;++n)tint[n]=at(scope,static_cast<int64_t>(n)).number();
  const bool consult_manual=!manual_empty||has_publication_callbacks;
  if(apply_body_batch&&clip&&!consult_manual&&!scoped&&publish_body_batch(*clip))return;
  const auto publish_part=[&](Part& part,uint8_t channels){
   // A scalar setter can synchronously assign a later Part to a manual
   // owner, even if there were no overrides at entry. Re-read the live
   // binding for the callback-capable character path.
   if((consult_manual||(sparse_channels&&errors_only))&&manually_owned(manual,part))return;
   publish_transform(part,channels);
   if(close_requested)return;
   const auto* p=part.values.data();
   if(part.kind==1){const float alpha=std::clamp(model_control::read(p,168),0.0f,1.0f);const double red=scoped?tint[0]:model_control::read(p,128),green=scoped?tint[1]:model_control::read(p,132),blue=scoped?tint[2]:model_control::read(p,136);const std::array<float,4> emission{static_cast<float>(srgb(red)),static_cast<float>(srgb(green)),static_cast<float>(srgb(blue)),1.0f};GDExtensionInt feature=0;GDExtensionBool enabled=(red!=0||green!=0||blue!=0)?1:0;
    for(auto& m:part.materials){const std::array<float,4> color{scoped?static_cast<float>(red):m.color[0],scoped?static_cast<float>(green):m.color[1],scoped?static_cast<float>(blue):m.color[2],alpha};GDExtensionInt transparency=(m.hint||alpha<1)?1:0;const GDExtensionConstTypePtr color_args[]={color.data()},enabled_args[]={&feature,&enabled},emission_args[]={emission.data()},transparency_args[]={&transparency};const auto object=material(m.retained);if(m.native_shader){method(m.retained,"publish_native_pose",{color_variant(color),color_variant(emission),Var::boolean(transparency==1)});if(close_requested)break;continue;}ptrcall(set_albedo,object,color_args,nullptr);if(close_requested)break;ptrcall(set_feature,object,enabled_args,nullptr);if(close_requested)break;ptrcall(set_emission,object,emission_args,nullptr);if(close_requested)break;ptrcall(set_transparency,object,transparency_args,nullptr);if(close_requested)break;}
   }else if(part.kind==2){auto target=part.light?instance_from_id(part.light):nullptr;if(!target){diagnose("native animated-light renderer binding unavailable");return;}Var light;destroy(light.data);from[GDEXTENSION_VARIANT_TYPE_OBJECT](light.data,&target);method(light,"publish_native_light",{color_variant({model_control::read(p,104),model_control::read(p,108),model_control::read(p,112),1.0f}),Var::number(model_control::read(p,116)),Var::number(model_control::read(p,124)),Var::number(model_control::read(p,128)),Var::number(model_control::read(p,168))});}
  };
  if(clip){
   for(const auto& row:clip->publications){if(close_requested)break;publish_part(parts[row.part],row.channels);}
  }else{
   for(auto& part:parts){if(close_requested)break;publish_part(part,all_channels);}
  }
 }
 void finish_close(){closed=true;bound_clips.clear();parts.clear();emitter_fields.clear();}
 void close(){if(running)close_requested=true;else finish_close();}
 Var result(bool full=true)const{auto out=Var::dictionary();set(out,"revision",Var::integer(revision));set(out,"closed",Var::boolean(closed||close_requested));set(out,"scale",Var::number(scale));if(full){set(out,"combined_poses",Var::integer(combined_poses));set(out,"compact_controls",Var::integer(compact_controls));set(out,"typed_controls",Var::integer(typed_controls));set(out,"batch_calls",Var::integer(batch_calls));set(out,"batched_poses",Var::integer(batched_poses));set(out,"apply_calls",Var::integer(apply_calls));set(out,"publish_calls",Var::integer(publish_calls));set(out,"snapshot_arrays",Var::integer(snapshot_arrays));set(out,"read_arrays",Var::integer(read_arrays));set(out,"writes",Var::integer(writes));set(out,"parts",Var::integer(static_cast<int64_t>(parts.size())));set(out,"part_state_bytes",Var::integer(static_cast<int64_t>(parts.size()*0x240)));set(out,"binding_builds",Var::integer(binding_builds));set(out,"transform_writes",Var::integer(transform_writes));set(out,"sparse_channels",Var::boolean(sparse_channels));}if(!diagnostics.empty()){auto rows=array_empty();for(const auto& text:diagnostics)method(rows,"append",{Var::text(text.c_str())});set(out,"diagnostics",rows);}return out;}
 // Direct calls have a prepared clip, clock, weight, scale and the same
 // live manual bindings. Both interfaces enter the same publication scope.
 Var operate(int64_t operation,const Var& input,const GDExtensionConstVariantPtr* body=nullptr){
  if(operation==8){close();return result();}if(operation==0){configure(input);return result();}if(operation==7)return result();open();
  if(operation==5){auto out=Var::dictionary();set(out,"revision",Var::integer(revision));if(has(input,"since")&&i(input,"since")==revision)return out;auto views=array_empty(),dirty=array_empty();for(const auto& part:parts){WritableBytes bytes(part.values.size());std::memcpy(bytes.data,part.values.data(),part.values.size());method(views,"append",{bytes.publish()});method(dirty,"append",{Var::integer(part.manual?1:0)});++snapshot_arrays;}set(out,"views",views);set(out,"dirty",dirty);return out;}
  if(operation==3||operation==4||operation==6){const auto index=i(input,"index");if(index<0||static_cast<size_t>(index)>=parts.size())throw std::runtime_error("Native pose Part index is invalid");auto& part=parts[static_cast<size_t>(index)];if(operation==6){auto out=Var::dictionary();if(part.kind!=3)return out;for(const auto& f:emitter_fields){if(f.byte)set(out,f.name.c_str(),Var::integer(part.values[static_cast<size_t>(f.offset)]));else if(f.width==1)set(out,f.name.c_str(),Var::number(model_control::read(part.values.data(),f.offset)));else set(out,f.name.c_str(),array(V3{model_control::read(part.values.data(),f.offset),model_control::read(part.values.data(),f.offset+4),model_control::read(part.values.data(),f.offset+8)}));}return out;}
   const auto offset=i(input,"offset");if(operation==3){auto values=get(input,"values");const auto count=size(values);part.field(offset,count);for(int64_t n=0;n<count;++n)model_control::write(part.values.data(),offset+n*4,static_cast<float>(at(values,n).number()));full_publish_pending=true;++writes;++revision;return result();}
   const auto count=i(input,"count");part.field(offset,count);auto values=array_empty();for(int64_t n=0;n<count;++n)method(values,"append",{Var::number(model_control::read(part.values.data(),offset+n*4))});++read_arrays;auto out=Var::dictionary();set(out,"values",values);return out;
  }
  if(operation!=1&&operation!=2&&operation!=9&&operation!=10)throw std::runtime_error("Unknown native pose storage operation");if(running)throw std::runtime_error("Native pose storage is already publishing");
  if(operation==10)return look_key_pair(input);
  struct Scope {Owner& owner;explicit Scope(Owner& o):owner(o){owner.running=true;}~Scope(){owner.running=false;if(owner.close_requested)owner.finish_close();}}guard(*this);
  if(operation==9)return look_rotation(input);
  const bool profile=!body&&get(input,"profile").boolean();using Clock=std::chrono::steady_clock;auto began=profile?Clock::now():Clock::time_point{};double manual_ms=0,evaluate_ms=0,publish_ms=0;
  diagnostics.clear();
  auto manual=body?Var(body[4]):get(input,"manual");
  const bool manual_empty=size(manual)==0;
  if(operation==1){
   ++revision;
   time_value=static_cast<float>(body?Var(body[1]).number():get(input,"time").number());
   weight_value=static_cast<float>(body?Var(body[2]).number():get(input,"weight").number());
   scale=static_cast<float>(body?Var(body[3]).number():get(input,"scale").number());
   mark(manual,manual_empty);
  }
  const auto before=controls,before_empty=empty;
  if(profile){auto now=Clock::now();manual_ms=std::chrono::duration<double,std::milli>(now-began).count();began=now;}
  const BoundClip* clip=nullptr;
  if(operation==1){clip=&binding(body?Var(body[0]):get(input,"plan"));evaluate(*clip);}
  if(profile){auto now=Clock::now();evaluate_ms=std::chrono::duration<double,std::milli>(now-began).count();began=now;}
  const bool full_publication=!sparse_channels||full_publish_pending;
  full_publish_pending=false;
  publish(input,manual,manual_empty,full_publication?nullptr:clip);
  if(body)return Var();
  // Creature playback consumes only failure reports outside the optional
  // profiler. Explicit snapshots still expose all counters and revisions.
  if(errors_only&&operation==1&&!profile&&!close_requested&&diagnostics.empty())return Var::dictionary();
  if(profile)publish_ms=std::chrono::duration<double,std::milli>(Clock::now()-began).count();
  auto out=result(false);
  set(out,"controls",Var::integer(controls-before));
  set(out,"empty_controls",Var::integer(empty-before_empty));
  if(profile){set(out,"manual_ms",Var::number(manual_ms));set(out,"evaluate_ms",Var::number(evaluate_ms));set(out,"publish_ms",Var::number(publish_ms));}
  return out;
 }
};
GDExtensionObjectPtr create(void*,GDExtensionBool notify){Name base("RefCounted"),name("NwnModelPoseStorage");auto object=construct_object(base.data);auto* owner=new Owner();set_instance(object,name.data,owner);if(notify){Var v;destroy(v.data);from[GDEXTENSION_VARIANT_TYPE_OBJECT](v.data,&object);method(v,"notification",{Var::integer(0)});}return object;}
void free(void*,GDExtensionClassInstancePtr instance){delete static_cast<Owner*>(instance);}
void dispatch(void*,GDExtensionClassInstancePtr instance,const GDExtensionConstVariantPtr* args,GDExtensionInt count,GDExtensionVariantPtr result,GDExtensionCallError* error){if(!particle_upload::count_ok(count,2,result,error))return;try{const Var operation(args[0]),input(args[1]);const auto out=static_cast<Owner*>(instance)->operate(operation.integer(),input);new_copy(result,out.data);}catch(const std::exception& reason){auto out=static_cast<Owner*>(instance)->result(false);set(out,"error",Var::text(reason.what()));set(out,"partial",Var::boolean(true));new_copy(result,out.data);}}
void configure_body(void*,GDExtensionClassInstancePtr instance,const GDExtensionConstVariantPtr* args,
                    GDExtensionInt count,GDExtensionVariantPtr result,GDExtensionCallError* error){
 if(!particle_upload::count_ok(count,1,result,error))return;
 auto& owner=*static_cast<Owner*>(instance);
 try{
  if(get_type(args[0])!=GDEXTENSION_VARIANT_TYPE_DICTIONARY)
   throw std::runtime_error("Expected body binding dictionary");
  owner.configure_body(Var(args[0]));
  const auto ok=Var::dictionary();
  new_copy(result,ok.data);
 }catch(const std::exception& reason){
  auto out=Var::dictionary();
  set(out,"error",Var::text(reason.what()));
  new_copy(result,out.data);
 }
}
// The non-profiled body caller consumes errors only. An empty String
// is success. Never retain the five borrowed arguments beyond this call.
void apply_body(void*,GDExtensionClassInstancePtr instance,const GDExtensionConstVariantPtr* args,
                GDExtensionInt count,GDExtensionVariantPtr result,GDExtensionCallError* error){
 if(!particle_upload::count_ok(count,5,result,error))return;
 try{
  auto& owner=*static_cast<Owner*>(instance);
  owner.open();
  if(!owner.sparse_channels||!owner.errors_only)throw std::runtime_error("Expected creature body pose storage");
  if(get_type(args[0])!=GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY||
     get_type(args[4])!=GDEXTENSION_VARIANT_TYPE_DICTIONARY)
   throw std::runtime_error("Expected body plan and manual pose bindings");
  owner.operate(1,Var(),args);
  const auto ok=Var::text("");
  new_copy(result,ok.data);
 }catch(const std::exception& reason){
  const auto failure=Var::text(reason.what());
  new_copy(result,failure.data);
 }
}
template<class Property>void register_owner(Property property){
 Name node_name("Node3D"),material_name("BaseMaterial3D"),pos("set_position"),quat("set_quaternion"),scale_name("set_scale"),albedo("set_albedo"),emission("set_emission"),feature("set_feature"),transparency("set_transparency");set_position=class_method(node_name.data,pos.data,3460891852);set_quaternion=class_method(node_name.data,quat.data,1727505552);set_scale=class_method(node_name.data,scale_name.data,3460891852);set_albedo=class_method(material_name.data,albedo.data,2920490490);set_emission=class_method(material_name.data,emission.data,2920490490);set_feature=class_method(material_name.data,feature.data,2819288693);set_transparency=class_method(material_name.data,transparency.data,3435651667);if(!set_position||!set_quaternion||!set_scale||!set_albedo||!set_emission||!set_feature||!set_transparency)return;
 Name name("NwnModelPoseStorage"),base("RefCounted"),method_name("dispatch"),empty(""),operation("operation"),input("input");GDExtensionClassCreationInfo6 info{};info.is_exposed=true;info.is_runtime=true;info.create_instance_func=create;info.free_instance_func=free;register_class(library,name.data,base.data,&info);registered=true;
 auto ret=property(GDEXTENSION_VARIANT_TYPE_DICTIONARY,empty);GDExtensionPropertyInfo args[]={property(GDEXTENSION_VARIANT_TYPE_INT,operation),property(GDEXTENSION_VARIANT_TYPE_DICTIONARY,input)};GDExtensionClassMethodArgumentMetadata metadata[2]{};GDExtensionClassMethodInfo method{};method.name=method_name.data;method.call_func=dispatch;method.method_flags=GDEXTENSION_METHOD_FLAG_NORMAL;method.has_return_value=true;method.return_value_info=&ret;method.argument_count=2;method.arguments_info=args;method.arguments_metadata=metadata;register_method(library,name.data,&method);
 Name bind_body("configure_body");
 method.name=bind_body.data;
 method.call_func=configure_body;
 method.argument_count=1;
 method.arguments_info=&args[1];
 register_method(library,name.data,&method);
 Name direct("apply_body"),plan("plan"),phase("time"),weight("weight"),amount("scale"),manual("manual");
 auto message=property(GDEXTENSION_VARIANT_TYPE_STRING,empty);
 GDExtensionPropertyInfo body_args[]={
  property(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,plan),
  property(GDEXTENSION_VARIANT_TYPE_FLOAT,phase),property(GDEXTENSION_VARIANT_TYPE_FLOAT,weight),
  property(GDEXTENSION_VARIANT_TYPE_FLOAT,amount),property(GDEXTENSION_VARIANT_TYPE_DICTIONARY,manual)};
 GDExtensionClassMethodArgumentMetadata body_types[5]{};
 method.name=direct.data;
 method.call_func=apply_body;
 method.return_value_info=&message;
 method.argument_count=5;
 method.arguments_info=body_args;
 method.arguments_metadata=body_types;
 register_method(library,name.data,&method);
}
void unregister_owner(){if(registered){Name name("NwnModelPoseStorage");unregister_class(library,name.data);registered=false;}}
}
