use godot::prelude::*;
use crate::cartridge_stack::CartridgeStackData;

pub const SAVE_VERSION: i32 = 1;
pub const F2_SCHEMA_VERSION: i32 = 2;

pub const PHASE_IDLE: i32 = 0;
pub const PHASE_RELOAD_MAG_OUT: i32 = 1;
pub const PHASE_RELOAD_MAG_IN: i32 = 2;
pub const PHASE_RELOAD_CHAMBER_FEED: i32 = 3;
pub const PHASE_CHAMBER_HAND_LOAD: i32 = 4;
pub const PHASE_BOLT_CYCLING: i32 = 5;
pub const PHASE_INTERNAL_LOAD: i32 = 6;

pub const RELOAD_MODE_EXTERNAL_MAG: i32 = 0;
pub const RELOAD_MODE_INTERNAL_MAG: i32 = 1;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ChamberRound {
    pub ammo_path: String,
    pub spent: bool,
}

impl ChamberRound {
    pub fn live(ammo_path: String) -> Self {
        Self {
            ammo_path,
            spent: false,
        }
    }

    pub fn new(ammo_path: String, spent: bool) -> Self {
        Self { ammo_path, spent }
    }
}

/// Rust core for firearm chamber, magazine cartridge stack, and keyframe-driven
/// reload/action operation phases (Milestones F2, F3 & F4).
#[derive(GodotClass)]
#[class(base=RefCounted)]
pub struct RustFirearmMechanics {
    base: Base<RefCounted>,
    pub magazine_capacity: i32,
    pub chamber_capacity: i32,
    pub auto_chambers_on_empty_reload: bool,
    pub locks_open_on_empty: bool,
    pub manual_cycle_required: bool,
    pub bolt_action: bool,
    pub reload_mode: i32,
    pub default_ammo_path: String,
    pub bolt_locked_open: bool,
    pub bolt_open: bool,
    pub operation_phase: i32,
    pub chambers: Vec<ChamberRound>,
    pub magazine_stack: CartridgeStackData,
}

#[godot_api]
impl IRefCounted for RustFirearmMechanics {
    fn init(base: Base<RefCounted>) -> Self {
        Self {
            base,
            magazine_capacity: 30,
            chamber_capacity: 1,
            auto_chambers_on_empty_reload: true,
            locks_open_on_empty: false,
            manual_cycle_required: false,
            bolt_action: false,
            reload_mode: RELOAD_MODE_EXTERNAL_MAG,
            default_ammo_path: String::new(),
            bolt_locked_open: false,
            bolt_open: false,
            operation_phase: PHASE_IDLE,
            chambers: Vec::new(),
            magazine_stack: CartridgeStackData::new(30),
        }
    }
}

#[godot_api]
impl RustFirearmMechanics {
    #[func]
    pub fn configure(&mut self, config: VarDictionary) {
        if let Some(v) = config.get("magazine_capacity").and_then(|v| v.try_to::<i32>().ok()) {
            self.magazine_capacity = v.max(0);
        }
        if let Some(v) = config.get("chamber_capacity").and_then(|v| v.try_to::<i32>().ok()) {
            self.chamber_capacity = v.max(0);
        }
        if let Some(v) = config
            .get("auto_chambers_on_empty_reload")
            .and_then(|v| v.try_to::<bool>().ok())
        {
            self.auto_chambers_on_empty_reload = v;
        }
        if let Some(v) = config
            .get("locks_open_on_empty")
            .and_then(|v| v.try_to::<bool>().ok())
        {
            self.locks_open_on_empty = v;
        }
        if let Some(v) = config
            .get("has_bolt_catch")
            .and_then(|v| v.try_to::<bool>().ok())
        {
            self.locks_open_on_empty = v;
        }
        if let Some(v) = config
            .get("manual_cycle_required")
            .and_then(|v| v.try_to::<bool>().ok())
        {
            self.manual_cycle_required = v;
        }
        if let Some(v) = config
            .get("bolt_action")
            .and_then(|v| v.try_to::<bool>().ok())
        {
            self.bolt_action = v;
        }
        if let Some(v) = config
            .get("reload_mode")
            .and_then(|v| v.try_to::<i32>().ok())
        {
            self.reload_mode = if v == RELOAD_MODE_INTERNAL_MAG {
                RELOAD_MODE_INTERNAL_MAG
            } else {
                RELOAD_MODE_EXTERNAL_MAG
            };
        }
        if let Some(v) = config
            .get("default_ammo_path")
            .and_then(|v| v.try_to::<String>().ok())
        {
            let trimmed = v.trim();
            if !trimmed.is_empty() {
                self.default_ammo_path = trimmed.to_string();
            }
        }
        self.magazine_stack.set_capacity(self.magazine_capacity);
        self.clamp_dynamic_state();
    }

