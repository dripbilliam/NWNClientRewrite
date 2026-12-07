namespace scene_visibility_fade {
constexpr uint32_t one_word = 0x3f800000u;
constexpr uint32_t half_word = 0x3f000000u;
constexpr uint32_t no_override_word = 0xbf800000u;
constexpr int64_t unavailable = -1;
constexpr int64_t reread_target = -2;

// Target facts are a DWORD effect word followed by these flags in the high
// DWORD. Certified means the ordered providers supplied the relevant input.
// Raw perception bits are left intact so native code chooses the first branch.
constexpr uint32_t creature_flag = 1u << 8;
constexpr uint32_t player_info_certified_flag = 1u << 9;
constexpr uint32_t player_info_present_flag = 1u << 10;
constexpr uint32_t perception_certified_flag = 1u << 11;
constexpr uint32_t perceived_flag = 1u << 12;
constexpr uint32_t seen_flag = 1u << 13;
constexpr uint32_t detected_flag = 1u << 14;
constexpr uint32_t creature_fields_certified_flag = 1u << 15;
constexpr uint32_t creature_half_flag = 1u << 16;
constexpr uint32_t effect_certified_flag = 1u << 17;
constexpr uint32_t known_facts_mask = (1u << 18) - 1u;

int64_t resolve_target_word(int64_t fact_word) {
 if (fact_word < 0) return unavailable;
 const auto flags = static_cast<uint32_t>(static_cast<uint64_t>(fact_word) >> 32);
 if ((flags & ~known_facts_mask) != 0) return unavailable;
 const bool revealed = (flags & 255u) == 1u;
 if ((flags & creature_flag) == 0) {
  if (!revealed) return 0;
 } else {
  if ((flags & player_info_certified_flag) == 0) return unavailable;
  if ((flags & player_info_present_flag) != 0) {
   if ((flags & perception_certified_flag) == 0) return unavailable;
   if ((flags & detected_flag) != 0 || ((flags & seen_flag) == 0 && (flags & perceived_flag) != 0)) return half_word;
   if ((flags & creature_fields_certified_flag) == 0) return unavailable;
   if ((flags & creature_half_flag) != 0) return half_word;
   if (!revealed) return 0;
  }
  // Missing PlayerInfo bypasses the revealed byte, as in the stock getter.
 }
 if ((flags & effect_certified_flag) == 0) return unavailable;
 const auto effect = static_cast<uint32_t>(fact_word);
 return effect == no_override_word ? one_word : effect;
}

float fade_step(int64_t snapshot) {
 const auto milliseconds = static_cast<uint32_t>(snapshot / 1000);
 return static_cast<float>(static_cast<double>(static_cast<float>(milliseconds)) / 2000.0);
}
constexpr size_t max_rows = 8192;

// Input words are positive-f32 opacity bits in the low DWORD and desired
// visibility in bit 32. The owner verifies the current target and clock before
// applying the candidate. Terminal/exceptional cases stay with the owner.
int64_t step_word(int64_t row, float step) {
 if (row < 0 || (static_cast<uint64_t>(row) >> 32) > 1) return -1;
 const auto opacity = static_cast<uint32_t>(row);
 if (opacity > one_word) return -1;
 float value;
 std::memcpy(&value, &opacity, sizeof(value));
 const double delta = (row >> 32) != 0 ? step : -static_cast<double>(step);
 const float next = std::clamp(static_cast<float>(static_cast<double>(value) + delta), 0.0f, 1.0f);
 uint32_t output;
 std::memcpy(&output, &next, sizeof(output));
 return output;
}

int64_t step_resolved_word(int64_t row, int64_t target, float step) {
 if (row < 0 || (static_cast<uint64_t>(row) >> 32) > 1 || target < 0 || target > one_word) return unavailable;
 const auto opacity = static_cast<uint32_t>(row);
 if (opacity > one_word) return unavailable;
 const auto target_word = static_cast<uint32_t>(target);
 const bool rising = (row >> 32) != 0;
 // Nonnegative normalized binary32 words have the same comparison order as
 // the corresponding floats. Exceptional words stay with the scene owner.
 if (rising ? opacity >= target_word : target_word >= opacity) return reread_target;
 const auto next = step_word(row, step);
 return next | (static_cast<int64_t>(rising ? 2 : 3) << 32);
}

struct PackedWords {
 alignas(8) uint8_t raw[16];

 explicit PackedWords(GDExtensionConstVariantPtr value) {
  to[GDEXTENSION_VARIANT_TYPE_PACKED_INT64_ARRAY](raw, const_cast<void*>(value));
 }
 PackedWords() {
  ptr_constructor(GDEXTENSION_VARIANT_TYPE_PACKED_INT64_ARRAY, 0)(raw, nullptr);
 }
 ~PackedWords() { ptr_destructor(GDEXTENSION_VARIANT_TYPE_PACKED_INT64_ARRAY)(raw); }
 PackedWords(const PackedWords&) = delete;
 PackedWords& operator=(const PackedWords&) = delete;

 int64_t size() {
  int64_t count = 0;
  particle_counters::packed_size(raw, nullptr, &count, 0);
  return count;
 }
 bool resize(int64_t count) {
  int64_t error = -1;
  const GDExtensionConstTypePtr args[] = {&count};
  particle_counters::packed_resize(raw, args, &error, 1);
  return error == 0;
 }
};

template<bool ResolveTarget>
void dispatch(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args,
              GDExtensionInt count, GDExtensionVariantPtr result, GDExtensionCallError* error) {
 if (!particle_upload::count_ok(count, 2, result, error)) return;
 if (get_type(args[0]) != GDEXTENSION_VARIANT_TYPE_PACKED_INT64_ARRAY ||
     get_type(args[1]) != GDEXTENSION_VARIANT_TYPE_INT) {
  new_nil(result);
  return;
 }
 PackedWords input(args[0]);
 const auto words = input.size();
 const auto snapshot = Var(args[1]).integer();
 constexpr int64_t words_per_row = ResolveTarget ? 2 : 1;
 if (words <= 0 || words > static_cast<int64_t>(max_rows) * words_per_row ||
     words % words_per_row != 0 || snapshot < 0) {
  new_nil(result);
  return;
 }
 PackedWords output;
 if (!output.resize(words)) {
  new_nil(result);
  return;
 }
 const auto* source = particle_counters::packed_read(input.raw, 0);
 auto* out = particle_counters::packed_write(output.raw, 0);
 if (!source || !out) {
  new_nil(result);
  return;
 }
 const auto step = fade_step(snapshot);
 if constexpr (ResolveTarget) {
  // Input pairs are [fade state, target facts]. Results are [target, step].
  for (int64_t index = 0; index < words; index += 2) {
   const auto target = resolve_target_word(source[index + 1]);
   out[index] = target;
   out[index + 1] = step_resolved_word(source[index], target, step);
  }
 } else {
  for (int64_t index = 0; index < words; ++index) out[index] = step_word(source[index], step);
 }
 from[GDEXTENSION_VARIANT_TYPE_PACKED_INT64_ARRAY](result, output.raw);
}

template<class Property>
void register_batch(Name& owner, const Property& property, const char* method_name,
                    GDExtensionClassMethodCall call) {
 Name name(method_name), empty(""), words("words"), snapshot("snapshot_us");
 auto returned = property(GDEXTENSION_VARIANT_TYPE_PACKED_INT64_ARRAY, empty);
 GDExtensionPropertyInfo args[] = {
  property(GDEXTENSION_VARIANT_TYPE_PACKED_INT64_ARRAY, words),
  property(GDEXTENSION_VARIANT_TYPE_INT, snapshot),
 };
 GDExtensionClassMethodArgumentMetadata metadata[2]{};
 GDExtensionClassMethodInfo method{};
 method.name = name.data;
 method.call_func = call;
 method.method_flags = GDEXTENSION_METHOD_FLAG_NORMAL | GDEXTENSION_METHOD_FLAG_STATIC;
 method.has_return_value = true;
 method.return_value_info = &returned;
 method.argument_count = 2;
 method.arguments_info = args;
 method.arguments_metadata = metadata;
 register_method(library, owner.data, &method);
}

void dispatch_target(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args,
                     GDExtensionInt count, GDExtensionVariantPtr result, GDExtensionCallError* error) {
 if (!particle_upload::count_ok(count, 1, result, error)) return;
 auto target = get_type(args[0]) == GDEXTENSION_VARIANT_TYPE_INT
  ? resolve_target_word(Var(args[0]).integer()) : unavailable;
 from[GDEXTENSION_VARIANT_TYPE_INT](result, &target);
}

template<class Property>
void register_method_info(Name& owner, const Property& property) {
 Name name("scene_fade_resolve_target"), empty(""), facts("facts");
 auto returned = property(GDEXTENSION_VARIANT_TYPE_INT, empty);
 auto arg = property(GDEXTENSION_VARIANT_TYPE_INT, facts);
 GDExtensionClassMethodArgumentMetadata metadata{};
 GDExtensionClassMethodInfo method{};
 method.name = name.data;
 method.call_func = dispatch_target;
 method.method_flags = GDEXTENSION_METHOD_FLAG_NORMAL | GDEXTENSION_METHOD_FLAG_STATIC;
 method.has_return_value = true;
 method.return_value_info = &returned;
 method.argument_count = 1;
 method.arguments_info = &arg;
 method.arguments_metadata = &metadata;
 register_method(library, owner.data, &method);
 if (!particle_counters::packed_size || !particle_counters::packed_resize ||
     !particle_counters::packed_read || !particle_counters::packed_write) return;
 register_batch(owner, property, "scene_fade_step_batch", dispatch<false>);
 register_batch(owner, property, "scene_fade_resolve_batch", dispatch<true>);
}
} // namespace scene_visibility_fade
