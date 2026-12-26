using UnrealBuildTool;

public class MechaMayhemEditorTarget : TargetRules
{
    public MechaMayhemEditorTarget(TargetInfo Target) : base(Target)
    {
        Type = TargetType.Editor;
        DefaultBuildSettings = BuildSettingsVersion.Latest;
        IncludeOrderVersion = EngineIncludeOrderVersion.Latest;
        ExtraModuleNames.Add("MechaMayhem");
    }
}
