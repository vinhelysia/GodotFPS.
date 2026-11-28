using System.Collections.Generic;
using Godot;

namespace Cogito.Inventory;

// Quickslot binding and hotbar weapon cycling controller attached to QuickSlots
// inside Player_HUD. Preserves the GDScript property/method surface for
// inventory_interface.gd and existing test harnesses.
[GlobalClass]
public partial class CogitoQuickslots : HBoxContainer
{
    private static readonly StringName ClassCogitoPlayer = new("CogitoPlayer");
    private static readonly StringName ClassWieldableItemPd = new("WieldableItemPD");

    private static readonly StringName ActionQuickslot1 = new("quickslot_1");
    private static readonly StringName ActionQuickslot2 = new("quickslot_2");
    private static readonly StringName ActionQuickslot3 = new("quickslot_3");
    private static readonly StringName ActionQuickslot4 = new("quickslot_4");
    private static readonly StringName ActionPrevWieldable = new("quickslot_prev_wieldable");
    private static readonly StringName ActionNextWieldable = new("quickslot_next_wieldable");
    private static readonly StringName ActionInteract2 = new("interact2");

    private static readonly StringName SignalUnbindQuickslotByIndex = new("unbind_quickslot_by_index");
    private static readonly StringName SignalPickedUpNewInventoryItem = new("picked_up_new_inventory_item");
    private static readonly StringName SignalInventoryUpdated = new("inventory_updated");
    private static readonly StringName SignalChangedSlot = new("changed_slot");
    private static readonly StringName SignalQuickslotCleared = new("quickslot_cleared");

    private static readonly StringName PropAssignedQuickslots = new("assigned_quickslots");
    private static readonly StringName PropOwner = new("owner");
    private static readonly StringName PropEquipment = new("equipment");
    private static readonly StringName PropPlayerInteractionComponent = new("player_interaction_component");
    private static readonly StringName PropOriginIndex = new("origin_index");
    private static readonly StringName PropInventoryItem = new("inventory_item");
    private static readonly StringName PropItemReference = new("item_reference");
    private static readonly StringName PropInventorySlotReference = new("inventory_slot_reference");
    private static readonly StringName PropCanCycleQuickslots = new("can_cycle_quickslots");
    private static readonly StringName PropCanAutoSlot = new("can_auto_slot");
    private static readonly StringName PropSlotNumber = new("slot_number");
    private static readonly StringName PropName = new("name");
    private static readonly StringName PropIsChangingWieldables = new("is_changing_wieldables");
    private static readonly StringName PropIsCarrying = new("is_carrying");
    private static readonly StringName PropInteractable = new("interactable");
    private static readonly StringName PropInteractionNodes = new("interaction_nodes");
    private static readonly StringName PropInputMapAction = new("input_map_action");
    private static readonly StringName PropIsDisabled = new("is_disabled");
    private static readonly StringName PropEquippedWieldableItem = new("equipped_wieldable_item");

    private static readonly StringName MethodGetEquipped = new("get_equipped");
    private static readonly StringName MethodUpdateQuickslotData = new("update_quickslot_data");
    private static readonly StringName MethodSetEmptyVisualState = new("set_empty_visual_state");
    private static readonly StringName MethodClearThisQuickslot = new("clear_this_quickslot");
    private static readonly StringName MethodUseSlotData = new("use_slot_data");
    private static readonly StringName MethodPutAway = new("put_away");
    private static readonly StringName MethodDebugLog = new("debug_log");

    private static readonly StringName NodeCogitoGlobals = new("CogitoGlobals");

    [Export] public bool allow_multiple_quickslot_binds { get; set; } = true;
    [Export] public bool allow_unequip_when_cycling_wieldables { get; set; } = true;
    [Export] public Godot.Collections.Array<Control> quickslot_containers { get; set; } = new();

    public Node? player_interaction_component { get; set; }
    public bool inventory_is_open { get; set; }

    private Resource? _inventoryReference;
    private Resource? _equipment;

    [Export]
    public Resource? inventory_reference
    {
        get => _inventoryReference;
        set => SetInventoryReference(value);
    }

    public override void _Ready()
    {
        Callable unbindCallable = new(this, MethodName.unbind_quickslot);
        foreach (Control container in quickslot_containers)
        {
            if (container is not null && IsInstanceValid(container) && container.HasSignal(SignalQuickslotCleared))
            {
                if (!container.IsConnected(SignalQuickslotCleared, unbindCallable))
                    container.Connect(SignalQuickslotCleared, unbindCallable);
            }
        }

        // Setting focus mode on quickslots to NONE on ready.
        set_quickslot_focus(false);
    }

