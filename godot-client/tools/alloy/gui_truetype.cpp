// Link the actual font library into the client executable where CX looks
// up its dependency. CX owns the pack requests, text layout and GPU atlas.
#include <cstddef>
// Core E already links this header’s implementation in geometry_2d.cpp.
#include "thirdparty/misc/stb_rect_pack.h"
#define STB_TRUETYPE_IMPLEMENTATION
#include "imstb_truetype.h"

// The two exposed records must agree with CX.Framework.Engine.StbPack.
// The context and font info are opaque buffers provided by TextFontBake.
static_assert(sizeof(stbtt_packedchar) == 28 && offsetof(stbtt_packedchar, xadvance) == 16);
static_assert(sizeof(stbtt_pack_range) == 40 && offsetof(stbtt_pack_range, chardata_for_range) == 24);
static_assert(sizeof(stbtt_pack_context) <= 128 && sizeof(stbtt_fontinfo) <= 256);
