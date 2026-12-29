def can_build(env, platform):
    if env["disable_physics_3d"]:
        return False
    env.module_add_dependencies("office_jolt", ["jolt_physics"])
    return True


def configure(env):
    pass
