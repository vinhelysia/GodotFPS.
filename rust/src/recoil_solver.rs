use godot::prelude::*;

/// Native EFT `Spring` (`0x180f26f30`, `0x180f279c0`), `RecoilProcessBase` (`0x180f0acc0`, `0x180f0ae50`),
/// `NewRotationRecoilProcess` (`0x180f089f0`), `NewRecoilShotEffect` (`0x180f27f10`),
/// weapon stat-reducers (`get_RecoilDelta` `0x181104f10`, `get_RecoilTotal` `0x1811055f0`,
/// `get_VelocityDelta` `0x181106a80`, `get_TotalVelocity` `0x181106cb0`), and
/// `BotHearingSensor.IsSImpleSoundHeard` (`0x181b90930`) exposed to Godot 4.7 via `eft_firearms`.
#[derive(GodotClass)]
#[class(base=RefCounted)]
pub struct RustEftRecoilSolver {
    base: Base<RefCounted>,
}

#[godot_api]
impl IRefCounted for RustEftRecoilSolver {
    fn init(base: Base<RefCounted>) -> Self {
        Self { base }
    }
}

impl RustEftRecoilSolver {
    /// Pure-Rust evaluation of `EFT.Animations.Spring.FixedUpdate` (`0x180f26f30`,
    /// `ev_ed99b1fd90b55a05a37e83a516da85096a007928a3b25dd3c64570261e9350a0`):
    /// Clamps `force_bounded` (`+0x90..0x98`) per axis to `[-force_limit, +force_limit]` (`+0x40 = 100.0`),
    /// adds `force_limitless` (`+0x9c..0xa4`), scales by `input_intensity` (`+0x1c`),
    /// and integrates `velocity = (velocity - (current - zero_offset) * return_speed) * damping`.
    pub fn step_spring_pure(
        mut current: Vector3,
        mut velocity: Vector3,
        force_bounded: Vector3,
        force_limitless: Vector3,
        zero_offset: Vector3,
        force_limit: f32,
        input_intensity: f32,
        return_speed: f32,
        damping: f32,
        needs_update: bool,
    ) -> (Vector3, Vector3) {
        if needs_update {
            let lim = force_limit.abs();
            let clamped = Vector3::new(
                force_bounded.x.clamp(-lim, lim),
                force_bounded.y.clamp(-lim, lim),
                force_bounded.z.clamp(-lim, lim),
            );
            velocity += (clamped + force_limitless) * input_intensity;
        }
        velocity = (velocity - (current - zero_offset) * return_speed) * damping;
        current += velocity;
        (current, velocity)
    }

    /// Pure-Rust evaluation of `RecoilProcessBase.CalculateRecoil` (`0x180f0acc0`,
    /// `ev_d0d5e90c4d13445cac788c4ea96b2550885a9d443e6c7a185db76f5bd56b18f5`).
    pub fn step_base_pure(
        mut current: Vector3,
        mut velocity: Vector3,
        force: Vector3,
        offset: Vector3,
        return_speed: f32,
        damping: f32,
        intensity: f32,
        use_offset: bool,
        needs_update: bool,
    ) -> (Vector3, Vector3) {
        if needs_update {
            velocity += force * intensity;
        }
        let target = if use_offset { offset } else { Vector3::ZERO };
        velocity = (velocity - (current - target) * return_speed) * damping;
        current += velocity;
        (current, velocity)
    }

    /// Pure-Rust evaluation of `NewRotationRecoilProcess.CalculateRecoil` (`0x180f089f0`,
    /// `ev_afea58600a3e72a7506047df78cc718933a6022df22a28ebd05cd07546e0f947`) return trajectory
    /// offset lerp factor when `abs(current_x) > 0.001` (`_DAT_18666a8e4`).
    pub fn compute_return_trajectory_offset_lerp_pure(current_x: f32, return_start_x: f32) -> f32 {
        if current_x.abs() <= 0.001 || return_start_x.abs() <= 1e-6 {
            return 0.01;
        }
        let min_x = return_start_x.min(-0.01);
        let max_x = return_start_x.max(-0.01);
        let clamped_x = current_x.clamp(min_x, max_x);
        let ratio = (1.0 - (clamped_x / return_start_x).abs()).clamp(0.01, 1.0);
        ratio * 0.01
    }

