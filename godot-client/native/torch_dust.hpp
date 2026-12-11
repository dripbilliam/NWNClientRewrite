// Indoor torch dust simulation.
// Derived code copyright (c) 2026 Michał Piasecki.
// MIT. See CX-LICENSE.txt.
namespace torch_dust {

constexpr size_t max_lamps = 16;
constexpr size_t grains_per_lamp = 40;
constexpr size_t max_grains = max_lamps * grains_per_lamp;
constexpr size_t instance_words = 16;
constexpr float tau = 6.28318530717958647692f;
constexpr float core_share = 0.6f;
constexpr float same_lamp_squared = 0.25f * 0.25f;
constexpr float wake_radius = 1.5f;
constexpr float wake_height = 2.2f;

bool registered = false;

struct Packed {
 alignas(8) uint8_t raw[16];
 const uint8_t* data = nullptr;
 size_t length = 0;
 bool present = false;

 explicit Packed(const Var& value) {
  if (value.nil()) return;
  if (value.type() != GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY)
   throw std::runtime_error("Torch dust requires packed bytes");
  static const auto packed_size = [] {
   const Name size_name("size");
   return builtin_method(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, size_name.data, 3173160232);
  }();
  if (!packed_size) throw std::runtime_error("Torch dust could not bind PackedByteArray.size");
  to[GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY](raw, const_cast<uint8_t*>(value.data));
  present = true;
  GDExtensionInt count = 0;
  packed_size(raw, nullptr, &count, 0);
  length = static_cast<size_t>(count);
  if (length) data = packed_bytes_read(raw, 0);
 }

 Packed(const Packed&) = delete;
 Packed& operator=(const Packed&) = delete;
 ~Packed() {
  if (present) ptr_destructor(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY)(raw);
 }

 template<typename T> T read(size_t byte_offset) const {
  T value;
  std::memcpy(&value, data + byte_offset, sizeof(value));
  return value;
 }
};

Var optional(const Var& object, const char* field) {
 GDExtensionBool found = false;
 Var value;
 destroy(value.data);
 get_keyed(object.data, key(field).data, value.data, &found);
 return value;
}

using V2 = std::array<float, 2>;

template<size_t N> bool finite(const std::array<float, N>& values) {
 return std::all_of(values.begin(), values.end(), [](float v) { return std::isfinite(v); });
}

V3 local_nwn(const V3& world) {
 return {world[0], -world[2], world[1]};
}

V3 subtract(const V3& a, const V3& b) {
 return {a[0] - b[0], a[1] - b[1], a[2] - b[2]};
}

float magnitude_sq(const V3& v) {
 return (v[0] * v[0] + v[1] * v[1]) + v[2] * v[2];
}

float horizontal_sq(const V3& a, const V3& b) {
 const float x = a[0] - b[0], y = a[1] - b[1];
 return x * x + y * y;
}

uint32_t hash_mix(uint32_t value) {
 value ^= value >> 16;
 value *= 0x7feb352du;
 value ^= value >> 15;
 value *= 0x846ca68bu;
 return value ^ (value >> 16);
}

float hash(uint32_t key, uint32_t draw) {
 return static_cast<float>(hash_mix(key + draw * 0x632be5abu) >> 8) * (1.0f / 16777216.0f);
}

struct Face {
 float ax, ay, bx, by, cx, cy;
 float nx, ny, nz, d;
};
static_assert(sizeof(Face) == 40);

struct TileRow {
 int32_t first_face, count, orientation;
 float elevation;
};
static_assert(sizeof(TileRow) == 16);

struct FloorMesh {
 size_t first, count;
 std::array<float, 400> fine;
 std::array<float, 100> coarse;

 FloorMesh(size_t first_face, size_t face_count) : first(first_face), count(face_count) {
  fine.fill(INFINITY);
  coarse.fill(INFINITY);
 }
};

struct Tile {
 int32_t mesh = -1;
 int32_t orientation = 0;
 float elevation = 0;
};

struct Floor {
 int width = 0, height = 0;
 std::vector<Face> faces;
 std::vector<Tile> tiles;
 std::vector<FloorMesh> meshes;

