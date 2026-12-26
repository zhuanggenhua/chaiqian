using UnrealBuildTool;

public class MechaMayhem : ModuleRules
{
    public MechaMayhem(ReadOnlyTargetRules Target) : base(Target)
    {
        PCHUsage = PCHUsageMode.UseExplicitOrSharedPCHs;
        PrivateDependencyModuleNames.AddRange(new[] { "Chaos", "GeometryCollectionEngine", "PhysicsCore", "RenderCore", "RHI" });
        if (Target.bBuildEditor)
        {
            PrivateDependencyModuleNames.AddRange(new[] { "FractureEngine", "DataflowCore", "AssetRegistry" });
        }
        PrivateDependencyModuleNames.Add("SlateCore");
        PrivateDependencyModuleNames.Add("Niagara");
        PublicDependencyModuleNames.AddRange(new[] { "Core", "CoreUObject", "Engine", "InputCore", "EnhancedInput", "AIModule", "ProceduralMeshComponent" });
    }
}