    /// Pure-Rust evaluation of `NewRecoilShotEffect.AddRecoilForce` (`0x180f27f10`,
    /// `ev_e4abe3336a0d10f8920f7ba36ae88242c6e4ed7f279ac8816bfb87d05a932ca7`) shot progress power:
    /// `ShotMultiplier = clamp(ShotIndex, 1, RecoilStableShotIndex) / RecoilStableShotIndex` (`+0xbc`).
    pub fn compute_shot_progress_multiplier_pure(
        shot_index: i32,
        stable_shot_index: i32,
        progress_power_on: bool,
        progress_power_shot: i32,
    ) -> f32 {
        let stable = stable_shot_index.max(1);
        if progress_power_on && shot_index >= progress_power_shot {
            let clamped = shot_index.clamp(1, stable) as f32;
            clamped / (stable as f32)
        } else {
            1.0
        }
    }

    /// Pure-Rust evaluation of `Weapon.get_RecoilTotal` (`0x1811055f0`) /
    /// `Weapon.get_RecoilDelta` (`0x181104f10`) for unfolded weapons:
    /// sums attachment recoil deltas (`multiplier - 1.0`) and returns `1.0 + sum_deltas`.
    pub fn aggregate_recoil_multiplier_pure(multipliers: &[f32]) -> f32 {
        let mut delta_sum: f32 = 0.0;
        for &m in multipliers {
            if m.is_finite() {
                delta_sum += m - 1.0;
            }
        }
        1.0 + delta_sum
    }

    /// Pure-Rust evaluation of `Weapon.get_TotalVelocity` (`0x181106cb0`) /
    /// `Weapon.get_VelocityDelta` (`0x181106a80`):
    /// `ammo_speed * (1.0 + (weapon_velocity_percent + sum(mod_velocity_percent)) / 100.0)`.
    pub fn compute_total_velocity_pure(
        ammo_speed: f32,
        weapon_velocity_percent: f32,
        mod_velocity_percents: &[f32],
    ) -> f32 {
        let mod_sum: f32 = mod_velocity_percents
            .iter()
            .copied()
            .filter(|v| v.is_finite())
            .sum();
        let w_pct = if weapon_velocity_percent.is_finite() {
            weapon_velocity_percent
        } else {
            0.0
        };
        let velocity_delta = (w_pct + mod_sum) / 100.0;
        (ammo_speed * (1.0 + velocity_delta)).max(0.01)
    }

    /// Pure-Rust evaluation of `BotHearingSensor.IsSImpleSoundHeard` (`0x181b90930`,
    /// `ev_2d5c630e3887b52a3489f5c3318e9f444a45c67d818f9ed7862a474c9f1642ce`):
    /// returns the detection probability `[0.0, 1.0]` for distance `dist` given
    /// `near = base_near * mult` (`+0x24 * +0x2c`) and `far = base_far * mult` (`+0x28 * +0x2c`).
    pub fn compute_hearing_probability_pure(
        dist: f32,
        base_near: f32,
        base_far: f32,
        mult: f32,
    ) -> f32 {
        let near = base_near * mult;
        if dist < near {
            return 1.0;
        }
        let far = base_far * mult;
        if dist > far || (far - near).abs() <= 1e-6 {
            return 0.0;
        }
        (1.0 - (dist - near) / (far - near)).clamp(0.0, 1.0)
    }
}

#[godot_api]
impl RustEftRecoilSolver {
    #[func]
    pub fn step_spring(
        &self,
        current: Vector3,
        velocity: Vector3,
        force_bounded: Vector3,
        force_limitless: Vector3,
        zero_offset: Vector3,
        force_limit: f32,
        input_intensity: f32,
        return_speed: f32,
        damping: f32,
        needs_update: bool,
    ) -> VarDictionary {
        let (next_current, next_velocity) = Self::step_spring_pure(
            current,
            velocity,
            force_bounded,
            force_limitless,
            zero_offset,
            force_limit,
            input_intensity,
            return_speed,
            damping,
            needs_update,
        );
        vdict! {
            "current" => next_current,
            "velocity" => next_velocity,
        }
    }

    #[func]
    pub fn step_base(
        &self,
        current: Vector3,
        velocity: Vector3,
        force: Vector3,
        offset: Vector3,
        return_speed: f32,
        damping: f32,
        intensity: f32,
        use_offset: bool,
        needs_update: bool,
    ) -> VarDictionary {
        let (next_current, next_velocity) = Self::step_base_pure(
            current,
            velocity,
            force,
            offset,
            return_speed,
            damping,
            intensity,
            use_offset,
            needs_update,
        );
        vdict! {
            "current" => next_current,
            "velocity" => next_velocity,
        }
    }

