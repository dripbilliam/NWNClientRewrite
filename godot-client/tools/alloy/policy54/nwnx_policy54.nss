// Private server trial only. TRUE means the server accepted the send.
const string NWNX_Policy54 = "NWNX_Policy54";

int NWNX_Policy54_Hold(object oPC)
{
    NWNXPushObject(oPC);
    NWNXCall(NWNX_Policy54, "Hold");
    return NWNXPopInt();
}

int NWNX_Policy54_Release(object oPC)
{
    NWNXPushObject(oPC);
    NWNXCall(NWNX_Policy54, "Release");
    return NWNXPopInt();
}