    #[func]
    pub fn set_default_ammo_path(&mut self, path: GString) {
        self.default_ammo_path = path.to_string().trim().to_string();
    }

    #[func]
    pub fn get_default_ammo_path(&self) -> GString {
        GString::from(self.default_ammo_path.as_str())
    }

    #[func]
    pub fn get_magazine_capacity(&self) -> i32 {
        self.magazine_capacity
    }

    #[func]
    pub fn set_magazine_capacity(&mut self, cap: i32) {
        self.magazine_capacity = cap.max(0);
        self.magazine_stack.set_capacity(self.magazine_capacity);
        self.clamp_dynamic_state();
    }

    #[func]
    pub fn get_chamber_capacity(&self) -> i32 {
        self.chamber_capacity
    }

    #[func]
    pub fn set_chamber_capacity(&mut self, cap: i32) {
        self.chamber_capacity = cap.max(0);
        self.clamp_dynamic_state();
    }

    #[func]
    pub fn get_auto_chambers_on_empty_reload(&self) -> bool {
        self.auto_chambers_on_empty_reload
    }

    #[func]
    pub fn set_auto_chambers_on_empty_reload(&mut self, val: bool) {
        self.auto_chambers_on_empty_reload = val;
    }

    #[func]
    pub fn get_locks_open_on_empty(&self) -> bool {
        self.locks_open_on_empty
    }

    #[func]
    pub fn set_locks_open_on_empty(&mut self, val: bool) {
        self.locks_open_on_empty = val;
        self.clamp_dynamic_state();
    }

    #[func]
    pub fn get_bolt_action(&self) -> bool {
        self.bolt_action
    }

    #[func]
    pub fn set_bolt_action(&mut self, val: bool) {
        self.bolt_action = val;
    }

    #[func]
    pub fn get_reload_mode(&self) -> i32 {
        self.reload_mode
    }

    #[func]
    pub fn set_reload_mode(&mut self, mode: i32) {
        self.reload_mode = if mode == RELOAD_MODE_INTERNAL_MAG {
            RELOAD_MODE_INTERNAL_MAG
        } else {
            RELOAD_MODE_EXTERNAL_MAG
        };
    }

    #[func]
    pub fn get_bolt_locked_open(&self) -> bool {
        self.bolt_locked_open
    }

    #[func]
    pub fn set_bolt_locked_open(&mut self, val: bool) {
        self.bolt_locked_open = val;
        self.clamp_dynamic_state();
    }

    #[func]
    pub fn is_bolt_open(&self) -> bool {
        self.bolt_open
    }

    #[func]
    pub fn set_bolt_open(&mut self, val: bool) {
        self.bolt_open = val;
    }

    #[func]
    pub fn has_spent_case(&self) -> bool {
        self.chambers.iter().any(|c| c.spent)
    }

    #[func]
    pub fn get_operation_phase(&self) -> i32 {
        self.operation_phase
    }

    #[func]
    pub fn set_operation_phase(&mut self, phase: i32) {
        self.operation_phase = phase;
    }

    #[func]
    pub fn get_magazine_rounds(&self) -> i32 {
        self.magazine_stack.total_rounds()
    }

    #[func]
    pub fn set_magazine_rounds(&mut self, rounds: i32) {
        let fallback = self.fallback_ammo();
        self.magazine_stack.sync_to_count(rounds, &fallback);
        self.clamp_dynamic_state();
    }

    /// Returns only the number of LIVE cartridges in the chamber (spent casings are not counted).
    #[func]
    pub fn get_chamber_rounds(&self) -> i32 {
        self.live_chamber_count()
    }