    public void set_inventory_quickslots(Resource? passedInventory)
    {
        if (passedInventory is null)
            return;

        Godot.Collections.Array? assigned = passedInventory.Get(PropAssignedQuickslots).AsGodotArray();
        assigned?.Resize(quickslot_containers.Count);
        on_inventory_updated(passedInventory);
    }

    public void on_inventory_updated(Resource? passedInv)
    {
        if (!Same(_inventoryReference, passedInv) || _inventoryReference is null)
            return;

        DebugLog("on_inventory_updated called.");
        Godot.Collections.Array? assignedQuickslots = _inventoryReference.Get(PropAssignedQuickslots).AsGodotArray();
        if (assignedQuickslots is null)
            return;

        if (assignedQuickslots.Count < quickslot_containers.Count)
            assignedQuickslots.Resize(quickslot_containers.Count);

        for (int i = 0; i < quickslot_containers.Count; i++)
        {
            Resource? assigned = AsResource(assignedQuickslots[i]);
            // An origin alone is not ownership: a weapon may now be inside a bag/stash.
            if (assigned is not null)
            {
                StringName slotId = EquipmentRules.ResolveSlotIdByOrigin(-10 - i);
                Resource? equipped = !slotId.IsEmpty && _equipment is not null && IsInstanceValid(_equipment)
                    ? AsResource(_equipment.Call(MethodGetEquipped, slotId))
                    : null;
                if (!Same(equipped, assigned))
                {
                    assignedQuickslots[i] = default;
                    assigned = null;
                }
            }

            Control container = quickslot_containers[i];
            if (container is null || !IsInstanceValid(container))
                continue;

            container.Call(MethodUpdateQuickslotData, ToVariant(assigned));
            if (assigned is null)
                container.Call(MethodSetEmptyVisualState);
        }
    }

    public void _on_equipment_changed(StringName slotId)
    {
        on_inventory_updated(_inventoryReference);
        if (!EquipmentRules.TryGetQuickslotIndex(slotId, out int index))
            return;
        if (index < 0 || index >= quickslot_containers.Count)
            return;

        Control container = quickslot_containers[index];
        if (container is null || !IsInstanceValid(container))
            return;

        Resource? equipped = _equipment is not null && IsInstanceValid(_equipment)
            ? AsResource(_equipment.Call(MethodGetEquipped, slotId))
            : null;
        if (equipped is not null)
            bind_to_quickslot(equipped, container);
        else
            container.Call(MethodClearThisQuickslot);
    }

    public void unbind_quickslot(Control? quickslotToUnbind)
    {
        if (quickslotToUnbind is null || _inventoryReference is null)
            return;

        int slotIndex = quickslot_containers.IndexOf(quickslotToUnbind);
        if (slotIndex != -1)
        {
            Godot.Collections.Array? assigned = _inventoryReference.Get(PropAssignedQuickslots).AsGodotArray();
            if (assigned is not null && slotIndex < assigned.Count)
                assigned[slotIndex] = default;
        }
        else
        {
            DebugLog("quickslot wasn't found in the quickslot_container array.");
        }
    }

    public void on_unbind_quickslot_by_index(int passedIndex)
    {
        if (passedIndex >= 0 && passedIndex < quickslot_containers.Count)
        {
            Control container = quickslot_containers[passedIndex];
            if (container is not null && IsInstanceValid(container))
            {
                container.Call(MethodClearThisQuickslot);
                unbind_quickslot(container);
            }
        }
    }

    public void bind_to_quickslot(Resource? itemslotToBind, Control? quickslotToBind)
    {
        if (itemslotToBind is null || quickslotToBind is null || _inventoryReference is null)
            return;

        int slotIndex = quickslot_containers.IndexOf(quickslotToBind);
        if (slotIndex <= -1)
        {
            DebugLog("quickslot wasn't found in the quickslot_container array.");
            return;
        }

        // Guard: Only allow binding the correct equipment weapon.
        int expectedOrigin = -10 - slotIndex;
        if (GetInt(itemslotToBind, PropOriginIndex, -1) != expectedOrigin)
        {
            DebugLog("Rejected quickslot bind: item not equipped in correct slot.");
            return;
        }

        if (!allow_multiple_quickslot_binds)
            unbind_itemslot_from_quickslots(itemslotToBind);

        Godot.Collections.Array? assigned = _inventoryReference.Get(PropAssignedQuickslots).AsGodotArray();
        if (assigned is not null)
        {
            if (assigned.Count <= slotIndex)
                assigned.Resize(quickslot_containers.Count);
            assigned[slotIndex] = itemslotToBind;
        }

        quickslotToBind.Call(MethodUpdateQuickslotData, itemslotToBind);
        Resource? item = GetResource(itemslotToBind, PropInventoryItem);
        string itemName = item is not null ? GetString(item, PropName) : "";
        DebugLog($"Assigned quickslot {slotIndex} to {itemName}");
    }

