use godot::prelude::*;
use serde::{Deserialize, Serialize};

/// A contiguous run of identical cartridges inside a magazine's LIFO spring stack.
/// Bottom of the magazine is index 0; top of the magazine (next round to feed into
/// the chamber) is the last element of `runs`.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct CartridgeRun {
    pub ammo_path: String,
    pub count: i32,
}

/// Pure-Rust LIFO cartridge stack shared by `RustCartridgeStack` (for GDScript
/// `AttachmentItemPD` magazines) and `RustFirearmMechanics` (for live firearm state).
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct CartridgeStackData {
    pub capacity: i32,
    pub runs: Vec<CartridgeRun>,
}

impl CartridgeStackData {
    pub fn new(capacity: i32) -> Self {
        Self {
            capacity: capacity.max(0),
            runs: Vec::new(),
        }
    }

    pub fn set_capacity(&mut self, capacity: i32) {
        self.capacity = capacity.max(0);
        self.clamp_to_capacity();
    }

    pub fn total_rounds(&self) -> i32 {
        self.runs.iter().map(|r| r.count).sum()
    }

    pub fn remaining_room(&self) -> i32 {
        (self.capacity - self.total_rounds()).max(0)
    }

    pub fn is_empty(&self) -> bool {
        self.total_rounds() <= 0
    }

    pub fn clear(&mut self) {
        self.runs.clear();
    }

    /// Pushes up to `count` cartridges of `ammo_path` onto the top of the magazine stack.
    /// Returns the actual number of cartridges loaded (clamped by `remaining_room()`).
    pub fn push_rounds(&mut self, ammo_path: &str, count: i32) -> i32 {
        let cleaned = ammo_path.trim();
        if cleaned.is_empty() || count <= 0 {
            return 0;
        }
        let room = self.remaining_room();
        if room <= 0 {
            return 0;
        }
        let loaded = count.min(room);
        if let Some(top) = self.runs.last_mut() {
            if top.ammo_path == cleaned {
                top.count += loaded;
                return loaded;
            }
        }
        self.runs.push(CartridgeRun {
            ammo_path: cleaned.to_string(),
            count: loaded,
        });
        loaded
    }

    /// Pops and returns the `ammo_path` of the top cartridge (the round at the feed lips).
    /// Returns `None` when the magazine is empty.
    pub fn pop_top_round(&mut self) -> Option<String> {
        while let Some(top) = self.runs.last_mut() {
            if top.count > 1 {
                top.count -= 1;
                return Some(top.ammo_path.clone());
            } else if top.count == 1 {
                let popped = self.runs.pop()?;
                return Some(popped.ammo_path);
            } else {
                self.runs.pop();
            }
        }
        None
    }

    /// Returns the `ammo_path` of the top cartridge without removing it.
    pub fn peek_top_round(&self) -> Option<&str> {
        self.runs
            .iter()
            .rev()
            .find(|r| r.count > 0)
            .map(|r| r.ammo_path.as_str())
    }

    /// EFT `Magazine.GetBulletAtPosition(index)`:
    /// `index == 0` is the top cartridge (next to feed into chamber);
    /// `index == total_rounds() - 1` is the bottom cartridge at the follower.
    pub fn get_bullet_at_position(&self, index: i32) -> Option<&str> {
        if index < 0 {
            return None;
        }
        let mut remaining = index;
        for run in self.runs.iter().rev() {
            if run.count <= 0 {
                continue;
            }
            if remaining < run.count {
                return Some(run.ammo_path.as_str());
            }
            remaining -= run.count;
        }
        None
    }

    /// Reconstructs a single-type stack when loading legacy integer counts, or
    /// trims/extends the existing stack to match `target_rounds` while preserving
    /// mixed-ammo order on top.
    pub fn sync_to_count(&mut self, target_rounds: i32, fallback_ammo_path: &str) {
        let clamped_target = target_rounds.clamp(0, self.capacity);
        let current = self.total_rounds();
        if clamped_target == current {
            return;
        }
        if clamped_target == 0 {
            self.runs.clear();
            return;
        }
        if current < clamped_target {
            let needed = clamped_target - current;
            let fill_path = self
                .peek_top_round()
                .map(|s| s.to_string())
                .filter(|s| !s.is_empty())
                .unwrap_or_else(|| fallback_ammo_path.trim().to_string());
            if !fill_path.is_empty() {
                self.push_rounds(&fill_path, needed);
            }
        } else {
            let to_remove = current - clamped_target;
            for _ in 0..to_remove {
                self.pop_top_round();
            }
        }
    }

    pub fn clamp_to_capacity(&mut self) {
        let total = self.total_rounds();
        if total <= self.capacity {
            return;
        }
        let excess = total - self.capacity;
        for _ in 0..excess {
            self.pop_top_round();
        }
    }

    pub fn to_var_array(&self) -> VarArray {
        let mut out = VarArray::new();
        for run in &self.runs {
            if run.count > 0 && !run.ammo_path.is_empty() {
                let entry = vdict! {
                    "ammo_path" => run.ammo_path.as_str(),
                    "count" => run.count,
                };
                out.push(&entry.to_variant());
            }
        }
        out
    }