    #[func]
    pub fn set_chamber_rounds(&mut self, rounds: i32) {
        let target = rounds.clamp(0, self.chamber_capacity) as usize;
        let fallback = self.fallback_ammo();
        self.chambers.retain(|c| !c.spent);
        while self.chambers.len() < target {
            self.chambers.push(ChamberRound::live(fallback.clone()));
        }
        while self.chambers.len() > target {
            self.chambers.pop();
        }
        self.clamp_dynamic_state();
    }

    #[func]
    pub fn reconstruct_from_total(&mut self, total: i32) {
        self.bolt_locked_open = false;
        self.bolt_open = false;
        self.operation_phase = PHASE_IDLE;
        self.chambers.clear();
        self.magazine_stack.clear();

        let fallback = self.fallback_ammo();
        if total <= 0 {
            self.clamp_dynamic_state();
            return;
        }
        if total == 1 {
            if self.chamber_capacity > 0 {
                self.chambers.push(ChamberRound::live(fallback));
            } else {
                self.magazine_stack.push_rounds(&fallback, 1);
            }
        } else if self.chamber_capacity > 0 {
            for _ in 0..self.chamber_capacity {
                self.chambers.push(ChamberRound::live(fallback.clone()));
            }
            let mag_rounds = (total - self.chamber_capacity).max(0);
            self.magazine_stack.push_rounds(&fallback, mag_rounds);
        } else {
            self.magazine_stack.push_rounds(&fallback, total);
        }
        self.clamp_dynamic_state();
    }

    #[func]
    pub fn to_save_dict(&self) -> VarDictionary {
        let mag_rounds = self.magazine_stack.total_rounds().clamp(0, self.magazine_capacity);
        let chamber_rounds = self.live_chamber_count().clamp(0, self.chamber_capacity);
        let bolt_locked = self.bolt_locked_open && self.locks_open_on_empty && chamber_rounds == 0;

        let mut chambers_arr = VarArray::new();
        let mut chamber_spent_arr = VarArray::new();
        for c in &self.chambers {
            chambers_arr.push(&GString::from(c.ammo_path.as_str()).to_variant());
            chamber_spent_arr.push(&c.spent.to_variant());
        }
        let mag_stack_arr = self.magazine_stack.to_var_array();

        vdict! {
            "version" => SAVE_VERSION,
            "f2_version" => F2_SCHEMA_VERSION,
            "magazine_rounds" => mag_rounds,
            "chamber_rounds" => chamber_rounds,
            "bolt_locked_open" => bolt_locked,
            "bolt_open" => self.bolt_open,
            "chambers" => &chambers_arr,
            "chamber_spent" => &chamber_spent_arr,
            "magazine_stack" => &mag_stack_arr,
        }
    }