    public void unbind_itemslot_from_quickslots(Resource? itemslotToUnbind)
    {
        if (itemslotToUnbind is null)
            return;

        foreach (Control quickslot in quickslot_containers)
        {
            if (quickslot is null || !IsInstanceValid(quickslot))
                continue;
            Resource? slotRef = AsResource(quickslot.Get(PropInventorySlotReference));
            if (Same(slotRef, itemslotToUnbind))
            {
                unbind_quickslot(quickslot);
                quickslot.Call(MethodClearThisQuickslot);
            }
        }
    }

    public override void _UnhandledInput(InputEvent @event)
    {
        if (_inventoryReference is null || !Visible || @event is null)
            return;

        if (inventory_is_open)
        {
            DebugLog("Inventory is open, no item used.");
            return;
        }

        if (@event.IsActionReleased(ActionQuickslot1))
        {
            UseAssignedQuickslot(0, 1);
            return;
        }
        if (@event.IsActionReleased(ActionQuickslot2))
        {
            UseAssignedQuickslot(1, 2);
            return;
        }
        if (@event.IsActionReleased(ActionQuickslot3))
        {
            UseAssignedQuickslot(2, 3);
            return;
        }
        if (@event.IsActionReleased(ActionQuickslot4))
        {
            UseAssignedQuickslot(3, 4);
            return;
        }

        if (player_interaction_component is not null
            && IsInstanceValid(player_interaction_component)
            && GetBool(player_interaction_component, PropCanCycleQuickslots))
        {
            if (@event.IsActionReleased(ActionPrevWieldable))
                CycleThroughQuickslottedWieldables(false);
            else if (@event.IsActionReleased(ActionNextWieldable))
                CycleThroughQuickslottedWieldables(true);
        }
    }

    public void update_inventory_status(bool isOpen)
    {
        inventory_is_open = isOpen;
        // Sets unhandled key input to the opposite of what is_open is.
        SetProcessUnhandledInput(!isOpen);
        set_quickslot_focus(isOpen);
    }

    public void on_auto_quickslot_new_item(Resource? slotData)
    {
        if (slotData is null)
            return;

        // Skip auto-quickslot binding entirely for items that are not equipped weapons.
        int originIndex = GetInt(slotData, PropOriginIndex, -1);
        if (originIndex > -10 || originIndex < -13)
            return;

        Resource? item = GetResource(slotData, PropInventoryItem);
        if (item is null || !GetBool(item, PropCanAutoSlot))
            return;

        string itemName = GetString(item, PropName);
        foreach (Control container in quickslot_containers)
        {
            if (container is null || !IsInstanceValid(container))
                continue;
            Resource? itemRef = AsResource(container.Get(PropItemReference));
            if (itemRef is null)
                continue;
            if (GetString(itemRef, PropName) == itemName)
            {
                DebugLog($"{itemName} already in quickslot {container.GetIndex()}");
                return;
            }
        }

        int targetSlotNumber = GetInt(item, PropSlotNumber, -1);
        for (int i = 0; i < quickslot_containers.Count; i++)
        {
            Control container = quickslot_containers[i];
            if (container is null || !IsInstanceValid(container))
                continue;
            Resource? slotRef = AsResource(container.Get(PropInventorySlotReference));
            Resource? itemRef = AsResource(container.Get(PropItemReference));
            if (slotRef is null && itemRef is null)
            {
                if (targetSlotNumber == -1 || targetSlotNumber == i + 1)
                {
                    container.Call(MethodClearThisQuickslot);
                    bind_to_quickslot(slotData, container);
                    DebugLog($"Auto-quickslotted {itemName}");
                    return;
                }
            }
        }
    }

