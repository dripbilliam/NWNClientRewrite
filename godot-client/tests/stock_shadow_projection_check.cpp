#include "../native/stock_shadow_admission.hpp"
#include "../native/stock_shadow_projection.hpp"

#include <cstdlib>
#include <fstream>
#include <iostream>

using namespace nwn_stock_shadow;

namespace {

void require(bool condition, const char *label) {
	if (!condition) {
		std::cerr << label << '\n';
		std::exit(1);
	}
}

void put_u16(std::uint8_t *bytes, std::uint16_t word) {
	bytes[0] = static_cast<std::uint8_t>(word);
	bytes[1] = static_cast<std::uint8_t>(word >> 8);
}

void put_face(std::uint8_t *bytes, const Face &face) {
	for (std::size_t j = 0; j < 4; ++j) {
		std::uint32_t word;
		std::memcpy(&word, &face.plane[j], sizeof(word));
		put_u16(bytes + 4 * j, static_cast<std::uint16_t>(word));
		put_u16(bytes + 4 * j + 2, static_cast<std::uint16_t>(word >> 16));
	}
	for (std::size_t j = 0; j < 3; ++j) {
		put_u16(bytes + 20 + 2 * j, face.adjacent[j]);
		put_u16(bytes + 26 + 2 * j, face.corners[j]);
	}
}

std::uint32_t get_u32(const std::uint8_t *bytes) {
	return bytes[0] | (std::uint32_t(bytes[1]) << 8) | (std::uint32_t(bytes[2]) << 16) | (std::uint32_t(bytes[3]) << 24);
}

void check_installed_faces(const char *path, Projector &projector, Projection &projection) {
	std::ifstream input(path, std::ios::binary);
	require(input.good(), "open installed-MDL comparison records");
	std::size_t parts = 0, indices = 0;
	while (input.peek() != std::char_traits<char>::eof()) {
		std::array<std::uint8_t, 12> header{};
		require(bool(input.read(reinterpret_cast<char *>(header.data()), header.size())), "read comparison header");
		const auto vertices = get_u32(header.data());
		const auto face_bytes = get_u32(header.data() + 4);
		const auto index_count = get_u32(header.data() + 8);
		require(vertices <= boundary && face_bytes <= face_limit * face_stride && index_count <= edge_limit * 6,
				"comparison record sizes in range");
		std::vector<std::uint8_t> faces(face_bytes), expected(index_count * 2);
		require(bool(input.read(reinterpret_cast<char *>(faces.data()), faces.size())), "read model face records");
		require(bool(input.read(reinterpret_cast<char *>(expected.data()), expected.size())), "read comparison output");
		const auto mesh = MeshTopology::decode(faces.data(), faces.size(), static_cast<std::uint16_t>(vertices));
		require(mesh.has_value(), "installed model topology decodes");
		projector.project(*mesh, {5, -3, 12}, Storage::dynamic_stream, projection);
		require(projection.indices.size() == index_count, "installed model projection size matches");
		for (std::size_t i = 0; i < index_count; ++i) {
			const auto word = expected[2 * i] | (expected[2 * i + 1] << 8);
			require(projection.indices[i] == word, "installed model projection index matches");
		}
		++parts;
		indices += index_count;
	}
	require(parts > 0 && indices > 0, "comparison contains actual projection output");
	std::cout << parts << " installed Parts and " << indices << " generated indices matched\n";
}

void check_admission() {
	const ShadowLight light{{0, 0, 1}, 10, 3, 2};
	SceneAdmission scene{{0, 0, 2}, 2, nullptr, false};
	Caster character{{0, 0, 4}, nullptr, true, true, true, true, false};
	require(admits_moving_caster(scene, light, character), "scene distance boundary is inclusive");
	character.adjusted_position[2] = 4.01f;
	require(!admits_moving_caster(scene, light, character), "distance rejects an out-of-range Gob");
	character.adjusted_position[2] = 4;
	scene.maximum_distance = 9;
	Caster prop{{3, 0, 3}, nullptr, true, true, true, false, false};
	scene.allow_non_characters = true;
	require(!admits_moving_caster(scene, light, prop), "authored shadow radius is strict and replaces light radius");
	require(admits_moving_caster(scene, {{0, 0, 1}, 10, 0, 2}, prop), "zero shadow radius uses the light radius");
	prop.adjusted_position[0] = 0;
	prop.adjusted_position[2] = 5;
	require(admits_moving_caster(scene, light, prop), "light radius is measured from the displaced Z");
	scene.allow_non_characters = false;
	require(!admits_moving_caster(scene, light, prop), "non-character model gate");
	scene.only_model = &character;
	Caster attachment;
	attachment.attachment_target = &character;
	prop.attached = true;
	prop.attachment_target = &attachment;
	require(admits_moving_caster(scene, light, prop), "player restriction follows interim attachments");
	attachment.attachment_target = nullptr;
	require(!admits_moving_caster(scene, light, prop), "independent owner is outside player restriction");
	character.has_geometry = false;
	require(!admits_moving_caster(scene, light, character), "no geometry excludes the selected owner");
	require(!admits_mesh_projection(false, false, nullptr, false, false, false, 1, 1, 0.6667f), "authored flags gate projection");
	require(admits_mesh_projection(false, true, nullptr, true, false, true, 0, 0, 0.6667f), "beaming and no owner pass admission");
	require(!admits_mesh_projection(true, false, &prop, true, false, true, 0.7f, 0.8f, 0.6667f), "authored owner alpha participates when enabled");
	require(admits_mesh_projection(true, false, &prop, true, false, false, 0.6667f, 0.8f, 0.6667f), "alpha cutoff is inclusive");
	require(admits_mesh_projection(true, false, &prop, true, true, true, 0, 0, 0.6667f), "attachment Part ownership bypasses alpha cutoff");
	std::cout << "stock shadow admission checks passed (14)\n";
}

} // namespace

