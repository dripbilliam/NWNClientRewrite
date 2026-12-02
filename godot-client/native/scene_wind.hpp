// Original-derived scene wind arithmetic, held once per admitted world.
// Runtime vectors/noise/points stay native. Tokens never retain engine Nodes.
namespace scene_wind {
struct Point {V3 position;float radius,duration,remaining,strength;};
struct Cell {bool ready=false;float strength=0;Q4 rotation{};};
struct GrassInputBytes {
 alignas(8) uint8_t raw[16];
 explicit GrassInputBytes(const Var& vertices) {
  to[GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY](raw, const_cast<uint8_t*>(vertices.data));
 }
 ~GrassInputBytes() { ptr_destructor(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY)(raw); }
 GrassInputBytes(const GrassInputBytes&) = delete;
 GrassInputBytes& operator=(const GrassInputBytes&) = delete;
 const uint8_t* data() const { return packed_bytes_read(raw, 0); }
};
constexpr size_t GRASS_POINT_BYTES = 3 * sizeof(float);
constexpr size_t GRASS_BLADE_BYTES = 6 * GRASS_POINT_BYTES;
constexpr float GRASS_MAX_INTERVAL = 0.10000000149011612f;

struct GrassQuietProof {
 // Holding the actual PackedByteArray keeps its COW backing alive and prevents
 // future writes through aliases from modifying it in place.
 GrassInputBytes backing;
 size_t bytes;
 float height;
 float interval;

 GrassQuietProof(const Var& positions, size_t byte_count, float blade_height, float upper)
     : backing(positions), bytes(byte_count), height(blade_height), interval(upper) {}
};

struct GrassQuietCache {
 static constexpr size_t max_entries = 256;
 static constexpr size_t max_bytes = 2 * 1024 * 1024;
 std::unordered_map<const uint8_t*, GrassQuietProof> proofs;
 std::array<const uint8_t*, max_entries> order{};
 size_t first = 0;
 size_t retained_bytes = 0;
 uint64_t skipped = 0;

 const GrassQuietProof* find(const uint8_t* data) const {
  const auto found = proofs.find(data);
  return found == proofs.end() ? nullptr : &found->second;
 }

 void remember(const Var& positions, const uint8_t* data, size_t bytes, float height, float interval) {
  if (auto found = proofs.find(data); found != proofs.end()) {
   found->second.height = height;
   found->second.interval = interval;
   return;
  }
  while (proofs.size() == max_entries || bytes > max_bytes - retained_bytes) {
   const auto oldest = proofs.find(order[first]);
   retained_bytes -= oldest->second.bytes;
   proofs.erase(oldest);
   first = (first + 1) % max_entries;
  }
  const size_t last = (first + proofs.size()) % max_entries;
  proofs.try_emplace(data, positions, bytes, height, interval);
  order[last] = data;
  retained_bytes += bytes;
 }

 // The caller proved the upper endpoint by comparing the full solved payload.
 // Here ensure the +0 endpoint is exact and the intervening operations are
 // monotone. Fixed left positions also fix the independently derived corners.
 static bool proves_interval(const uint8_t* data, size_t bytes) {
  for (size_t offset = 0; offset < bytes; offset += GRASS_BLADE_BYTES) {
   for (size_t axis = 0; axis < 2; ++axis) {
    const size_t base = offset + axis * sizeof(float);
    float bottom, top;
    std::memcpy(&bottom, data + base, sizeof(float));
    std::memcpy(&top, data + base + 5 * GRASS_POINT_BYTES, sizeof(float));
    if (!std::isnormal(top) || !std::isfinite(bottom - top)) return false;
   }
  }
  return true;
 }

 void clear() {
  proofs.clear();
  first = 0;
  retained_bytes = 0;
 }

