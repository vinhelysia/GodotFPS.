using System.Collections.Generic;
using Godot;

namespace Cogito.Inventory;

// One atomic item move between two locations. A "location" is the same
// { owner, index } Dictionary the inventory UI already uses:
//   - owner: CogitoInventory -> index is a grid slot index (int)
//   - owner: CogitoEquipment -> index is an equipment slot id (StringName)
//
// CanMove only reads live data and works on shallow preview copies, so a rejected
// move leaves both locations untouched. Move validates first, then commits while
// owner/slot signals are blocked, and only publishes inventory/equipment updates
// after the whole swap/merge has landed. A commit that fails part-way restores
// both sides before it returns false.
public partial class InventoryMoveTransaction : RefCounted
{
    private static readonly StringName ClassCogitoInventory = new("CogitoInventory");
    private static readonly StringName ClassCogitoEquipment = new("CogitoEquipment");
    private static readonly StringName ClassAttachmentEquipment = new("AttachmentEquipment");

    private static readonly StringName PropInventorySlots = new("inventory_slots");
    private static readonly StringName PropInventoryItem = new("inventory_item");
    private static readonly StringName PropQuantity = new("quantity");
    private static readonly StringName PropOriginIndex = new("origin_index");
    private static readonly StringName PropIsRotated = new("is_rotated");
    private static readonly StringName PropContents = new("contents");
    private static readonly StringName PropIsContainerContents = new("is_container_contents");
    private static readonly StringName PropOwner = new("owner");
    private static readonly StringName PropIsBeingWielded = new("is_being_wielded");
    private static readonly StringName PropWeaponItem = new("weapon_item");
    private static readonly StringName PropInventory = new("inventory");
    private static readonly StringName PropCurrentPlayerNode = new("_current_player_node");
    private static readonly StringName PropPlayerInteractionComponent = new("player_interaction_component");
    private static readonly StringName PropEquippedWieldableItem = new("equipped_wieldable_item");

    private static readonly StringName MethodHasAmbiguousContainerQuantity = new("has_ambiguous_container_quantity");
    private static readonly StringName MethodIsContainer = new("is_container");
    private static readonly StringName MethodCanFullyMergeWith = new("can_fully_merge_with");
    private static readonly StringName MethodFullyMergeWith = new("fully_merge_with");
    private static readonly StringName MethodIsEnoughSpace = new("is_enough_space");
    private static readonly StringName MethodEnsureContents = new("ensure_contents");
    private static readonly StringName MethodGetEquipped = new("get_equipped");
    private static readonly StringName MethodCanEquip = new("can_equip");
    private static readonly StringName MethodEquip = new("equip");
    private static readonly StringName MethodUnequip = new("unequip");

    private static readonly StringName SignalStackHasChanged = new("stack_has_changed");
    private static readonly StringName SignalChangedSlot = new("changed_slot");
    private static readonly StringName SignalInventoryUpdated = new("inventory_updated");

    private static readonly StringName NodeCogitoSceneManager = new("CogitoSceneManager");

    private enum OwnerKind
    {
        Inventory,
        Equipment,
    }

    private sealed class Location
    {
        public OwnerKind Kind;
        public Resource Owner = null!;
        public int GridIndex;
        public StringName SlotId = new("");
    }

    private readonly struct Analysis
    {
        public static readonly Analysis Invalid = new(false, false, null);

        public readonly bool Valid;
        public readonly bool Merge;
        public readonly Resource? Displaced;

        public Analysis(bool valid, bool merge, Resource? displaced)
        {
            Valid = valid;
            Merge = merge;
            Displaced = displaced;
        }
    }

    // Snake_case instance wrappers for GDScript callers (inventory_move.gd facade).
    public bool can_move(
        Godot.Collections.Dictionary source,
        Godot.Collections.Dictionary target,
        Resource? slot,
        bool rotated
    ) => CanMove(source, target, slot, rotated);

