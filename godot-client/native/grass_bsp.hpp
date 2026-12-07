#pragma once

#include <array>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <limits>
#include <stdexcept>
#include <utility>
#include <vector>

namespace nwn_grass_bsp {

constexpr size_t node_bytes = 96;
constexpr size_t ordinal_bytes = 4;
constexpr size_t plane_bytes = 16;
constexpr size_t point_bytes = 12;
constexpr size_t max_cells = 131072;
constexpr size_t max_nodes = max_cells * 2 + 12;
constexpr size_t max_planes = 64;
constexpr unsigned max_depth = 128;

static_assert(sizeof(float) == 4 && std::numeric_limits<float>::is_iec559);
static_assert(sizeof(int32_t) == 4);

struct Bytes {
 const uint8_t* data;
 size_t size;

 size_t rows(size_t stride, size_t limit) const {
  if ((size != 0 && data == nullptr) || size % stride != 0 || size / stride > limit) {
   throw std::runtime_error("Invalid grass BSP buffer length");
  }
  return size / stride;
 }
};

using Point = std::array<float, 3>;
using Plane = std::array<float, 4>;

struct Request {
 Bytes tree, parts, bounds, origin, planes;
 int64_t root;
 double radius_squared;
 bool want_visible, want_resident;
 bool want_plan = false;
};

struct VisibleResident {
 int32_t ordinal;
 float distance_squared;
};

struct Result {
 std::vector<int32_t> visible, resident, admitted_resident;
 std::vector<VisibleResident> visible_resident;
 bool planned = false;
};

inline uint32_t read_word(const uint8_t* source) {
 return uint32_t(source[0]) | (uint32_t(source[1]) << 8) |
  (uint32_t(source[2]) << 16) | (uint32_t(source[3]) << 24);
}

inline int32_t read_index(const uint8_t* source) {
 const uint32_t word = read_word(source);
 int32_t value;
 std::memcpy(&value, &word, sizeof(value));
 return value;
}

inline void write_index(uint8_t* destination, int32_t index) {
 const uint32_t word = static_cast<uint32_t>(index);
 for (size_t byte = 0; byte < ordinal_bytes; ++byte) {
  destination[byte] = static_cast<uint8_t>(word >> (byte * 8));
 }
}

inline void write_float(uint8_t* destination, float value) {
 int32_t word;
 std::memcpy(&word, &value, sizeof(word));
 write_index(destination, word);
}

template<size_t N>
std::array<float, N> read_floats(const uint8_t* source) {
 std::array<float, N> result;
 for (size_t component = 0; component < N; ++component) {
  const uint32_t word = read_word(source + component * 4);
  std::memcpy(&result[component], &word, sizeof(word));
  if (!std::isfinite(result[component])) {
   throw std::runtime_error("Nonfinite grass BSP input");
  }
 }
 return result;
}

// Match the successive binary32 operations in Bsp.dot/distance. The
// particle-kernel build uses /fp:strict, including no multiply-add fusion.
template<size_t N>
inline float dot(const Plane& plane, const std::array<float, N>& point) {
 const float x = plane[0] * point[0];
 const float y = plane[1] * point[1];
 const float z = plane[2] * point[2];
 return (x + y) + z;
}

inline float distance(const Plane& plane, const Point& point) {
 return dot(plane, point) + plane[3];
}

inline float sphere_distance(const Plane& plane, const Plane& sphere) {
 // SphereAbovePlane adds the offset immediately after the X product.
 const float x_offset = plane[0] * sphere[0] + plane[3];
 const float y = plane[1] * sphere[1];
 const float z = plane[2] * sphere[2];
 return (x_offset + y) + z;
}

struct PlaneOrder {
 std::array<uint8_t, max_planes> ids{};
 size_t count = 0;

 void append(uint8_t id) {
  ids[count++] = id; // Each parent plane adds at most once to each child.
 }
};

struct NodeRow {
 const uint8_t* bytes;
 std::array<int32_t, 2> child;
 size_t first_part, part_count, vertices;
 bool occupied, leaf;

 Plane split() const {
  return read_floats<4>(bytes + 32);
 }

 Point vertex(size_t index) const {
  return read_floats<3>(bytes + 48 + index * point_bytes);
 }
};

class Collector {
 const Request& request;
 const size_t nodes, parts, bounds;
 std::array<Plane, max_planes> planes{};
 Point eye{};
 float radius_squared = 0.0f;
 size_t remaining_visits = 0;
 std::vector<uint64_t> visited;
 Result result;