 explicit Floor(const Var& input) {
  const auto w = get(input, "width").integer(), h = get(input, "height").integer();
  if (w < 1 || h < 1 || w > 65536 || h > 65536 || w * h > 65536)
   throw std::runtime_error("Torch dust floor grid is out of range");
  width = static_cast<int>(w);
  height = static_cast<int>(h);
  const Packed tile_input(get(input, "tiles")), face_input(get(input, "faces"));
  if (!tile_input.present || !face_input.present ||
      tile_input.length != static_cast<size_t>(width) * static_cast<size_t>(height) * sizeof(TileRow) ||
      face_input.length % sizeof(Face))
   throw std::runtime_error("Torch dust floor buffers have the wrong size");

  faces.resize(face_input.length / sizeof(Face));
  if (face_input.length) std::memcpy(faces.data(), face_input.data, face_input.length);
  for (const auto& face : faces) {
   const std::array<float, 10> words{face.ax, face.ay, face.bx, face.by, face.cx,
    face.cy, face.nx, face.ny, face.nz, face.d};
   if (!finite(words)) throw std::runtime_error("Torch dust has a nonfinite floor face");
  }

  tiles.resize(tile_input.length / sizeof(TileRow));
  std::unordered_map<uint64_t, int32_t> shared_meshes;
  for (size_t index = 0; index < tiles.size(); ++index) {
   const auto row = tile_input.read<TileRow>(index * sizeof(TileRow));
   if (row.orientation < 0 || row.orientation > 3 || !std::isfinite(row.elevation) || row.count < 0)
    throw std::runtime_error("Torch dust has an invalid floor tile");
   if (!row.count) continue;
   if (row.first_face < 0 ||
       static_cast<size_t>(row.first_face) + static_cast<size_t>(row.count) > faces.size())
    throw std::runtime_error("Torch dust floor face range is out of bounds");
   const auto key_value = (static_cast<uint64_t>(row.first_face) << 32) | static_cast<uint32_t>(row.count);
   const auto inserted = shared_meshes.try_emplace(key_value, static_cast<int32_t>(meshes.size()));
   if (inserted.second) meshes.emplace_back(static_cast<size_t>(row.first_face), static_cast<size_t>(row.count));
   tiles[index] = {inserted.first->second, row.orientation, row.elevation};
  }
 }

 float sample(FloorMesh& mesh, float& cached, float x, float y) const {
  if (cached != INFINITY) return cached;
  cached = NAN;
  for (size_t index = mesh.first; index < mesh.first + mesh.count; ++index) {
   const auto& face = faces[index];
   if (face.nz == 0.0f) continue;
   const float bx = face.bx - face.ax, by = face.by - face.ay;
   const float cx = face.cx - face.ax, cy = face.cy - face.ay;
   const float determinant = bx * cy - cx * by;
   if (determinant == 0.0f) continue;
   const float px = x - face.ax, py = y - face.ay;
   const float u = (px * cy - cx * py) / determinant;
   const float v = (bx * py - px * by) / determinant;
   if (u < -1.0e-4f || v < -1.0e-4f || u + v > 1.0f + 1.0e-4f) continue;
   const float height_at = -((face.nx * x + face.d) + face.ny * y) / face.nz;
   if (std::isfinite(height_at) && (std::isnan(cached) || height_at > cached)) cached = height_at;
  }
  return cached;
 }