    public bool move(
        Godot.Collections.Dictionary source,
        Godot.Collections.Dictionary target,
        Resource? slot,
        bool rotated,
        Node? host
    ) => Move(source, target, slot, rotated, host);

    // Public entry points ----------------------------------------------------

    public static bool CanMove(
        Godot.Collections.Dictionary source,
        Godot.Collections.Dictionary target,
        Resource? slot,
        bool rotated
    )
    {
        return Analyze(ParseLocation(source), ParseLocation(target), slot, rotated).Valid;
    }

    public static bool Move(
        Godot.Collections.Dictionary source,
        Godot.Collections.Dictionary target,
        Resource? slot,
        bool rotated,
        Node? host = null
    )
    {
        Location? sourceLocation = ParseLocation(source);
        Location? targetLocation = ParseLocation(target);
        Analysis analysis = Analyze(sourceLocation, targetLocation, slot, rotated);
        if (!analysis.Valid || sourceLocation is null || targetLocation is null || slot is null)
            return false;

        Resource? displaced = analysis.Displaced;
        List<(GodotObject Object, bool WasBlocking)> blocked = BlockSignals(sourceLocation, targetLocation, slot, displaced);
        bool success;
        try
        {
            success = analysis.Merge
                ? CommitMerge(sourceLocation, slot, displaced)
                : CommitSwap(sourceLocation, targetLocation, slot, rotated, displaced, host);
        }
        finally
        {
            RestoreSignalBlocking(blocked);
        }

        // A failed commit rolled itself back, so its old state is already what the
        // UI is showing and nothing needs to be republished.
        if (success)
            Publish(sourceLocation, targetLocation, analysis.Merge ? displaced : null);
        return success;
    }

    // Validation -------------------------------------------------------------

    private static Analysis Analyze(Location? source, Location? target, Resource? slot, bool rotated)
    {
        if (source is null || target is null || slot is null)
            return Analysis.Invalid;

        if (GetResource(slot, PropInventoryItem) is null
            || GetInt(slot, PropQuantity, 0) <= 0
            || slot.Call(MethodHasAmbiguousContainerQuantity).AsBool())
            return Analysis.Invalid;

        if (IsWielded(slot))
            return Analysis.Invalid;

        // The UI can only move the item that really sits at the source location.
        if (!SourceMatches(source, slot))
            return Analysis.Invalid;

        // Same origin + same orientation changes nothing. Rotating in place is a
        // real move, so only the exact no-op is rejected here.
        if (SameLocation(source, target) && GetBool(slot, PropIsRotated) == rotated)
            return Analysis.Invalid;

        return target.Kind == OwnerKind.Inventory
            ? AnalyzeInventoryTarget(source, target, slot, rotated)
            : AnalyzeEquipmentTarget(source, target, slot, rotated);
    }

