// The stock renderer shares the ordinary light ranks, but owns separate physical
// registration and two fade histories. An ordinary candidate disappearing from
// the view does not physically remove it from either history.
class StockShadowLightBridge {
 using LightId = nwn_stock_shadow::ShadowLightId;
 using LightTable = nwn_stock_shadow::ShadowLightTable;
 using LightOrder = nwn_stock_shadow::ShadowLightOrder;
 using OrdinaryTable = std::unordered_map<int64_t, Light>;

public:
 explicit StockShadowLightBridge(const Var& scope)
     : world_id(get(scope, "world_id").integer()), generation(get(scope, "generation").integer()) {
  if (world_id <= 0 || generation < 0) throw std::runtime_error("Invalid stock shadow light scope");
 }

 Var frame(const Var& request, const OrdinaryTable& ordinary, const std::vector<int64_t>& order) {
  auto out = Var::dictionary();
  set(out, "available", Var::boolean(false));
  try {
   if (get(request, "world_id").integer() != world_id || get(request, "generation").integer() != generation) return out;
   const int64_t frame_id = get(request, "frame_id").integer();
   if (frame_id <= previous_frame_id) return out;
   const auto cap = get(request, "cap").integer();
   const float delta = finite_number(request, "delta");
   if (cap < 1 || cap > 3 || delta < 0) return out;
   const bool refresh_retained = optional_bool(request, "refresh_retained");
   const bool update_direction = optional_bool(request, "observe_directional");

   read_updates(request);
   read_retained_flags(request, refresh_retained);
   const bool registration_changed = has(request, "registered");
   if (registration_changed) replace_registration(get(request, "registered"));
   else {
    validate_retained_flags(lights);
    for (const auto& update : updates) {
     if (lights.find(update.first) == lights.end()) throw std::runtime_error("Unregistered stock shadow light edit");
    }
    for (const auto& [id, light] : updates) replace_light(lights.at(id), light);
   }
   if (registration_changed || update_direction) {
    for (const auto id : registered) selector.observe_registered_light(id, lights.at(id));
   }

   ranked.clear();
   for (const auto id : order) {
    const auto found = lights.find(static_cast<LightId>(id));
    if (found == lights.end()) continue;
    const auto& source = ordinary.at(id);
    auto& light = found->second;
    light.score = source.score;
    light.distance = source.distance;
    ranked.push_back(found->first);
   }

   if (refresh_retained) {
    const auto* snapshot = retained_flags.empty() ? nullptr : &retained_flags;
    const auto winner = selector.select_retained_builder(lights, registered, snapshot);
    set(out, "retained_builder_winner", light_identity(winner));
   }
   const auto selected = selector.select_frame(lights, ranked, static_cast<int>(cap), delta);
   previous_frame_id = frame_id;
   set(out, "world_id", Var::integer(world_id));
   set(out, "generation", Var::integer(generation));
   set(out, "frame_id", Var::integer(frame_id));
   set(out, "cap", Var::integer(cap));
   set(out, "retained_builder_light", light_identity(selected.retained_builder_light));
   set(out, "retained", draw_list(selected.retained_pass));
   set(out, "dynamic", draw_list(selected.dynamic_pass));
   set(out, "available", Var::boolean(selected.available));
  } catch (const std::runtime_error& error) {
   set(out, "error", Var::text(error.what()));
  }
  return out;
 }

private:
 static constexpr int64_t maximum_lights = 16384;
 const int64_t world_id;
 const int64_t generation;
 int64_t previous_frame_id = -1;
 nwn_stock_shadow::ShadowLightSelection selector;
 LightTable lights;
 LightTable updates;
 nwn_stock_shadow::ShadowBuildFlags retained_flags;
 LightOrder registered;
 LightOrder ranked;

 static bool boolean(const Var& source, const char* field) {
  const auto value = get(source, field);
  if (value.type() != GDEXTENSION_VARIANT_TYPE_BOOL) throw std::runtime_error("Expected stock shadow light boolean");
  return value.boolean();
 }

 static bool optional_bool(const Var& source, const char* field) {
  return has(source, field) && boolean(source, field);
 }

 static float finite_number(const Var& source, const char* field) {
  const float value = f(source, field);
  if (!std::isfinite(value)) throw std::runtime_error("Expected finite stock shadow light number");
  return value;
 }

 static int32_t integer(const Var& source, const char* field) {
  const int64_t value = get(source, field).integer();
  if (value < INT32_MIN || value > INT32_MAX) throw std::runtime_error("Stock shadow light field outside int32");
  return static_cast<int32_t>(value);
 }

 static LightId nonzero_id(const Var& input) {
  const auto id = input.integer();
  if (id == 0) throw std::runtime_error("Invalid stock shadow light identity");
  return static_cast<LightId>(id);
 }

 static Var light_identity(LightId id) {
  // RefCounted physical IDs occupy the sign bit of a Godot Variant integer.
  int64_t signed_id;
  std::memcpy(&signed_id, &id, sizeof(signed_id));
  return Var::integer(signed_id);
 }

