using System;
using System.Collections.Generic;
using Godot;

namespace Cogito.Inventory;

// Pure footprint, pocket boundary, swap detection, stack-fit preview, and
// auto-equip target rules shared by CogitoInventory, PocketInventory, and
// InventoryMove while serialized Resource scripts remain in GDScript.
[GlobalClass]
public partial class InventoryGridRules : RefCounted
{
    private static readonly StringName ClassWieldableItemPd = new("WieldableItemPD");
    private static readonly StringName ClassGearItemPd = new("GearItemPD");

    private static readonly StringName PropGrid = new("grid");
    private static readonly StringName PropInventorySize = new("inventory_size");
    private static readonly StringName PropInventorySlots = new("inventory_slots");
    private static readonly StringName PropIsContainerContents = new("is_container_contents");
    private static readonly StringName PropInventoryItem = new("inventory_item");
    private static readonly StringName PropItemSize = new("item_size");
    private static readonly StringName PropIsRotated = new("is_rotated");
    private static readonly StringName PropOriginIndex = new("origin_index");
    private static readonly StringName PropQuantity = new("quantity");
    private static readonly StringName PropStackSize = new("stack_size");
    private static readonly StringName PropOwner = new("owner");
    private static readonly StringName PropWeaponSlot = new("weapon_slot");
    private static readonly StringName PropGearSlot = new("gear_slot");

    private static readonly StringName MethodHasAmbiguousContainerQuantity = new("has_ambiguous_container_quantity");
    private static readonly StringName MethodIsContainer = new("is_container");
    private static readonly StringName MethodCanMergeWith = new("can_merge_with");
    private static readonly StringName MethodCanStack = new("can_stack");
    private static readonly StringName MethodIsSameItem = new("is_same_item");
    private static readonly StringName MethodIsEnoughSpace = new("is_enough_space");
    private static readonly StringName MethodCanPickUpSlotData = new("can_pick_up_slot_data");
    private static readonly StringName MethodGetEquipped = new("get_equipped");
    private static readonly StringName MethodDuplicate = new("duplicate");

    private static readonly StringName SlotPrimary1 = new("primary_1");
    private static readonly StringName SlotPrimary2 = new("primary_2");
    private static readonly StringName SlotHolster = new("holster");
    private static readonly StringName SlotMelee = new("melee");
    private static readonly StringName SlotBodyArmor = new("body_armor");
    private static readonly StringName SlotHelmet = new("helmet");
    private static readonly StringName SlotEyewear = new("eyewear");
    private static readonly StringName SlotFaceCover = new("face_cover");
    private static readonly StringName SlotEarpiece = new("earpiece");
    private static readonly StringName SlotBackpack = new("backpack");
    private static readonly StringName SlotEmpty = new("");

    // Snake_case instance wrappers for GDScript delegation.
    public Vector2I get_effective_size(Resource? slotData, bool grid) =>
        GetEffectiveSize(slotData, grid);

    public bool crosses_pocket_boundary(
        Vector2I inventorySize,
        Vector2I pocketSize,
        int toPlaceIndex,
        Vector2I effectiveSize
    ) => CrossesPocketBoundary(inventorySize, pocketSize, toPlaceIndex, effectiveSize);

    public bool is_enough_space(Resource? inventory, Resource? grabbedSlotData, int toPlaceIndex, bool pickup) =>
        IsEnoughSpace(inventory, grabbedSlotData, toPlaceIndex, pickup);

    public bool is_enough_pocket_space(
        Resource? inventory,
        Resource? grabbedSlotData,
        int toPlaceIndex,
        bool pickup,
        Vector2I pocketSize
    ) => IsEnoughPocketSpace(inventory, grabbedSlotData, toPlaceIndex, pickup, pocketSize);

    public Resource? get_item_to_swap(Resource? inventory, Resource? grabbedSlotData, int toPlaceIndex) =>
        GetItemToSwap(inventory, grabbedSlotData, toPlaceIndex);