    private static Analysis AnalyzeInventoryTarget(Location source, Location target, Resource slot, bool rotated)
    {
        Resource targetInventory = target.Owner;
        int targetIndex = target.GridIndex;
        Godot.Collections.Array targetSlots = GetSlots(targetInventory);
        if (targetIndex < 0 || targetIndex >= targetSlots.Count)
            return Analysis.Invalid;

        Resource? slotAtTarget = AsResource(targetSlots[targetIndex]);
        // Hovering the source's own cells is not an obstacle: the item may shift
        // into its own footprint or rotate in place. The preview below clears the
        // source before asking the fit rule, so treat this cell as empty.
        if (Same(slotAtTarget, slot))
            slotAtTarget = null;

        // Stacking does not need a footprint check: the source stack disappears into
        // the target stack, so only the merge rule and the wielded guard apply.
        if (slotAtTarget is not null && slotAtTarget.Call(MethodCanFullyMergeWith, slot).AsBool())
        {
            if (IsWielded(slotAtTarget))
                return Analysis.Invalid;
            return new Analysis(true, true, slotAtTarget);
        }

        // A backpack grid may never receive another container, and no bag may ever be
        // dropped into its own child grid (which would make it its own parent).
        if (GetBool(targetInventory, PropIsContainerContents) && IsContainer(slot))
            return Analysis.Invalid;
        if (Same(targetInventory, GetResource(slot, PropContents)))
            return Analysis.Invalid;

        Resource preview = PreviewInventory(targetInventory);
        // Same-grid moves overlap their own old cells, so clear the source from the
        // preview before asking the real fit rule.
        if (Same(source.Owner, target.Owner))
            InventoryGridRules.NullOutSlots(preview, slot);

        Resource movedPreview = PreviewSlot(slot, rotated, targetIndex);
        if (!preview.Call(MethodIsEnoughSpace, movedPreview, targetIndex, false).AsBool())
            return Analysis.Invalid;

        Resource? displaced = InventoryGridRules.GetItemToSwap(preview, movedPreview, targetIndex);
        if (Same(displaced, slot))
            return Analysis.Invalid;
        if (displaced is not null)
        {
            if (IsWielded(displaced))
                return Analysis.Invalid;
            // A swap has to be legal in both directions. The outgoing item must fit
            // back into the source, otherwise one item would be left in the cursor.
            if (!CanPlaceAtSource(source, target, slot, displaced, rotated))
                return Analysis.Invalid;
        }

        return new Analysis(true, false, displaced);
    }

    private static Analysis AnalyzeEquipmentTarget(Location source, Location target, Resource slot, bool rotated)
    {
        Resource targetEquipment = target.Owner;
        if (!EquipmentCanReceive(targetEquipment, target.SlotId, slot))
            return Analysis.Invalid;

        Resource? displaced = GetEquipped(targetEquipment, target.SlotId);
        if (Same(displaced, slot))
            return Analysis.Invalid;
        if (displaced is not null)
        {
            if (IsWielded(displaced))
                return Analysis.Invalid;
            if (!CanPlaceAtSource(source, target, slot, displaced, rotated))
                return Analysis.Invalid;
        }

        return new Analysis(true, false, displaced);
    }

    // True when `displaced` can go back to the source after `slot` has moved to the
    // target. Same-grid swaps have to reserve the moved item's new cells in the
    // source preview first.
    private static bool CanPlaceAtSource(Location source, Location target, Resource slot, Resource? displaced, bool rotated)
    {
        if (displaced is null)
            return true;
        if (IsWielded(displaced))
            return false;

        if (source.Kind == OwnerKind.Equipment)
            return EquipmentCanReceive(source.Owner, source.SlotId, displaced);

        Resource sourceInventory = source.Owner;
        if (GetBool(sourceInventory, PropIsContainerContents) && IsContainer(displaced))
            return false;
        // Swapping a bag back into its own child grid is the same nesting error from
        // the other direction, so reject it before anything is removed.
        if (Same(sourceInventory, GetResource(displaced, PropContents)))
            return false;

        Resource preview = PreviewInventory(sourceInventory);
        InventoryGridRules.NullOutSlots(preview, slot);
        // Only the same grid needs the outgoing item's old cells cleared and the
        // moved item pre-placed; a cross-grid source stays empty until the commit.
        if (Same(target.Owner, source.Owner))
        {
            int targetIndex = target.GridIndex;
            InventoryGridRules.NullOutSlots(preview, displaced);
            Resource movedPreview = PreviewSlot(slot, rotated, targetIndex);
            Godot.Collections.Array previewSlots = GetSlots(preview);
            if (targetIndex >= 0 && targetIndex < previewSlots.Count)
                previewSlots[targetIndex] = movedPreview;
            InventoryGridRules.AddAdjacentSlots(preview, targetIndex);
        }

        // pickup = true: the outgoing item may not overlap anything left behind.
        return preview.Call(MethodIsEnoughSpace, displaced, source.GridIndex, true).AsBool();
    }

