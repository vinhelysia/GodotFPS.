using System;
using Godot;

namespace Cogito.Inventory;

// Equipment slot matching, equip/unequip state updates, origin sentinels, and
// AttachmentEquipment rules shared by cogito_equipment.gd, AttachmentEquipment.gd,
// pocket_inventory.gd, and CogitoQuickslots.cs until serialized Resource classes
// cut over to C#.
public partial class EquipmentRules : RefCounted
{
    private static readonly StringName ClassWieldableItemPd = new("WieldableItemPD");
    private static readonly StringName ClassGearItemPd = new("GearItemPD");
    private static readonly StringName ClassAttachmentItemPd = new("AttachmentItemPD");

    private static readonly StringName PropSlots = new("slots");
    private static readonly StringName PropInventoryItem = new("inventory_item");
    private static readonly StringName PropQuantity = new("quantity");
    private static readonly StringName PropOriginIndex = new("origin_index");
    private static readonly StringName PropWeaponSlot = new("weapon_slot");
    private static readonly StringName PropGearSlot = new("gear_slot");
    private static readonly StringName PropIsBeingWielded = new("is_being_wielded");
    private static readonly StringName PropWeaponItem = new("weapon_item");
    private static readonly StringName PropInventory = new("inventory");
    private static readonly StringName PropPartSlots = new("part_slots");
    private static readonly StringName PropAttachmentSlot = new("attachment_slot");

    private static readonly StringName MethodHasAmbiguousContainerQuantity = new("has_ambiguous_container_quantity");
    private static readonly StringName MethodEnsureContents = new("ensure_contents");
    private static readonly StringName MethodCanEquip = new("can_equip");
    private static readonly StringName MethodGetEquipped = new("get_equipped");
    private static readonly StringName MethodPartAddresses = new("part_addresses");
    private static readonly StringName MethodGetPart = new("get_part");
    private static readonly StringName MethodGetAttachmentItem = new("get_attachment_item");
    private static readonly StringName MethodCanAttachPart = new("can_attach_part");
    private static readonly StringName MethodFits = new("fits");
    private static readonly StringName MethodAttachPart = new("attach_part");
    private static readonly StringName MethodTryAttach = new("try_attach");
    private static readonly StringName MethodDetachPart = new("detach_part");
    private static readonly StringName MethodDetach = new("detach");

    private static readonly StringName SignalChangedSlot = new("changed_slot");
    private static readonly StringName SignalInventoryUpdated = new("inventory_updated");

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

    private static readonly StringName[] AttachmentSlotIds =
    [
        new("optic"),
        new("muzzle"),
        new("grip"),
        new("stock"),
        new("magazine"),
    ];

    private static GDScript? _inventorySlotScript;

    // Snake_case instance wrappers for GDScript facade calls.
    public int resolve_origin_index(StringName slotId) => ResolveOriginIndex(slotId);

    public StringName resolve_slot_id_by_origin(int originIndex) => ResolveSlotIdByOrigin(originIndex);

    public int get_quickslot_index(StringName slotId) => GetQuickslotIndex(slotId);

    public bool can_equip(Resource? equipment, StringName slotId, Resource? slotData) =>
        CanEquip(equipment, slotId, slotData);

    public Resource? equip(Resource? equipment, StringName slotId, Resource? slotData) =>
        Equip(equipment, slotId, slotData);

    public Resource? unequip(Resource? equipment, StringName slotId) =>
        Unequip(equipment, slotId);

    public Resource? get_backpack_contents(Resource? equipment, Node? host) =>
        GetBackpackContents(equipment, host);

    public void rebuild_attachment_slots(Resource? attachmentEquipment) =>
        RebuildAttachmentSlots(attachmentEquipment);

    public bool can_equip_attachment(Resource? attachmentEquipment, StringName slotId, Resource? slotData) =>
        CanEquipAttachment(attachmentEquipment, slotId, slotData);

    public Resource? equip_attachment(Resource? attachmentEquipment, StringName slotId, Resource? slotData) =>
        EquipAttachment(attachmentEquipment, slotId, slotData);