    public void add_adjacent_slots(Resource? inventory, int index) =>
        AddAdjacentSlots(inventory, index);

    public void null_out_slots(Resource? inventory, Resource? slotData) =>
        NullOutSlots(inventory, slotData);

    public bool can_pick_up_slot_data(Resource? inventory, Resource? slotData) =>
        CanPickUpSlotData(inventory, slotData);

    public bool can_place_combined_result(Resource? inventory, Resource? result, Resource? target) =>
        CanPlaceCombinedResult(inventory, result, target);

    public StringName resolve_auto_equip_slot(Resource? equipment, Resource? slotData) =>
        ResolveAutoEquipSlot(equipment, slotData);

    public bool can_pick_up_into_pockets(
        Resource? pocketInventory,
        Resource? slotData,
        Resource? equipment,
        Resource? backpackContents
    ) => CanPickUpIntoPockets(pocketInventory, slotData, equipment, backpackContents);

    public static Vector2I GetEffectiveSize(Resource? slotData, bool grid)
    {
        if (!grid || slotData is null)
            return Vector2I.One;

        Resource? item = slotData.Get(PropInventoryItem).AsGodotObject() as Resource;
        if (item is null)
            return Vector2I.One;

        Variant itemSizeVar = item.Get(PropItemSize);
        Vector2I size = itemSizeVar.VariantType switch
        {
            Variant.Type.Vector2 => new Vector2I((int)itemSizeVar.AsVector2().X, (int)itemSizeVar.AsVector2().Y),
            Variant.Type.Vector2I => itemSizeVar.AsVector2I(),
            _ => Vector2I.One,
        };

        bool isRotated = VariantToBool(slotData.Get(PropIsRotated), false);
        return isRotated ? new Vector2I(size.Y, size.X) : size;
    }

    public static bool CrossesPocketBoundary(
        Vector2I inventorySize,
        Vector2I pocketSize,
        int toPlaceIndex,
        Vector2I effectiveSize
    )
    {
        if (inventorySize.X <= 0 || pocketSize.X <= 0 || toPlaceIndex < 0 || effectiveSize.X <= 0)
            return false;

        int toPlaceX = toPlaceIndex % inventorySize.X;
        return toPlaceX < pocketSize.X && (toPlaceX + effectiveSize.X - 1) >= pocketSize.X;
    }

    public static void NullOutSlots(Resource? inventory, Resource? slotData)
    {
        if (inventory is null || slotData is null)
            return;

        // Equipment/quickslot sentinels use negative origin_index — never wipe grid cells with those.
        int originIndex = VariantToInt(slotData.Get(PropOriginIndex), -1);
        if (originIndex < 0)
            return;

        bool grid = VariantToBool(inventory.Get(PropGrid), false);
        Vector2I inventorySize = VariantToVector2I(inventory.Get(PropInventorySize));
        Godot.Collections.Array? slots = inventory.Get(PropInventorySlots).AsGodotArray();
        if (slots is null)
            return;

        Vector2I size = GetEffectiveSize(slotData, grid);
        for (int x = 0; x < size.X; x++)
        {
            for (int y = 0; y < size.Y; y++)
            {
                int idx = originIndex + x + (y * inventorySize.X);
                if (idx >= 0 && idx < slots.Count)
                    slots[idx] = default;
            }
        }
    }

    public static void AddAdjacentSlots(Resource? inventory, int index)
    {
        if (inventory is null)
            return;

        if (!VariantToBool(inventory.Get(PropGrid), false))
            return;

        Godot.Collections.Array? slots = inventory.Get(PropInventorySlots).AsGodotArray();
        if (slots is null || index < 0 || index >= slots.Count)
            return;

        Resource? slot = slots[index].AsGodotObject() as Resource;
        if (slot is null)
            return;

        Vector2I inventorySize = VariantToVector2I(inventory.Get(PropInventorySize));
        Vector2I size = GetEffectiveSize(slot, true);
        for (int x = 0; x < size.X; x++)
        {
            for (int y = 0; y < size.Y; y++)
            {
                int idx = index + x + (y * inventorySize.X);
                if (idx >= 0 && idx < slots.Count)
                    slots[idx] = slot;
            }
        }
    }