    #[func]
    pub fn restore_from_save_dict(&mut self, state: VarDictionary) -> bool {
        if state.is_empty() {
            return false;
        }
        let version = state
            .get("version")
            .and_then(|v| v.try_to::<i32>().ok())
            .unwrap_or(0);
        if version != SAVE_VERSION {
            return false;
        }

        let mag_rounds = state
            .get("magazine_rounds")
            .and_then(|v| v.try_to::<i32>().ok())
            .unwrap_or(0)
            .clamp(0, self.magazine_capacity);
        let chamber_rounds = state
            .get("chamber_rounds")
            .and_then(|v| v.try_to::<i32>().ok())
            .unwrap_or(0)
            .clamp(0, self.chamber_capacity);
        let bolt_locked = state
            .get("bolt_locked_open")
            .and_then(|v| v.try_to::<bool>().ok())
            .unwrap_or(false);
        let bolt_open = state
            .get("bolt_open")
            .and_then(|v| v.try_to::<bool>().ok())
            .unwrap_or(false);

        let fallback = self.fallback_ammo();

        let mut spent_flags: Vec<bool> = Vec::new();
        let has_spent_key = state.contains_key("chamber_spent");
        if let Some(spent_var) = state.get("chamber_spent") {
            if let Ok(arr) = spent_var.try_to::<VarArray>() {
                for entry in arr.iter_shared() {
                    spent_flags.push(entry.try_to::<bool>().unwrap_or(false));
                }
            }
        }

        // Restore F2/F4 chamber cartridge identities and spent flags if present.
        self.chambers.clear();
        if let Some(chambers_var) = state.get("chambers") {
            if let Ok(arr) = chambers_var.try_to::<VarArray>() {
                for (idx, entry) in arr.iter_shared().enumerate() {
                    if let Ok(path) = entry.try_to::<String>() {
                        let trimmed = path.trim();
                        if !trimmed.is_empty() && !trimmed.contains("..") {
                            let is_spent = spent_flags.get(idx).copied().unwrap_or(false);
                            self.chambers.push(ChamberRound::new(trimmed.to_string(), is_spent));
                        }
                    }
                }
            }
        }

        // Reconcile live chamber count with `chamber_rounds` while preserving spent cases when `chamber_spent` was saved.
        if !has_spent_key {
            while (self.chambers.len() as i32) < chamber_rounds {
                self.chambers.push(ChamberRound::live(fallback.clone()));
            }
            while (self.chambers.len() as i32) > chamber_rounds {
                self.chambers.pop();
            }
        } else {
            while self.live_chamber_count() < chamber_rounds
                && (self.chambers.len() as i32) < self.chamber_capacity
            {
                self.chambers.push(ChamberRound::live(fallback.clone()));
            }
            while self.live_chamber_count() > chamber_rounds {
                if let Some(pos) = self.chambers.iter().rposition(|c| !c.spent) {
                    self.chambers.remove(pos);
                } else {
                    break;
                }
            }
        }

        // Restore F2 magazine cartridge stack if present, then reconcile with magazine_rounds.
        let mut restored_stack = false;
        if let Some(stack_var) = state.get("magazine_stack") {
            if let Ok(arr) = stack_var.try_to::<VarArray>() {
                if let Some(parsed) = CartridgeStackData::from_var_array(&arr, self.magazine_capacity) {
                    self.magazine_stack = parsed;
                    restored_stack = true;
                }
            }
        }
        if !restored_stack {
            self.magazine_stack = CartridgeStackData::new(self.magazine_capacity);
        }
        self.magazine_stack.sync_to_count(mag_rounds, &fallback);

        self.bolt_locked_open = bolt_locked;
        self.bolt_open = bolt_open;
        self.operation_phase = PHASE_IDLE;
        self.clamp_dynamic_state();
        true
    }

    #[func]
    pub fn can_fire(&self) -> bool {
        self.live_chamber_count() > 0 && !self.bolt_open && self.operation_phase == PHASE_IDLE
    }

    #[func]
    pub fn has_no_magazine(&self) -> bool {
        self.magazine_capacity <= 0
    }

    #[func]
    pub fn has_reload_room(&self) -> bool {
        if self.has_no_magazine() {
            return self.live_chamber_count() < self.chamber_capacity;
        }
        if self.reload_mode == RELOAD_MODE_INTERNAL_MAG && self.bolt_action {
            // Internal box on bolt-action can top-load up to magazine_capacity, or open+close to chamber 1 round from mag.
            return self.magazine_stack.total_rounds() < self.magazine_capacity
                || (self.live_chamber_count() == 0 && !self.magazine_stack.is_empty());
        }
        self.magazine_stack.total_rounds() < self.magazine_capacity
    }

    /// Returns the `ammo_path` of the first LIVE cartridge currently in the chamber without removing it.
    #[func]
    pub fn peek_chamber_ammo_path(&self) -> GString {
        if let Some(live) = self.chambers.iter().find(|c| !c.spent) {
            return GString::from(live.ammo_path.as_str());
        }
        match self.chambers.first() {
            Some(c) => GString::from(c.ammo_path.as_str()),
            None => GString::new(),
        }
    }

    /// Consumes the chambered round and returns its `ammo_path`.
    /// When `bolt_action` is true, marks the chambered round as a spent casing (`spent = true`)
    /// instead of removing it until `step_bolt_open()` extracts it.
    #[func]
    pub fn fire_round(&mut self) -> GString {
        if let Some(pos) = self.chambers.iter().position(|c| !c.spent) {
            let fired_path = self.chambers[pos].ammo_path.clone();
            if self.bolt_action {
                self.chambers[pos].spent = true;
            } else {
                self.chambers.remove(pos);
            }
            return GString::from(fired_path.as_str());
        }
        GString::new()
    }

