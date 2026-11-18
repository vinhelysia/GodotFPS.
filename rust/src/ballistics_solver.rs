use godot::prelude::*;

pub const MAX_STEP_SECONDS: f32 = 1.0 / 240.0;

/// Sub-stepped ballistic trajectory integrator with split-gravity quadratic drag
/// (`v_half = v + 0.5*g*dt`, `v_next = v_half / (1 + k*|v_half|*dt) + 0.5*g*dt`),
/// exposed to Godot 4.7 via `eft_firearms` GDExtension.
#[derive(GodotClass)]
#[class(base=RefCounted)]
pub struct RustBallisticStepper {
    base: Base<RefCounted>,
}

#[godot_api]
impl IRefCounted for RustBallisticStepper {
    fn init(base: Base<RefCounted>) -> Self {
        Self { base }
    }
}

impl RustBallisticStepper {
    /// Computes a single ballistic substep (`step <= 1/240s`), returning
    /// `(next_velocity, displacement, step_distance)` with range clamping.
    pub fn compute_substep_pure(
        previous_velocity: Vector3,
        gravity_acceleration: f32,
        drag_per_meter: f32,
        step: f32,
        remaining_range: f32,
    ) -> (Vector3, Vector3, f32) {
        let gravity = Vector3::new(0.0, -gravity_acceleration, 0.0);
        let half_velocity = previous_velocity + gravity * (step * 0.5);
        let speed = half_velocity.length();
        let denom = 1.0 + drag_per_meter * speed * step;
        let next_velocity = (half_velocity / denom) + gravity * (step * 0.5);
        let mut displacement = (previous_velocity + next_velocity) * (step * 0.5);
        let mut distance = displacement.length();
        if distance > remaining_range && distance > 0.0 {
            let ratio = (remaining_range / distance).max(0.0);
            displacement *= ratio;
            distance = remaining_range.max(0.0);
        }
        (next_velocity, displacement, distance)
    }
}

#[godot_api]
impl RustBallisticStepper {
    #[func]
    pub fn compute_substep(
        &self,
        previous_velocity: Vector3,
        gravity_acceleration: f32,
        drag_per_meter: f32,
        step: f32,
        remaining_range: f32,
    ) -> VarDictionary {
        let (next_velocity, displacement, distance) = Self::compute_substep_pure(
            previous_velocity,
            gravity_acceleration,
            drag_per_meter,
            step,
            remaining_range,
        );
        vdict! {
            "velocity" => next_velocity,
            "displacement" => displacement,
            "distance" => distance,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_ballistic_substep_no_drag_and_quadratic_drag() {
        let mut pos = Vector3::new(0.0, 1000.0, 0.0);
        let mut vel = Vector3::new(100.0, 0.0, 0.0);
        let mut remaining = 1.0_f32;
        while remaining > 0.0 {
            let step = remaining.min(MAX_STEP_SECONDS);
            let (next_v, disp, _dist) =
                RustBallisticStepper::compute_substep_pure(vel, 9.81, 0.0, step, 1000.0);
            vel = next_v;
            pos += disp;
            remaining -= step;
        }
        assert!((pos.x - 100.0).abs() < 0.002);
        assert!((pos.y - 995.095).abs() < 0.002);
        assert!((vel.y + 9.81).abs() < 0.002);

        // Quadratic drag: v(1.0) = v0 / (1 + k * v0 * t) = 100 / 1.1
        let mut vel_drag = Vector3::new(100.0, 0.0, 0.0);
        let mut rem_drag = 1.0_f32;
        while rem_drag > 0.0 {
            let step = rem_drag.min(MAX_STEP_SECONDS);
            let (next_v, _disp, _dist) =
                RustBallisticStepper::compute_substep_pure(vel_drag, 0.0, 0.001, step, 1000.0);
            vel_drag = next_v;
            rem_drag -= step;
        }
        assert!((vel_drag.x - (100.0 / 1.1)).abs() < 0.002);
    }
}