    public static bool IsEnoughPocketSpace(
        Resource? inventory,
        Resource? grabbedSlotData,
        int toPlaceIndex,
        bool pickup,
        Vector2I pocketSize
    )
    {
        if (inventory is null || grabbedSlotData is null)
            return false;

        Vector2I inventorySize = VariantToVector2I(inventory.Get(PropInventorySize));
        Godot.Collections.Array? slots = inventory.Get(PropInventorySlots).AsGodotArray();
        if (slots is null || inventorySize.X <= 0 || toPlaceIndex < 0 || toPlaceIndex >= slots.Count)
            return false;

        bool grid = VariantToBool(inventory.Get(PropGrid), false);
        Vector2I size = GetEffectiveSize(grabbedSlotData, grid);
        if (CrossesPocketBoundary(inventorySize, pocketSize, toPlaceIndex, size))
            return false;

        return IsEnoughSpace(inventory, grabbedSlotData, toPlaceIndex, pickup);
    }

    public static bool IsEnoughSpace(Resource? inventory, Resource? grabbedSlotData, int toPlaceIndex, bool pickup)
    {
        if (inventory is null || grabbedSlotData is null)
            return false;

        Vector2I inventorySize = VariantToVector2I(inventory.Get(PropInventorySize));
        if (inventorySize.X <= 0)
            return false;

        if (grabbedSlotData.Call(MethodHasAmbiguousContainerQuantity).AsBool())
            return false;

        bool isContainerContents = VariantToBool(inventory.Get(PropIsContainerContents), false);
        if (isContainerContents && grabbedSlotData.Call(MethodIsContainer).AsBool())
            return false;

        Godot.Collections.Array? slots = inventory.Get(PropInventorySlots).AsGodotArray();
        if (slots is null || toPlaceIndex < 0 || toPlaceIndex >= slots.Count)
            return false;

        bool grid = VariantToBool(inventory.Get(PropGrid), false);
        Vector2I size = GetEffectiveSize(grabbedSlotData, grid);
        if (size.X <= 0 || size.Y <= 0)
            return false;

        if (toPlaceIndex + (size.X - 1) + ((size.Y - 1) * inventorySize.X) >= slots.Count)
            return false;

        int rightEdge = toPlaceIndex + size.X - 1;
        if ((toPlaceIndex / inventorySize.X) != (rightEdge / inventorySize.X))
            return false;

        int swapOrigin = -1;
        for (int x = 0; x < size.X; x++)
        {
            for (int y = 0; y < size.Y; y++)
            {
                int idx = toPlaceIndex + x + (y * inventorySize.X);
                if (idx < 0 || idx >= slots.Count)
                    return false;

                Resource? adjItem = slots[idx].AsGodotObject() as Resource;
                if (adjItem is null)
                    continue;
                if (pickup)
                    return false;

                int adjOrigin = VariantToInt(adjItem.Get(PropOriginIndex), -1);
                if (swapOrigin == -1 && adjOrigin != -1)
                    swapOrigin = adjOrigin;
                else if (adjOrigin != swapOrigin && adjOrigin != -1)
                    return false;
            }
        }

        return true;
    }

