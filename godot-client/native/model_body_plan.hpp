// Included inside model_plan. Only immutable binary32 body tracks come here.
// A miss returns to the ordinary compiler for its exact admission policy and
// error messages. Do not retain a borrowed pool, actor or temporary tree.
struct BodyCompiler {
 struct Part {
  std::vector<uint32_t> children;
  std::vector<model_control::Controller> controls;
  std::vector<float> values;
  uint32_t channels=0;
 };
 Builder& plan;
 std::vector<Part> parts;
 const Var position=Var::text("position"),rotation=Var::text("quaternion"),orientation=Var::text("orientation");
 const Var linear=Var::text("linear"),slerp=Var::text("slerp");
 Q4 basis{},inverse{};
 explicit BodyCompiler(Builder& output):plan(output){}
 static Q4 quaternion(const Var& value){
  if(value.type()!=GDEXTENSION_VARIANT_TYPE_QUATERNION)throw std::runtime_error("Expected a body basis quaternion");
  Q4 q{};
  to[GDEXTENSION_VARIANT_TYPE_QUATERNION](q.data(),const_cast<uint8_t*>(value.data));
  for(float v:q)if(!std::isfinite(v))throw std::runtime_error("Invalid body basis quaternion");
  return q;
 }
 // Godot Quaternion XYZW order. Preserve both products, including the
 // signed zeros of the actual basis and inverse passed in by PackedKeys.
 static Q4 multiply(const Q4& a,const Q4& b){
  return {
   a[3]*b[0]+a[0]*b[3]+a[1]*b[2]-a[2]*b[1],
   a[3]*b[1]+a[1]*b[3]+a[2]*b[0]-a[0]*b[2],
   a[3]*b[2]+a[2]*b[3]+a[0]*b[1]-a[1]*b[0],
   a[3]*b[3]-a[0]*b[0]-a[1]*b[1]-a[2]*b[2]
  };
 }
 void convert(const float* source,float* dest,bool normalize)const{
  // PackedKeys.client_quaternion first normalizes authored values in
  // GDScript precision, then calls Quaternion.normalized() in real_t.
  Q4 q={source[0],source[1],source[2],source[3]};
  if(normalize){
   const double x=q[0],y=q[1],z=q[2],w=q[3];
   const double length=std::sqrt(x*x+y*y+z*z+w*w);
   if(length>=1e-8){
    for(float& v:q)v=static_cast<float>(v/length);
   }else q={0,0,0,1};
  }
  const float squared=q[0]*q[0]+q[1]*q[1]+q[2]*q[2]+q[3]*q[3];
  if(squared>1e-16){
   const float factor=1.0f/std::sqrt(squared);
   for(float& v:q)v*=factor;
  }else q={0,0,0,1};
  q=multiply(multiply(basis,q),inverse);
  dest[0]=q[0];dest[1]=-q[2];dest[2]=q[1];dest[3]=q[3];
 }
 static bool flag(const Var& data,const char* name){
  Var value;
  if(!visual_selection::lookup(data,key(name),value))return false;
  if(value.type()!=GDEXTENSION_VARIANT_TYPE_BOOL)throw std::runtime_error("Invalid key format flag");
  return value.boolean();
 }
 bool append(const Var& track){
  const auto slot=get(track,"part").integer();
  if(slot<0||static_cast<uint64_t>(slot)>=parts.size())return false;
  auto& part=parts[static_cast<size_t>(slot)];
  const auto field=get(track,"property");
  const bool rotating=visual_selection::same(field,rotation);
  if(!rotating&&!visual_selection::same(field,position))return false;
  if(!visual_selection::same(get(track,"source_property"),rotating?orientation:position))return false;
  const auto interpolation=get(track,"sourceInterpolation");
  if(!visual_selection::same(interpolation,linear)&&(!rotating||!visual_selection::same(interpolation,slerp)))return false;
  const uint32_t channel=rotating?2:1;
  if(part.channels&channel)return false;
  const int64_t width=rotating?4:3;
  Var optional;
  const auto data=get(track,"native_keys");
  if(data.type()!=GDEXTENSION_VARIANT_TYPE_DICTIONARY||get(data,"components").integer()!=width||
     flag(data,"bezier")||flag(data,"ascii_axis_angle")||visual_selection::lookup(data,key("time_values"),optional))return false;
  const auto source=get(data,"values");
  if(source.type()!=GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY)return false;
  const auto count=get(data,"rows").integer(),start=get(data,"first").integer(),times=get(data,"times").integer();
  if(count<1||count>65535||times<0||start<0)return false;
  const auto added=static_cast<uint32_t>(count*(1+width));
  if(part.values.size()+added>65535||added>key_limit-plan.total_keys)return false;
  animation_keys::Pool pool(source.data);
  GDExtensionInt length=0;
  animation_keys::size_method(pool.raw,nullptr,&length,0);
  if(times>length-count||start>length-count*width)return false;
  const auto* values=animation_keys::element(pool.raw,0);
  if(!values)return false;
  const auto first_time=part.values.size();
  part.values.resize(first_time+added);
  auto* out=part.values.data()+first_time;
  float last=-1;
  for(int64_t row=0;row<count;++row){
   const float time=values[times+row];
   if(!std::isfinite(time)||time<0||time<last)return false;
   out[row]=time;last=time;
  }
  const bool normalize=rotating&&!flag(data,"axis_angle_converted");
  const double scale=!rotating&&visual_selection::lookup(track,key("position_scale"),optional)?optional.number():1.0;
  for(int64_t row=0;row<count;++row){
   const auto* input=values+start+row*width;
   auto* dest=out+count+row*width;
   for(int64_t axis=0;axis<width;++axis)if(!std::isfinite(input[axis]))return false;
   if(rotating)convert(input,dest,normalize);
   else for(int axis=0;axis<3;++axis)dest[axis]=static_cast<float>(input[axis]*scale);
   for(int64_t axis=0;axis<width;++axis)if(!std::isfinite(dest[axis]))return false;
  }
  const auto time_index=static_cast<int64_t>(first_time);
  part.controls.emplace_back(count,width,time_index,time_index+count,rotating?28:16);
  part.channels|=channel;
  plan.total_keys+=added;
  return true;
 }
 // The existing plan format numbers nodes and pools before their children,
 // but appends each child index list after its descendants. Keep both orders.
 uint32_t visit(uint32_t slot,uint32_t depth){
  if(depth>1000)throw std::runtime_error("Body plan depth exceeds routing limit");
  auto& part=parts[slot];
  const auto index=static_cast<uint32_t>(plan.nodes.size());
  plan.nodes.emplace_back();
  Node node;
  node.id=slot;
  node.flags=1;
  node.control_first=static_cast<uint32_t>(plan.controllers.size());
  node.control_count=static_cast<uint32_t>(part.controls.size());
  if(node.control_count){
   plan.controllers.insert(plan.controllers.end(),part.controls.begin(),part.controls.end());
   node.pool=static_cast<uint32_t>(plan.pools.size());
   plan.pools.emplace_back(Var{});
   plan.pools.back().values.swap(part.values);
   ++plan.packed_pools;
  }
  for(auto& child:part.children)child=visit(child,depth+1);
  node.child_first=static_cast<uint32_t>(plan.children.size());
  node.child_count=static_cast<uint32_t>(part.children.size());
  plan.children.insert(plan.children.end(),part.children.begin(),part.children.end());
  plan.nodes[index]=node;
  return index;
 }
 bool compile(const Var& input){
  const auto topology=get(input,"parents");
  if(topology.type()!=GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY)return false;
  const raster_conversion::Bytes parents(topology.data);
  const auto count=parents.size()/4;
  if(!count||count>record_limit||parents.size()%4||read32(parents.data())!=UINT32_MAX)return false;
  visual_selection::List tracks(get(input,"tracks"));
  const auto total=tracks.length();
  if(total<=0||total>record_limit||static_cast<uint64_t>(total)>count*2)return false;
  basis=quaternion(get(input,"basis"));
  inverse=quaternion(get(input,"inverse"));
  parts.resize(count);
  for(int64_t n=0;n<total;++n)if(!append(tracks.entry(n)))return false;
  for(auto child=static_cast<uint32_t>(count-1);child>0;--child){
   const auto parent=read32(parents.data()+child*4);
   if(parent>=child)return false;
   if(parts[child].channels||!parts[child].children.empty())parts[parent].children.push_back(child);
  }
  for(auto& part:parts)std::reverse(part.children.begin(),part.children.end());
  plan.nodes.reserve(count);
  plan.pools.reserve(count);
  plan.controllers.reserve(static_cast<size_t>(total));
  plan.children.reserve(count-1);
  visit(0,1);
  return true;
 }
};
