string Slot(string sPrefix, int nIndex)
{
    return sPrefix + IntToString(nIndex);
}

int PickVisual()
{
    switch (Random(9))
    {
        case 0: return VFX_DUR_PROTECTION_ELEMENTS;
        case 1: return VFX_DUR_BARD_SONG;
        case 2: return VFX_DUR_SANCTUARY;
        case 3: return VFX_DUR_ELEMENTAL_SHIELD;
        case 4: return VFX_DUR_AURA_COLD;
        case 5: return VFX_DUR_AURA_FIRE;
        case 6: return VFX_DUR_IOUNSTONE_RED;
        case 7: return VFX_DUR_IOUNSTONE_YELLOW;
    }
    return VFX_DUR_IOUNSTONE_GREEN;
}

object EffectStand(object oArea)
{
    object oStand = GetObjectByTag("dpl_effect_stand");
    if (GetIsObjectValid(oStand) && GetArea(oStand) == oArea)
        return oStand;
    return OBJECT_INVALID;
}

void ApplyLabEffect(object oArea, int nIndex, int nVisual, object oTarget)
{
    effect eVisual = TagEffect(EffectVisualEffect(nVisual), Slot("dpl_fx_", nIndex));
    ApplyEffectToObject(DURATION_TYPE_PERMANENT, eVisual, oTarget);
    SetLocalInt(oArea, Slot("DPL_EFFECT_ID_", nIndex), nVisual);
    SetLocalObject(oArea, Slot("DPL_EFFECT_TARGET_", nIndex), oTarget);
}

void RemoveLabEffect(object oTarget, int nIndex)
{
    string sTag = Slot("dpl_fx_", nIndex);
    effect eVisual = GetFirstEffect(oTarget);
    while (GetIsEffectValid(eVisual))
    {
        if (GetEffectTag(eVisual) == sTag)
        {
            RemoveEffect(oTarget, eVisual);
            return;
        }
        eVisual = GetNextEffect(oTarget);
    }
}

void MoveLabEffects(object oArea, object oFrom, object oTo)
{
    int nEffect;
    int nCount = GetLocalInt(oArea, "DPL_EFFECT_COUNT");
    for (nEffect = 1; nEffect <= nCount; nEffect++)
    {
        if (GetLocalObject(oArea, Slot("DPL_EFFECT_TARGET_", nEffect)) != oFrom)
            continue;

        int nVisual = GetLocalInt(oArea, Slot("DPL_EFFECT_ID_", nEffect));
        RemoveLabEffect(oFrom, nEffect);
        ApplyLabEffect(oArea, nEffect, nVisual, oTo);
    }
}

string ChangeLab(object oArea, string sControl)
{
    int nActors = GetLocalInt(oArea, "DPL_NPC_COUNT");
    int nEffects = GetLocalInt(oArea, "DPL_EFFECT_COUNT");
    object oStand = EffectStand(oArea);
    if (!GetIsObjectValid(oStand))
        return "Effect stand unavailable.";

    if (sControl == "dpl_npc_plus")
    {
        int nLane = nActors % 12;
        vector vSpawn = Vector(12.0 + IntToFloat(nLane % 4) * 1.6,
                               17.0 + IntToFloat(nLane / 4) * 2.0, 0.0);
        object oRunner = CreateObject(OBJECT_TYPE_CREATURE, "dpl_runner", Location(oArea, vSpawn, 0.0));
        if (!GetIsObjectValid(oRunner))
            return "Could not spawn a runner.";
        nActors++;
        SetLocalObject(oArea, Slot("DPL_NPC_", nActors), oRunner);
        SetLocalInt(oArea, "DPL_NPC_COUNT", nActors);
        SetLocalInt(oRunner, "DPL_LANE", nLane);
        if (nActors == 1)
            MoveLabEffects(oArea, oStand, oRunner);
        ExecuteScript("dpl_patrol", oRunner);
        return "Spawned one walking NPC.";
    }

    if (sControl == "dpl_npc_minus")
    {
        if (nActors == 0)
            return "No walking NPCs to remove.";
        object oRunner = GetLocalObject(oArea, Slot("DPL_NPC_", nActors));
        object oTarget = oStand;
        if (nActors > 1)
            oTarget = GetLocalObject(oArea, Slot("DPL_NPC_", 1));
        MoveLabEffects(oArea, oRunner, oTarget);
        DeleteLocalObject(oArea, Slot("DPL_NPC_", nActors));
        SetLocalInt(oArea, "DPL_NPC_COUNT", nActors - 1);
        DestroyObject(oRunner);
        return "Removed one walking NPC.";
    }

    if (sControl == "dpl_fx_plus")
    {
        object oTarget = oStand;
        if (nActors > 0)
            oTarget = GetLocalObject(oArea, Slot("DPL_NPC_", (nEffects % nActors) + 1));
        int nVisual = PickVisual();
        ApplyLabEffect(oArea, nEffects + 1, nVisual, oTarget);
        SetLocalInt(oArea, "DPL_EFFECT_COUNT", nEffects + 1);
        return "Added permanent visual effect " + IntToString(nVisual) + ".";
    }

    if (sControl == "dpl_fx_minus")
    {
        if (nEffects == 0)
            return "No test effects to remove.";
        object oTarget = GetLocalObject(oArea, Slot("DPL_EFFECT_TARGET_", nEffects));
        RemoveLabEffect(oTarget, nEffects);
        DeleteLocalObject(oArea, Slot("DPL_EFFECT_TARGET_", nEffects));
        DeleteLocalInt(oArea, Slot("DPL_EFFECT_ID_", nEffects));
        SetLocalInt(oArea, "DPL_EFFECT_COUNT", nEffects - 1);
        return "Removed one test effect.";
    }
    return "Unknown lab control.";
}

void main()
{
    object oPlayer = GetLastUsedBy();
    if (!GetIsPC(oPlayer))
        return;
    object oArea = GetArea(OBJECT_SELF);
    string sResult = ChangeLab(oArea, GetTag(OBJECT_SELF));
    SendMessageToPC(oPlayer, sResult + " Walking NPCs: "
        + IntToString(GetLocalInt(oArea, "DPL_NPC_COUNT")) + ". Persistent effects: "
        + IntToString(GetLocalInt(oArea, "DPL_EFFECT_COUNT")) + ".");
}