    #[func]
    pub fn compute_shot_progress_multiplier(
        &self,
        shot_index: i32,
        stable_shot_index: i32,
        progress_power_on: bool,
        progress_power_shot: i32,
    ) -> f32 {
        Self::compute_shot_progress_multiplier_pure(
            shot_index,
            stable_shot_index,
            progress_power_on,
            progress_power_shot,
        )
    }

    #[func]
    pub fn aggregate_recoil_multiplier(&self, multipliers: PackedFloat32Array) -> f32 {
        Self::aggregate_recoil_multiplier_pure(multipliers.as_slice())
    }

    #[func]
    pub fn compute_total_velocity(
        &self,
        ammo_speed: f32,
        weapon_velocity_percent: f32,
        mod_velocity_percents: PackedFloat32Array,
    ) -> f32 {
        Self::compute_total_velocity_pure(
            ammo_speed,
            weapon_velocity_percent,
            mod_velocity_percents.as_slice(),
        )
    }

    #[func]
    pub fn compute_hearing_probability(
        &self,
        dist: f32,
        base_near: f32,
        base_far: f32,
        mult: f32,
    ) -> f32 {
        Self::compute_hearing_probability_pure(dist, base_near, base_far, mult)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_spring_fixed_update_0x180f26f30() {
        let current = Vector3::new(0.5, 0.0, 0.0);
        let velocity = Vector3::new(0.1, 0.0, 0.0);
        let force_bounded = Vector3::new(150.0, -120.0, 10.0);
        let force_limitless = Vector3::new(5.0, 2.0, 0.0);
        let (next_cur, next_vel) = RustEftRecoilSolver::step_spring_pure(
            current,
            velocity,
            force_bounded,
            force_limitless,
            Vector3::ZERO,
            100.0,
            0.1,
            0.2,
            0.65,
            true,
        );
        // x: vel = (0.1 + (100 + 5)*0.1 - 0.5*0.2) * 0.65 = (0.1 + 10.5 - 0.1) * 0.65 = 6.825
        assert!((next_vel.x - 6.825).abs() < 1e-5);
        assert!((next_cur.x - 7.325).abs() < 1e-5);
    }

    #[test]
    fn test_recoil_process_base_recurrence() {
        let current = Vector3::new(1.0, 2.0, -3.0);
        let velocity = Vector3::new(0.2, -0.4, 0.6);
        let force = Vector3::new(2.0, -1.0, 3.0);
        let offset = Vector3::new(0.1, 0.0, 0.3);
        let (next_cur, next_vel) = RustEftRecoilSolver::step_base_pure(
            current, velocity, force, offset, 0.08, 0.5, 0.5, true, true,
        );
        let expected_vel = (velocity + force * 0.5 - (current - offset) * 0.08) * 0.5;
        let expected_cur = current + expected_vel;
        assert!((next_vel.x - expected_vel.x).abs() < 1e-6);
        assert!((next_vel.y - expected_vel.y).abs() < 1e-6);
        assert!((next_vel.z - expected_vel.z).abs() < 1e-6);
        assert!((next_cur.x - expected_cur.x).abs() < 1e-6);
    }

    #[test]
    fn test_eft_stat_reducers_and_hearing_0x181b90930() {
        // -20% (0.80) and -15% (0.85) -> 1.0 + (-0.20 - 0.15) = 0.65
        let recoil_mult = RustEftRecoilSolver::aggregate_recoil_multiplier_pure(&[0.80, 0.85]);
        assert!((recoil_mult - 0.65).abs() < 1e-6);

        // 716 m/s with +5% weapon and -2% + 7% mods -> 716 * 1.10 = 787.6 m/s
        let total_vel = RustEftRecoilSolver::compute_total_velocity_pure(716.0, 5.0, &[-2.0, 7.0]);
        assert!((total_vel - 787.6).abs() < 1e-3);

        // Shot progress multiplier (0x180f27f10): shot 5 / stable 10 = 0.5
        let shot_mult = RustEftRecoilSolver::compute_shot_progress_multiplier_pure(5, 10, true, 1);
        assert!((shot_mult - 0.5).abs() < 1e-6);

        // Hearing probability (0x181b90930): near=10, far=50, d=25 -> 1.0 - 15/40 = 0.625
        let prob = RustEftRecoilSolver::compute_hearing_probability_pure(25.0, 10.0, 50.0, 1.0);
        assert!((prob - 0.625).abs() < 1e-6);
    }
}