    private static bool EquipmentCanReceive(Resource? equipment, StringName slotId, Resource? slot)
    {
        if (equipment is null || slot is null || GetResource(slot, PropInventoryItem) is null)
            return false;

        if (IsScriptClass(equipment, ClassAttachmentEquipment))
        {
            // Attachments are single objects, and a weapon being held cannot be modded.
            if (GetInt(slot, PropQuantity, 0) != 1)
                return false;
            if (IsWieldedItem(GetResource(equipment, PropWeaponItem)))
                return false;
        }

        return equipment.Call(MethodCanEquip, slotId, slot).AsBool();
    }

    // Commit -----------------------------------------------------------------

    private static bool CommitMerge(Location source, Resource slot, Resource? targetSlot)
    {
        if (targetSlot is null)
            return false;

        int quantityBefore = GetInt(targetSlot, PropQuantity, 0);
        targetSlot.Call(MethodFullyMergeWith, slot);
        if (RemoveSourceSlot(source, slot) is null)
        {
            targetSlot.Set(PropQuantity, quantityBefore);
            return false;
        }
        return true;
    }

    private static bool CommitSwap(
        Location source,
        Location target,
        Resource slot,
        bool rotated,
        Resource? displaced,
        Node? host
    )
    {
        bool originalRotation = GetBool(slot, PropIsRotated);
        Resource? moved = RemoveSourceSlot(source, slot);
        if (moved is null)
            return false;
        moved.Set(PropIsRotated, rotated);

        return target.Kind == OwnerKind.Inventory
            ? CommitIntoInventory(source, target, moved, displaced, originalRotation)
            : CommitIntoEquipment(source, target, moved, displaced, originalRotation, host);
    }

    private static bool CommitIntoInventory(
        Location source,
        Location target,
        Resource moved,
        Resource? displaced,
        bool originalRotation
    )
    {
        Resource targetInventory = target.Owner;
        int targetIndex = target.GridIndex;
        Godot.Collections.Array targetSlots = GetSlots(targetInventory);
        // Remember where the hovered item really started. The hovered cell can be
        // any cell of its footprint, so targetIndex is not its origin.
        int displacedOrigin = displaced is not null ? GetInt(displaced, PropOriginIndex, -1) : -1;
        // The moved bag's contents still point at the host it came from, which is
        // the host any item swapped back into that source equipment slot must keep.
        Node? sourceHost = ContentsHost(moved);

        // Take the outgoing item out first so the incoming footprint can reuse any
        // of its cells (a plain swap of two differently sized items).
        if (displaced is not null)
            InventoryGridRules.NullOutSlots(targetInventory, displaced);
        moved.Set(PropOriginIndex, targetIndex);
        targetSlots[targetIndex] = moved;
        InventoryGridRules.AddAdjacentSlots(targetInventory, targetIndex);

        if (displaced is not null && !PlaceBackAtSource(source, displaced, sourceHost))
        {
            // Roll back to the exact cells the swapped item occupied, not to the
            // hovered cell. A failed move must leave both stores as they were.
            InventoryGridRules.NullOutSlots(targetInventory, moved);
            if (displacedOrigin >= 0 && displacedOrigin < targetSlots.Count)
            {
                displaced.Set(PropOriginIndex, displacedOrigin);
                targetSlots[displacedOrigin] = displaced;
                InventoryGridRules.AddAdjacentSlots(targetInventory, displacedOrigin);
            }
            moved.Set(PropIsRotated, originalRotation);
            RestoreAtSource(source, moved, sourceHost);
            return false;
        }

        // The item now lives in this grid, so its contents grid follows that grid's
        // owner (player, corpse, stash...). Do not leave the previous host bound.
        BindContentsToHost(moved, GetHost(targetInventory));
        return true;
    }

