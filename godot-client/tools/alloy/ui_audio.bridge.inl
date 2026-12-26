// Called synchronously by CX on the owning game thread. Any PCM is borrowed
// only for this call. Copy it before crossing into the area's audio device.
int ui_audio(uint64_t owner, int generation, const char* cue, int length,
             const int16_t* pcm, int samples, int rate) noexcept {
 if (!active || GetCurrentThreadId() != owner_thread || active->reading || !cue ||
     length < 1 || length > 16 || samples < 0 || samples > INT32_MAX / 2 ||
     (samples == 0 ? rate != 0 : (!pcm || rate <= 0))) return 0;
 try {
  auto object = object_from_id(owner);
  if (!object) return 0;
  std::string key(cue, static_cast<size_t>(length));
  Variant audio(&object), gen(static_cast<int64_t>(generation)), name(key.c_str()), hz(static_cast<int64_t>(rate));
  Variant data(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY);
  if (samples) {
   Variant size(static_cast<int64_t>(samples) * 2);
   GDExtensionConstVariantPtr values[] = {size.data};
   if (Variant(data, "resize", values, 1).integer() != 0) return 0;
   auto* buffer = packed_byte_ptr(data.data);
   if (!buffer) return 0;
   auto* dst = writable_byte_at(buffer, 0);
   if (!dst) return 0;
   std::memcpy(dst, pcm, static_cast<size_t>(samples) * sizeof(*pcm));
  }
  GDExtensionConstVariantPtr args[] = {gen.data, name.data, data.data, hz.data};
  Variant accepted(audio, "alloy_ui_sound", args, 4);
  return type_of(accepted.data) == GDEXTENSION_VARIANT_TYPE_BOOL && booleanize(accepted.data) ? 1 : 0;
 } catch (...) { return 0; }
}