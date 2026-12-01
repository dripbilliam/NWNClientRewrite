#pragma once
// Included by the private highlight extension after its Variant helpers.
// Stock CGui overlap at 0x1406e8880. Ordered binary32 coordinates and
// x86 signed 32-bit integer arithmetic are independent of scene ownership.
namespace nwn_popup_layout {
struct Row {
 float x;
 float y;
 int32_t width;
 int32_t height;
 bool active;
};

inline int32_t signed_word(uint32_t bits) {
 int32_t value;
 std::memcpy(&value, &bits, sizeof(value));
 return value;
}

inline int32_t add(int32_t a, int32_t b) {
 return signed_word(static_cast<uint32_t>(a) + static_cast<uint32_t>(b));
}

inline int32_t negative(int32_t value) {
 return signed_word(0u - static_cast<uint32_t>(value));
}

inline int32_t subtract(int32_t a, int32_t b) {
 return add(a, negative(b));
}

inline int32_t native_abs(int32_t value) {
 return value < 0 ? negative(value) : value;
}

inline int32_t cvtt(float value) {
 if (!std::isfinite(value) || value < -2147483648.0f || value >= 2147483648.0f)
  return std::numeric_limits<int32_t>::min();
 return static_cast<int32_t>(value);
}

void arrange(std::vector<Row>& rows, int32_t padding) {
 constexpr int32_t max = std::numeric_limits<int32_t>::max();
 for (size_t index = 0; index < rows.size(); ++index) {
  auto& a = rows[index];
  if (!a.active) continue;
  int32_t neg_x = max, pos_x = max, neg_y = max, pos_y = max;
  int32_t spent_x = 0, spent_y = 0;
  for (size_t earlier = 0; earlier < index; ++earlier) {
   const auto& b = rows[earlier];
   if (!b.active) continue;
   const int32_t dx = cvtt(a.x - b.x);
   const int32_t dy = add(cvtt(a.y - b.y), subtract(a.height, b.height) / 2);
   int32_t overlap_x = subtract(add(add(a.width, b.width), padding) / 2, native_abs(dx));
   int32_t overlap_y = subtract(add(a.height, b.height) / 2, native_abs(dy));
   if (overlap_x <= 0 && overlap_y <= 0) continue;
   auto& horizontal = dx < 0 ? neg_x : pos_x;
   auto& vertical = dy < 0 ? neg_y : pos_y;
   horizontal = std::min(horizontal, negative(overlap_x));
   vertical = std::min(vertical, negative(overlap_y));
   if (overlap_x <= 0 || overlap_y <= 0) continue;
   for (int attempt = 0; attempt < 2; ++attempt) {
    const int32_t want_x = add(overlap_x, spent_x);
    const int32_t want_y = add(overlap_y, spent_y);
    if (want_x < want_y) {
     if (overlap_x <= (dx < 0 ? pos_x : neg_x)) {
      const float distance = static_cast<float>(overlap_x);
      a.x = dx < 0 ? a.x - distance : a.x + distance;
      spent_x = want_x;
      break;
     }
     overlap_x = max;
    } else {
     if (overlap_y <= (dy < 0 ? pos_y : neg_y)) {
      const float distance = static_cast<float>(overlap_y);
      a.y = dy < 0 ? a.y - distance : a.y + distance;
      spent_y = want_y;
      break;
     }
     overlap_y = max;
    }
   }
  }
 }
}
} // namespace nwn_popup_layout

Var popup_layout(const GDExtensionConstVariantPtr* args) {
 const Raw input(args[0], GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY);
 const int64_t length = input.size();
 if (length % 5 != 0 || get_type(args[1]) != GDEXTENSION_VARIANT_TYPE_INT ||
     get_type(args[2]) != GDEXTENSION_VARIANT_TYPE_BOOL ||
     get_type(args[3]) != GDEXTENSION_VARIANT_TYPE_BOOL)
  throw std::runtime_error("Invalid ordered popup layout input");
 int64_t mode = 0;
 to[GDEXTENSION_VARIANT_TYPE_INT](&mode, const_cast<void*>(args[1]));
 auto out = Var::dictionary();
 std::vector<nwn_popup_layout::Row> rows;
 rows.reserve(static_cast<size_t>(length / 5));
 for (int64_t at = 0; at < length; at += 5) {
  const auto* v = floats_read(input.raw, at);
  rows.push_back({v[0], v[1], nwn_popup_layout::cvtt(v[2]),
                  nwn_popup_layout::cvtt(v[3]), v[4] == 1.0f});
 }
 const bool enabled = mode != 0 && input_bool(args[2], true);
 if (enabled) nwn_popup_layout::arrange(rows, mode == 2 ? 40 : 0);
 std::vector<uint8_t> positions(rows.size() * 2 * sizeof(float));
 const bool capture_order = input_bool(args[3], true);
 std::vector<uint8_t> placed(capture_order ? rows.size() * sizeof(int32_t) : 0);
 size_t placed_count = 0;
 for (size_t index = 0; index < rows.size(); ++index) {
  const auto& row = rows[index];
  auto* bytes = positions.data() + index * 2 * sizeof(float);
  std::memcpy(bytes, &row.x, sizeof(float));
  std::memcpy(bytes + sizeof(float), &row.y, sizeof(float));
  if (capture_order && enabled && row.active) {
   const auto ordinal = static_cast<int32_t>(index);
   std::memcpy(placed.data() + placed_count * sizeof(int32_t), &ordinal, sizeof(ordinal));
   ++placed_count;
  }
 }
 put(out, "positions", packed(positions));
 if (capture_order) {
  placed.resize(placed_count * sizeof(int32_t));
  put(out, "placed", packed(placed));
 }
 return out;
}

void call_popup_layout(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args,
    GDExtensionInt count, GDExtensionVariantPtr result, GDExtensionCallError* error) {
 error->error = GDEXTENSION_CALL_OK;
 try {
  if (count != 4) throw std::runtime_error("Popup layout requires rows, mode, enable and capture state");
  const auto out = popup_layout(args);
  new_copy(result, out.raw);
 } catch (const std::exception& failure) {
  auto out = Var::dictionary();
  put(out, "error", Var::text(failure.what()));
  new_copy(result, out.raw);
 }
}

template<class Property>
void register_popup_layout(const Name& owner, Property property) {
 Name method("solve_popup_overlap"), rows("rows"), mode("mode"), enabled("enabled"), capture("capture_order"), empty("");
 auto result = property(GDEXTENSION_VARIANT_TYPE_DICTIONARY, empty);
 GDExtensionPropertyInfo args[] = {
  property(GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY, rows),
  property(GDEXTENSION_VARIANT_TYPE_INT, mode),
  property(GDEXTENSION_VARIANT_TYPE_BOOL, enabled),
  property(GDEXTENSION_VARIANT_TYPE_BOOL, capture)
 };
 GDExtensionClassMethodArgumentMetadata metadata[4]{};
 GDExtensionClassMethodInfo info{};
 info.name = method.raw;
 info.call_func = call_popup_layout;
 info.method_flags = GDEXTENSION_METHOD_FLAG_NORMAL | GDEXTENSION_METHOD_FLAG_STATIC;
 info.has_return_value = true;
 info.return_value_info = &result;
 info.argument_count = 4;
 info.arguments_info = args;
 info.arguments_metadata = metadata;
 register_method(library, owner.raw, &info);
}