 static V3 vector3(const Var& source, const char* field) {
  auto value = get(source, field);
  constexpr auto type = GDEXTENSION_VARIANT_TYPE_VECTOR3;
  if (value.type() != type) throw std::runtime_error("Expected stock shadow light Vector3");
  V3 out{};
  to[type](out.data(), value.data);
  for (const float component : out) {
   if (!std::isfinite(component)) throw std::runtime_error("Expected finite stock shadow light Vector3");
  }
  return out;
 }

 static int64_t list_size(Var& list) {
  if (list.type() != GDEXTENSION_VARIANT_TYPE_ARRAY) throw std::runtime_error("Expected stock shadow light array");
  const auto count = size(list);
  if (count < 0 || count > maximum_lights) throw std::runtime_error("Stock shadow light registry exceeds limit");
  return count;
 }

 void read_updates(const Var& request) {
  updates.clear();
  if (!has(request, "lights")) return;
  auto rows = get(request, "lights");
  const auto count = list_size(rows);
  for (int64_t index = 0; index < count; ++index) {
   const auto row = at(rows, index);
   const auto id = nonzero_id(get(row, "id"));
   nwn_stock_shadow::ShadowSelectionLight light;
   light.light = {vector3(row, "position"), finite_number(row, "radius"),
           finite_number(row, "shadow_radius"), finite_number(row, "vertical_displacement")};
   light.color = vector3(row, "color");
   light.kind = integer(row, "kind");
   light.source_priority = integer(row, "source_priority");
   light.shadow_enabled = boolean(row, "shadow_enabled");
   light.ambient_only = boolean(row, "ambient_only");
   if (!updates.emplace(id, light).second) throw std::runtime_error("Duplicate stock shadow light edit");
  }
 }

 void read_retained_flags(const Var& request, bool refresh_retained) {
  retained_flags.clear();
  if (!has(request, "retained_shadow_flags")) return;
  if (!refresh_retained) throw std::runtime_error("Stock shadow build flags require a retained rebuild");
  auto rows = get(request, "retained_shadow_flags");
  const auto count = list_size(rows);
  for (int64_t index = 0; index < count; ++index) {
   const auto row = at(rows, index);
   const auto field = get(row, "id");
   if (field.type() != GDEXTENSION_VARIANT_TYPE_INT) throw std::runtime_error("Expected stock shadow build light identity");
   const auto id = nonzero_id(field);
   if (!retained_flags.emplace(id, boolean(row, "shadow_enabled")).second) {
    throw std::runtime_error("Duplicate stock shadow build light identity");
   }
  }
 }

 void validate_retained_flags(const LightTable& physical) const {
  for (const auto& row : retained_flags) {
   if (physical.find(row.first) == physical.end()) throw std::runtime_error("Unregistered stock shadow build light");
  }
 }

 static void replace_light(nwn_stock_shadow::ShadowSelectionLight& target,
                           const nwn_stock_shadow::ShadowSelectionLight& edit) {
  const float score = target.score;
  const float distance = target.distance;
  target = edit;
  target.score = score;
  target.distance = distance;
 }

 void replace_registration(Var ids) {
  const auto count = list_size(ids);
  LightTable next;
  LightOrder next_order;
  next.reserve(static_cast<size_t>(count));
  next_order.reserve(static_cast<size_t>(count));
  for (int64_t index = 0; index < count; ++index) {
   const auto id = nonzero_id(at(ids, index));
   const auto old = lights.find(id);
   const auto edit = updates.find(id);
   if (old == lights.end() && edit == updates.end()) throw std::runtime_error("Missing stock shadow light declaration");
   auto light = old == lights.end() ? edit->second : old->second;
   if (old != lights.end() && edit != updates.end()) replace_light(light, edit->second);
   if (!next.emplace(id, light).second) throw std::runtime_error("Duplicate stock shadow light registration");
   next_order.push_back(id);
  }
  for (const auto& update : updates) {
   if (next.find(update.first) == next.end()) throw std::runtime_error("Unregistered stock shadow light edit");
  }
  validate_retained_flags(next);
  for (const auto id : registered) {
   if (next.find(id) == next.end()) selector.remove_light(id);
  }
  lights.swap(next);
  registered.swap(next_order);
 }

 static Var draw_list(const nwn_stock_shadow::ShadowPassLights& rows) {
  auto out = array_empty();
  for (size_t index = 0; index < rows.count; ++index) {
   const auto& selected = rows.entries[index];
   const auto& light = selected.light;
   auto row = Var::dictionary();
   auto position = light.position;
   Var position_value;
   destroy(position_value.data);
   from[GDEXTENSION_VARIANT_TYPE_VECTOR3](position_value.data, position.data());
   set(row, "id", light_identity(selected.id));
   set(row, "position", position_value);
   set(row, "radius", Var::number(light.radius));
   set(row, "shadow_radius", Var::number(light.shadow_radius));
   set(row, "vertical_displacement", Var::number(light.vertical_displacement));
   set(row, "fade", Var::number(selected.fade));
   method(out, "append", {row});
  }
  return out;
 }
};
