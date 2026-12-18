// Private immutable collision data. This replaces interpreter/Variant work per
// face, not Scene membership or the original BSP. Physical face order and the
// polyhit231810 FLOAT operation order are retained; /fp:strict forbids fusion.
namespace scene_geometry {
int outside(const V3& point, const V3& low, const V3& high) {
 int mask = 0;
 for (size_t axis = 0; axis < 3; ++axis) {
  mask |= (point[axis] < low[axis] ? 2 : (point[axis] > high[axis] ? 1 : 0)) << ((2 - axis) * 2);
 }
 return mask;
}

bool authored_box_hit(const V3& start, const V3& end, const V3& low, const V3& high) {
 const int first = outside(start, low, high);
 if (first == 0) return true;
 if (first & outside(end, low, high)) return false;
 // The original finite BoxIntersect tries X, Y, then Z, with f32 arithmetic.
 for (size_t axis = 0; axis < 3; ++axis) {
  const int bits = (first >> ((2 - axis) * 2)) & 3;
  if (!bits) continue;
  const float plane = bits & 2 ? low[axis] : high[axis];
  const float fraction = (plane - start[axis]) / (end[axis] - start[axis]);
  const size_t u = (axis + 1) % 3, v = (axis + 2) % 3;
  const float x = (1.0f - fraction) * start[u] + end[u] * fraction;
  const float y = (1.0f - fraction) * start[v] + end[v] * fraction;
  if (x >= low[u] && x <= high[u] && y >= low[v] && y <= high[v]) return true;
 }
 return false;
}

struct Face { std::array<V3,3> vertices; V3 normal; float constant; uint8_t material; bool excluded; };
struct AabbNode {
 V3 low, high;
 int32_t left, right, face;
};
struct Owner;
std::unordered_map<uint64_t,Owner*> geometry_owners;
uint64_t geometry_serial=0;
double element(const Var& sequence,int64_t index){
 Var out;destroy(out.data);GDExtensionBool valid=0,oob=0;get_indexed(sequence.data,index,out.data,&valid,&oob);
 if(!valid||oob)throw std::runtime_error("Native collision array index invalid");return out.number();
}
struct Owner {
 uint64_t token=++geometry_serial;
 std::vector<Face> faces;
 std::vector<AabbNode> aabb_tree;
 bool configured=false;
 Owner(){geometry_owners[token]=this;}
 ~Owner(){geometry_owners.erase(token);}
 Owner(const Owner&)=delete;
 void configure(const Var& input){
  configured=false;faces.clear();aabb_tree.clear();auto vertices=get(input,"vertices"),indices=get(input,"indices"),planes=get(input,"planes"),types=get(input,"types");
  const auto vertex_count=size(vertices),index_count=size(indices),plane_count=size(planes),type_count=size(types);
  if(vertex_count%3||index_count%3||plane_count!=index_count/3*4)throw std::runtime_error("Native collision array dimensions invalid");
  std::vector<Face> next;next.reserve(static_cast<size_t>(index_count/3));
  for(int64_t at=0;at<index_count;at+=3){
   Face face{};const auto index=at/3;
   for(int64_t corner=0;corner<3;++corner){const auto raw=element(indices,at+corner);if(!std::isfinite(raw)||raw<0||raw>=static_cast<double>(vertex_count/3)||std::trunc(raw)!=raw)throw std::runtime_error("Native collision vertex index invalid");const auto offset=static_cast<int64_t>(raw)*3;
    for(int64_t axis=0;axis<3;++axis)face.vertices[static_cast<size_t>(corner)][static_cast<size_t>(axis)]=static_cast<float>(element(vertices,offset+axis));}
   for(int64_t axis=0;axis<3;++axis)face.normal[static_cast<size_t>(axis)]=static_cast<float>(element(planes,index*4+axis));
   face.constant=static_cast<float>(element(planes,index*4+3));face.material=index<type_count?static_cast<uint8_t>(static_cast<int64_t>(element(types,index))&63):0;
   face.excluded=face.material==30;next.push_back(face);
  }
  faces.swap(next);
  if (has(input,"aabb_nodes")) configure_aabb(input);
  configured=true;
 }
 void configure_aabb(const Var& input) {
  auto nodes=get(input,"aabb_nodes"), bounds=get(input,"aabb_bounds");
  const auto count=size(nodes)/4;
  if (count<=0||size(nodes)!=count*4||size(bounds)!=count*6||count>2000000)
   throw std::runtime_error("Native authored AABB dimensions invalid");
  std::vector<AabbNode> tree;
  tree.reserve(static_cast<size_t>(count));
  for(int64_t i=0;i<count;++i){
   AabbNode row{};
   for(int64_t axis=0;axis<3;++axis){
    const auto k=static_cast<size_t>(axis);
    row.low[k]=static_cast<float>(element(bounds,i*6+axis));
    row.high[k]=static_cast<float>(element(bounds,i*6+axis+3));
    if(!std::isfinite(row.low[k])||!std::isfinite(row.high[k])||row.low[k]>row.high[k])
     throw std::runtime_error("Native authored AABB bounds invalid");
   }
   row.left=static_cast<int32_t>(element(nodes,i*4));
   row.right=static_cast<int32_t>(element(nodes,i*4+1));
   row.face=static_cast<int32_t>(element(nodes,i*4+2));
   if(row.face==-1){
    if(row.left<=i||row.right<=i||row.left>=count||row.right>=count)
     throw std::runtime_error("Native authored AABB child invalid");
   }else if(row.face<0||static_cast<size_t>(row.face)>=faces.size()){
    throw std::runtime_error("Native authored AABB face invalid");
   }
   tree.push_back(row);
  }
  aabb_tree.swap(tree);
 }
 bool aabb_hit(int32_t i,const V3& start,V3& end,V3& normal,uint64_t mask,size_t& tested) const {
  const auto& row=aabb_tree[static_cast<size_t>(i)];
  if(!authored_box_hit(start,end,row.low,row.high))return false;
  if(row.face==-1){
   // HitCheckAABBnode 0x140090170 consumes +0x20 before +0x18.
   // The second test must receive the endpoint written by the first.
   const bool right=aabb_hit(row.right,start,end,normal,mask,tested);
   const bool left=aabb_hit(row.left,start,end,normal,mask,tested);
   return right||left;
  }
  const auto& face=faces[static_cast<size_t>(row.face)];
  if((mask&(uint64_t{1}<<face.material))==0)return false;
  ++tested;
  V3 point{};
  if(!hit(face,start,end,point))return false;
  end=point;normal=face.normal;
  return true;
 }
 Var nearest_aabb(const Var& input) const {
  if(!configured||aabb_tree.empty())throw std::runtime_error("Native authored AABB tree unavailable");
  const auto start=values<3>(get(input,"start"));
  auto end=values<3>(get(input,"end"));
  V3 normal{};
  size_t tested=0;
  const bool found=aabb_hit(0,start,end,normal,static_cast<uint64_t>(get(input,"mask").integer()),tested);
  auto out=Var::dictionary();
  set(out,"hit",Var::boolean(found));
  set(out,"triangle_tests",Var::integer(static_cast<int64_t>(tested)));
  if(found){set(out,"position",array(end));set(out,"normal",array(normal));}
  return out;
 }
 // Every intermediate is a FLOAT, including the distinct distance_start/distance_end dot orders.
 static bool hit(const Face& f,const V3& start,const V3& end,V3& point,bool two_sided=false){
  const auto& n=f.normal;const float distance_start=((n[1]*start[1]+n[0]*start[0])+n[2]*start[2])+f.constant;
  if(!two_sided&&distance_start<0)return false;
  const float distance_end=((n[0]*end[0]+n[1]*end[1])+n[2]*end[2])+f.constant;
  if(distance_start==distance_end)return false;
  if(distance_start<0?distance_end<0:distance_end>0)return false;
  const float t=distance_start/(distance_start-distance_end),a=1.0f-t;
  point={a*start[0]+t*end[0],a*start[1]+t*end[1],t*end[2]+a*start[2]};
  for(size_t i=0;i<3;++i){V3 d{},p{};for(size_t axis=0;axis<3;++axis){d[axis]=f.vertices[(i+1)%3][axis]-f.vertices[i][axis];p[axis]=point[axis]-f.vertices[i][axis];}
   const float x=d[1]*p[2]-p[1]*d[2],z=d[0]*p[1]-d[1]*p[0],y=p[0]*d[2]-d[0]*p[2];
   if(!((y*n[1]+x*n[0])+z*n[2]>=0))return false;
  }return true;
 }
 static bool nearest_faces(const std::vector<Face>& source,const V3& start,V3& end,V3& normal,bool two_sided=false){
  bool found=false;
  for(const auto& face:source){
   if(face.excluded)continue;
   V3 point{};
   if(!hit(face,start,end,point,two_sided))continue;
   normal=face.normal;
   if(two_sided){
    const V3 direction{end[0]-start[0],end[1]-start[1],end[2]-start[2]};
    const float facing=normal[0]*direction[0]+normal[1]*direction[1]+normal[2]*direction[2];
    if(facing>0)for(auto& component:normal)component=-component;
   }
   end=point;
   found=true;
  }
  return found;
 }
 Var nearest(const Var& input) const {
  if(!configured)throw std::runtime_error("Native collision query before configuration");
  const auto start=values<3>(get(input,"start"));auto end=values<3>(get(input,"end"));V3 normal{};const bool found=nearest_faces(faces,start,end,normal);
  Var out;if(found){out=Var::dictionary();set(out,"position",array(end));set(out,"normal",array(normal));}return out;
 }
};
}
GDExtensionObjectPtr scene_geometry_create(void*,GDExtensionBool notify){
 Name base("RefCounted"),name("NwnSceneGeometry");auto object=construct_object(base.data);auto owner=new scene_geometry::Owner();set_instance(object,name.data,owner);
 if(notify){Var value;destroy(value.data);from[GDEXTENSION_VARIANT_TYPE_OBJECT](value.data,&object);method(value,"notification",{Var::integer(0)});}return object;
}
void scene_geometry_free(void*,GDExtensionClassInstancePtr instance){delete static_cast<scene_geometry::Owner*>(instance);}
void scene_geometry_call(void*,GDExtensionClassInstancePtr instance,const GDExtensionConstVariantPtr* args,GDExtensionInt count,GDExtensionVariantPtr result,GDExtensionCallError* error){
 error->error=GDEXTENSION_CALL_OK;if(count!=2){error->error=count<2?GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS:GDEXTENSION_CALL_ERROR_TOO_MANY_ARGUMENTS;error->expected=2;new_nil(result);return;}
 try{auto& owner=*static_cast<scene_geometry::Owner*>(instance);Var operation(args[0]),input(args[1]),out;switch(operation.integer()){case 0:owner.configure(input);out=Var::boolean(!owner.aabb_tree.empty());break;case 3:out=owner.nearest_aabb(input);break;case 1:out=owner.nearest(input);break;case 2:if(!owner.configured)throw std::runtime_error("Native collision identity before configuration");out=Var::integer(static_cast<int64_t>(owner.token));break;default:throw std::runtime_error("Unknown native collision operation");}new_copy(result,out.data);}
 catch(const std::exception& err){auto out=Var::dictionary();set(out,"error",Var::text(err.what()));new_copy(result,out.data);}
}
// The character floor adapter already has Godot vectors in the hit Part's
// local frame. Use the very same authored tree, short ray and material mask
// as dispatch(3), without packing and reading four temporary script Arrays.
void scene_geometry_support(void*, GDExtensionClassInstancePtr instance,
    const GDExtensionConstVariantPtr* args, GDExtensionInt count, GDExtensionVariantPtr result,
    GDExtensionCallError* error) {
 error->error=GDEXTENSION_CALL_OK;
 if(count!=2){
  error->error=count<2?GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS:GDEXTENSION_CALL_ERROR_TOO_MANY_ARGUMENTS;
  error->expected=2;
  new_nil(result);
  return;
 }
 auto out=Var::dictionary();
 try {
  const auto& owner=*static_cast<scene_geometry::Owner*>(instance);
  if(!owner.configured||owner.aabb_tree.empty())throw std::runtime_error("Native authored AABB tree unavailable");
  const auto read=[](GDExtensionConstVariantPtr input)->V3{
   if(get_type(input)!=GDEXTENSION_VARIANT_TYPE_VECTOR3)throw std::runtime_error("Expected a local support Vector3");
   V3 local{};
   to[GDEXTENSION_VARIANT_TYPE_VECTOR3](local.data(),const_cast<void*>(input));
   for(auto component:local)if(!std::isfinite(component))throw std::runtime_error("Nonfinite support segment");
   return {local[0],-local[2],local[1]};
  };
  const auto engine=[](const V3& native){
   V3 value{native[0],native[2],-native[1]};
   Var output;
   destroy(output.data);
   from[GDEXTENSION_VARIANT_TYPE_VECTOR3](output.data,value.data());
   return output;
  };
  const V3 start=read(args[0]);
  V3 limit=read(args[1]),normal{};
  size_t tested=0;
  const bool found=owner.aabb_hit(0,start,limit,normal,~(uint64_t{1}<<30),tested);
  set(out,"hit",Var::boolean(found));
  set(out,"triangle_tests",Var::integer(static_cast<int64_t>(tested)));
  if(found){
   set(out,"position",engine(limit));
   set(out,"normal",engine(normal));
  }
 }catch(const std::exception& reason){
  set(out,"error",Var::text(reason.what()));
 }
 new_copy(result,out.data);
}
template<typename Property>void register_scene_geometry(const Property& property){
 Name name("NwnSceneGeometry"),base("RefCounted"),method_name("dispatch"),empty(""),operation("operation"),input("input");GDExtensionClassCreationInfo6 info{};info.is_exposed=true;info.is_runtime=true;info.create_instance_func=scene_geometry_create;info.free_instance_func=scene_geometry_free;register_class(library,name.data,base.data,&info);
 auto ret=property(GDEXTENSION_VARIANT_TYPE_NIL,empty);ret.usage|=131072;GDExtensionPropertyInfo args[]={property(GDEXTENSION_VARIANT_TYPE_INT,operation),property(GDEXTENSION_VARIANT_TYPE_DICTIONARY,input)};GDExtensionClassMethodArgumentMetadata metadata[2]{};GDExtensionClassMethodInfo m{};m.name=method_name.data;m.call_func=scene_geometry_call;m.method_flags=GDEXTENSION_METHOD_FLAG_NORMAL;m.has_return_value=true;m.return_value_info=&ret;m.argument_count=2;m.arguments_info=args;m.arguments_metadata=metadata;register_method(library,name.data,&m);
 Name support("trace_support"),start_name("local_start"),limit_name("local_limit");
 GDExtensionPropertyInfo support_args[]={property(GDEXTENSION_VARIANT_TYPE_VECTOR3,start_name),property(GDEXTENSION_VARIANT_TYPE_VECTOR3,limit_name)};
 auto support_result=property(GDEXTENSION_VARIANT_TYPE_DICTIONARY,empty);
 m.name=support.data;
 m.call_func=scene_geometry_support;
 m.return_value_info=&support_result;
 m.arguments_info=support_args;
 register_method(library,name.data,&m);
}