    pub fn from_var_array(data: &VarArray, capacity: i32) -> Option<Self> {
        if capacity < 0 {
            return None;
        }
        let mut stack = Self::new(capacity);
        let mut running_total: i32 = 0;
        for item in data.iter_shared() {
            let Ok(dict) = item.try_to::<VarDictionary>() else {
                return None;
            };
            let Some(path_var) = dict.get("ammo_path") else {
                return None;
            };
            let Some(count_var) = dict.get("count") else {
                return None;
            };
            let Ok(path) = path_var.try_to::<String>() else {
                return None;
            };
            let Ok(count) = count_var.try_to::<i32>() else {
                return None;
            };
            let trimmed = path.trim();
            if trimmed.is_empty() || !trimmed.starts_with("res://") || trimmed.contains("..") || count <= 0 {
                return None;
            }
            running_total = running_total.checked_add(count)?;
            if running_total > capacity {
                return None;
            }
            stack.push_rounds(trimmed, count);
        }
        Some(stack)
    }
}

/// Godot-exposed wrapper for `CartridgeStackData` so GDScript magazines and UI
/// can inspect, load, unload, and serialize mixed cartridge stacks directly.
#[derive(GodotClass)]
#[class(base=RefCounted)]
pub struct RustCartridgeStack {
    base: Base<RefCounted>,
    pub(crate) inner: CartridgeStackData,
}

#[godot_api]
impl IRefCounted for RustCartridgeStack {
    fn init(base: Base<RefCounted>) -> Self {
        Self {
            base,
            inner: CartridgeStackData::new(30),
        }
    }
}

#[godot_api]
impl RustCartridgeStack {
    #[func]
    pub fn configure(&mut self, capacity: i32) {
        self.inner.set_capacity(capacity);
    }

    #[func]
    pub fn get_capacity(&self) -> i32 {
        self.inner.capacity
    }

    #[func]
    pub fn get_count(&self) -> i32 {
        self.inner.total_rounds()
    }

    #[func]
    pub fn get_room(&self) -> i32 {
        self.inner.remaining_room()
    }

    #[func]
    pub fn is_empty(&self) -> bool {
        self.inner.is_empty()
    }

    #[func]
    pub fn clear(&mut self) {
        self.inner.clear();
    }

    #[func]
    pub fn push_rounds(&mut self, ammo_path: GString, count: i32) -> i32 {
        self.inner.push_rounds(&ammo_path.to_string(), count)
    }

    #[func]
    pub fn pop_top_round(&mut self) -> GString {
        match self.inner.pop_top_round() {
            Some(path) => GString::from(path.as_str()),
            None => GString::new(),
        }
    }

    #[func]
    pub fn peek_top_round(&self) -> GString {
        match self.inner.peek_top_round() {
            Some(path) => GString::from(path),
            None => GString::new(),
        }
    }

    #[func]
    pub fn get_bullet_at_position(&self, index: i32) -> GString {
        match self.inner.get_bullet_at_position(index) {
            Some(path) => GString::from(path),
            None => GString::new(),
        }
    }

    #[func]
    pub fn sync_to_count(&mut self, target_rounds: i32, fallback_ammo_path: GString) {
        self.inner
            .sync_to_count(target_rounds, &fallback_ammo_path.to_string());
    }

    #[func]
    pub fn to_array(&self) -> VarArray {
        self.inner.to_var_array()
    }

    #[func]
    pub fn from_array(&mut self, data: VarArray, capacity: i32) -> bool {
        if let Some(restored) = CartridgeStackData::from_var_array(&data, capacity) {
            self.inner = restored;
            true
        } else {
            false
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lifo_mixed_ammo_order_and_lookup() {
        let mut stack = CartridgeStackData::new(30);
        assert_eq!(stack.push_rounds("res://ammo_ps.tres", 15), 15);
        assert_eq!(stack.push_rounds("res://ammo_bp.tres", 10), 10);
        assert_eq!(stack.push_rounds("res://ammo_bp.tres", 10), 5); // clamped to 30
        assert_eq!(stack.total_rounds(), 30);
        assert_eq!(stack.remaining_room(), 0);

        // Top 15 rounds (index 0..14) are BP; bottom 15 (index 15..29) are PS.
        assert_eq!(stack.get_bullet_at_position(0), Some("res://ammo_bp.tres"));
        assert_eq!(stack.get_bullet_at_position(14), Some("res://ammo_bp.tres"));
        assert_eq!(stack.get_bullet_at_position(15), Some("res://ammo_ps.tres"));
        assert_eq!(stack.get_bullet_at_position(29), Some("res://ammo_ps.tres"));
        assert_eq!(stack.get_bullet_at_position(30), None);

        for _ in 0..15 {
            assert_eq!(
                stack.pop_top_round().as_deref(),
                Some("res://ammo_bp.tres")
            );
        }
        assert_eq!(
            stack.pop_top_round().as_deref(),
            Some("res://ammo_ps.tres")
        );
        assert_eq!(stack.total_rounds(), 14);
    }
}