 Var diagnostics() const {
  auto out = Var::dictionary();
  set(out, "skips", Var::integer(static_cast<int64_t>(skipped)));
  set(out, "entries", Var::integer(static_cast<int64_t>(proofs.size())));
  set(out, "bytes", Var::integer(static_cast<int64_t>(retained_bytes)));
  return out;
 }
};

struct Owner;
std::unordered_map<uint64_t,Owner*> owners;uint64_t next_token=0;
struct Owner {
 uint64_t token=++next_token;bool configured=false,cache_enabled=true,retired=false,generated_noise=false;
 std::array<float,256> first{},second{};std::array<Cell,256> cells{};
 V3 wind{},step{};float deviation=130,pitch=0,timeout=.5f,elapsed=0,fraction=0;
 uint32_t seed=1;uint64_t draws=0,queries=0,cache_hits=0,cache_misses=0,refills=0;size_t capacity=0;
 std::vector<Point> points;
 GrassQuietCache grass_quiet;
 Owner(){owners[token]=this;}~Owner(){owners.erase(token);}Owner(const Owner&)=delete;
 void invalidate(){for(auto& cell:cells)cell.ready=false;}
 int random(){seed=seed*0x343fdU+0x269ec3U;++draws;return static_cast<int>((seed>>16)&0x7fffU);}
 void fill(std::array<float,256>& field){
  field.fill(0);
  for(int width=16;width>0;width/=2)for(int x=0;x<16;x+=width)for(int y=0;y<16;y+=width){
   const float value=static_cast<float>(random()%(500/(16/width)))/1000.0f;
   for(int a=x;a<x+width;++a)for(int b=y;b<y+width;++b)field[static_cast<size_t>(a*16+b)]+=value;
  }
 }
 static void noise_input(const Var& input,const char* name,std::array<float,256>& field){auto value=get(input,name);if(size(value)!=256)throw std::runtime_error("Native wind noise field must contain 256 values");for(size_t n=0;n<256;++n)field[n]=static_cast<float>(at(value,static_cast<int64_t>(n)).number());}
 void parameters(const Var& input){
  if(retired)throw std::runtime_error("Native scene wind token is retired");
  if(has(input,"wind"))wind=values<3>(get(input,"wind"));
  if(has(input,"deviation"))deviation=f(input,"deviation");if(has(input,"pitch"))pitch=f(input,"pitch");if(has(input,"timeout"))timeout=f(input,"timeout");
  if(!std::isfinite(deviation)||!std::isfinite(pitch)||!std::isfinite(timeout)||timeout<=0)throw std::runtime_error("Native wind parameters require finite angles and positive timeout");
  for(auto value:wind)if(!std::isfinite(value))throw std::runtime_error("Native wind vector must be finite");invalidate();
 }
 void configure(const Var& input){
  if(retired)throw std::runtime_error("Native scene wind token is retired");
  if(configured)throw std::runtime_error("Native scene wind already configured");
  if(has(input,"seed"))seed=static_cast<uint32_t>(get(input,"seed").integer());
  generated_noise=!has(input,"first");
  if(generated_noise){fill(first);fill(second);}else{noise_input(input,"first",first);noise_input(input,"second",second);}
  parameters(input);if(has(input,"elapsed"))elapsed=f(input,"elapsed");if(has(input,"fraction"))fraction=f(input,"fraction");
  if(has(input,"cache"))cache_enabled=get(input,"cache").boolean();configured=true;
 }
 uint64_t advance(float delta,uint32_t input_seed){
  if(!configured||!std::isfinite(delta))throw std::runtime_error("Native scene wind requires configured finite frame time");
  seed=input_seed;const auto before=draws;elapsed=delta+elapsed;
  if(timeout<elapsed){std::swap(first,second);fill(second);elapsed=0;++refills;}
  const float next=elapsed/timeout;if(next!=fraction){fraction=next;invalidate();}else fraction=next;
  for(size_t j=0;j<3;++j)step[j]=delta*wind[j];
  points.erase(std::remove_if(points.begin(),points.end(),[&](Point& point){point.remaining-=delta;return point.remaining<0;}),points.end());
  return draws-before;
 }
 void add(const Var& input){
  if(!configured)throw std::runtime_error("Native scene wind is not configured");if(points.size()>=32768)throw std::runtime_error("Native point-wind source allocation exceeds explicit limit");
  if(points.size()==capacity){capacity=capacity==0?16:capacity*2;points.reserve(capacity);}
  const float duration=f(input,"duration");points.push_back({values<3>(get(input,"position")),f(input,"radius"),duration,duration,f(input,"strength")});
 }
 static size_t bucket(float value){const uint32_t shifted=static_cast<uint32_t>(cvtt(value))<<2;return static_cast<size_t>((shifted&0x80000000U?0U-shifted:shifted)&15U);}
 float interpolated(size_t x,size_t y)const{const auto index=x*16+y;return (1.0f-fraction)*first[index]+fraction*second[index];}
 Cell calculate(size_t x,size_t y)const{
  Cell cell;cell.ready=true;cell.strength=interpolated(x,y);Q4 yaw{1,0,0,0},tilt{1,0,0,0};
  if(deviation!=0){const float noise=interpolated((x+8)&15,(y+8)&15),factor=(1.0f-cell.strength)*deviation;const float angle=static_cast<float>(static_cast<double>(noise)*2.0-1.0)*factor;yaw={trig(angle,true),0,0,trig(angle,false)};}
  if(pitch!=0){const float noise=interpolated(y,x),angle=((noise+noise)*pitch)-pitch;tilt={trig(angle,true),trig(angle,false),0,0};}
  cell.rotation=multiply(yaw,tilt);return cell;
 }
 V3 point_vector(const V3& position)const{
  if(!configured)throw std::runtime_error("Native scene wind is not configured");
  V3 result{};
  for(const auto& point:points){
   const auto delta=subtract(position,point.position);const float radius=point.radius;
   if(std::abs(delta[0])>radius||std::abs(delta[1])>radius||std::abs(delta[2])>radius)continue;
   const float squared=(delta[1]*delta[1]+delta[0]*delta[0])+delta[2]*delta[2];if(!(squared<radius*radius))continue;
   const float distance=std::sqrt(squared);auto direction=delta;if(distance!=0){const float reciprocal=1.0f/distance;for(auto& value:direction)value*=reciprocal;}
   const auto unit=normalize(direction);const float scale=((radius-distance)*point.strength)/radius;
   for(size_t j=0;j<3;++j)result[j]+=scale*unit[j];
  }
  return result;
 }
 V3 sample(const V3& position,float factor,bool include_point_sources=true){
  if(!configured)throw std::runtime_error("Native scene wind is not configured");++queries;
  const auto x=bucket(position[0]),y=bucket(position[1]),index=x*16+y;auto& saved=cells[index];Cell fresh;
  if(!cache_enabled){fresh=calculate(x,y);++cache_misses;}else if(!saved.ready){saved=calculate(x,y);++cache_misses;}else ++cache_hits;
  const auto& cell=cache_enabled?saved:fresh;auto result=include_point_sources?point_vector(position):V3{};const float strength=cell.strength*factor;
  for(size_t j=0;j<3;++j)result[j]=strength*wind[j]+result[j];
  return rotate(cell.rotation,result);
 }
 Var advance_grass(const Var& input) {
  if (!configured || retired) throw std::runtime_error("Native Grass wind source is unavailable");
  const int64_t mode = get(input, "mode").integer();
  const float delta = f(input, "delta");
  const float height = f(input, "height");
  const float magnitude = f(input, "magnitude");
  const auto compact_flag = has(input, "compact_publication") ? get(input, "compact_publication") : Var();
  const bool compact = compact_flag.type() == GDEXTENSION_VARIANT_TYPE_BOOL && compact_flag.boolean();
  return advance_grass_positions(get(input, "positions"), mode, delta, height, magnitude, compact, false);
 }