    public Resource? unequip_attachment(Resource? attachmentEquipment, StringName slotId) =>
        UnequipAttachment(attachmentEquipment, slotId);

    public StringName compatible_attachment_address(Resource? attachmentEquipment, Resource? attachmentItem) =>
        CompatibleAttachmentAddress(attachmentEquipment, attachmentItem);

    public static int ResolveOriginIndex(StringName slotId)
    {
        if (slotId == SlotPrimary1)
            return -10;
        if (slotId == SlotPrimary2)
            return -11;
        if (slotId == SlotHolster)
            return -12;
        if (slotId == SlotMelee)
            return -13;
        return -1;
    }

    public static StringName ResolveSlotIdByOrigin(int originIndex)
    {
        return originIndex switch
        {
            -10 => SlotPrimary1,
            -11 => SlotPrimary2,
            -12 => SlotHolster,
            -13 => SlotMelee,
            _ => SlotEmpty,
        };
    }

    public static bool TryGetQuickslotIndex(StringName slotId, out int index)
    {
        int origin = ResolveOriginIndex(slotId);
        if (origin <= -10 && origin >= -13)
        {
            index = -10 - origin;
            return true;
        }
        index = -1;
        return false;
    }

    public static int GetQuickslotIndex(StringName slotId) =>
        TryGetQuickslotIndex(slotId, out int index) ? index : -1;

    public static bool CanEquip(Resource? equipment, StringName slotId, Resource? slotData)
    {
        if (equipment is null || slotData is null)
            return false;

        Resource? item = GetResource(slotData, PropInventoryItem);
        if (item is null)
            return false;

        // One equip slot holds one container instance; never absorb an ambiguous stack.
        if (slotData.Call(MethodHasAmbiguousContainerQuantity).AsBool())
            return false;

        Resource? equippedSlot = AsResource(equipment.Call(MethodGetEquipped, slotId));
        if (equippedSlot is not null)
        {
            Resource? equippedItem = GetResource(equippedSlot, PropInventoryItem);
            if (equippedItem is not null && GetBool(equippedItem, PropIsBeingWielded))
                return false;
        }

        if (slotId == SlotPrimary1 || slotId == SlotPrimary2)
            return IsScriptClass(item, ClassWieldableItemPd) && GetInt(item, PropWeaponSlot, -1) == 0;
        if (slotId == SlotHolster)
            return IsScriptClass(item, ClassWieldableItemPd) && GetInt(item, PropWeaponSlot, -1) == 1;
        if (slotId == SlotMelee)
            return IsScriptClass(item, ClassWieldableItemPd) && GetInt(item, PropWeaponSlot, -1) == 2;
        if (slotId == SlotBodyArmor)
            return IsScriptClass(item, ClassGearItemPd) && GetInt(item, PropGearSlot, -1) == 0;
        if (slotId == SlotHelmet)
            return IsScriptClass(item, ClassGearItemPd) && GetInt(item, PropGearSlot, -1) == 1;
        if (slotId == SlotEyewear)
            return IsScriptClass(item, ClassGearItemPd) && GetInt(item, PropGearSlot, -1) == 2;
        if (slotId == SlotFaceCover)
            return IsScriptClass(item, ClassGearItemPd) && GetInt(item, PropGearSlot, -1) == 3;
        if (slotId == SlotEarpiece)
            return IsScriptClass(item, ClassGearItemPd) && GetInt(item, PropGearSlot, -1) == 4;
        if (slotId == SlotBackpack)
            return IsScriptClass(item, ClassGearItemPd) && GetInt(item, PropGearSlot, -1) == 5;

        return false;
    }

    public static Resource? Equip(Resource? equipment, StringName slotId, Resource? slotData)
    {
        if (equipment is null || slotData is null || !equipment.Call(MethodCanEquip, slotId, slotData).AsBool())
            return slotData;

        Godot.Collections.Dictionary? slots = equipment.Get(PropSlots).AsGodotDictionary();
        if (slots is null)
            return slotData;

        Resource? displaced = slots.TryGetValue(slotId, out Variant displacedVar) ? AsResource(displacedVar) : null;
        slots[slotId] = slotData;
        // Backpacks get their grid the first time they are worn.
        slotData.Call(MethodEnsureContents);
        slotData.Set(PropOriginIndex, ResolveOriginIndex(slotId));
        equipment.EmitSignal(SignalChangedSlot, slotId);
        return displaced;
    }