    private static bool CommitIntoEquipment(
        Location source,
        Location target,
        Resource moved,
        Resource? displaced,
        bool originalRotation,
        Node? host
    )
    {
        Resource targetEquipment = target.Owner;
        StringName slotId = target.SlotId;
        // Captured before the target rebinds it: this is the host the source
        // equipment slot belongs to, so anything swapped back there must keep it.
        Node? sourceHost = ContentsHost(moved);
        // equip() returns whatever it displaced. Never ignore it: that return value
        // is the item that has to go back to the source.
        Resource? returned = AsResource(targetEquipment.Call(MethodEquip, slotId, moved));
        if (!EquipmentHolds(targetEquipment, slotId, moved))
        {
            moved.Set(PropIsRotated, originalRotation);
            RestoreAtSource(source, moved, sourceHost);
            return false;
        }

        // Equipment is a Resource with no owner of its own, so the UI passes the
        // host it already uses for that panel (the player, or the looted owner).
        BindContentsToHost(moved, host);

        Resource? outgoing = returned ?? displaced;
        if (outgoing is null)
            return true;

        if (!PlaceBackAtSource(source, outgoing, sourceHost))
        {
            // Put the target slot back the way it was, then restore the source item.
            targetEquipment.Call(MethodUnequip, slotId);
            Resource? restored = AsResource(targetEquipment.Call(MethodEquip, slotId, outgoing));
            if (restored is not null && !EquipmentHolds(targetEquipment, slotId, outgoing))
                GD.PushWarning("InventoryMove: target rollback could not restore the displaced item.");
            moved.Set(PropIsRotated, originalRotation);
            RestoreAtSource(source, moved, sourceHost);
            return false;
        }

        return true;
    }

    // Returns the slot that left the source, or null when the source no longer
    // holds the expected item. AttachmentEquipment hands back a fresh wrapper for
    // the detached attachment, so callers must use the return value.
    private static Resource? RemoveSourceSlot(Location source, Resource slot)
    {
        if (source.Kind == OwnerKind.Inventory)
        {
            InventoryGridRules.NullOutSlots(source.Owner, slot);
            return slot;
        }
        return AsResource(source.Owner.Call(MethodUnequip, source.SlotId));
    }

    private static bool PlaceBackAtSource(Location source, Resource slot, Node? sourceHost)
    {
        if (source.Kind == OwnerKind.Inventory)
        {
            slot.Set(PropOriginIndex, source.GridIndex);
            Godot.Collections.Array slots = GetSlots(source.Owner);
            slots[source.GridIndex] = slot;
            InventoryGridRules.AddAdjacentSlots(source.Owner, source.GridIndex);
            BindContentsToHost(slot, GetHost(source.Owner));
            return true;
        }

        // Equipment has no owner of its own. `sourceHost` is the host the moved
        // item came from (captured before the target rebound it); with no caller
        // hint, fall back to whatever host this slot's contents already had.
        Node? hostToBind = sourceHost ?? ContentsHost(slot);
        Resource? leftover = AsResource(source.Owner.Call(MethodEquip, source.SlotId, slot));
        if (leftover is null && EquipmentHolds(source.Owner, source.SlotId, slot))
        {
            BindContentsToHost(slot, hostToBind);
            return true;
        }
        return false;
    }

    // Best-effort rollback used only after an equip() unexpectedly rejected an
    // already-validated item.
    private static void RestoreAtSource(Location source, Resource slot, Node? sourceHost)
    {
        if (PlaceBackAtSource(source, slot, sourceHost))
            return;
        GD.PushWarning("InventoryMove: could not restore item to its source after a failed move.");
    }

    // Publishing -------------------------------------------------------------