 float indoor_height(float x, float y, const Packed& dark) {
  if (!(x >= 0.0f && y >= 0.0f && x < static_cast<float>(width) * 10.0f &&
        y < static_cast<float>(height) * 10.0f)) return NAN;
  const int sx = static_cast<int>(x * 2.0f), sy = static_cast<int>(y * 2.0f);
  const size_t tile_index = static_cast<size_t>(sy / 20) * static_cast<size_t>(width) + static_cast<size_t>(sx / 20);
  if (dark.length && dark.data[tile_index]) return NAN;
  const auto& tile = tiles[tile_index];
  if (tile.mesh < 0) return NAN;

  const int ix = sx % 20, iy = sy % 20;
  int fx = ix, fy = iy;
  switch (tile.orientation) {
   case 1: fx = iy; fy = 19 - ix; break;
   case 2: fx = 19 - ix; fy = 19 - iy; break;
   case 3: fx = 19 - iy; fy = ix; break;
  }
  auto& mesh = meshes[tile.mesh];
  const auto coarse_index = static_cast<size_t>((fy / 2) * 10 + (fx / 2));
  if (std::isnan(sample(mesh, mesh.coarse[coarse_index], static_cast<float>(fx / 2) + 0.5f,
                       static_cast<float>(fy / 2) + 0.5f))) return NAN;
  const auto fine_index = static_cast<size_t>(fy * 20 + fx);
  return sample(mesh, mesh.fine[fine_index], (static_cast<float>(fx) + 0.5f) * 0.5f,
                (static_cast<float>(fy) + 0.5f) * 0.5f) + tile.elevation;
 }
};

struct Lamp {
 V3 position{};
 float reach = 0;
};
struct Grain {
 V3 position{}, velocity{}, kick{}, phase{}, rate{};
 float spin = 0, born = 0;
 uint32_t births = 0;
 bool dark = true;
};

struct Owner {
 std::optional<Floor> floor;
 std::array<Lamp, max_lamps> lamps{};
 std::array<Grain, max_grains> grains{};
 size_t lamp_count = 0;
 float clock = 0, calm = 0;
 float wind_speed = 0, front_line = 0, front_strength = 0;
 V2 wind_direction{}, front_direction{};
 bool have_wind = false;

 Var configure(const Var& input) {
  Floor next(input);
  floor = std::move(next);
  lamp_count = 0;
  clock = calm = wind_speed = front_line = front_strength = 0;
  wind_direction = front_direction = {};
  have_wind = false;
  auto out = Var::dictionary();
  set(out, "configured", Var::boolean(true));
  return out;
 }

 void seed(size_t index, const Packed& dark) {
  auto& grain = grains[index];
  const auto& lamp = lamps[index / grains_per_lamp];
  const auto& at = lamp.position;
  const float core = core_share * lamp.reach, vertical_core = std::min(core, 2.2f);
  const uint32_t key_value = static_cast<uint32_t>(index) * 0x9e3779b1u ^ grain.births++ * 0x85ebca77u;
  for (uint32_t attempt = 0; attempt < 24; ++attempt) {
   const auto draw = key_value ^ (attempt * 0x9e3779b1u);
   const float radius = core * std::cbrt(hash(draw, 0));
   const float up = 2.0f * hash(draw, 1) - 1.0f, angle = tau * hash(draw, 2);
   const float flat = std::sqrt(std::max(1.0f - up * up, 0.0f));
   const float px = at[0] + (radius * flat) * std::cos(angle), py = at[1] + (radius * flat) * std::sin(angle);
   const float floor_z = floor->indoor_height(px, py, dark);
   if (!std::isfinite(floor_z)) continue;

   const float low = floor_z + 0.3f;
   const float high = std::max(low, std::min(at[2] + vertical_core, floor_z + std::max(at[2] - floor_z + 1.6f, 3.0f)));
   float pz = at[2] + std::min(radius, vertical_core) * up;
   if (pz < low) pz = std::min(2.0f * low - pz, high);
   else if (pz > high) pz = std::max(2.0f * high - pz, low);

   grain.position = {px, py, pz};
   grain.velocity = grain.kick = {};
   grain.spin = 0;
   for (uint32_t axis = 0; axis < 3; ++axis) {
    grain.phase[axis] = tau * hash(draw, 3u + axis);
    grain.rate[axis] = 0.25f + (0.60f - 0.25f) * hash(draw, 6u + axis);
   }
   grain.born = clock;
   grain.dark = false;
   return;
  }
  grain.dark = true;
 }

 void seat(size_t slot, const Lamp& lamp, const Packed& dark) {
  lamps[slot] = lamp;
  const auto first = slot * grains_per_lamp;
  for (size_t index = first; index < first + grains_per_lamp; ++index) {
   grains[index].births = 0;
   seed(index, dark);
  }
 }