    public static Resource? Unequip(Resource? equipment, StringName slotId)
    {
        if (equipment is null)
            return null;

        Godot.Collections.Dictionary? slots = equipment.Get(PropSlots).AsGodotDictionary();
        if (slots is null)
            return null;

        Resource? slotData = slots.TryGetValue(slotId, out Variant slotVar) ? AsResource(slotVar) : null;
        if (slotData is not null)
        {
            slots[slotId] = default;
            slotData.Set(PropOriginIndex, -1);
            equipment.EmitSignal(SignalChangedSlot, slotId);
        }
        return slotData;
    }

    public static Resource? GetBackpackContents(Resource? equipment, Node? host)
    {
        if (equipment is null)
            return null;

        Resource? backpack = AsResource(equipment.Call(MethodGetEquipped, SlotBackpack));
        if (backpack is null)
            return null;

        return AsResource(backpack.Call(MethodEnsureContents, host is null ? default : (Variant)host));
    }

    public static void RebuildAttachmentSlots(Resource? attachmentEquipment)
    {
        if (attachmentEquipment is null)
            return;

        Godot.Collections.Dictionary slots = new();
        Resource? weaponItem = GetResource(attachmentEquipment, PropWeaponItem);
        if (weaponItem is not null && HasNonEmptyPartSlots(weaponItem))
        {
            Godot.Collections.Array addresses = weaponItem.Call(MethodPartAddresses).AsGodotArray();
            foreach (Variant addressVar in addresses)
            {
                string addressStr = addressVar.AsString();
                Resource? part = AsResource(weaponItem.Call(MethodGetPart, addressStr));
                Resource? wrapped = WrapAttachment(part);
                slots[new StringName(addressStr)] = wrapped is null ? default : (Variant)wrapped;
            }
            attachmentEquipment.Set(PropSlots, slots);
            return;
        }

        for (int i = 0; i < AttachmentSlotIds.Length; i++)
        {
            Resource? item = weaponItem is not null ? AsResource(weaponItem.Call(MethodGetAttachmentItem, i)) : null;
            Resource? wrapped = WrapAttachment(item);
            slots[AttachmentSlotIds[i]] = wrapped is null ? default : (Variant)wrapped;
        }
        attachmentEquipment.Set(PropSlots, slots);
    }

    public static bool CanEquipAttachment(Resource? attachmentEquipment, StringName slotId, Resource? slotData)
    {
        if (attachmentEquipment is null || slotData is null)
            return false;

        Resource? weaponItem = GetResource(attachmentEquipment, PropWeaponItem);
        if (weaponItem is null || GetBool(weaponItem, PropIsBeingWielded))
            return false;

        Resource? item = GetResource(slotData, PropInventoryItem);
        if (item is null || !IsScriptClass(item, ClassAttachmentItemPd))
            return false;

        if (HasNonEmptyPartSlots(weaponItem))
            return weaponItem.Call(MethodCanAttachPart, slotId.ToString(), item).AsBool();

        int attachmentSlot = GetInt(item, PropAttachmentSlot, -1);
        if (attachmentSlot < 0 || attachmentSlot >= AttachmentSlotIds.Length)
            return false;
        if (AttachmentSlotIds[attachmentSlot] != slotId)
            return false;

        return item.Call(MethodFits, weaponItem).AsBool();
    }