    public void set_quickslot_focus(bool enabled)
    {
        FocusModeEnum mode = enabled ? FocusModeEnum.All : FocusModeEnum.None;
        foreach (Control container in quickslot_containers)
        {
            if (container is not null && IsInstanceValid(container))
                container.FocusMode = mode;
        }
        GD.Print($"CogitoQuickSlots.gd: Set quickslot containers focus_all to {enabled}");
    }

    private void SetInventoryReference(Resource? passedInventory)
    {
        if (_inventoryReference is not null && IsInstanceValid(_inventoryReference))
        {
            DisconnectIfConnected(_inventoryReference, SignalUnbindQuickslotByIndex, new Callable(this, MethodName.on_unbind_quickslot_by_index));
            DisconnectIfConnected(_inventoryReference, SignalPickedUpNewInventoryItem, new Callable(this, MethodName.on_auto_quickslot_new_item));
            DisconnectIfConnected(_inventoryReference, SignalInventoryUpdated, new Callable(this, MethodName.on_inventory_updated));
        }

        if (_equipment is not null && IsInstanceValid(_equipment))
            DisconnectIfConnected(_equipment, SignalChangedSlot, new Callable(this, MethodName._on_equipment_changed));

        _equipment = null;
        player_interaction_component = null;
        _inventoryReference = passedInventory;
        if (_inventoryReference is null)
            return;

        DebugLog("Inventory reference (re)set!");
        ConnectIfDisconnected(_inventoryReference, SignalUnbindQuickslotByIndex, new Callable(this, MethodName.on_unbind_quickslot_by_index));
        ConnectIfDisconnected(_inventoryReference, SignalPickedUpNewInventoryItem, new Callable(this, MethodName.on_auto_quickslot_new_item));
        ConnectIfDisconnected(_inventoryReference, SignalInventoryUpdated, new Callable(this, MethodName.on_inventory_updated));

        GodotObject? ownerObj = _inventoryReference.Get(PropOwner).AsGodotObject();
        if (ownerObj is Node ownerNode && IsInstanceValid(ownerNode))
        {
            if (IsScriptClass(ownerNode, ClassCogitoPlayer))
                player_interaction_component = ownerNode.Get(PropPlayerInteractionComponent).AsGodotObject() as Node;

            _equipment = ownerNode.Get(PropEquipment).AsGodotObject() as Resource;
            if (_equipment is not null && IsInstanceValid(_equipment))
                ConnectIfDisconnected(_equipment, SignalChangedSlot, new Callable(this, MethodName._on_equipment_changed));
        }

        set_inventory_quickslots(_inventoryReference);
    }

    private void UseAssignedQuickslot(int index, int displayNumber)
    {
        if (_inventoryReference is null)
            return;

        Godot.Collections.Array? assigned = _inventoryReference.Get(PropAssignedQuickslots).AsGodotArray();
        Resource? slotData = assigned is not null && index >= 0 && index < assigned.Count
            ? AsResource(assigned[index])
            : null;
        if (slotData is not null)
        {
            DebugLog($"Using quickslot {displayNumber}...");
            _inventoryReference.Call(MethodUseSlotData, GetInt(slotData, PropOriginIndex, -1));
        }
        else
        {
            DebugLog($"Nothing assigned in quickslot {displayNumber}...");
        }
    }

