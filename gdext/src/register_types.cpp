#include <gdextension_interface.h>

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/defs.hpp>
#include <godot_cpp/godot.hpp>

#include "fpv_drone_lab.hpp"
#include "fpv_sim_node.hpp"

using namespace godot;

namespace {

void initializeModule(ModuleInitializationLevel level) {
    if (level != MODULE_INITIALIZATION_LEVEL_SCENE) {
        return;
    }
    GDREGISTER_CLASS(fpv::gd::FpvSim);
    GDREGISTER_CLASS(fpv::gd::FpvDroneLab);
}

void uninitializeModule(ModuleInitializationLevel /*level*/) {}

}  // namespace

extern "C" {

GDExtensionBool GDE_EXPORT fpvsim_library_init(GDExtensionInterfaceGetProcAddress get_proc_address,
                                               GDExtensionClassLibraryPtr library,
                                               GDExtensionInitialization* initialization) {
    GDExtensionBinding::InitObject init(get_proc_address, library, initialization);
    init.register_initializer(initializeModule);
    init.register_terminator(uninitializeModule);
    init.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
    return init.init();
}

}
