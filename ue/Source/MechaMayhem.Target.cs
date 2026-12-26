using UnrealBuildTool;

public class MechaMayhemTarget : TargetRules
{
    public MechaMayhemTarget(TargetInfo Target) : base(Target)
    {
        Type = TargetType.Game;
        DefaultBuildSettings = BuildSettingsVersion.Latest;
        IncludeOrderVersion = EngineIncludeOrderVersion.Latest;
        ExtraModuleNames.Add("MechaMayhem");
    }
}
