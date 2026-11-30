void main()
{
    int nLeg = GetLocalInt(OBJECT_SELF, "DPL_LEG");
    if (GetLocalInt(OBJECT_SELF, "DPL_STRESS_WALKER"))
    {
        float fStressY = 44.0;
        if (nLeg != 0)
            fStressY = 18.0;
        SetLocalInt(OBJECT_SELF, "DPL_LEG", 1 - nLeg);
        ActionMoveToLocation(Location(GetArea(OBJECT_SELF), Vector(24.0, fStressY, 0.0), 0.0), FALSE);
        ActionDoCommand(ExecuteScript("dpl_patrol", OBJECT_SELF));
        return;
    }
    int nLane = GetLocalInt(OBJECT_SELF, "DPL_LANE");
    float fOffsetX = IntToFloat(nLane % 4) * 1.6;
    float fOffsetY = IntToFloat(nLane / 4) * 2.0;
    float fX = 11.0;
    float fY = 18.0;
    if (nLeg == 0 || nLeg == 1)
        fX = 36.0;
    if (nLeg == 1 || nLeg == 2)
        fY = 33.0;

    vector vGoal = Vector(fX + fOffsetX, fY + fOffsetY, 0.0);
    SetLocalInt(OBJECT_SELF, "DPL_LEG", (nLeg + 1) % 4);
    ActionMoveToLocation(Location(GetArea(OBJECT_SELF), vGoal, 0.0), FALSE);
    ActionDoCommand(ExecuteScript("dpl_patrol", OBJECT_SELF));
}