 bool coalesce(const Lamp& lamp) {
  for (size_t slot = 0; slot < lamp_count; ++slot) {
   if (magnitude_sq(subtract(lamps[slot].position, lamp.position)) >= same_lamp_squared) continue;
   lamps[slot].reach = lamp.reach;
   return true;
  }
  return false;
 }

 static Lamp lamp_at(const Packed& source, size_t index) {
  const auto words = source.read<std::array<float, 4>>(index * sizeof(float) * 4);
  return {{words[0], -words[2], words[1]}, words[3]};
 }

 void seat_lamps(const Packed& source, const V3& feet, const Packed& dark) {
  const auto candidates = source.length / (sizeof(float) * 4);
  size_t positive = 0;
  for (size_t n = 0; n < candidates; ++n)
   if (lamp_at(source, n).reach > 0.0f) ++positive;
  if (positive <= max_lamps) {
   for (size_t n = 0; n < candidates && lamp_count < max_lamps; ++n) {
    const auto lamp = lamp_at(source, n);
    if (lamp.reach > 0.0f && !coalesce(lamp)) seat(lamp_count++, lamp, dark);
   }
   return;
  }

  std::array<Lamp, max_lamps> nearest{};
  std::array<float, max_lamps> distances{};
  size_t picked = 0, worst_at = 0;
  float worst = -1.0f;
  for (size_t n = 0; n < candidates; ++n) {
   const auto lamp = lamp_at(source, n);
   if (lamp.reach <= 0.0f) continue;
   const float distance_sq = horizontal_sq(lamp.position, feet);
   if (picked < max_lamps) {
    nearest[picked] = lamp;
    distances[picked] = distance_sq;
    if (distance_sq > worst) {
     worst = distance_sq;
     worst_at = picked;
    }
    ++picked;
   } else if (distance_sq < worst) {
    nearest[worst_at] = lamp;
    distances[worst_at] = distance_sq;
    worst = distance_sq;
    for (size_t slot = 0; slot < picked; ++slot) {
     if (distances[slot] <= worst) continue;
     worst = distances[slot];
     worst_at = slot;
    }
   }
  }

  for (size_t n = 0; n < picked; ++n) {
   const auto& lamp = nearest[n];
   if (coalesce(lamp)) continue;
   if (lamp_count < max_lamps) {
    seat(lamp_count++, lamp, dark);
    continue;
   }
   if (distances[n] >= 24.0f * 24.0f) continue;
   size_t far_slot = max_lamps;
   float far_distance = 32.0f * 32.0f;
   for (size_t slot = 0; slot < lamp_count; ++slot) {
    const float distance_sq = horizontal_sq(lamps[slot].position, feet);
    if (distance_sq <= far_distance) continue;
    far_distance = distance_sq;
    far_slot = slot;
   }
   if (far_slot < max_lamps) seat(far_slot, lamp, dark);
  }
 }

 void stir(const Packed& walkers) {
  constexpr size_t stride = 5 * sizeof(float);
  constexpr float swirl_norm = 0.9110433579144299f; // sqrt(0.7^2 + 0.5^2 + 0.3^2)
  for (size_t offset = 0; offset < walkers.length; offset += stride) {
   const auto walker = walkers.read<std::array<float, 5>>(offset);
   const auto at = local_nwn({walker[0], walker[1], walker[2]});
   const float dx = walker[3], dy = -walker[4], step_sq = dx * dx + dy * dy;
   if (!(step_sq > 0.0f && step_sq <= 3.0f * 3.0f)) continue;
   const float step = std::sqrt(step_sq);
   const V2 ahead{dx / step, dy / step}, side{-ahead[1], ahead[0]};
   for (size_t index = 0; index < lamp_count * grains_per_lamp; ++index) {
    auto& grain = grains[index];
    if (grain.dark) continue;
    const auto relative = subtract(grain.position, at);
    const float distance_sq = relative[0] * relative[0] + relative[1] * relative[1];
    if (distance_sq >= wake_radius * wake_radius || relative[2] < 0.0f || relative[2] > wake_height) continue;
    const float turn_sign = relative[0] * side[0] + relative[1] * side[1] < 0.0f ? -1.0f : 1.0f;
    const float speed = 2.5f * (1.0f - 0.5f * std::sqrt(distance_sq) / wake_radius);
    const float scale = speed / swirl_norm;
    const V3 kick{(0.7f * ahead[0] + 0.5f * side[0] * turn_sign) * scale,
     (0.7f * ahead[1] + 0.5f * side[1] * turn_sign) * scale, 0.3f * scale};
    if (magnitude_sq(kick) <= magnitude_sq(grain.kick)) continue;
    grain.kick = kick;
    grain.spin = turn_sign * 3.0f;
   }
  }
 }