    /// Feeds the next cartridge from the top of the magazine LIFO stack into the chamber.
    /// Returns the newly chambered `ammo_path` (or `""` if nothing fed).
    #[func]
    pub fn cycle_action(&mut self) -> GString {
        // Clear any spent casings before feeding the next round.
        self.chambers.retain(|c| !c.spent);
        let mut newly_chambered = String::new();
        while (self.chambers.len() as i32) < self.chamber_capacity && !self.magazine_stack.is_empty()
        {
            if let Some(top_round) = self.magazine_stack.pop_top_round() {
                if newly_chambered.is_empty() {
                    newly_chambered = top_round.clone();
                }
                self.chambers.push(ChamberRound::live(top_round));
            } else {
                break;
            }
        }
        self.bolt_open = false;
        if self.is_empty() && self.locks_open_on_empty {
            self.bolt_locked_open = true;
        }
        GString::from(newly_chambered.as_str())
    }

    // ── Milestone F2: Magazine Stack Inspection & Direct Manipulation ────────

    #[func]
    pub fn get_magazine_stack_array(&self) -> VarArray {
        self.magazine_stack.to_var_array()
    }

    #[func]
    pub fn set_magazine_stack_array(&mut self, stack: VarArray, capacity: i32) -> bool {
        let cap = capacity.max(0);
        if let Some(parsed) = CartridgeStackData::from_var_array(&stack, cap) {
            self.magazine_capacity = cap;
            self.magazine_stack = parsed;
            self.clamp_dynamic_state();
            true
        } else {
            false
        }
    }

    #[func]
    pub fn push_magazine_rounds(&mut self, ammo_path: GString, count: i32) -> i32 {
        let loaded = self
            .magazine_stack
            .push_rounds(&ammo_path.to_string(), count);
        self.clamp_dynamic_state();
        loaded
    }

    #[func]
    pub fn get_magazine_bullet_at_position(&self, index: i32) -> GString {
        match self.magazine_stack.get_bullet_at_position(index) {
            Some(path) => GString::from(path),
            None => GString::new(),
        }
    }

    // ── Milestone F3: Event-Driven Reload & Action Operation Phases ──────────

    #[func]
    pub fn begin_reload_operation(&mut self, is_mag_swap: bool) -> i32 {
        self.operation_phase = if is_mag_swap && !self.has_no_magazine() {
            PHASE_RELOAD_MAG_OUT
        } else {
            PHASE_CHAMBER_HAND_LOAD
        };
        self.operation_phase
    }

    /// Keyframe 1 (`MagOut`): Detaches the current magazine stack from the weapon.
    /// Chambered rounds remain inside `chambers`. If the reload is interrupted after
    /// this keyframe, the weapon stays without a magazine (`magazine_capacity = 0`).
    #[func]
    pub fn step_mag_out(&mut self) -> VarDictionary {
        let detached_rounds = self.magazine_stack.total_rounds();
        let detached_stack = self.magazine_stack.to_var_array();
        let detached_capacity = self.magazine_capacity;
        self.magazine_stack.clear();
        self.magazine_capacity = 0;
        self.magazine_stack.set_capacity(0);
        self.operation_phase = PHASE_RELOAD_MAG_IN;

        vdict! {
            "committed" => true,
            "detached_rounds" => detached_rounds,
            "detached_capacity" => detached_capacity,
            "detached_stack" => &detached_stack,
            "chamber_rounds" => self.live_chamber_count(),
            "phase" => self.operation_phase,
        }
    }