    public static Resource? GetItemToSwap(Resource? inventory, Resource? grabbedSlotData, int toPlaceIndex)
    {
        if (inventory is null || grabbedSlotData is null)
            return null;

        Godot.Collections.Array? slots = inventory.Get(PropInventorySlots).AsGodotArray();
        if (slots is null || toPlaceIndex < 0 || toPlaceIndex >= slots.Count)
            return null;

        bool grid = VariantToBool(inventory.Get(PropGrid), false);
        Vector2I inventorySize = VariantToVector2I(inventory.Get(PropInventorySize));
        Vector2I size = GetEffectiveSize(grabbedSlotData, grid);

        for (int x = 0; x < size.X; x++)
        {
            for (int y = 0; y < size.Y; y++)
            {
                int idx = toPlaceIndex + x + (y * inventorySize.X);
                if (idx < 0 || idx >= slots.Count)
                    continue;

                Resource? adjItem = slots[idx].AsGodotObject() as Resource;
                if (adjItem is null)
                    continue;
                if (VariantToInt(adjItem.Get(PropOriginIndex), -1) != -1)
                    return adjItem;
            }
        }

        return null;
    }

    public static bool CanPickUpSlotData(Resource? inventory, Resource? slotData)
    {
        if (inventory is null || slotData is null)
            return false;

        Resource? item = slotData.Get(PropInventoryItem).AsGodotObject() as Resource;
        int quantity = VariantToInt(slotData.Get(PropQuantity), 0);
        if (item is null || quantity <= 0)
            return false;

        if (slotData.Call(MethodHasAmbiguousContainerQuantity).AsBool())
            return false;

        bool isContainerContents = VariantToBool(inventory.Get(PropIsContainerContents), false);
        if (isContainerContents && slotData.Call(MethodIsContainer).AsBool())
            return false;

        Godot.Collections.Array? slots = inventory.Get(PropInventorySlots).AsGodotArray();
        if (slots is null)
            return false;

        for (int index = 0; index < slots.Count; index++)
        {
            Resource? current = slots[index].AsGodotObject() as Resource;
            if (current is not null && current.Call(MethodCanMergeWith, slotData).AsBool())
                return true;
        }

        for (int index = 0; index < slots.Count; index++)
        {
            if (slots[index].AsGodotObject() is null && inventory.Call(MethodIsEnoughSpace, slotData, index, true).AsBool())
                return true;
        }

        return false;
    }

    public static bool CanPlaceCombinedResult(Resource? inventory, Resource? result, Resource? target)
    {
        if (inventory is null || result is null)
            return false;

        Resource? resultItem = result.Get(PropInventoryItem).AsGodotObject() as Resource;
        int resultQuantity = VariantToInt(result.Get(PropQuantity), 0);
        if (resultItem is null || resultQuantity <= 0)
            return false;

        Resource? preview = inventory.Call(MethodDuplicate, false).AsGodotObject() as Resource;
        if (preview is null)
            return false;

        Godot.Collections.Array? liveSlots = inventory.Get(PropInventorySlots).AsGodotArray();
        if (liveSlots is null)
            return false;

        Godot.Collections.Array previewSlots = liveSlots.Duplicate();
        preview.Set(PropInventorySlots, previewSlots);
        preview.Set(PropOwner, inventory.Get(PropOwner));
        NullOutSlots(preview, target);

        if (!result.Call(MethodCanStack).AsBool())
            return preview.Call(MethodCanPickUpSlotData, result).AsBool();

        int stackSize = VariantToInt(resultItem.Get(PropStackSize), 0);
        if (stackSize <= 0)
            return false;

        int remaining = resultQuantity;
        HashSet<ulong> seen = new();
        for (int index = 0; index < previewSlots.Count; index++)
        {
            Resource? slot = previewSlots[index].AsGodotObject() as Resource;
            if (slot is null || !seen.Add(slot.GetInstanceId()))
                continue;
            if (slot.Get(PropInventoryItem).AsGodotObject() is null)
                continue;

            if (slot.Call(MethodCanStack).AsBool() && slot.Call(MethodIsSameItem, result).AsBool())
            {
                int slotQty = VariantToInt(slot.Get(PropQuantity), 0);
                remaining -= Math.Max(0, stackSize - slotQty);
                if (remaining <= 0)
                    return true;
            }
        }

        for (int index = 0; index < previewSlots.Count; index++)
        {
            if (previewSlots[index].AsGodotObject() is null && preview.Call(MethodIsEnoughSpace, result, index, true).AsBool())
            {
                Resource? placed = result.Call(MethodDuplicate).AsGodotObject() as Resource;
                if (placed is null)
                    return false;

                placed.Set(PropOriginIndex, index);
                previewSlots[index] = placed;
                AddAdjacentSlots(preview, index);
                remaining -= stackSize;
                if (remaining <= 0)
                    return true;
            }
        }

        return false;
    }