 Var advance_grass_positions(Var vertices, int64_t mode, float delta, float height, float magnitude,
                            bool compact, bool typed_reply) {
  if (!configured || retired) throw std::runtime_error("Native Grass wind source is unavailable");
  if ((mode != 1 && mode != 2) || !std::isfinite(delta) || !std::isfinite(height) || !std::isfinite(magnitude)) {
   throw std::runtime_error("Native Grass wind parameters are invalid");
  }

  if (vertices.type() != GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY) {
   throw std::runtime_error("Native Grass positions must be packed bytes");
  }
  constexpr size_t point_bytes = GRASS_POINT_BYTES;
  const auto byte_count = static_cast<size_t>(size(vertices));
  if (byte_count % GRASS_BLADE_BYTES != 0) {
   throw std::runtime_error("Native Grass positions must form complete blades");
  }

  const auto unchanged = [typed_reply]() {
   if (typed_reply) return Var::boolean(true);
   auto out = Var::dictionary();
   set(out, "unchanged", Var::boolean(true));
   return out;
  };
  if (compact && byte_count == 0) return unchanged();

  const GrassInputBytes original(vertices);
  const auto* original_data = byte_count == 0 ? nullptr : original.data();
  const float interval = std::min(GRASS_MAX_INTERVAL, delta);
  // Generated finite interpolation with positive-zero ambient wind and no
  // point sources produces positive-zero force in both animation modes.
  const bool quiet = compact && generated_noise && !std::signbit(fraction) && fraction <= 1.0f &&
      deviation == 0.0f && pitch == 0.0f && points.empty() &&
      std::all_of(wind.begin(), wind.end(), [](float axis) { return axis == 0.0f && !std::signbit(axis); });
  const bool eligible = quiet && !std::signbit(interval) && byte_count <= GrassQuietCache::max_bytes;
  const auto* proof = eligible ? grass_quiet.find(original_data) : nullptr;
  if (proof && proof->bytes == byte_count && std::memcmp(&proof->height, &height, sizeof(height)) == 0 &&
      interval <= proof->interval) {
   ++grass_quiet.skipped;
   return unchanged();
  }

  WritableBytes native_bytes(byte_count);
  std::optional<WritableBytes> scene_bytes;
  if (!compact) scene_bytes.emplace(byte_count);
  auto read = [&native_bytes](size_t offset) {
   V3 point;
   std::memcpy(point.data(), native_bytes.data + offset, sizeof(V3));
   return point;
  };
  if (byte_count != 0) {
   std::memcpy(native_bytes.data, original_data, byte_count);
   auto write = [&native_bytes](size_t offset, const V3& point) {
    std::memcpy(native_bytes.data + offset, point.data(), sizeof(V3));
   };
   auto midpoint = [](const V3& left, const V3& right, float z) {
    return V3{(left[0] + right[0]) * 0.5f, (left[1] + right[1]) * 0.5f, z};
   };
   const float ambient_scale = magnitude > 5.0f ? 5.0f / magnitude : 1.0f;
   auto ambient_at = [this, ambient_scale](const V3& position) {
    auto ambient = sample(position, 1.0f, false);
    for (auto& axis : ambient) axis *= ambient_scale;
    return ambient;
   };

   // The original list samples the first midpoint at Z=0. Full replaces
   // that ambient sample per blade before sampling point wind.
   V3 ambient{};
   if (!quiet) ambient = ambient_at(midpoint(read(0), read(point_bytes), 0.0f));
   for (size_t offset = 0; offset < byte_count; offset += 6 * point_bytes) {
    const auto bottom_left = read(offset);
    const auto bottom_right = read(offset + point_bytes);
    V3 point{};
    if (!quiet) {
     const auto location = midpoint(bottom_left, bottom_right, bottom_left[2]);
     if (mode == 2) ambient = ambient_at(location);
     point = point_vector(location);
    }
    auto current_left = read(offset + 5 * point_bytes);
    auto right = read(offset + 2 * point_bytes);
    auto right_repeat = read(offset + 4 * point_bytes);
    for (size_t axis = 0; axis < 2; ++axis) {
     const float force = (ambient[axis] + point[axis]) * 0.5f;
     const float next_left =
         (((force + (bottom_left[axis] - current_left[axis])) * interval) * height) + current_left[axis];
     current_left[axis] = next_left;
     right[axis] = right_repeat[axis] = (next_left - bottom_left[axis]) + bottom_right[axis];
    }
    write(offset + 5 * point_bytes, current_left);
    write(offset + 2 * point_bytes, right);
    write(offset + 4 * point_bytes, right_repeat);
   }

   // Test the proof only on an unchanged result. Changed/blown geometry
   // does not need a second vertex scan.
   if (compact && std::memcmp(original_data, native_bytes.data, byte_count) == 0) {
    if (eligible && interval > 0.0f && (!proof || proof->interval >= 0.0f)) {
     // A negative sentinel means these immutable bytes failed the zero
     // endpoint check, independent of material height or interval.
     const float bound = GrassQuietCache::proves_interval(original_data, byte_count) ? interval : -1.0f;
     grass_quiet.remember(vertices, original_data, byte_count, height, bound);
    }
    return unchanged();
   }
  }

  if (compact) scene_bytes.emplace(byte_count);
  for (size_t offset = 0; offset < byte_count; offset += point_bytes) {
   const auto point = read(offset);
   const V3 mapped{point[0], point[2], -point[1]};
   std::memcpy(scene_bytes->data + offset, mapped.data(), point_bytes);
  }

  auto out = Var::dictionary();
  set(out, "native_positions", native_bytes.publish());
  set(out, "scene_positions", scene_bytes->publish());
  return out;
 }
 float bound()const{float result=std::sqrt((wind[0]*wind[0]+wind[1]*wind[1])+wind[2]*wind[2]);for(const auto& point:points)result+=std::abs(point.strength);return result;}
 void retire(){owners.erase(token);configured=false;retired=true;points.clear();capacity=0;grass_quiet.clear();}
 Var summary()const{auto out=Var::dictionary();set(out,"seed",Var::integer(seed));set(out,"draws",Var::integer(static_cast<int64_t>(draws)));set(out,"refills",Var::integer(static_cast<int64_t>(refills)));set(out,"points",Var::integer(static_cast<int64_t>(points.size())));set(out,"queries",Var::integer(static_cast<int64_t>(queries)));set(out,"cache_hits",Var::integer(static_cast<int64_t>(cache_hits)));set(out,"cache_misses",Var::integer(static_cast<int64_t>(cache_misses)));return out;}
 Var snapshot()const{
  auto out=summary();set(out,"wind",array(wind));set(out,"step",array(step));set(out,"elapsed",Var::number(elapsed));set(out,"fraction",Var::number(fraction));set(out,"timeout",Var::number(timeout));set(out,"deviation",Var::number(deviation));set(out,"pitch",Var::number(pitch));set(out,"capacity",Var::integer(static_cast<int64_t>(capacity)));
  auto a=array_empty(),b=array_empty(),sources=array_empty();for(auto value:first)method(a,"append",{Var::number(value)});for(auto value:second)method(b,"append",{Var::number(value)});
  for(const auto& point:points){auto row=array_empty();for(auto value:point.position)method(row,"append",{Var::number(value)});for(auto value:{point.radius,point.duration,point.remaining,point.strength})method(row,"append",{Var::number(value)});method(sources,"append",{row});}
  set(out,"first",a);set(out,"second",b);set(out,"records",sources);return out;
 }
 Var stock_render_points()const{
  if(!configured||retired)throw std::runtime_error("Native water wind source is unavailable");
  constexpr size_t header_size=16;
  constexpr size_t point_size=28;
  const auto count=static_cast<uint32_t>(std::min<size_t>(points.size(),128));
  WritableBytes data(header_size+count*point_size);
  std::memcpy(data.data,wind.data(),12);
  std::memcpy(data.data+12,&count,4);
  for(size_t index=0;index<count;++index){
   const auto& point=points[index];
   const std::array<float,7> values={point.position[0],point.position[1],point.position[2],
                                    point.radius,point.duration,point.strength,std::max(0.0f,point.remaining)};
   std::memcpy(data.data+header_size+index*point_size,values.data(),point_size);
  }
  return data.publish();
 }
};
Owner& owner(uint64_t token){const auto found=owners.find(token);if(found==owners.end())throw std::runtime_error("Native scene wind token is retired");return *found->second;}
}
GDExtensionObjectPtr scene_wind_create(void*,GDExtensionBool notify){Name base("RefCounted"),name("NwnWindManager");auto object=construct_object(base.data);set_instance(object,name.data,new scene_wind::Owner());if(notify){Var value;destroy(value.data);from[GDEXTENSION_VARIANT_TYPE_OBJECT](value.data,&object);method(value,"notification",{Var::integer(0)});}return object;}
void scene_wind_free(void*,GDExtensionClassInstancePtr instance){delete static_cast<scene_wind::Owner*>(instance);}
void scene_wind_call(void*,GDExtensionClassInstancePtr instance,const GDExtensionConstVariantPtr* args,GDExtensionInt count,GDExtensionVariantPtr result,GDExtensionCallError* error){
 error->error=GDEXTENSION_CALL_OK;if(count!=2){error->error=count<2?GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS:GDEXTENSION_CALL_ERROR_TOO_MANY_ARGUMENTS;error->expected=2;new_nil(result);return;}
 try{auto& owner=*static_cast<scene_wind::Owner*>(instance);Var op(args[0]),input(args[1]),out;switch(op.integer()){
 case 0:owner.configure(input);out=owner.summary();break;
 case 1:owner.advance(f(input,"delta"),static_cast<uint32_t>(get(input,"seed").integer()));out=owner.summary();break;
 case 2:out=array(owner.sample(values<3>(get(input,"position")),f(input,"factor")));break;
 case 3:owner.add(input);out=owner.summary();break;
 case 4:out=owner.snapshot();break;
 case 5:owner.parameters(input);break;
 case 6:out=Var::integer(static_cast<int64_t>(owner.token));break;
 case 7:out=owner.summary();break;
 case 8:out=array(owner.point_vector(values<3>(get(input,"position"))));break;
 case 9:owner.retire();break;
 case 10:out=array(owner.sample(values<3>(get(input,"position")),f(input,"factor"),false));break;
 case 11:out=owner.stock_render_points();break;
 case 12:
  if (has(input, "positions")) out = owner.advance_grass(input);
  else if (has(input, "quiet_diagnostics")) out = owner.grass_quiet.diagnostics();
  else out = Var::integer(1);
  break;
 default:throw std::runtime_error("Unknown native scene wind operation");}new_copy(result,out.data);
 }catch(const std::exception& err){auto out=Var::dictionary();set(out,"error",Var::text(err.what()));new_copy(result,out.data);}
}
void call_grass_surface(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr* args,
                        GDExtensionInt count, GDExtensionVariantPtr result, GDExtensionCallError* error) {
 error->error = GDEXTENSION_CALL_OK;
 if (count != 5) {
  error->error = count < 5 ? GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS : GDEXTENSION_CALL_ERROR_TOO_MANY_ARGUMENTS;
  error->expected = 5;
  new_nil(result);
  return;
 }
 try {
  auto& owner = *static_cast<scene_wind::Owner*>(instance);
  const auto out = owner.advance_grass_positions(
      Var(args[0]), Var(args[1]).integer(), static_cast<float>(Var(args[2]).number()),
      static_cast<float>(Var(args[3]).number()), static_cast<float>(Var(args[4]).number()), true, true);
  new_copy(result, out.data);
 } catch (const std::exception&) {
  new_nil(result);
 }
}