    /// Keyframe 2 (`MagIn`): Seats the new magazine and its `CartridgeStack` into the weapon.
    /// If the chamber is empty and `auto_chambers_on_empty_reload` is true (and not `bolt_action`),
    /// advances to `PHASE_RELOAD_CHAMBER_FEED`; otherwise completes to `PHASE_IDLE`.
    #[func]
    pub fn step_mag_in(
        &mut self,
        new_capacity: i32,
        new_stack: VarArray,
        fallback_ammo_path: GString,
        fallback_rounds: i32,
    ) -> VarDictionary {
        let cap = new_capacity.max(0);
        self.magazine_capacity = cap;
        let fallback_str = {
            let s = fallback_ammo_path.to_string();
            let t = s.trim();
            if t.is_empty() {
                self.fallback_ammo()
            } else {
                t.to_string()
            }
        };

        if !new_stack.is_empty() {
            if let Some(parsed) = CartridgeStackData::from_var_array(&new_stack, cap) {
                self.magazine_stack = parsed;
            } else {
                self.magazine_stack = CartridgeStackData::new(cap);
                self.magazine_stack
                    .push_rounds(&fallback_str, fallback_rounds.clamp(0, cap));
            }
        } else {
            self.magazine_stack = CartridgeStackData::new(cap);
            if fallback_rounds > 0 {
                self.magazine_stack
                    .push_rounds(&fallback_str, fallback_rounds.clamp(0, cap));
            }
        }

        let missing_live_chamber = self.live_chamber_count() < self.chamber_capacity;
        let needs_chamber_feed = !self.bolt_action
            && missing_live_chamber
            && !self.magazine_stack.is_empty()
            && self.auto_chambers_on_empty_reload;
        let needs_bolt_cycle = self.bolt_action && missing_live_chamber && !self.magazine_stack.is_empty();

        self.operation_phase = if needs_chamber_feed {
            PHASE_RELOAD_CHAMBER_FEED
        } else {
            PHASE_IDLE
        };
        self.clamp_dynamic_state();

        vdict! {
            "committed" => true,
            "magazine_rounds" => self.magazine_stack.total_rounds(),
            "chamber_rounds" => self.live_chamber_count(),
            "needs_chamber_feed" => needs_chamber_feed,
            "needs_bolt_cycle" => needs_bolt_cycle,
            "phase" => self.operation_phase,
        }
    }

    /// Keyframe 3 (`ChamberFeed` / `AddAmmoInChamber` / `OffBoltCatch`):
    /// Feeds the top cartridge from the seated magazine into the chamber and releases bolt lock.
    #[func]
    pub fn step_chamber_feed(&mut self) -> GString {
        let fed = self.cycle_action();
        self.bolt_locked_open = false;
        self.operation_phase = PHASE_IDLE;
        self.clamp_dynamic_state();
        fed
    }

    /// Direct chamber hand-loading when no magazine is fitted (`has_no_magazine()`).
    #[func]
    pub fn step_hand_load_chamber(&mut self, ammo_path: GString, reserve_rounds: i32) -> i32 {
        self.chambers.retain(|c| !c.spent);
        let room = (self.chamber_capacity - self.chambers.len() as i32).max(0);
        let loaded = reserve_rounds.max(0).min(room);
        let path_str = {
            let s = ammo_path.to_string();
            let t = s.trim();
            if t.is_empty() {
                self.fallback_ammo()
            } else {
                t.to_string()
            }
        };
        for _ in 0..loaded {
            self.chambers.push(ChamberRound::live(path_str.clone()));
        }
        if loaded > 0 {
            self.bolt_locked_open = false;
            self.bolt_open = false;
        }
        self.operation_phase = PHASE_IDLE;
        self.clamp_dynamic_state();
        loaded
    }

    // ── Milestone F4: Bolt-Action 2-Phase Cycling & Internal Magazine Load ───

    #[func]
    pub fn begin_bolt_cycle(&mut self) -> i32 {
        self.operation_phase = PHASE_BOLT_CYCLING;
        self.operation_phase
    }

    /// Phase 1 of bolt cycle: unlocks and pulls the bolt open (`bolt_open = true`),
    /// extracting any spent casing or live cartridge currently in the chamber.
    #[func]
    pub fn step_bolt_open(&mut self) -> VarDictionary {
        self.bolt_open = true;
        let (extracted_path, was_spent) = if !self.chambers.is_empty() {
            let removed = self.chambers.remove(0);
            (removed.ammo_path, removed.spent)
        } else {
            (String::new(), false)
        };
        let extracted_gstr = GString::from(extracted_path.as_str());
        vdict! {
            "extracted_path" => &extracted_gstr,
            "was_spent" => was_spent,
            "bolt_open" => self.bolt_open,
        }
    }

    /// Phase 2 of bolt cycle: pushes the bolt closed (`bolt_open = false`), feeding the
    /// top cartridge from `magazine_stack` into the chamber as a live round.
    #[func]
    pub fn step_bolt_close(&mut self) -> GString {
        self.chambers.retain(|c| !c.spent);
        let mut newly_chambered = String::new();
        while (self.chambers.len() as i32) < self.chamber_capacity && !self.magazine_stack.is_empty()
        {
            if let Some(top_round) = self.magazine_stack.pop_top_round() {
                if newly_chambered.is_empty() {
                    newly_chambered = top_round.clone();
                }
                self.chambers.push(ChamberRound::live(top_round));
            } else {
                break;
            }
        }
        self.bolt_open = false;
        self.operation_phase = PHASE_IDLE;
        self.clamp_dynamic_state();
        GString::from(newly_chambered.as_str())
    }