    public static StringName ResolveAutoEquipSlot(Resource? equipment, Resource? slotData)
    {
        if (equipment is null || slotData is null)
            return SlotEmpty;

        Resource? item = slotData.Get(PropInventoryItem).AsGodotObject() as Resource;
        if (item is null)
            return SlotEmpty;

        if (IsScriptClass(item, ClassWieldableItemPd))
        {
            int weaponSlot = VariantToInt(item.Get(PropWeaponSlot), -1);
            if (weaponSlot == 0)
            {
                if (IsEquipSlotEmpty(equipment, SlotPrimary1))
                    return SlotPrimary1;
                if (IsEquipSlotEmpty(equipment, SlotPrimary2))
                    return SlotPrimary2;
            }
            else if (weaponSlot == 1 && IsEquipSlotEmpty(equipment, SlotHolster))
            {
                return SlotHolster;
            }
            else if (weaponSlot == 2 && IsEquipSlotEmpty(equipment, SlotMelee))
            {
                return SlotMelee;
            }
            return SlotEmpty;
        }

        if (IsScriptClass(item, ClassGearItemPd))
        {
            int gearSlot = VariantToInt(item.Get(PropGearSlot), -1);
            StringName gearSlotId = gearSlot switch
            {
                0 => SlotBodyArmor,
                1 => SlotHelmet,
                2 => SlotEyewear,
                3 => SlotFaceCover,
                4 => SlotEarpiece,
                5 => SlotBackpack,
                _ => SlotEmpty,
            };
            if (!gearSlotId.IsEmpty && IsEquipSlotEmpty(equipment, gearSlotId))
                return gearSlotId;
        }

        return SlotEmpty;
    }

    public static bool CanPickUpIntoPockets(
        Resource? pocketInventory,
        Resource? slotData,
        Resource? equipment,
        Resource? backpackContents
    )
    {
        if (pocketInventory is null || slotData is null)
            return false;

        if (slotData.Get(PropInventoryItem).AsGodotObject() is null || VariantToInt(slotData.Get(PropQuantity), 0) <= 0)
            return false;

        if (slotData.Call(MethodHasAmbiguousContainerQuantity).AsBool())
            return false;

        if (!ResolveAutoEquipSlot(equipment, slotData).IsEmpty)
            return true;

        if (CanPickUpSlotData(pocketInventory, slotData))
            return true;

        return backpackContents is not null && backpackContents.Call(MethodCanPickUpSlotData, slotData).AsBool();
    }

    private static bool IsEquipSlotEmpty(Resource equipment, StringName slotId)
    {
        return equipment.Call(MethodGetEquipped, slotId).AsGodotObject() is null;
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

    private static Vector2I VariantToVector2I(Variant value)
    {
        return value.VariantType switch
        {
            Variant.Type.Vector2I => value.AsVector2I(),
            Variant.Type.Vector2 => new Vector2I((int)value.AsVector2().X, (int)value.AsVector2().Y),
            _ => Vector2I.Zero,
        };
    }

    private static bool VariantToBool(Variant value, bool fallback)
    {
        return value.VariantType == Variant.Type.Bool ? value.AsBool() : fallback;
    }

    private static int VariantToInt(Variant value, int fallback)
    {
        return value.VariantType switch
        {
            Variant.Type.Int => (int)value.AsInt64(),
            Variant.Type.Float => (int)value.AsDouble(),
            _ => fallback,
        };
    }
}