    public static Resource? EquipAttachment(Resource? attachmentEquipment, StringName slotId, Resource? slotData)
    {
        if (attachmentEquipment is null || slotData is null)
            return slotData;

        if (!attachmentEquipment.Call(MethodCanEquip, slotId, slotData).AsBool())
            return slotData;

        Resource? weaponItem = GetResource(attachmentEquipment, PropWeaponItem);
        Resource? attachment = GetResource(slotData, PropInventoryItem);
        if (weaponItem is null || attachment is null)
            return slotData;

        Resource? previous = HasNonEmptyPartSlots(weaponItem)
            ? AsResource(weaponItem.Call(MethodAttachPart, slotId.ToString(), attachment))
            : AsResource(weaponItem.Call(MethodTryAttach, attachment));

        RebuildAttachmentSlots(attachmentEquipment);
        attachmentEquipment.EmitSignal(SignalChangedSlot, slotId);
        NotifyMirroredInventory(attachmentEquipment);
        return WrapAttachment(previous);
    }

    public static Resource? UnequipAttachment(Resource? attachmentEquipment, StringName slotId)
    {
        if (attachmentEquipment is null)
            return null;

        Resource? weaponItem = GetResource(attachmentEquipment, PropWeaponItem);
        if (weaponItem is null || GetBool(weaponItem, PropIsBeingWielded))
            return null;

        if (HasNonEmptyPartSlots(weaponItem))
        {
            Resource? removedPart = AsResource(weaponItem.Call(MethodDetachPart, slotId.ToString()));
            RebuildAttachmentSlots(attachmentEquipment);
            attachmentEquipment.EmitSignal(SignalChangedSlot, slotId);
            NotifyMirroredInventory(attachmentEquipment);
            return WrapAttachment(removedPart);
        }

        int slotIndex = Array.IndexOf(AttachmentSlotIds, slotId);
        if (slotIndex < 0)
            return null;

        if (AsResource(weaponItem.Call(MethodGetAttachmentItem, slotIndex)) is null)
            return null;

        Resource? removed = AsResource(weaponItem.Call(MethodDetach, slotIndex));
        RebuildAttachmentSlots(attachmentEquipment);
        attachmentEquipment.EmitSignal(SignalChangedSlot, slotId);
        NotifyMirroredInventory(attachmentEquipment);
        return WrapAttachment(removed);
    }

    public static StringName CompatibleAttachmentAddress(Resource? attachmentEquipment, Resource? attachmentItem)
    {
        if (attachmentItem is null)
            return SlotEmpty;

        Resource? weaponItem = attachmentEquipment is not null ? GetResource(attachmentEquipment, PropWeaponItem) : null;
        if (weaponItem is not null && HasNonEmptyPartSlots(weaponItem))
        {
            Godot.Collections.Array addresses = weaponItem.Call(MethodPartAddresses).AsGodotArray();
            foreach (Variant addressVar in addresses)
            {
                string addressStr = addressVar.AsString();
                if (weaponItem.Call(MethodCanAttachPart, addressStr, attachmentItem).AsBool())
                    return new StringName(addressStr);
            }
            return SlotEmpty;
        }

        int slotIndex = GetInt(attachmentItem, PropAttachmentSlot, -1);
        return slotIndex >= 0 && slotIndex < AttachmentSlotIds.Length ? AttachmentSlotIds[slotIndex] : SlotEmpty;
    }

    private static void NotifyMirroredInventory(Resource attachmentEquipment)
    {
        Resource? inventory = GetResource(attachmentEquipment, PropInventory);
        if (inventory is not null && IsInstanceValid(inventory))
            inventory.EmitSignal(SignalInventoryUpdated, inventory);
    }

    private static bool HasNonEmptyPartSlots(Resource weaponItem)
    {
        Variant partSlotsVar = weaponItem.Get(PropPartSlots);
        return partSlotsVar.VariantType == Variant.Type.Array && partSlotsVar.AsGodotArray().Count > 0;
    }

    private static Resource? WrapAttachment(Resource? item)
    {
        if (item is null)
            return null;

        _inventorySlotScript ??= GD.Load<GDScript>("res://Scripts/Inventory/CustomResources/InventorySlotPD.gd");
        if (_inventorySlotScript is null)
            return null;

        Resource? slotData = _inventorySlotScript.New().AsGodotObject() as Resource;
        if (slotData is null)
            return null;

        slotData.Set(PropInventoryItem, item);
        slotData.Set(PropQuantity, 1);
        slotData.Set(PropOriginIndex, -1);
        return slotData;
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
