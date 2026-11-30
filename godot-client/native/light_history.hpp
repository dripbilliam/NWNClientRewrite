// LightManager::PrioritizeLights / ControlLightsFade, original SHA pinned in
// the independent instruction oracle. SetupLightsForThisPositionAndRadius is
// the main world's sphere collection. Optional supplied candidate/view lists
// remain explicit boundaries; static BSP bake/per-mesh lighting is separate.
namespace light_history {
bool registered=false;
double number(const Var& input,const char* name,double fallback){if(!has(input,name))return fallback;const auto value=get(input,name);return value.type()==GDEXTENSION_VARIANT_TYPE_BOOL?(value.boolean()?1:0):value.number();}
int64_t id_value(const Var& value){const auto n=value.number();if(!std::isfinite(n)||std::trunc(n)!=n||std::abs(n)>9007199254740991.0)throw std::runtime_error("Native light identity is invalid");return static_cast<int64_t>(n);}
using ViewBounds = std::array<float, 4>;

struct FadeView {
 std::array<std::array<float, 4>, 6> planes{};
 size_t count = 0;
 int64_t tests = 0;
 uint64_t revision = 1;

 void update(const Var& input) {
  Var source = get(input, "fade_view_planes");
  if (source.type() != GDEXTENSION_VARIANT_TYPE_ARRAY)
   throw std::runtime_error("Native fade view requires a Plane array");
  const auto length = size(source);
  if (length != 0 && length != static_cast<int64_t>(planes.size()))
   throw std::runtime_error("Native fade view requires zero or six planes");
  count = static_cast<size_t>(length);
  for (size_t index = 0; index < count; ++index) {
   Var plane = at(source, static_cast<int64_t>(index));
   if (plane.type() != GDEXTENSION_VARIANT_TYPE_PLANE)
    throw std::runtime_error("Native fade view requires Plane elements");
   to[GDEXTENSION_VARIANT_TYPE_PLANE](planes[index].data(), plane.data);
  }
  ++revision;
 }

