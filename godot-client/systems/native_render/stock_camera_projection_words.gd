extends "res://systems/native_render/visibility/camera_tangent_words.gd"

# The live settings slider writes integer vertical FOVs from 20 through 120.
# Every word matches the executed stock SSE oracle and the FMA arm evaluated
# from the pinned VMULSD/VFMADD/VFNMADD, reciprocal and f32 conversion operands.
# Origin: nwmain 3b7cb125…, DegToRad 0x14022c210, tanf 0x140c7d790/0x140c7db00.
const AGREEMENT_SHA256 := "8a4c7c81f133e91511ca4018ef2e3f04dce32ab37edc82c741424fa81c152175"
const FIRST := 20
const WORDS := [
	0x3e348f0f, 0x3e3dc985, 0x3e470ba2, 0x3e5055cc, 0x3e59a86e, 0x3e6303ed, 0x3e6c68b6, 0x3e75d734,
	0x3e7f4fd7, 0x3e846986, 0x3e8930a3, 0x3e8dfd7b, 0x3e92d04a, 0x3e97a94c, 0x3e9c88bb, 0x3ea16ed8,
	0x3ea65be0, 0x3eab5013, 0x3eb04bb5, 0x3eb54f08, 0x3eba5a4e, 0x3ebf6dd0, 0x3ec489d4, 0x3ec9aea2,
	0x3ecedc87, 0x3ed413cd, 0x3ed954c3, 0x3ede9fba, 0x3ee3f504, 0x3ee954f3, 0x3eeebfe1, 0x3ef43622,
	0x3ef9b816, 0x3eff4617, 0x3f027042, 0x3f0543e2, 0x3f081e1c, 0x3f0aff25, 0x3f0de733, 0x3f10d67c,
	0x3f13cd3a, 0x3f16cba8, 0x3f19d200, 0x3f1ce083, 0x3f1ff770, 0x3f23170a, 0x3f263f94, 0x3f297154,
	0x3f2cac97, 0x3f2ff1a5, 0x3f3340cd, 0x3f369a60, 0x3f39feb1, 0x3f3d6e16, 0x3f40e8ea, 0x3f446f8a,
	0x3f480256, 0x3f4ba1b0, 0x3f4f4e02, 0x3f5307b5, 0x3f56cf3b, 0x3f5aa508, 0x3f5e8993, 0x3f627d5b,
	0x3f6680e2, 0x3f6a94ad, 0x3f6eb94e, 0x3f72ef57, 0x3f773761, 0x3f7b920d, 0x3f800000, 0x3f8240f5,
	0x3f848c42, 0x3f86e244, 0x3f894361, 0x3f8bafff, 0x3f8e288d, 0x3f90ad7c, 0x3f933f45, 0x3f95de66,
	0x3f988b62, 0x3f9b46c4, 0x3f9e111b, 0x3fa0eb05, 0x3fa3d520, 0x3fa6d017, 0x3fa9dc9b, 0x3facfb69,
	0x3fb02d48, 0x3fb3730a, 0x3fb6cd8d, 0x3fba3dbc, 0x3fbdc48f, 0x3fc1630d, 0x3fc51a4b, 0x3fc8eb76,
	0x3fccd7c3, 0x3fd0e082, 0x3fd5071c, 0x3fd94d05, 0x3fddb3d8,
]

func lookup(angle: float) -> Dictionary:
	if not is_finite(angle) or angle < FIRST or angle >= FIRST + WORDS.size() or floorf(angle) != angle:
		return {"available": false, "reason": "unverified-native-camera-vertical-angle"}
	return {"available": true, "half_tangent_angle_word": Math.word(angle),
		"half_tangent_word": WORDS[int(angle) - FIRST], "branch": "original-sse-fma-agreement",
		"corpus_sha256": AGREEMENT_SHA256}