 void throw_from(const Packed& blasts) {
  constexpr size_t stride = 4 * sizeof(float);
  for (size_t offset = 0; offset < blasts.length; offset += stride) {
   const auto blast = blasts.read<std::array<float, 4>>(offset);
   const auto at = local_nwn({blast[0], blast[1], blast[2]});
   const float radius = blast[3];
   if (radius <= 0.0f) continue;
   for (size_t index = 0; index < lamp_count * grains_per_lamp; ++index) {
    auto& grain = grains[index];
    if (grain.dark) continue;
    const auto relative = subtract(grain.position, at);
    const float distance = std::sqrt(magnitude_sq(relative));
    if (!(distance > 0.0f && distance < radius)) continue;
    const float scale = 4.0f * (1.0f - distance / radius) / distance;
    const V3 kick{relative[0] * scale, relative[1] * scale, relative[2] * scale};
    if (magnitude_sq(kick) <= magnitude_sq(grain.kick)) continue;
    grain.kick = kick;
    grain.spin = 0;
   }
  }
 }

 void advance(float dt, const V2& wind, bool still, const Packed& dark) {
  const float speed = std::sqrt(wind[0] * wind[0] + wind[1] * wind[1]);
  const V2 direction = speed > 0.0f ? V2{wind[0] / speed, wind[1] / speed} : wind_direction;
  const float change = speed - wind_speed;
  if (!still && have_wind && std::abs(change) > 0.05f) {
   front_strength = change > 0.0f ? change : change * -0.5f;
   front_line = -10.0f;
  }
  if (front_strength > 0.0f && (speed > 0.0f || (have_wind && !still && std::abs(change) > 0.05f)))
   front_direction = direction;
  have_wind = true;
  wind_speed = speed;
  wind_direction = direction;

  if (lamp_count) {
   clock += dt;
   const bool front = front_strength > 0.0f;
   calm = front ? 0.0f : calm + dt;
   const float follow = 1.0f - std::exp(-dt / (front ? 0.15f : 1.0f));
   const float fade = std::exp(-dt / 2.0f);
   const V2 drift{wind[0] * 0.1f + front_direction[0] * (3.0f * front_strength),
    wind[1] * 0.1f + front_direction[1] * (3.0f * front_strength)};
   const float eddy_sin = std::sin(3.0f * dt), eddy_cos = std::cos(3.0f * dt);
   for (size_t index = 0; index < lamp_count * grains_per_lamp; ++index) {
    auto& grain = grains[index];
    if (grain.dark) {
     if (calm >= 2.0f + 2.0f * hash(static_cast<uint32_t>(index) * 0x9e3779b1u, grain.births + 9u))
      seed(index, dark);
     continue;
    }
    const auto& lamp = lamps[index / grains_per_lamp];
    const float z_diff = grain.position[2] - lamp.position[2];
    const float thermal_span = std::min(lamp.reach, 4.0f);
    const float thermal = still ? 0.0f : 0.022f - std::max(z_diff - 0.35f * thermal_span, 0.0f) * 0.08f;
    const V3 air{drift[0], drift[1], thermal};
    if (grain.spin != 0.0f) {
     const float sine = grain.spin > 0.0f ? eddy_sin : -eddy_sin;
     const float x = grain.kick[0], y = grain.kick[1];
     grain.kick[0] = x * eddy_cos - y * sine;
     grain.kick[1] = x * sine + y * eddy_cos;
    }
    for (size_t axis = 0; axis < 3; ++axis) {
     const float wander = 0.1f * (axis == 2 ? 0.5f : 1.0f) * std::sin(grain.rate[axis] * clock + grain.phase[axis]);
     grain.velocity[axis] += (air[axis] + wander - grain.velocity[axis]) * follow;
     grain.kick[axis] *= fade;
     grain.position[axis] += (grain.velocity[axis] + grain.kick[axis]) * dt;
    }
    grain.dark = magnitude_sq(subtract(grain.position, lamp.position)) > lamp.reach * lamp.reach ||
     !std::isfinite(floor->indoor_height(grain.position[0], grain.position[1], dark));
   }
  }

  if (!still && front_strength > 0.0f) {
   front_line += 10.0f * dt;
   if (front_line > 10.0f) front_strength = 0.0f;
  }
 }