 bool contains(const ViewBounds& bounds) {
  ++tests;
  if (count == 0) return true;
  static const auto distance_to = [] {
   Name name("distance_to");
   return builtin_method(GDEXTENSION_VARIANT_TYPE_PLANE, name.data, 1047977935);
  }();
  if (!distance_to) throw std::runtime_error("Native Plane.distance_to binding unavailable");
  const V3 center{bounds[0], bounds[1], bounds[2]};
  const GDExtensionConstTypePtr args[] = {center.data()};
  for (size_t index = 0; index < count; ++index) {
   double distance = 0;
   distance_to(planes[index].data(), args, &distance, 1);
   if (distance > bounds[3]) return false;
  }
  return true;
 }
};

struct Light {
 int64_t id=0,owner=0;V3 color{},position{};float radius=0,multiplier=1,fade[2]{},score=0,distance=0;
 int32_t priority=4,override_value=0,dynamic=1;bool affect=true,fading=true,in_view=true;
 ViewBounds view_bounds{};
 bool has_view_bounds = false;
 uint64_t tested_view = 0;
 void update(const Var& row){
  if(has(row,"color"))color=values<3>(get(row,"color"));if(has(row,"position"))position=values<3>(get(row,"position"));
  radius=static_cast<float>(number(row,"radius",radius));multiplier=static_cast<float>(number(row,"multiplier",multiplier));
  owner=static_cast<int64_t>(number(row,"owner",static_cast<double>(owner)));priority=static_cast<int32_t>(number(row,"priority",priority));override_value=static_cast<int32_t>(number(row,"override",override_value));dynamic=static_cast<int32_t>(number(row,"dynamic",dynamic));
  affect=number(row,"affect",affect?1:0)!=0;fading=number(row,"fading",fading?1:0)!=0;
  if (has(row, "fade_view_bounds")) {
   Var bounds = get(row, "fade_view_bounds");
   if (bounds.type() != GDEXTENSION_VARIANT_TYPE_VECTOR4)
    throw std::runtime_error("Native fade view bounds require a Vector4");
   ViewBounds next_bounds{};
   to[GDEXTENSION_VARIANT_TYPE_VECTOR4](next_bounds.data(), bounds.data);
   if (!has_view_bounds || next_bounds != view_bounds) tested_view = 0;
   view_bounds = next_bounds;
   has_view_bounds = true;
  } else in_view=number(row,"in_view",1)!=0;
  for(auto v:color)if(!std::isfinite(v))throw std::runtime_error("Nonfinite native light color");for(auto v:position)if(!std::isfinite(v))throw std::runtime_error("Nonfinite native light position");if(!std::isfinite(radius)||!std::isfinite(multiplier))throw std::runtime_error("Nonfinite native light range");
 }
 float adjusted_radius(bool enhanced,float cutoff)const{float range=radius;if(range<1000){range=range*multiplier;if(enhanced){const auto peak=std::max(color[2],std::max(color[1],color[0]));if(peak>1)range=range*peak;range=cutoff*range;}}return range;}
 bool collect(const V3& focus,float sphere,bool enhanced,float cutoff)const{
  if((!dynamic&&!affect)||radius<=0||radius>=1000||multiplier<=0||(color[0]==0&&color[1]==0&&color[2]==0))return false;
  const auto x=position[0]-focus[0],y=position[1]-focus[1],z=position[2]-focus[2],range=adjusted_radius(enhanced,cutoff)+sphere;
  return ((y*y+x*x)+z*z)<range*range;
 }
 float speed(bool enhanced,float cutoff)const{
  auto rgb=color;float range=radius;const auto peak=std::max(rgb[2],std::max(rgb[1],rgb[0]));
  if(radius<1000){range=range*multiplier;if(enhanced){if(peak>1){for(auto& v:rgb)v=v/peak;range=range*peak;}range=cutoff*range;}}
  return 10.0f/std::clamp(range*std::max(rgb[2],std::max(rgb[1],rgb[0])),1.0f,10.0f);
 }
 void rank(const V3& focus,int64_t only){
  const V3 d{position[0]-focus[0],position[1]-focus[1],position[2]-focus[2]};distance=std::sqrt((d[0]*d[0]+d[1]*d[1])+d[2]*d[2]);
  const float peak=std::max(std::abs(color[2]),std::max(std::abs(color[1]),std::abs(color[0])));
  if(peak<=0||radius<=0||multiplier<=0)score=100000;
  else if(owner&&owner==only)score=-1;
  else{const auto p=override_value?override_value:priority;const float strength=fading?(multiplier*radius)*peak:20.0f;score=(static_cast<float>(p+1)*distance)/(static_cast<float>(dynamic+4)*(strength+1.0f));}
 }
};
#include "stock_shadow_light_bridge.inc"

struct Owner {
 struct LampWatch {
  particle_pose_handle::Endpoint node;
  int64_t id=0;
  uint64_t revision=0, membership=0;
 };
 std::unordered_map<int64_t,Light> lights;std::array<Light,2> area;bool area_present[2]{},closed=false,enhanced=true;float cutoff=2;
 std::vector<int64_t> active[2],order,registration,collected,legacy_dynamic_order;int64_t steps=0;Var calls=array_empty();
 std::unordered_map<int64_t,LampWatch> lamp_watches;
 std::vector<LampWatch*> lamp_watch_order;
 std::vector<int64_t> changed_lamps;
 uint64_t lamp_membership=0;
 FadeView fade_view;
 bool query_fade_view = false;
 std::unique_ptr<StockShadowLightBridge> stock_shadow;
 void set_lamp_watches(Var rows){
  const auto count=size(rows);
  if(count>16384)throw std::runtime_error("Native lamp watch exceeds bounded physical registry");
  ++lamp_membership;
  lamp_watch_order.clear();
  for(int64_t index=0;index<count;++index){
   const auto id=id_value(at(rows,index));
   auto& watch=lamp_watches[id];
   watch.id=id;
   watch.membership=lamp_membership;
   lamp_watch_order.push_back(&watch);
  }
  for(auto it=lamp_watches.begin();it!=lamp_watches.end();){
   if(it->second.membership!=lamp_membership)it=lamp_watches.erase(it);
   else ++it;
  }
 }
 Var packed_changed_lamps() const {
  constexpr auto type=GDEXTENSION_VARIANT_TYPE_PACKED_INT64_ARRAY;
  alignas(8) uint8_t raw[16];
  ptr_constructor(type,0)(raw,nullptr);
  struct Guard {void* raw;~Guard(){ptr_destructor(type)(raw);}} guard{raw};
  const auto count=static_cast<int64_t>(changed_lamps.size());
  if(count>0){
   int64_t status=-1;
   const GDExtensionConstTypePtr args[]={&count};
   particle_counters::packed_resize(raw,args,&status,1);
   if(status!=0)throw std::runtime_error("Native lamp watch result allocation failed");
   std::copy(changed_lamps.begin(),changed_lamps.end(),particle_counters::packed_write(raw,0));
  }
  Var out;
  destroy(out.data);
  from[type](out.data,raw);
  return out;
 }
 Var poll_lamp_watches(const Var& input){
  if(closed||!lamp_watches_supported())throw std::runtime_error("Native lamp transform proof unavailable");
  if(has(input,"ids"))set_lamp_watches(get(input,"ids"));
  changed_lamps.clear();
  for(auto* entry:lamp_watch_order){
   auto& watch=*entry;
   const auto identity=static_cast<uint64_t>(watch.id);
   auto node=watch.node.current(identity);
   if(!node){
    node=instance_from_id(identity);
    if(node&&cast_object(node,node_tag))watch.node.retain(identity,node);
    else node=nullptr;
   }
   const auto revision=node?watch.node.light_revision(node):0;
   if(revision==0||revision!=watch.revision)changed_lamps.push_back(watch.id);
   watch.revision=revision;
  }
  auto out=Var::dictionary();
  set(out,"check_ids",packed_changed_lamps());
  set(out,"skipped",Var::integer(static_cast<int64_t>(lamp_watch_order.size()-changed_lamps.size())));
  return out;
 }
 static bool lamp_watches_supported(){
  return particle_pose_handle::dirty_active()&&particle_counters::packed_resize&&particle_counters::packed_write;
 }
 Light& lamp(int64_t id){auto it=lights.find(id);if(it==lights.end())throw std::runtime_error("Native light candidate has no physical lamp");return it->second;}
 void updates(const Var& input,bool initial){
  if(has(input,"enhanced"))enhanced=get(input,"enhanced").boolean();if(has(input,"cutoff"))cutoff=f(input,"cutoff");
  if(has(input,"lights")){auto rows=get(input,"lights");if(size(rows)>16384)throw std::runtime_error("Native light input exceeds bounded physical registry");for(int64_t n=0;n<size(rows);++n){auto row=at(rows,n);const auto id=has(row,"id")?id_value(get(row,"id")):n;auto [it,inserted]=lights.try_emplace(id);auto& light=it->second;light.id=id;light.update(row);if(inserted)registration.push_back(id);if(initial||inserted){light.fade[0]=static_cast<float>(number(row,"fade0",0));light.fade[1]=static_cast<float>(number(row,"fade1",0));}}}
  for(int n=0;n<2;++n){const auto name=n==0?"ambient":"diffuse";if(!has(input,name))continue;auto row=get(input,name);area_present[n]=!row.nil();if(area_present[n]){area[n].update(row);if(initial){area[n].fade[0]=static_cast<float>(number(row,"fade0",0));area[n].fade[1]=static_cast<float>(number(row,"fade1",0));}}}
 }
 static bool contains(const std::vector<int64_t>& list,int64_t id){return std::find(list.begin(),list.end(),id)!=list.end();}
 static int64_t rank_index(const std::vector<int64_t>& selected,int64_t id){
  const auto it=std::find(selected.begin(),selected.end(),id);
  return it==selected.end()?-1:static_cast<int64_t>(it-selected.begin());
 }
 void prepare_order(const Var& input,int64_t only){
  if(closed)throw std::runtime_error("Native light history is closed");updates(input,false);order.clear();
  const auto focus=has(input,"focus")?values<3>(get(input,"focus")):V3{};
  if(has(input,"collect_radius")){const auto radius=f(input,"collect_radius");for(auto id:registration)if(lamp(id).collect(focus,radius,enhanced,cutoff))order.push_back(id);}
  else{auto candidates=get(input,"candidates");if(size(candidates)>16384)throw std::runtime_error("Native light candidates exceed bounded physical registry");for(int64_t n=0;n<size(candidates);++n){const auto id=id_value(at(candidates,n));lamp(id);if(contains(order,id))throw std::runtime_error("Duplicate native light candidate");order.push_back(id);}}
  collected=order;
  if(number(input,"sort",1)!=0){for(auto id:order)lamp(id).rank(focus,only);particle_native_sort::sort(order,[&](auto a,auto b){return lamp(a).score<lamp(b).score;});}
 }
 void apply_fade(const std::vector<int64_t>& selected,int channel,int64_t only,uint32_t maximum,bool head,float dt,bool publish){
  auto& old=active[channel];
  int32_t slots=static_cast<int32_t>(maximum)-(head?2:0);
  if(only){slots=0;for(auto id:selected){if(lamp(id).owner!=only)break;++slots;}slots=std::min(slots,static_cast<int32_t>(maximum));}
  for(int64_t n=static_cast<int64_t>(old.size())-1;n>=0;--n){auto& light=lamp(old[static_cast<size_t>(n)]);const auto index=rank_index(selected,light.id);auto& fade=light.fade[channel];bool remove=index<0;
   if(!remove&&index<slots){if(fade<1)fade=std::min(light.speed(enhanced,cutoff)*dt+fade,1.0f);}
   else if(!remove){
    // Only a previously admitted lamp outside the selected slots uses
    // frustum membership. Ranking and fresh admission use the sphere.
    if (query_fade_view && light.has_view_bounds && light.tested_view != fade_view.revision) {
     light.in_view = fade_view.contains(light.view_bounds);
     light.tested_view = fade_view.revision;
    }
    if (!light.in_view) remove = true;
    else { fade = fade - light.speed(enhanced,cutoff)*dt; remove = fade < 0; }
   }
   if(remove){fade=0;old.erase(old.begin()+n);}
  }
  int new_nonfading=0;for(int32_t n=0;n<slots&&n<static_cast<int32_t>(selected.size());++n){auto& light=lamp(selected[static_cast<size_t>(n)]);if(!light.fading&&!contains(old,light.id)&&(!only||light.owner==only))++new_nonfading;}
  int free=slots-static_cast<int>(old.size());
  for(int64_t n=static_cast<int64_t>(old.size())-1;free<new_nonfading&&n>=0;--n){const auto index=rank_index(selected,old[static_cast<size_t>(n)]);if(index<0||index>=slots){old.erase(old.begin()+n);++free;}} // Native eviction leaves Part fade untouched.
  for(auto id:selected){if(static_cast<int64_t>(old.size())>=slots)break;if(contains(old,id))continue;auto& light=lamp(id);old.push_back(id);light.fade[channel]=light.fading?std::min(light.speed(enhanced,cutoff)*dt,1.0f):1.0f;}
  for(int n=0;n<2;++n)if(area_present[n]){auto& light=area[n];auto& fade=light.fade[channel];if(!only||only==light.owner){if(fade<1)fade=std::min(light.speed(enhanced,cutoff)*dt+fade,1.0f);}else fade=std::max(fade-light.speed(enhanced,cutoff)*dt,0.0f);}
  ++steps;
  if(!publish)return;
  calls=array_empty();auto append=[&](Var row){method(calls,"append",{row});};int slot=0;
  if(head){auto row=Var::dictionary();set(row,"kind",Var::text("headlight"));append(row);slot=2;}
  for(auto id:old){if(slot>=static_cast<int>(maximum))break;auto row=Var::dictionary();set(row,"kind",Var::text("draw"));set(row,"id",Var::integer(id));set(row,"slot",Var::integer(slot++));set(row,"fade",Var::number(lamp(id).fade[channel]));append(row);}
  while(slot<static_cast<int>(maximum)){auto row=Var::dictionary();set(row,"kind",Var::text("disable"));set(row,"slot",Var::integer(slot++));append(row);}
 }
 Var area_fades() const{
  auto areas=array_empty();
  for(const auto& light:area)method(areas,"append",{array(std::array<float,2>{light.fade[0],light.fade[1]})});
  return areas;
 }
 Var step(const Var& input){
  const bool legacy=has(input,"legacy_water_main_effects");
  const bool has_early_capture=has(input,"capture_legacy_early_lights");
  const auto early_capture=has_early_capture?get(input,"capture_legacy_early_lights"):Var();
  if(has_early_capture&&early_capture.type()!=GDEXTENSION_VARIANT_TYPE_BOOL)
   throw std::runtime_error("Early light capture requires a boolean opt-in");
  const bool capture_early=has_early_capture&&early_capture.boolean();
  const bool has_actor_capture=has(input,"capture_legacy_actor_lights");
  const auto actor_capture=has_actor_capture?get(input,"capture_legacy_actor_lights"):Var();
  if(has_actor_capture&&actor_capture.type()!=GDEXTENSION_VARIANT_TYPE_BOOL)
   throw std::runtime_error("Actor light capture requires a boolean opt-in");
  const bool capture_actor=has_actor_capture&&actor_capture.boolean();
  if(capture_early&&!legacy)
   throw std::runtime_error("Early light capture requires the nonenhanced schedule");
  if(capture_actor&&!legacy)
   throw std::runtime_error("Actor light capture requires the nonenhanced schedule");
  bool pre_water_effects=false;
  if(legacy){
   const auto gate=get(input,"legacy_water_main_effects");
   const auto mode=get(input,"enhanced");
   if(gate.type()!=GDEXTENSION_VARIANT_TYPE_BOOL||mode.type()!=GDEXTENSION_VARIANT_TYPE_BOOL||mode.boolean())
    throw std::runtime_error("Legacy water schedule requires an explicit nonenhanced scene and main-effect gate");
   pre_water_effects=gate.boolean();
  }
  const auto only=static_cast<int64_t>(number(input,"only_owner",0));
  const auto maximum=std::min<uint32_t>(static_cast<uint32_t>(number(input,"maximum",128)),128);
  const bool head=number(input,"headlight",0)!=0;
  const float delta=std::max(static_cast<float>(number(input,"delta",1.0/60)),.0001f);
  prepare_order(input,only);
  if(!legacy){
   apply_fade(order,number(input,"channel",0)==0?0:1,only,maximum,head,delta,true);
   return Var();
  }
  // Retail keeps one ranked full list. The early subset preserves its order.
  legacy_dynamic_order.clear();
  for(const auto id:order)
   if(lamp(id).dynamic==1)legacy_dynamic_order.push_back(id);
  apply_fade(legacy_dynamic_order,1,only,maximum,head,delta,capture_early); // 0x1400d121d
  Var early;
  if(capture_early){
   early=Var::dictionary();
   set(early,"calls",calls);
   set(early,"area_fades",area_fades());
   set(early,"step",Var::integer(steps));
  }
  apply_fade(order,0,only,maximum,head,delta,capture_actor); // 0x1400ce266
  Var actor;
  if(capture_actor){
   actor=Var::dictionary();
   set(actor,"calls",calls);
   set(actor,"area_fades",area_fades());
   set(actor,"step",Var::integer(steps));
  }
  if(pre_water_effects)apply_fade(order,0,only,maximum,head,delta,false); // 0x1400d21e3
  apply_fade(order,0,only,maximum,head,delta,true); // 0x1400d2213
  auto water=Var::dictionary();
  set(water,"calls",calls);
  set(water,"area_fades",area_fades());
  set(water,"step",Var::integer(steps));
  if(capture_early)set(water,"early_dynamic",early);
  if(capture_actor)set(water,"dynamic_geometry",actor);
  apply_fade(order,0,only,maximum,head,delta,false); // 0x1400d27dd
  return water;
 }
 static Var ids(const std::vector<int64_t>& rows){auto out=array_empty();for(auto id:rows)method(out,"append",{Var::integer(id)});return out;}
 Var result(bool full)const{
  auto out=Var::dictionary();set(out,"closed",Var::boolean(closed));set(out,"steps",Var::integer(steps));set(out,"calls",calls);set(out,"active0",ids(active[0]));set(out,"active1",ids(active[1]));set(out,"area_fades",area_fades());
  if(full){set(out,"order",ids(order));set(out,"collected",ids(collected));auto rows=array_empty();std::vector<int64_t> sorted;for(const auto& [id,light]:lights)sorted.push_back(id);std::sort(sorted.begin(),sorted.end());for(auto id:sorted){const auto& light=lights.at(id);auto row=Var::dictionary();set(row,"id",Var::integer(id));set(row,"fade0",Var::number(light.fade[0]));set(row,"fade1",Var::number(light.fade[1]));set(row,"score",Var::number(light.score));set(row,"distance",Var::number(light.distance));method(rows,"append",{row});}set(out,"lights",rows);}return out;
 }
 Var operate(int64_t operation,const Var& input){
  if(operation==0){if(closed)throw std::runtime_error("Native light history cannot reopen");
   std::unique_ptr<StockShadowLightBridge> next_shadow;
   if (has(input, "stock_shadow_scope")) {
    next_shadow = std::make_unique<StockShadowLightBridge>(get(input, "stock_shadow_scope"));
   }
   lights.clear();active[0].clear();active[1].clear();order.clear();registration.clear();collected.clear();area={};area_present[0]=area_present[1]=false;steps=0;calls=array_empty();updates(input,true);for(int n=0;n<2;++n){const auto name=n==0?"active0":"active1";if(has(input,name)){auto list=get(input,name);for(int64_t j=0;j<size(list);++j){const auto id=id_value(at(list,j));lamp(id);active[n].push_back(id);}}}
   query_fade_view = number(input, "request_fade_view_support", 0) != 0;
   fade_view = {};
   auto out = result(true);
   stock_shadow = std::move(next_shadow);
   if (has(input, "request_stock_shadow_selection")) set(out, "stock_shadow_selection_version", Var::integer(1));
   if (has(input, "request_legacy_water_schedule")) set(out, "legacy_water_schedule_supported", Var::boolean(true));
   if (has(input, "request_legacy_early_lights")) set(out, "legacy_early_lighting_supported", Var::boolean(true));
   if (has(input, "request_legacy_actor_lights")) set(out, "legacy_actor_lighting_supported", Var::boolean(true));
   if (has(input, "request_fade_view_support")) set(out, "fade_view_supported", Var::boolean(true));
   if (has(input, "request_lamp_watches")) {
    lamp_watches.clear(); lamp_watch_order.clear();
    set(out, "lamp_watches_supported", Var::boolean(lamp_watches_supported()));
   }
   return out;
  }
  if (operation == 1) {
   if (has(input, "fade_view_planes")) {
    fade_view.update(input);
    query_fade_view = true;
   }
   fade_view.tests = 0;
   auto water=step(input);
   Var out = result(number(input, "full", 0) != 0);
   if(!water.nil())set(out,"legacy_water",water);
   if (query_fade_view) set(out, "fade_view_tests", Var::integer(fade_view.tests));
   if (stock_shadow && has(input, "stock_shadow_frame")) {
    set(out, "stock_shadow_frame", stock_shadow->frame(get(input, "stock_shadow_frame"), lights, order));
   }
   return out;
  }
  if(operation==2){
   auto out=result(true);
   if (has(input, "request_stock_shadow_selection")) set(out, "stock_shadow_selection_version", Var::integer(1));
   if (has(input, "request_stock_shadow_build_flags")) set(out, "stock_shadow_build_flags_version", Var::integer(1));
   if(has(input,"request_legacy_water_schedule"))set(out,"legacy_water_schedule_supported",Var::boolean(true));
   if(has(input,"request_legacy_early_lights"))set(out,"legacy_early_lighting_supported",Var::boolean(true));
   if(has(input,"request_legacy_actor_lights"))set(out,"legacy_actor_lighting_supported",Var::boolean(true));
   return out;
  }
  if(operation==3){auto rows=get(input,"ids");for(int64_t n=0;n<size(rows);++n){const auto id=id_value(at(rows,n));for(auto* list:{&active[0],&active[1],&order,&registration,&collected})list->erase(std::remove(list->begin(),list->end(),id),list->end());lights.erase(id);}return result(false);}
  if(operation==4)return poll_lamp_watches(input);
  if (operation == 5) {
   if (closed) throw std::runtime_error("Native light history is closed");
   std::unique_ptr<StockShadowLightBridge> next;
   if (has(input, "stock_shadow_scope")) {
    next = std::make_unique<StockShadowLightBridge>(get(input, "stock_shadow_scope"));
   }
   stock_shadow = std::move(next);
   auto out = Var::dictionary();
   set(out, "stock_shadow_selection_version", Var::integer(1));
   set(out, "armed", Var::boolean(stock_shadow != nullptr));
   return out;
  }
  if(operation==8){lamp_watches.clear();lamp_watch_order.clear();lights.clear();active[0].clear();active[1].clear();order.clear();registration.clear();collected.clear();calls=array_empty();stock_shadow.reset();closed=true;return result(false);}throw std::runtime_error("Unknown native light history operation");
 }
};
GDExtensionObjectPtr create(void*,GDExtensionBool notify){Name base("RefCounted"),name("NwnLightHistory");auto object=construct_object(base.data);auto* owner=new Owner();set_instance(object,name.data,owner);if(notify){Var v;destroy(v.data);from[GDEXTENSION_VARIANT_TYPE_OBJECT](v.data,&object);method(v,"notification",{Var::integer(0)});}return object;}
void free(void*,GDExtensionClassInstancePtr instance){delete static_cast<Owner*>(instance);}
void dispatch(void*,GDExtensionClassInstancePtr instance,const GDExtensionConstVariantPtr* args,GDExtensionInt count,GDExtensionVariantPtr result,GDExtensionCallError* error){if(!particle_upload::count_ok(count,2,result,error))return;try{const Var operation(args[0]),input(args[1]);const auto out=static_cast<Owner*>(instance)->operate(operation.integer(),input);new_copy(result,out.data);}catch(const std::exception& reason){auto out=Var::dictionary();set(out,"error",Var::text(reason.what()));new_copy(result,out.data);}}
template<class Property>void register_owner(Property property){Name name("NwnLightHistory"),base("RefCounted"),method_name("dispatch"),empty(""),operation("operation"),input("input");GDExtensionClassCreationInfo6 info{};info.is_exposed=true;info.is_runtime=true;info.create_instance_func=create;info.free_instance_func=free;register_class(library,name.data,base.data,&info);registered=true;auto ret=property(GDEXTENSION_VARIANT_TYPE_DICTIONARY,empty);GDExtensionPropertyInfo args[]={property(GDEXTENSION_VARIANT_TYPE_INT,operation),property(GDEXTENSION_VARIANT_TYPE_DICTIONARY,input)};GDExtensionClassMethodArgumentMetadata metadata[2]{};GDExtensionClassMethodInfo method{};method.name=method_name.data;method.call_func=dispatch;method.method_flags=GDEXTENSION_METHOD_FLAG_NORMAL;method.has_return_value=true;method.return_value_info=&ret;method.argument_count=2;method.arguments_info=args;method.arguments_metadata=metadata;register_method(library,name.data,&method);}
void unregister_owner(){if(registered){Name name("NwnLightHistory");unregister_class(library,name.data);registered=false;}}
}
