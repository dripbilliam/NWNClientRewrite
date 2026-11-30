string StressSlot(string sPrefix, int nIndex)
{
    return sPrefix + IntToString(nIndex);
}

// Warm the south cohort near the entrance before the player walks north.
// Both sectors leave the central walking strip and control row open.
vector StressPosition(int nIndex, int bSouth)
{
    int nSlot = (nIndex * 619) % 1049;
    float fY = 18.0 + IntToFloat(nSlot / 40) * 1.10;
    if (bSouth)
    {
        nSlot = (nIndex * 67) % 279;
        fY = 2.0 + IntToFloat(nSlot / 40) * 0.95;
    }
    int nColumn = nSlot % 40;
    float fX = 3.0 + IntToFloat(nColumn) * 0.95;
    if (nColumn >= 20)
        fX += 6.0;
    return Vector(fX, fY, 0.0);
}

void RememberStressObject(object oSwitch, object oObject)
{
    if (!GetIsObjectValid(oObject))
    {
        SetLocalInt(oSwitch, "DPL_STRESS_FAILED", GetLocalInt(oSwitch, "DPL_STRESS_FAILED") + 1);
        return;
    }
    int nCount = GetLocalInt(oSwitch, "DPL_STRESS_SPAWNED");
    SetLocalObject(oSwitch, StressSlot("DPL_STRESS_OBJ_", nCount), oObject);
    SetLocalInt(oSwitch, "DPL_STRESS_SPAWNED", nCount + 1);
}

void SpawnStressActors(object oSwitch)
{
    object oArea = GetArea(oSwitch);
    int nIndex;
    for (nIndex = 0; nIndex < 3; nIndex++)
    {
        vector vPosition = Vector(24.0 + IntToFloat(nIndex) * 1.5, 18.0, 0.0);
        object oActor = CreateObject(OBJECT_TYPE_CREATURE, "dpl_runner", Location(oArea, vPosition, 0.0));
        RememberStressObject(oSwitch, oActor);
        if (!GetIsObjectValid(oActor))
            continue;

        int nVisual = VFX_DUR_BARD_SONG;
        if (nIndex == 1)
            nVisual = VFX_DUR_PROTECTION_ELEMENTS;
        if (nIndex == 2)
            nVisual = VFX_DUR_AURA_COLD;
        ApplyEffectToObject(DURATION_TYPE_PERMANENT, EffectVisualEffect(nVisual), oActor);
        if (nIndex == 0)
        {
            SetLocalInt(oActor, "DPL_STRESS_WALKER", TRUE);
            ExecuteScript("dpl_patrol", oActor);
        }
    }
}

void SpawnStressBatch(object oSwitch, object oPlayer, int nKind, int nInKind, int nSouth, int nNorth)
{
    object oArea = GetArea(oSwitch);
    int nKinds = GetLocalInt(oSwitch, "DPL_STRESS_KIND_COUNT");
    int nBatch;
    for (nBatch = 0; nBatch < 16 && nKind < nKinds; nBatch++)
    {
        string sTemplate = StressSlot("dpl_stress_", nKind);
        int nBearing = ((nSouth + nNorth) * 19) % 360;
        vector vPosition;
        if (nInKind < GetLocalInt(oSwitch, StressSlot("DPL_STRESS_SOUTH_", nKind)))
        {
            vPosition = StressPosition(nSouth, TRUE);
            nSouth++;
        }
        else
        {
            vPosition = StressPosition(nNorth, FALSE);
            nNorth++;
        }
        object oProp = CreateObject(OBJECT_TYPE_PLACEABLE, sTemplate,
            Location(oArea, vPosition, IntToFloat(nBearing)));
        RememberStressObject(oSwitch, oProp);
        nInKind++;
        if (nInKind == GetLocalInt(oSwitch, StressSlot("DPL_STRESS_KIND_", nKind)))
        {
            nKind++;
            nInKind = 0;
        }
    }
    if (nKind < nKinds)
    {
        DelayCommand(0.08, SpawnStressBatch(oSwitch, oPlayer, nKind, nInKind, nSouth, nNorth));
        return;
    }

    SpawnStressActors(oSwitch);
    SetLocalInt(oSwitch, "DPL_STRESS_PHASE", 2);
    if (GetIsPC(oPlayer))
        SendMessageToPC(oPlayer, "Particle stress preset on. Spawned "
            + IntToString(GetLocalInt(oSwitch, "DPL_STRESS_SPAWNED")) + " objects. Spawn failures: "
            + IntToString(GetLocalInt(oSwitch, "DPL_STRESS_FAILED")) + ".");
}

void RemoveStressBatch(object oSwitch, object oPlayer)
{
    int nCount = GetLocalInt(oSwitch, "DPL_STRESS_SPAWNED");
    int nBatch;
    for (nBatch = 0; nBatch < 16 && nCount > 0; nBatch++)
    {
        nCount--;
        string sSlot = StressSlot("DPL_STRESS_OBJ_", nCount);
        DestroyObject(GetLocalObject(oSwitch, sSlot));
        DeleteLocalObject(oSwitch, sSlot);
    }
    SetLocalInt(oSwitch, "DPL_STRESS_SPAWNED", nCount);
    if (nCount > 0)
    {
        DelayCommand(0.08, RemoveStressBatch(oSwitch, oPlayer));
        return;
    }

    DeleteLocalInt(oSwitch, "DPL_STRESS_PHASE");
    DeleteLocalInt(oSwitch, "DPL_STRESS_FAILED");
    if (GetIsPC(oPlayer))
        SendMessageToPC(oPlayer, "Particle stress preset off.");
}

void main()
{
    object oPlayer = GetLastUsedBy();
    if (!GetIsPC(oPlayer))
        return;

    int nPhase = GetLocalInt(OBJECT_SELF, "DPL_STRESS_PHASE");
    if (nPhase == 0)
    {
        SetLocalInt(OBJECT_SELF, "DPL_STRESS_PHASE", 1);
        SendMessageToPC(oPlayer, "Spawning the particle stress preset in batches.");
        SpawnStressBatch(OBJECT_SELF, oPlayer, 0, 0, 0, 0);
    }
    else if (nPhase == 2)
    {
        SetLocalInt(OBJECT_SELF, "DPL_STRESS_PHASE", 3);
        SendMessageToPC(oPlayer, "Removing the particle stress preset in batches.");
        RemoveStressBatch(OBJECT_SELF, oPlayer);
    }
    else
        SendMessageToPC(oPlayer, "The particle stress preset is still changing.");
}
