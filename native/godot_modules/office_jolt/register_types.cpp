#include "register_types.h"
#include "office_jolt.h"

#include "core/config/engine.h"
#include "core/object/class_db.h"

static OfficeJolt *office_jolt = nullptr;

void initialize_office_jolt_module(ModuleInitializationLevel p_level) {
    if (p_level != MODULE_INITIALIZATION_LEVEL_SCENE) return;
    GDREGISTER_ABSTRACT_CLASS(OfficeJolt);
    office_jolt = memnew(OfficeJolt);
    Engine::get_singleton()->add_singleton(Engine::Singleton("OfficeJolt", office_jolt));
}

void uninitialize_office_jolt_module(ModuleInitializationLevel p_level) {
    if (p_level != MODULE_INITIALIZATION_LEVEL_SCENE || !office_jolt) return;
    Engine::get_singleton()->remove_singleton("OfficeJolt");
    memdelete(office_jolt);
    office_jolt = nullptr;
}
