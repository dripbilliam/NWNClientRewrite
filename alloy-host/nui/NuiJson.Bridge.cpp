// The CX window scanner borrows a release MSVC nlohmann::json. Keep creation
// and destruction in the same CRT. Only the original wire document crosses in.
#include <cstddef>
#include <json.hpp>

using Json = nlohmann::json;
using Node = std::_Tree_node<Json::object_t::value_type, void*>;
static_assert(_ITERATOR_DEBUG_LEVEL == 0 && sizeof(void*) == 8);
static_assert(sizeof(Json) == 16 && sizeof(Json::string_t) == 32);
static_assert(sizeof(Json::array_t) == 24 && sizeof(Json::object_t) == 16);
static_assert(offsetof(Node, _Left) == 0 && offsetof(Node, _Parent) == 8 && offsetof(Node, _Right) == 16);
static_assert(offsetof(Node, _Isnil) == 25 && offsetof(Node, _Myval) == 32);
static_assert(offsetof(Json::object_t::value_type, second) == 32);
static_assert(int(Json::value_t::object) == 1 && int(Json::value_t::array) == 2 &&
              int(Json::value_t::string) == 3 && int(Json::value_t::boolean) == 4);

extern "C" __declspec(dllexport) const Json* nwn_nui_json_parse(const unsigned char* data, size_t length) noexcept
{
    if (!data || !length) return nullptr;
    try {
        auto value = Json::parse(data, data + length);
        return value.is_object() ? new Json(std::move(value)) : nullptr;
    } catch (...) {
        return nullptr;
    }
}

extern "C" __declspec(dllexport) void nwn_nui_json_release(const Json* document) noexcept
{
    delete document;
}