 Var pack(const V3& anchor, float density) {
  constexpr size_t stride = instance_words * sizeof(float);
  WritableBytes output(max_grains * stride);
  const float quality = std::clamp(density, 0.0f, 1.0f);
  const auto keep = quality <= 0.0f ? size_t{0} : std::max(size_t{1},
   static_cast<size_t>(std::nearbyint(static_cast<float>(grains_per_lamp) * quality)));
  size_t drawn = 0;
  for (size_t slot = 0; slot < lamp_count; ++slot) {
   const auto& lamp = lamps[slot];
   for (size_t n = 0; n < keep; ++n) {
    const auto index = slot * grains_per_lamp + n;
    const auto& grain = grains[index];
    if (grain.dark) continue;
    const float d = std::sqrt(magnitude_sq(subtract(grain.position, lamp.position)));
    const float edge = (lamp.reach - d) / (0.2f * lamp.reach);
    const float glow = std::clamp(std::min(clock - grain.born, edge), 0.0f, 1.0f);
    if (glow <= 0.005f) continue;

    const auto relative = subtract(grain.position, anchor);
    const auto key_value = static_cast<uint32_t>(index) * 0x9e3779b1u ^ 0x4b1c3u;
    const std::array<float, instance_words> record{
     1, 0, 0, relative[0], 0, 1, 0, relative[2], 0, 0, 1, -relative[1],
     hash(key_value, 0), hash(key_value, 1), glow, 0
    };
    std::memcpy(output.data + drawn * stride, record.data(), stride);
    ++drawn;
   }
  }
  if (drawn < max_grains) std::memset(output.data + drawn * stride, 0, (max_grains - drawn) * stride);
  auto out = Var::dictionary();
  set(out, "clock", Var::number(clock));
  set(out, "count", Var::integer(static_cast<int64_t>(drawn)));
  set(out, "lamp_count", Var::integer(static_cast<int64_t>(lamp_count)));
  set(out, "buffer", output.publish());
  return out;
 }