    /// Enters round-by-round internal magazine loading (`PHASE_INTERNAL_LOAD`).
    #[func]
    pub fn begin_internal_load(&mut self) -> i32 {
        if self.reload_mode == RELOAD_MODE_INTERNAL_MAG && self.has_reload_room() {
            self.operation_phase = PHASE_INTERNAL_LOAD;
        }
        self.operation_phase
    }

    /// Inserts a single cartridge into the top of the internal magazine stack.
    /// Commits immediately so interrupting the reload preserves all inserted rounds.
    #[func]
    pub fn step_insert_round(&mut self, ammo_path: GString) -> bool {
        if self.magazine_stack.total_rounds() >= self.magazine_capacity {
            return false;
        }
        let path_str = {
            let s = ammo_path.to_string();
            let t = s.trim();
            if t.is_empty() {
                self.fallback_ammo()
            } else {
                t.to_string()
            }
        };
        let loaded = self.magazine_stack.push_rounds(&path_str, 1);
        self.clamp_dynamic_state();
        loaded > 0
    }

    /// Completes internal magazine round insertion (does not auto-chamber; `step_bolt_close` chambers).
    #[func]
    pub fn finish_internal_load(&mut self) {
        self.operation_phase = PHASE_IDLE;
        self.clamp_dynamic_state();
    }

    /// Aborts any in-flight reload/action operation without undoing phases (`MagOut`, `MagIn`,
    /// `step_bolt_open`, or `step_insert_round`) that have already committed.
    #[func]
    pub fn abort_operation(&mut self) -> i32 {
        let previous_phase = self.operation_phase;
        self.operation_phase = PHASE_IDLE;
        self.clamp_dynamic_state();
        previous_phase
    }

    // ── Legacy Finish Helpers (retained for backward compatibility) ──────────

    #[func]
    pub fn finish_reload_tactical(&mut self, reserve_rounds: i32) -> i32 {
        let fallback = self.fallback_ammo();
        self.finish_reload_tactical_typed(reserve_rounds, GString::from(fallback.as_str()))
    }

    #[func]
    pub fn finish_reload_tactical_typed(&mut self, reserve_rounds: i32, ammo_path: GString) -> i32 {
        if self.has_no_magazine() {
            return self.step_hand_load_chamber(ammo_path, reserve_rounds);
        }
        let loaded = self
            .magazine_stack
            .push_rounds(&ammo_path.to_string(), reserve_rounds);
        self.operation_phase = PHASE_IDLE;
        self.clamp_dynamic_state();
        loaded
    }

    #[func]
    pub fn finish_reload_empty(&mut self, reserve_rounds: i32) -> i32 {
        let fallback = self.fallback_ammo();
        self.finish_reload_empty_typed(reserve_rounds, GString::from(fallback.as_str()))
    }

    #[func]
    pub fn finish_reload_empty_typed(&mut self, reserve_rounds: i32, ammo_path: GString) -> i32 {
        if reserve_rounds <= 0 {
            self.operation_phase = PHASE_IDLE;
            return 0;
        }
        if self.has_no_magazine() {
            return self.step_hand_load_chamber(ammo_path, reserve_rounds);
        }
        let path_str = {
            let s = ammo_path.to_string();
            let t = s.trim();
            if t.is_empty() {
                self.fallback_ammo()
            } else {
                t.to_string()
            }
        };

        if self.auto_chambers_on_empty_reload {
            let max_cap = self.magazine_capacity + self.chamber_capacity;
            let rounds_to_load = reserve_rounds.min(max_cap);
            self.chambers.clear();
            self.magazine_stack.clear();
            if rounds_to_load > 0 {
                if self.chamber_capacity > 0 {
                    let chamber_load = rounds_to_load.min(self.chamber_capacity);
                    for _ in 0..chamber_load {
                        self.chambers.push(ChamberRound::live(path_str.clone()));
                    }
                    let mag_load = (rounds_to_load - chamber_load).max(0);
                    self.magazine_stack.push_rounds(&path_str, mag_load);
                } else {
                    self.magazine_stack.push_rounds(&path_str, rounds_to_load);
                }
                self.bolt_locked_open = false;
                self.bolt_open = false;
            }
            self.operation_phase = PHASE_IDLE;
            self.clamp_dynamic_state();
            rounds_to_load
        } else {
            let loaded = self.magazine_stack.push_rounds(&path_str, reserve_rounds);
            self.operation_phase = PHASE_IDLE;
            self.clamp_dynamic_state();
            loaded
        }
    }