    private static List<(GodotObject Object, bool WasBlocking)> BlockSignals(
        Location source,
        Location target,
        Resource slot,
        Resource? displaced
    )
    {
        List<(GodotObject Object, bool WasBlocking)> blocked = new();
        BlockObject(blocked, source.Owner);
        BlockObject(blocked, target.Owner);
        BlockObject(blocked, slot);
        BlockObject(blocked, displaced);
        // AttachmentEquipment mirrors a weapon's owner inventory and re-emits
        // inventory_updated from inside equip()/unequip(), so that grid has to be
        // blocked too or it would repaint mid-commit.
        BlockOwnerInventory(blocked, source);
        BlockOwnerInventory(blocked, target);
        return blocked;
    }

    private static void BlockOwnerInventory(List<(GodotObject Object, bool WasBlocking)> blocked, Location location)
    {
        if (location.Kind == OwnerKind.Inventory)
            return;
        Resource? mirrored = GetMirroredInventory(location.Owner);
        if (mirrored is not null)
            BlockObject(blocked, mirrored);
    }

    private static void BlockObject(List<(GodotObject Object, bool WasBlocking)> blocked, GodotObject? target)
    {
        if (target is null)
            return;
        foreach ((GodotObject known, bool _) in blocked)
        {
            if (Same(known, target))
                return;
        }
        blocked.Add((target, target.IsBlockingSignals()));
        target.SetBlockSignals(true);
    }

    private static void RestoreSignalBlocking(List<(GodotObject Object, bool WasBlocking)> blocked)
    {
        foreach ((GodotObject target, bool wasBlocking) in blocked)
        {
            if (IsInstanceValid(target))
                target.SetBlockSignals(wasBlocking);
        }
    }

    private static void Publish(Location source, Location target, Resource? changedStack)
    {
        List<Resource> inventories = new();
        List<(Resource Owner, List<StringName> SlotIds)> equipmentSlots = new();
        CollectPublishTargets(source, inventories, equipmentSlots);
        CollectPublishTargets(target, inventories, equipmentSlots);

        // A merge changed a stack's quantity while its slot signal was blocked.
        if (changedStack is not null && IsInstanceValid(changedStack) && !changedStack.IsBlockingSignals())
            changedStack.EmitSignal(SignalStackHasChanged);

        // Equipment first: quickslot/equipment consumers can reconcile before the
        // grids repaint.
        foreach ((Resource equipment, List<StringName> slotIds) in equipmentSlots)
        {
            if (!IsInstanceValid(equipment) || equipment.IsBlockingSignals())
                continue;
            foreach (StringName slotId in slotIds)
                equipment.EmitSignal(SignalChangedSlot, slotId);
        }
        foreach (Resource inventory in inventories)
        {
            if (IsInstanceValid(inventory) && !inventory.IsBlockingSignals())
                inventory.EmitSignal(SignalInventoryUpdated, inventory);
        }
    }

    private static void CollectPublishTargets(
        Location location,
        List<Resource> inventories,
        List<(Resource Owner, List<StringName> SlotIds)> equipmentSlots
    )
    {
        if (location.Kind == OwnerKind.Inventory)
        {
            AddUnique(inventories, location.Owner);
            return;
        }

        List<StringName>? slotIds = null;
        foreach ((Resource known, List<StringName> ids) in equipmentSlots)
        {
            if (Same(known, location.Owner))
            {
                slotIds = ids;
                break;
            }
        }
        if (slotIds is null)
        {
            slotIds = new List<StringName>();
            equipmentSlots.Add((location.Owner, slotIds));
        }
        if (!slotIds.Contains(location.SlotId))
            slotIds.Add(location.SlotId);

        // AttachmentEquipment also mirrors its weapon's owner inventory (pockets).
        Resource? mirrored = GetMirroredInventory(location.Owner);
        if (mirrored is not null)
            AddUnique(inventories, mirrored);
    }

    private static void AddUnique(List<Resource> list, Resource item)
    {
        foreach (Resource known in list)
        {
            if (Same(known, item))
                return;
        }
        list.Add(item);
    }

    // Small helpers ----------------------------------------------------------