 Var frame(const Var& input) {
  if (!floor) throw std::runtime_error("Torch dust floor has not been configured");
  const float dt = f(input, "delta"), density = f(input, "density");
  const auto anchor = local_nwn(values<3>(get(input, "anchor")));
  const auto maybe_wind = optional(input, "wind"), maybe_still = optional(input, "still");
  auto wind = maybe_wind.nil() ? V2{} : values<2>(maybe_wind);
  wind[1] = -wind[1];
  if (!std::isfinite(dt) || dt < 0.0f || !std::isfinite(density) || !finite(anchor) || !finite(wind))
   throw std::runtime_error("Torch dust frame has a nonfinite control or negative delta");
  const bool still = !maybe_still.nil() && maybe_still.boolean();
  const Packed lamp_input(get(input, "lamps")), walkers(get(input, "walkers"));
  const Packed blasts(optional(input, "blasts")), dark(optional(input, "tile_dark"));
  if (!lamp_input.present || !walkers.present || (dark.length && dark.length != floor->tiles.size()) ||
      lamp_input.length % (4 * sizeof(float)) || walkers.length % (5 * sizeof(float)) ||
      blasts.length % (4 * sizeof(float)))
   throw std::runtime_error("Torch dust frame buffers have the wrong size");
  for (size_t offset = 0; offset < lamp_input.length; offset += 4 * sizeof(float)) {
   if (!finite(lamp_input.read<std::array<float, 4>>(offset))) throw std::runtime_error("Nonfinite torch lamp");
  }
  for (size_t offset = 0; offset < walkers.length; offset += 5 * sizeof(float)) {
   if (!finite(walkers.read<std::array<float, 5>>(offset))) throw std::runtime_error("Nonfinite torch dust walker");
  }
  for (size_t offset = 0; offset < blasts.length; offset += 4 * sizeof(float)) {
   if (!finite(blasts.read<std::array<float, 4>>(offset))) throw std::runtime_error("Nonfinite torch dust blast");
  }

  if (!still) {
   stir(walkers);
   throw_from(blasts);
  }
  advance(dt, wind, still, dark);
  // Advance the area air before seating lamps for the current draw.
  if (lamp_input.length) seat_lamps(lamp_input, anchor, dark);
  return pack(anchor, density);
 }
};

GDExtensionObjectPtr create(void*, GDExtensionBool notify) {
 const Name base("RefCounted"), name("NwnTorchDust");
 auto object = construct_object(base.data);
 set_instance(object, name.data, new Owner());
 if (notify) {
  Var value;
  destroy(value.data);
  from[GDEXTENSION_VARIANT_TYPE_OBJECT](value.data, &object);
  method(value, "notification", {Var::integer(0)});
 }
 return object;
}

void release(void*, GDExtensionClassInstancePtr instance) {
 delete static_cast<Owner*>(instance);
}

void dispatch(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr* args,
              GDExtensionInt count, GDExtensionVariantPtr result, GDExtensionCallError* error) {
 if (!particle_upload::count_ok(count, 2, result, error)) return;
 try {
  auto& owner = *static_cast<Owner*>(instance);
  const Var operation(args[0]), input(args[1]);
  Var output;
  switch (operation.integer()) {
   case 0: output = owner.configure(input); break;
   case 1: output = owner.frame(input); break;
   default: throw std::runtime_error("Unknown torch dust operation");
  }
  new_copy(result, output.data);
 } catch (const std::exception& failure) {
  auto output = Var::dictionary();
  set(output, "error", Var::text(failure.what()));
  new_copy(result, output.data);
 }
}

template<class Property> void register_owner(const Property& property) {
 Name name("NwnTorchDust"), base("RefCounted"), dispatch_name("dispatch"), empty(""), op("operation"), input("input");
 GDExtensionClassCreationInfo6 info{};
 info.is_exposed = true;
 info.is_runtime = true;
 info.create_instance_func = create;
 info.free_instance_func = release;
 register_class(library, name.data, base.data, &info);
 registered = true;
 auto returned = property(GDEXTENSION_VARIANT_TYPE_DICTIONARY, empty);
 GDExtensionPropertyInfo args[] = {property(GDEXTENSION_VARIANT_TYPE_INT, op), property(GDEXTENSION_VARIANT_TYPE_DICTIONARY, input)};
 GDExtensionClassMethodArgumentMetadata metadata[2]{};
 GDExtensionClassMethodInfo info_dispatch{};
 info_dispatch.name = dispatch_name.data;
 info_dispatch.call_func = dispatch;
 info_dispatch.method_flags = GDEXTENSION_METHOD_FLAG_NORMAL;
 info_dispatch.has_return_value = true;
 info_dispatch.return_value_info = &returned;
 info_dispatch.argument_count = 2;
 info_dispatch.arguments_info = args;
 info_dispatch.arguments_metadata = metadata;
 register_method(library, name.data, &info_dispatch);
}

void unregister_owner() {
 if (!registered) return;
 const Name name("NwnTorchDust");
 unregister_class(library, name.data);
 registered = false;
}

} // namespace torch_dust