 bool valid_node(int64_t id) const {
  return id >= 0 && static_cast<uint64_t>(id) < nodes;
 }

 NodeRow node_at(int32_t id, unsigned depth) {
  if (!valid_node(id) || depth > max_depth || remaining_visits == 0) {
   throw std::runtime_error("Grass BSP node or traversal limit exceeded");
  }
  --remaining_visits;
  const size_t index = static_cast<size_t>(id);
  const uint64_t bit = uint64_t{1} << (index % 64);
  if ((visited[index / 64] & bit) != 0) {
   throw std::runtime_error("Repeated grass BSP node");
  }
  visited[index / 64] |= bit;
  const uint8_t* bytes = request.tree.data + index * node_bytes;
  const int32_t negative = read_index(bytes);
  const int32_t positive = read_index(bytes + 4);
  const int32_t leaf = read_index(bytes + 8);
  const int32_t vertices = read_index(bytes + 12);
  const int32_t first = read_index(bytes + 16);
  const int32_t count = read_index(bytes + 20);
  const int32_t occupied = read_index(bytes + 24);
  const int32_t reserved = read_index(bytes + 28);
  if ((negative != -1 && !valid_node(negative)) ||
      (positive != -1 && !valid_node(positive)) ||
      negative == id || positive == id ||
      (negative >= 0 && negative == positive) ||
      leaf < 0 || leaf > 2 || vertices < 0 || vertices > 4 ||
      (leaf != 0 && (negative != -1 || positive != -1 || vertices != 0)) ||
      first < 0 || count < 0 || static_cast<size_t>(first) > parts ||
      static_cast<size_t>(count) > parts - static_cast<size_t>(first) ||
      occupied < 0 || occupied > 1 || (!occupied && count != 0) || reserved != 0) {
   throw std::runtime_error("Invalid grass BSP node row");
  }
  return {bytes, {negative, positive}, static_cast<size_t>(first), static_cast<size_t>(count),
    static_cast<size_t>(vertices), occupied != 0, leaf != 0};
 }

 bool admits_sphere(size_t index, const PlaneOrder& order) const {
  if (order.count == 0) {
   return true;
  }
  const Plane sphere = read_floats<4>(request.bounds.data + index * plane_bytes);
  if (sphere[3] < 0.0f) {
   throw std::runtime_error("Negative grass BSP sphere radius");
  }
  for (size_t at = 0; at < order.count; ++at) {
   if (sphere_distance(planes[order.ids[at]], sphere) > sphere[3]) {
    return false;
   }
  }
  return true;
 }

 void append_parts(const NodeRow& node, const PlaneOrder* order, std::vector<int32_t>& output) const {
  for (size_t at = node.first_part; at < node.first_part + node.part_count; ++at) {
   const int32_t ordinal = read_index(request.parts.data + at * ordinal_bytes);
   if (ordinal < 0 || static_cast<size_t>(ordinal) >= bounds) {
    throw std::runtime_error("Invalid grass BSP part ordinal");
   }
   if (order == nullptr || admits_sphere(static_cast<size_t>(ordinal), *order)) {
    if (output.size() >= parts) {
     throw std::runtime_error("Grass BSP part visit limit exceeded");
    }
    output.push_back(ordinal);
   }
  }
 }

 void ordered(int32_t id, unsigned depth) {
  if (id == -1) return;
  const NodeRow node = node_at(id, depth);
  if (!node.occupied) return;

  append_parts(node, nullptr, result.visible);
  if (node.leaf) return;
  // BSPTraverse uses far-first order after the volume loses all planes.
  const size_t near_side = distance(node.split(), eye) <= 0.0f ? 0 : 1;
  ordered(node.child[1 - near_side], depth + 1);
  ordered(node.child[near_side], depth + 1);
 }