    private static Location? ParseLocation(Godot.Collections.Dictionary? location)
    {
        if (location is null || location.Count == 0 || !location.ContainsKey("owner") || !location.ContainsKey("index"))
            return null;

        Variant ownerVariant = location["owner"];
        if (ownerVariant.VariantType != Variant.Type.Object)
            return null;
        if (ownerVariant.AsGodotObject() is not Resource owner || !IsInstanceValid(owner))
            return null;

        Variant index = location["index"];
        if (IsScriptClass(owner, ClassCogitoInventory))
        {
            if (index.VariantType != Variant.Type.Int)
                return null;
            return new Location { Kind = OwnerKind.Inventory, Owner = owner, GridIndex = (int)index.AsInt64() };
        }

        if (IsScriptClass(owner, ClassCogitoEquipment))
        {
            if (index.VariantType != Variant.Type.String && index.VariantType != Variant.Type.StringName)
                return null;
            return new Location { Kind = OwnerKind.Equipment, Owner = owner, SlotId = index.AsStringName() };
        }

        return null;
    }

    private static bool SameLocation(Location a, Location b)
    {
        if (a.Kind != b.Kind || !Same(a.Owner, b.Owner))
            return false;
        return a.Kind == OwnerKind.Inventory ? a.GridIndex == b.GridIndex : a.SlotId == b.SlotId;
    }

    private static bool SourceMatches(Location source, Resource slot)
    {
        if (source.Kind == OwnerKind.Inventory)
        {
            Godot.Collections.Array slots = GetSlots(source.Owner);
            if (source.GridIndex < 0 || source.GridIndex >= slots.Count)
                return false;
            if (GetInt(slot, PropOriginIndex, -1) != source.GridIndex)
                return false;
            return Same(AsResource(slots[source.GridIndex]), slot);
        }
        return Same(GetEquipped(source.Owner, source.SlotId), slot);
    }

    private static bool IsWielded(Resource? slot)
    {
        if (slot is null)
            return false;
        return IsWieldedItem(GetResource(slot, PropInventoryItem));
    }

    private static bool IsWieldedItem(Resource? item)
    {
        if (item is null)
            return false;
        if (GetBool(item, PropIsBeingWielded))
            return true;

        Node? player = GetCurrentPlayer();
        if (player is null)
            return false;

        Variant interactionVariant = player.Get(PropPlayerInteractionComponent);
        if (interactionVariant.VariantType != Variant.Type.Object)
            return false;
        GodotObject? interaction = interactionVariant.AsGodotObject();
        if (interaction is null || !IsInstanceValid(interaction))
            return false;

        Variant equipped = interaction.Get(PropEquippedWieldableItem);
        if (equipped.VariantType != Variant.Type.Object)
            return false;
        return Same(equipped.AsGodotObject(), item);
    }

    private static Node? GetCurrentPlayer()
    {
        if (Engine.GetMainLoop() is not SceneTree tree)
            return null;
        Node? manager = tree.Root.GetNodeOrNull(new NodePath(NodeCogitoSceneManager));
        if (manager is null)
            return null;
        Variant player = manager.Get(PropCurrentPlayerNode);
        if (player.VariantType != Variant.Type.Object)
            return null;
        Node? node = player.AsGodotObject() as Node;
        return node is not null && IsInstanceValid(node) ? node : null;
    }

    private static bool EquipmentHolds(Resource equipment, StringName slotId, Resource? slot)
    {
        Resource? equipped = GetEquipped(equipment, slotId);
        if (equipped is null || slot is null)
            return false;
        // AttachmentEquipment returns a fresh wrapper after a rebuild, so compare
        // the underlying attachment item; every other equipment stores the slot
        // instance itself.
        if (IsScriptClass(equipment, ClassAttachmentEquipment))
            return Same(GetResource(equipped, PropInventoryItem), GetResource(slot, PropInventoryItem));
        return Same(equipped, slot);
    }