    #[func]
    pub fn get_loaded_total(&self) -> i32 {
        self.magazine_stack.total_rounds() + self.live_chamber_count()
    }

    #[func]
    pub fn is_empty(&self) -> bool {
        self.magazine_stack.is_empty() && self.live_chamber_count() == 0
    }

    fn live_chamber_count(&self) -> i32 {
        self.chambers.iter().filter(|c| !c.spent).count() as i32
    }

    fn fallback_ammo(&self) -> String {
        if !self.default_ammo_path.is_empty() {
            return self.default_ammo_path.clone();
        }
        if let Some(c) = self.chambers.first() {
            if !c.ammo_path.is_empty() {
                return c.ammo_path.clone();
            }
        }
        if let Some(m) = self.magazine_stack.peek_top_round() {
            if !m.is_empty() {
                return m.to_string();
            }
        }
        "res://Scene/Items/Bullets/76239/7.62x39mm_Item.tres".to_string()
    }

    fn clamp_dynamic_state(&mut self) {
        self.magazine_stack.set_capacity(self.magazine_capacity);
        while (self.chambers.len() as i32) > self.chamber_capacity {
            self.chambers.pop();
        }
        // Seating a loaded magazine cannot release a slide held by the catch.
        if !self.locks_open_on_empty || self.live_chamber_count() > 0 {
            self.bolt_locked_open = false;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const M80: &str = "res://Scene/Items/Bullets/76251/7_62x51mm_item.tres";
    const M61: &str = "res://Scene/Items/Bullets/76251/7_62x51mm_M61_item.tres";

    #[test]
    fn test_bolt_action_spent_casing_and_two_phase_cycle() {
        let mut chambers = vec![ChamberRound::live(M80.to_string())];
        let mut mag = CartridgeStackData::new(5);
        mag.push_rounds(M80, 2);
        mag.push_rounds(M61, 1);

        // Fire marks chamber round as spent; live chamber count drops to 0.
        chambers[0].spent = true;
        let live_count = chambers.iter().filter(|c| !c.spent).count() as i32;
        assert_eq!(live_count, 0);
        assert!(chambers.iter().any(|c| c.spent));

        // Bolt open extracts the spent casing.
        let extracted = chambers.remove(0);
        assert_eq!(extracted.ammo_path, M80);
        assert!(extracted.spent);
        assert!(chambers.is_empty());

        // Bolt close pops top round (M61, LIFO) into chamber as live round.
        let top = mag.pop_top_round().unwrap();
        chambers.push(ChamberRound::live(top));
        assert_eq!(chambers[0].ammo_path, M61);
        assert!(!chambers[0].spent);
        assert_eq!(mag.total_rounds(), 2);
    }

    #[test]
    fn test_internal_magazine_round_by_round_and_interruption() {
        let mut mag = CartridgeStackData::new(5);
        // Insert 3 M80 + 2 M61 one-by-one.
        for _ in 0..3 {
            assert_eq!(mag.push_rounds(M80, 1), 1);
        }
        // Interrupt after 3 rounds: 3 rounds remain committed.
        assert_eq!(mag.total_rounds(), 3);
        // Resume and insert 2 M61 rounds until full (5).
        for _ in 0..2 {
            assert_eq!(mag.push_rounds(M61, 1), 1);
        }
        assert_eq!(mag.total_rounds(), 5);
        // 6th round rejected when full.
        assert_eq!(mag.push_rounds(M61, 1), 0);
        // Bolt close feeds M61 first (LIFO).
        assert_eq!(mag.pop_top_round().as_deref(), Some(M61));
        assert_eq!(mag.total_rounds(), 4);
    }
}