 void volume(int32_t id, const PlaneOrder& order, unsigned depth) {
  if (id == -1) return;
  const NodeRow node = node_at(id, depth);
  if (!node.occupied) return;

  append_parts(node, &order, result.visible);
  if (node.leaf) return;

  const Plane split = node.split();
  std::array<PlaneOrder, 2> children{};
  std::array<bool, 2> rejected{};
  if (order.count != 0 && node.vertices != 0) {
   std::array<Point, 4> vertices;
   for (size_t vertex = 0; vertex < node.vertices; ++vertex) {
    vertices[vertex] = node.vertex(vertex);
   }
   for (size_t at = order.count; at != 0; --at) {
    const uint8_t plane_id = order.ids[at - 1];
    const Plane& plane = planes[plane_id];
    unsigned mask = 0;
    for (size_t vertex = 0; vertex < node.vertices; ++vertex) {
     mask |= distance(plane, vertices[vertex]) >= 0.0f ? 2u : 1u;
     if (mask == 3) break;
    }
    if (mask == 3) {
     children[0].append(plane_id);
     children[1].append(plane_id);
    } else if (mask == 1) {
     const size_t side = dot(plane, split) <= 0.0f ? 0 : 1;
     if (!rejected[side]) children[side].append(plane_id);
    } else if (mask == 2) {
     const size_t side = dot(plane, split) <= 0.0f ? 0 : 1;
     rejected[side] = true;
     if (rejected[1 - side]) return;
     children[1 - side].append(plane_id);
    }
   }
  }
  const size_t near_side = distance(split, eye) <= 0.0f ? 0 : 1;
  for (const size_t side : {near_side, 1 - near_side}) {
   if (rejected[side]) continue;
   if (children[side].count == 0) {
    ordered(node.child[side], depth + 1);
   } else {
    volume(node.child[side], children[side], depth + 1);
   }
  }
 }

 void radius(int32_t id, unsigned depth) {
  if (id == -1) return;
  const NodeRow node = node_at(id, depth);
  if (!node.occupied) return;

  append_parts(node, nullptr, result.resident);
  if (node.leaf) return;
  const float signed_distance = distance(node.split(), eye);
  const float signed_squared = signed_distance * std::abs(signed_distance);
  if (signed_squared > -radius_squared) radius(node.child[1], depth + 1);
  if (signed_squared < radius_squared) radius(node.child[0], depth + 1);
 }

 void plan_resident_draws() {
  // The packed sphere centers are the same Vector3 values retained by Bins.
  // Godot's Vector3 distance uses center-eye and (x*x + y*y) + z*z.
  std::vector<float> distances(bounds, std::numeric_limits<float>::infinity());
  result.admitted_resident.reserve(result.resident.size());
  for (const int32_t ordinal : result.resident) {
   const auto index = static_cast<size_t>(ordinal);
   if (distances[index] < radius_squared) continue;
   const Plane center = read_floats<4>(request.bounds.data + index * plane_bytes);
   const float dx = center[0] - eye[0];
   const float dy = center[1] - eye[1];
   const float dz = center[2] - eye[2];
   const float distance = (dx * dx + dy * dy) + dz * dz;
   if (distance >= radius_squared) continue;
   distances[index] = distance;
   result.admitted_resident.push_back(ordinal);
  }
  result.visible_resident.reserve(result.admitted_resident.size());
  for (const int32_t ordinal : result.visible) {
   const float distance = distances[static_cast<size_t>(ordinal)];
   if (distance < radius_squared) result.visible_resident.push_back({ordinal, distance});
  }
  result.planned = true;
 }

public:
 explicit Collector(const Request& input) :
   request(input), nodes(input.tree.rows(node_bytes, max_nodes)),
   parts(input.parts.rows(ordinal_bytes, max_cells)), bounds(input.bounds.rows(plane_bytes, max_cells)) {}

 Result collect() {
  const size_t plane_count = request.planes.rows(plane_bytes, max_planes);
  if (!valid_node(request.root) || request.origin.rows(point_bytes, 1) != 1 ||
      !std::isfinite(request.radius_squared) ||
      std::abs(request.radius_squared) > std::numeric_limits<float>::max()) {
   throw std::runtime_error("Invalid grass BSP query");
  }
  eye = read_floats<3>(request.origin.data);
  radius_squared = static_cast<float>(request.radius_squared);
  const int32_t root = static_cast<int32_t>(request.root);

  if (request.want_visible) {
   PlaneOrder root_planes;
   for (size_t index = 0; index < plane_count; ++index) {
    planes[index] = read_floats<4>(request.planes.data + index * plane_bytes);
    root_planes.append(static_cast<uint8_t>(index));
   }
   remaining_visits = nodes;
   visited.assign((nodes + 63) / 64, 0);
   result.visible.reserve(parts);
   volume(root, root_planes, 0);
  }
  if (request.want_resident && request.radius_squared > 0.0) {
   remaining_visits = nodes;
   visited.assign((nodes + 63) / 64, 0);
   result.resident.reserve(parts);
   radius(root, 0);
  }
  if (request.want_plan && request.want_visible && request.want_resident &&
      radius_squared > 0.0f && static_cast<double>(radius_squared) == request.radius_squared) {
   plan_resident_draws();
  }
  return std::move(result);
 }
};

inline Result collect(const Request& request) {
 return Collector(request).collect();
}

} // namespace nwn_grass_bsp\n