int main(int argc, char **argv) {
	Projector projector;
	Projection projection;
	std::array<std::uint8_t, 2 * face_stride> bytes{};
	put_face(bytes.data(), {{1, 0, 0, 0}, {1, 0, boundary}, {4, 1, 3}});
	put_face(bytes.data() + face_stride, {{-1, 0, 0, 0}, {0, 1, 1}, {1, 4, 5}});
	const auto mesh = MeshTopology::decode(bytes.data(), bytes.size(), 6);
	require(mesh.has_value(), "authored face records decode");
	projector.project(*mesh, {1, 0, 0}, Storage::dynamic_stream, projection);
	require(projection.origin_pair == 12 && projection.static_vertices.empty(), "dynamic origin after full vertex table");
	require(projection.indices == std::vector<std::uint16_t>{12, 8, 2, 9, 3, 13, 13, 9, 7, 8, 6, 12},
			"shared edge, boundary edge and alternating strip order");
	projector.project(*mesh, {1, 0, 0}, Storage::static_projection, projection);
	require(projection.origin_pair == 6 && projection.static_vertices == std::vector<std::uint16_t>{4, 1, 3},
			"static first-use vertex remap");
	require(projection.indices == std::vector<std::uint16_t>{6, 0, 2, 1, 3, 7, 7, 1, 5, 0, 4, 6},
			"static indices use the compact table");
	const std::vector<ProjectionPosition> positions{{0, 0, 0}, {1, 0, 0}, {2, 0, 0}, {3, 0, 0}, {4, 0, 0}, {5, 0, 0}};
	std::vector<ProjectionVertex> vertices;
	require(build_vertex_pairs(positions, {0, 7, 0}, &projection.static_vertices, vertices), "static paired vertices");
	require(vertices.size() == 8 && vertices[0] == ProjectionVertex{4, 0, 0, 1} &&
			vertices[1] == ProjectionVertex{4, 0, 0, 0} && vertices[7] == ProjectionVertex{0, 7, 0, 0},
			"static remap, extrusion flag and transformed origin");
	require(build_vertex_pairs(positions, {0, 0, 0}, nullptr, vertices), "dynamic paired vertices");
	require(vertices.size() == 14 && vertices[8] == ProjectionVertex{4, 0, 0, 1} &&
			vertices[12] == ProjectionVertex{0, 0, 0, 1}, "dynamic vertex IDs use the source model order");
	projector.project(*mesh, {-1, 0, 0}, Storage::dynamic_stream, projection);
	require(projection.static_vertices.empty() && projection.indices == std::vector<std::uint16_t>{12, 2, 8, 3, 9, 13},
			"opposite light selects the other face and discards static remap");

	put_face(bytes.data(), {{-0.0f, -0.0f, -0.0f, -0.0f}, {boundary, boundary, boundary}, {0, 1, 2}});
	const auto negative_zero = MeshTopology::decode(bytes.data(), face_stride, 3);
	require(negative_zero.has_value(), "signed zeros decode");
	projector.project(*negative_zero, {1, 1, 1}, Storage::dynamic_stream, projection);
	require(projection.indices.empty() && projection.origin_pair == 0, "negative zero is on the rejected side");
	put_face(bytes.data(), {{0.0f, 0.0f, 0.0f, 0.0f}, {boundary, boundary, boundary}, {0, 1, 2}});
	const auto positive_zero = MeshTopology::decode(bytes.data(), face_stride, 3);
	require(positive_zero.has_value(), "positive zeros decode");
	projector.project(*positive_zero, {1, 1, 1}, Storage::dynamic_stream, projection);
	require(projection.indices.size() == 18, "positive zero emits the three boundary edges");

	std::vector<std::uint8_t> many((face_limit + 1) * face_stride);
	for (std::size_t i = 0; i < many.size(); i += face_stride) {
		std::copy_n(bytes.data(), face_stride, many.data() + i);
	}
	const auto capped = MeshTopology::decode(many.data(), many.size(), 3);
	require(capped.has_value() && capped->faces().size() == face_limit, "original face limit");
	projector.project(*capped, {1, 1, 1}, Storage::dynamic_stream, projection);
	require(projection.indices.size() == edge_limit * 6, "original edge limit");
	require(!MeshTopology::decode(bytes.data(), face_stride - 1, 3), "truncated record rejected");
	require(!MeshTopology::decode(bytes.data(), face_stride, 2), "out-of-range vertex rejected");
	put_u16(bytes.data() + 20, 1);
	require(!MeshTopology::decode(bytes.data(), face_stride, 3), "out-of-range neighbor rejected");
	std::cout << "stock shadow projection checks passed (19)\n";
	check_admission();
	if (argc == 2) {
		check_installed_faces(argv[1], projector, projection);
	}
}
