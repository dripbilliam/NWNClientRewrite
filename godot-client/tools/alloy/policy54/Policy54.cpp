#include "nwnx.hpp"
#include "API/CAppManager.hpp"
#include "API/CServerExoApp.hpp"
#include "API/CNWSMessage.hpp"
#include "API/CNWSPlayer.hpp"
#include <algorithm>
#include <array>
#include <string_view>

using namespace NWNXLib;
using namespace NWNXLib::API;

namespace
{
bool SendPolicy(ArgumentStack& args, bool hold)
{
    if (args.size() != 1 || !args.top().Holds<ObjectID>())
        return false;

    const auto pc = args.extract<ObjectID>();
    auto* app = Globals::AppManager();
    auto* server = app ? app->m_pServerExoApp : nullptr;
    if (!server || pc == Constants::OBJECT_INVALID)
        return false;

    // Resolve this call's controlled PC. Never send to a reserved group ID.
    auto* player = server->GetClientObjectByObjectId(pc);
    if (!player || player->m_oidNWSObject != pc || player->m_oidPCObject != pc ||
        player->m_nPlayerID >= Constants::PLAYERID_ALL_SERVERADMINS ||
        server->GetClientObjectByPlayerId(player->m_nPlayerID) != player ||
        !player->GetGameObject() || player->GetIsDM())
        return false;

    const auto& properties = player->m_device_properties;
    const auto lower = properties.find("cx_enabled");
    const auto upper = properties.find("CX_ENABLED");
    if ((lower == properties.end() && upper == properties.end()) ||
        (lower != properties.end() && lower->second != 1) ||
        (upper != properties.end() && upper->second != 1))
        return false;

    auto* message = server->GetNWSMessage();
    if (!message)
        return false;

    // CNWSMessage owns the three header bytes. CX reads the remaining bytes
    // directly as UTF-8, without an engine string length, bit stream or NUL.
    constexpr std::string_view Held = "free.enabled=0";
    constexpr std::string_view Released = "free.enabled=";
    constexpr uint8_t PolicyMinor = 0x47;
    const auto line = hold ? Held : Released;
    std::array<uint8_t, 3 + Held.size()> frame{};
    std::copy(line.begin(), line.end(), frame.begin() + 3);
    return message->SendServerToPlayerMessage(player->m_nPlayerID, Constants::MessageMajor::Device,
        PolicyMinor, frame.data(), static_cast<uint32_t>(3 + line.size())) != 0;
}

ArgumentStack Apply(ArgumentStack& args, bool hold)
{
    const bool sent = SendPolicy(args, hold);
    LOG_INFO("Policy54 %s", sent ? "success" : "failure");
    return static_cast<int32_t>(sent);
}
}

NWNX_EXPORT ArgumentStack Hold(ArgumentStack&& args)
{
    return Apply(args, true);
}

NWNX_EXPORT ArgumentStack Release(ArgumentStack&& args)
{
    return Apply(args, false);
}
