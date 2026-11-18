use godot::prelude::*;

pub mod ballistics_solver;
pub mod cartridge_stack;
pub mod firearm_mechanics;
pub mod recoil_solver;

struct EftFirearmsExtension;

#[gdextension]
unsafe impl ExtensionLibrary for EftFirearmsExtension {
    fn on_stage_init(stage: InitStage) {
        if stage == InitStage::Scene {
            godot_print!("[eft_firearms] Rust GDExtension initialized (RustCartridgeStack, RustFirearmMechanics, RustEftRecoilSolver, RustBallisticStepper ready).");
        }
    }
}