    private static Resource? GetEquipped(Resource equipment, StringName slotId)
    {
        return AsResource(equipment.Call(MethodGetEquipped, slotId));
    }

    // A moved container keeps its contents grid, but that grid now belongs to the
    // node that owns its new container. Never leave the previous host bound.
    private static void BindContentsToHost(Resource? slot, Node? host)
    {
        if (slot is null || !IsContainer(slot))
            return;
        Resource? contents = AsResource(slot.Call(MethodEnsureContents, ToVariant(host)));
        contents?.Set(PropOwner, ToVariant(host));
    }

    // Host a bag's contents grid is bound to, or null when it is not a bag or has
    // no grid yet. Captured before a target rebinds it, so the opposite side of a
    // swap can keep the host it really belongs to.
    private static Node? ContentsHost(Resource? slot)
    {
        if (slot is null || !IsContainer(slot))
            return null;
        Resource? contents = GetResource(slot, PropContents);
        return contents is null ? null : GetHost(contents);
    }

    private static Node? GetHost(Resource inventory)
    {
        Variant owner = inventory.Get(PropOwner);
        if (owner.VariantType != Variant.Type.Object)
            return null;
        Node? node = owner.AsGodotObject() as Node;
        return node is not null && IsInstanceValid(node) ? node : null;
    }

    private static Resource? GetMirroredInventory(Resource equipment)
    {
        Variant mirrored = equipment.Get(PropInventory);
        if (mirrored.VariantType != Variant.Type.Object)
            return null;
        Resource? inventory = mirrored.AsGodotObject() as Resource;
        if (inventory is null || !IsInstanceValid(inventory) || !IsScriptClass(inventory, ClassCogitoInventory))
            return null;
        return inventory;
    }

    private static Resource PreviewInventory(Resource inventory)
    {
        Resource preview = inventory.Duplicate(false);
        preview.Set(PropInventorySlots, GetSlots(inventory).Duplicate());
        return preview;
    }

    private static Resource PreviewSlot(Resource slot, bool rotated, int index)
    {
        Resource preview = slot.Duplicate(false);
        preview.Set(PropIsRotated, rotated);
        preview.Set(PropOriginIndex, index);
        return preview;
    }

    private static Godot.Collections.Array GetSlots(Resource inventory)
    {
        return inventory.Get(PropInventorySlots).AsGodotArray();
    }

    private static bool IsContainer(Resource slot)
    {
        return slot.Call(MethodIsContainer).AsBool();
    }

    private static Resource? AsResource(Variant value)
    {
        return value.VariantType == Variant.Type.Object ? value.AsGodotObject() as Resource : null;
    }

    private static Resource? GetResource(GodotObject owner, StringName property)
    {
        return AsResource(owner.Get(property));
    }

    private static bool GetBool(GodotObject owner, StringName property)
    {
        Variant value = owner.Get(property);
        return value.VariantType == Variant.Type.Bool && value.AsBool();
    }

    private static int GetInt(GodotObject owner, StringName property, int fallback)
    {
        Variant value = owner.Get(property);
        return value.VariantType switch
        {
            Variant.Type.Int => (int)value.AsInt64(),
            Variant.Type.Float => (int)value.AsDouble(),
            _ => fallback,
        };
    }

    private static Variant ToVariant(GodotObject? value)
    {
        return value is null ? default : (Variant)value;
    }

    private static bool Same(GodotObject? a, GodotObject? b)
    {
        return a is not null && b is not null && a.GetInstanceId() == b.GetInstanceId();
    }

    private static bool IsScriptClass(GodotObject? obj, StringName targetName)
    {
        if (obj is null || !IsInstanceValid(obj))
            return false;

        Script? script = obj.GetScript().AsGodotObject() as Script;
        while (script is not null)
        {
            if (script.GetGlobalName() == targetName)
                return true;
            script = script.GetBaseScript();
        }
        return false;
    }
}