    private void CycleThroughQuickslottedWieldables(bool cycleUp)
    {
        if (player_interaction_component is null || !IsInstanceValid(player_interaction_component) || _inventoryReference is null)
            return;

        if (GetBool(player_interaction_component, PropIsChangingWieldables))
            return;

        if (GetBool(player_interaction_component, PropIsCarrying))
        {
            DebugLog("Can't cycle wieldables while carrying.");
            return;
        }

        GodotObject? interactable = player_interaction_component.Get(PropInteractable).AsGodotObject();
        if (interactable is not null && IsInstanceValid(interactable))
        {
            Godot.Collections.Array? nodes = interactable.Get(PropInteractionNodes).AsGodotArray();
            if (nodes is not null)
            {
                foreach (Variant nodeVar in nodes)
                {
                    GodotObject? interactionNode = nodeVar.AsGodotObject();
                    if (interactionNode is null || !IsInstanceValid(interactionNode))
                        continue;
                    if (GetString(interactionNode, PropInputMapAction) == ActionInteract2
                        && !GetBool(interactionNode, PropIsDisabled))
                    {
                        DebugLog("Looking at an interactable that uses this input action eventdon't attempt to cycle wieldables");
                        return;
                    }
                }
            }
        }

        List<int> quickslottedWieldableIndexes = new();
        int currentWieldableQuickslotIndex = -1;
        Resource? currentEquippedWieldable = AsResource(player_interaction_component.Get(PropEquippedWieldableItem));

        for (int i = 0; i < quickslot_containers.Count; i++)
        {
            Control container = quickslot_containers[i];
            if (container is null || !IsInstanceValid(container))
                continue;
            Resource? itemRef = AsResource(container.Get(PropItemReference));
            if (itemRef is null)
                continue;

            if (Same(itemRef, currentEquippedWieldable))
            {
                currentWieldableQuickslotIndex = i;
                quickslottedWieldableIndexes.Add(i);
            }
            else if (IsScriptClass(itemRef, ClassWieldableItemPd))
            {
                quickslottedWieldableIndexes.Add(i);
            }
        }

        int quickslottedWieldableCount = quickslottedWieldableIndexes.Count;
        if (quickslottedWieldableCount == 0)
            return;

        Godot.Collections.Array? assigned = _inventoryReference.Get(PropAssignedQuickslots).AsGodotArray();
        if (assigned is null)
            return;

        if (currentWieldableQuickslotIndex == -1)
        {
            int targetQuickslot = cycleUp
                ? quickslottedWieldableIndexes[0]
                : quickslottedWieldableIndexes[^1];
            UseAssignedIndex(assigned, targetQuickslot);
            return;
        }

        if (quickslottedWieldableCount == 1)
        {
            currentEquippedWieldable?.Call(MethodPutAway);
            return;
        }

        int cycleToIndex = -1;
        if (cycleUp)
        {
            for (int i = 0; i < quickslottedWieldableCount; i++)
            {
                if (quickslottedWieldableIndexes[i] == currentWieldableQuickslotIndex)
                {
                    if (i == quickslottedWieldableCount - 1)
                    {
                        if (allow_unequip_when_cycling_wieldables)
                            currentEquippedWieldable?.Call(MethodPutAway);
                        else
                            cycleToIndex = quickslottedWieldableIndexes[0];
                    }
                    else
                    {
                        cycleToIndex = quickslottedWieldableIndexes[i + 1];
                    }
                    break;
                }
            }
        }
        else
        {
            for (int i = quickslottedWieldableCount - 1; i >= 0; i--)
            {
                if (quickslottedWieldableIndexes[i] == currentWieldableQuickslotIndex)
                {
                    if (i == 0)
                    {
                        if (allow_unequip_when_cycling_wieldables)
                            currentEquippedWieldable?.Call(MethodPutAway);
                        else
                            cycleToIndex = quickslottedWieldableIndexes[quickslottedWieldableCount - 1];
                    }
                    else
                    {
                        cycleToIndex = quickslottedWieldableIndexes[i - 1];
                    }
                    break;
                }
            }
        }

        if (cycleToIndex != -1)
            UseAssignedIndex(assigned, cycleToIndex);
    }

    private void UseAssignedIndex(Godot.Collections.Array assigned, int containerIndex)
    {
        if (_inventoryReference is null || containerIndex < 0 || containerIndex >= assigned.Count)
            return;

        Resource? slotData = AsResource(assigned[containerIndex]);
        if (slotData is not null)
            _inventoryReference.Call(MethodUseSlotData, GetInt(slotData, PropOriginIndex, -1));
    }

    private void DebugLog(string message)
    {
        if (Engine.GetMainLoop() is not SceneTree tree)
            return;
        Node? globals = tree.Root.GetNodeOrNull(new NodePath(NodeCogitoGlobals));
        globals?.Call(MethodDebugLog, true, "CogitoQuickSlots.gd", message);
    }

    private static void ConnectIfDisconnected(GodotObject source, StringName signalName, Callable callable)
    {
        if (!source.IsConnected(signalName, callable))
            source.Connect(signalName, callable);
    }

    private static void DisconnectIfConnected(GodotObject source, StringName signalName, Callable callable)
    {
        if (source.IsConnected(signalName, callable))
            source.Disconnect(signalName, callable);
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

    private static string GetString(GodotObject owner, StringName property)
    {
        Variant value = owner.Get(property);
        return value.VariantType switch
        {
            Variant.Type.String => value.AsString(),
            Variant.Type.StringName => value.AsStringName().ToString(),
            _ => "",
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