template<typename Property>
void register_scene_wind(const Property& property) {
 Name name("NwnWindManager"), base("RefCounted"), dispatch("dispatch"), empty(""), operation("operation"), input("input");
 GDExtensionClassCreationInfo6 info{};
 info.is_exposed = true;
 info.is_runtime = true;
 info.create_instance_func = scene_wind_create;
 info.free_instance_func = scene_wind_free;
 register_class(library, name.data, base.data, &info);

 auto ret = property(GDEXTENSION_VARIANT_TYPE_NIL, empty);
 ret.usage |= 131072;
 GDExtensionPropertyInfo dispatch_args[] = {
     property(GDEXTENSION_VARIANT_TYPE_INT, operation),
     property(GDEXTENSION_VARIANT_TYPE_DICTIONARY, input)
 };
 GDExtensionClassMethodArgumentMetadata dispatch_metadata[2]{};
 GDExtensionClassMethodInfo method{};
 method.name = dispatch.data;
 method.call_func = scene_wind_call;
 method.method_flags = GDEXTENSION_METHOD_FLAG_NORMAL;
 method.has_return_value = true;
 method.return_value_info = &ret;
 method.argument_count = 2;
 method.arguments_info = dispatch_args;
 method.arguments_metadata = dispatch_metadata;
 register_method(library, name.data, &method);

 Name grass("advance_grass_surface"), positions("positions"), mode("mode"), delta("delta"), height("height"), magnitude("magnitude");
 GDExtensionPropertyInfo grass_args[] = {
     property(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, positions),
     property(GDEXTENSION_VARIANT_TYPE_INT, mode),
     property(GDEXTENSION_VARIANT_TYPE_FLOAT, delta),
     property(GDEXTENSION_VARIANT_TYPE_FLOAT, height),
     property(GDEXTENSION_VARIANT_TYPE_FLOAT, magnitude)
 };
 GDExtensionClassMethodArgumentMetadata grass_metadata[5]{};
 method.name = grass.data;
 method.call_func = call_grass_surface;
 method.argument_count = 5;
 method.arguments_info = grass_args;
 method.arguments_metadata = grass_metadata;
 register_method(library, name.data, &method);
}
