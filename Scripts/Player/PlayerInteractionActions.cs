using System.Threading.Tasks;
using Godot;

namespace Cogito.Player;

// Executes player interaction actions, carrying/throwing/dropping, wieldable switching,
// reload/chamber actions, and consumable cancellation for PlayerInteractionComponent.
public partial class PlayerInteractionActions : Node
{
    private const int FirearmStateIdle = 0;

    private static readonly StringName ActionInteract = new("interact");
    private static readonly StringName ActionInteract2 = new("interact2");
    private static readonly StringName ActionReload = new("reload");
    private static readonly StringName ActionWeaponChamber = new("weapon_chamber");
    private static readonly StringName ActionPrimary = new("action_primary");
    private static readonly StringName ActionSecondary = new("action_secondary");

    private static readonly StringName ClassPickupComponent = new("PickupComponent");
    private static readonly StringName ClassBackpackComponent = new("BackpackComponent");
    private static readonly StringName ClassExtendedPickupInteraction = new("ExtendedPickupInteraction");
    private static readonly StringName ClassDualInteraction = new("DualInteraction");
    private static readonly StringName ClassCogitoFirearm = new("CogitoFirearm");
    private static readonly StringName ClassCogitoObject = new("CogitoObject");

    private static readonly StringName SignalUpdatedWieldableData = new("updated_wieldable_data");
    private static readonly StringName SignalInteractionComplete = new("interaction_complete");

    private static readonly StringName MethodIsTraversalInputBlocked = new("is_traversal_input_blocked");
    private static readonly StringName MethodIsLedgeClimbing = new("is_ledge_climbing");
    private static readonly StringName MethodDecreaseAttribute = new("decrease_attribute");
    private static readonly StringName MethodInteract = new("interact");
    private static readonly StringName MethodCancel = new("cancel");
    private static readonly StringName MethodThrow = new("throw");
    private static readonly StringName MethodEquip = new("equip");
    private static readonly StringName MethodUnequip = new("unequip");
    private static readonly StringName MethodActionPrimary = new("action_primary");
    private static readonly StringName MethodActionSecondary = new("action_secondary");
    private static readonly StringName MethodReload = new("reload");
    private static readonly StringName MethodManipulateSlide = new("manipulate_slide");
    private static readonly StringName MethodUpdateWieldableData = new("update_wieldable_data");
    private static readonly StringName MethodBuildWieldableScene = new("build_wieldable_scene");
    private static readonly StringName MethodGetEffectiveChargeMax = new("get_effective_charge_max");
    private static readonly StringName MethodGetItemAmountInInventory = new("get_item_amount_in_inventory");
    private static readonly StringName MethodUse = new("use");
    private static readonly StringName MethodToggleOnOff = new("toggle_on_off");
    private static readonly StringName MethodToggleFlashlight = new("toggle_flashlight");
    private static readonly StringName MethodShouldBlockPrimary = new("should_block_primary_action");
    private static readonly StringName MethodShouldBlockSecondary = new("should_block_secondary_action");
    private static readonly StringName MethodInterruptMotion = new("interrupt_motion");
    private static readonly StringName MethodResetMotion = new("reset_motion");
    private static readonly StringName MethodStopCarrying = new("stop_carrying");
    private static readonly StringName MethodRebuildInteractionPrompts = new("_rebuild_interaction_prompts");
    private static readonly StringName MethodConfigureDropProbe = new("configure_drop_probe");
    private static readonly StringName MethodFindInteractionNodes = new("find_interaction_nodes");
    private static readonly StringName MethodBindContentsOwner = new("bind_contents_owner");
    private static readonly StringName MethodPlaySound = new("play_sound");
    private static readonly StringName MethodDebugLog = new("debug_log");

    private static readonly StringName PropPlayer = new("player");
    private static readonly StringName PropInteractionRaycast = new("interaction_raycast");
    private static readonly StringName PropCarryablePosition = new("carryable_position");
    private static readonly StringName PropInteractable = new("interactable");
    private static readonly StringName PropInteractionNodes = new("interaction_nodes");
    private static readonly StringName PropCarriedObject = new("carried_object");
    private static readonly StringName PropIsCarrying = new("is_carrying");
    private static readonly StringName PropMaxThrowPower = new("max_throw_power");
    private static readonly StringName PropThrowPowerMassMultiplier = new("throw_power_mass_multiplier");
    private static readonly StringName PropThrowStaminaThreshold = new("throw_stamina_threshold");
    private static readonly StringName PropThrowStaminaDrain = new("throw_stamina_drain");
    private static readonly StringName PropDropWhenCantThrow = new("drop_when_cant_throw");
    private static readonly StringName PropStaminaAttribute = new("stamina_attribute");
    private static readonly StringName PropAttributeName = new("attribute_name");
    private static readonly StringName PropValueCurrent = new("value_current");
    private static readonly StringName PropMaxDropPower = new("max_drop_power");
    private static readonly StringName PropDropPowerMassMultiplier = new("drop_power_mass_multiplier");
    private static readonly StringName PropWieldableContainer = new("wieldable_container");
    private static readonly StringName PropConsumableAction = new("consumable_action");
    private static readonly StringName PropIsChangingWieldables = new("is_changing_wieldables");
    private static readonly StringName PropEquippedWieldableItem = new("equipped_wieldable_item");
    private static readonly StringName PropEquippedWieldableNode = new("equipped_wieldable_node");
    private static readonly StringName PropWieldableWasOn = new("wieldable_was_on");
    private static readonly StringName PropIsWielding = new("is_wielding");
    private static readonly StringName PropPlayerRid = new("player_rid");
    private static readonly StringName PropInputMapAction = new("input_map_action");
    private static readonly StringName PropIsDisabled = new("is_disabled");
    private static readonly StringName PropIgnoreOpenGui = new("ignore_open_gui");
    private static readonly StringName PropIsMovementPaused = new("is_movement_paused");
    private static readonly StringName PropIsShowingUi = new("is_showing_ui");
    private static readonly StringName PropIsDead = new("is_dead");
    private static readonly StringName PropInventoryData = new("inventory_data");
    private static readonly StringName PropNoReload = new("no_reload");
    private static readonly StringName PropPlayerInteractionComponent = new("player_interaction_component");
    private static readonly StringName PropFirearmState = new("_state");
    private static readonly StringName PropAnimationPlayer = new("animation_player");
    private static readonly StringName PropChargeCurrent = new("charge_current");
    private static readonly StringName PropAmmoItemName = new("ammo_item_name");
    private static readonly StringName PropIsBeingWielded = new("is_being_wielded");
    private static readonly StringName PropItemReference = new("item_reference");
    private static readonly StringName PropWieldableRange = new("wieldable_range");
    private static readonly StringName PropIsOn = new("is_on");
    private static readonly StringName PropIsActive = new("is_active");
    private static readonly StringName PropCurrentSceneRoot = new("_current_scene_root_node");
    private static readonly StringName PropItemDropShapeCast = new("item_drop_shapecast");
    private static readonly StringName PropRadius = new("radius");
    private static readonly StringName PropBody = new("body");
    private static readonly StringName PropInventoryItem = new("inventory_item");
    private static readonly StringName PropDropScene = new("drop_scene");
    private static readonly StringName PropItemDropSize = new("item_drop_size");
    private static readonly StringName PropSoundDrop = new("sound_drop");
    private static readonly StringName PropSlotData = new("slot_data");
    private static readonly StringName PropWieldTween = new("_wield_tween");

    private Node3D? _pic;
    private Node3D? _player;

    public override void _Ready()
    {
        ResolveHost();
    }

    public bool IsConsumableActionActive()
    {
        ResolveHost();
        if (_pic is null)
            return false;

        GodotObject? action = _pic.Get(PropConsumableAction).AsGodotObject();
        if (action is null || !IsInstanceValid(action))
            return false;

        if (action is DrinkAction drinkAction)
            return drinkAction.IsActive;

        return VariantToBool(action.Get(PropIsActive), false);
    }

    public void CancelConsumableAction()
    {
        ResolveHost();
        if (_pic is null || !IsConsumableActionActive())
            return;

        GodotObject? action = _pic.Get(PropConsumableAction).AsGodotObject();
        if (action is DrinkAction drinkAction)
            drinkAction.Cancel();
        else if (action is not null && IsInstanceValid(action))
            action.Call(MethodCancel);
    }

    public void OnNotification(int what)
    {
        ResolveHost();
        if (_pic is null || what != (int)NotificationPaused)
            return;

        GodotObject? wieldable = _pic.Get(PropEquippedWieldableNode).AsGodotObject();
        if (wieldable is not null && IsInstanceValid(wieldable))
        {
            AttemptActionPrimary(true);
            AttemptActionSecondary(true);
        }
    }

    public void RouteUnhandledInput(InputEvent @event)
    {
        ResolveHost();
        if (_pic is null || _player is null)
            return;

        if (VariantToBool(_player.Call(MethodIsTraversalInputBlocked), false))
            return;

        if (@event.IsActionPressed(ActionInteract) || @event.IsActionPressed(ActionInteract2))
        {
            string action = @event.IsActionPressed(ActionInteract) ? "interact" : "interact2";
            HandleInteraction(action);
        }

        bool isWielding = VariantToBool(_pic.Get(PropIsWielding), false);
        bool isMovementPaused = VariantToBool(_player.Get(PropIsMovementPaused), false);
        GodotObject? interactable = _pic.Get(PropInteractable).AsGodotObject();
        if (isWielding && !isMovementPaused && interactable is null)
        {
            if (@event.IsActionPressed(ActionReload))
                AttemptReload();
            else if (@event.IsActionPressed(ActionWeaponChamber))
                AttemptWeaponChamber();
        }
    }

    public void ReleaseHeldActions(InputEvent @event)
    {
        ResolveHost();
        if (_pic is null || !_pic.CanProcess() || !VariantToBool(_pic.Get(PropIsWielding), false))
            return;

        if (@event.IsActionReleased(ActionPrimary))
            AttemptActionPrimary(true);
        if (@event.IsActionReleased(ActionSecondary))
            AttemptActionSecondary(true);
    }

    public void RouteActionInput(InputEvent @event)
    {
        ResolveHost();
        if (_pic is null || _player is null)
            return;

        if (VariantToBool(_player.Call(MethodIsLedgeClimbing), false))
            return;

        bool isCarrying = VariantToBool(_pic.Get(PropIsCarrying), false);
        bool isMovementPaused = VariantToBool(_player.Get(PropIsMovementPaused), false);
        GodotObject? carriedObj = _pic.Get(PropCarriedObject).AsGodotObject();
        if (isCarrying && !isMovementPaused && carriedObj is not null && IsInstanceValid(carriedObj))
        {
            if (@event.IsActionPressed(ActionPrimary))
            {
                AttemptThrow();
                _pic.GetViewport()?.SetInputAsHandled();
            }
        }

        if (VariantToBool(_pic.Get(PropIsWielding), false))
        {
            bool inputBlocked = isMovementPaused
                || VariantToBool(_player.Get(PropIsShowingUi), false)
                || VariantToBool(_player.Get(PropIsDead), false)
                || IsConsumableActionActive();
            if (inputBlocked)
                return;

            if (@event.IsActionReleased(ActionPrimary) || @event.IsActionReleased(ActionSecondary))
                _pic.GetViewport()?.SetInputAsHandled();

            if (@event.IsActionPressed(ActionPrimary))
            {
                AttemptActionPrimary(false);
                _pic.GetViewport()?.SetInputAsHandled();
            }

            if (@event.IsActionPressed(ActionSecondary))
            {
                AttemptActionSecondary(false);
                _pic.GetViewport()?.SetInputAsHandled();
            }
        }
    }

    public void HandleInteraction(string action)
    {
        ResolveHost();
        if (_pic is null || _player is null)
            return;

        if (VariantToBool(_pic.Get(PropIsCarrying), false))
        {
            GodotObject? carriedObj = _pic.Get(PropCarriedObject).AsGodotObject();
            if (carriedObj is not null && IsInstanceValid(carriedObj))
            {
                if (carriedObj.Get(PropInputMapAction).AsString() == action)
                {
                    DropCarriedObject();
                    return;
                }

                if (carriedObj is Node carriedNode && IsScriptClass(carriedNode.GetParent(), ClassCogitoObject))
                {
                    Node? carryParent = carriedNode.GetParent();
                    if (carryParent is not null)
                        TriggerMatchingInteraction(carryParent, action, filterPickupTake: true);
                }
            }
            else
            {
                _pic.Call(MethodStopCarrying);
                return;
            }
        }

        GodotObject? interactable = _pic.Get(PropInteractable).AsGodotObject();
        if (interactable is not null && !VariantToBool(_pic.Get(PropIsCarrying), false))
            TriggerMatchingInteraction(interactable, action, filterPickupTake: false);
    }

    public bool IsInteractionRaycastColliding()
    {
        ResolveHost();
        RayCast3D? ray = _pic?.Get(PropInteractionRaycast).AsGodotObject() as RayCast3D;
        return ray is not null && ray.IsColliding();
    }

    public Vector3 GetInteractionRaycastTip(float distanceOffset)
    {
        ResolveHost();
        if (_pic is null)
            return Vector3.Zero;

        RayCast3D? ray = _pic.Get(PropInteractionRaycast).AsGodotObject() as RayCast3D;
        if (ray is null)
            return _pic.GlobalPosition;

        Camera3D? cam = _pic.GetViewport()?.GetCamera3D();
        Vector3 camZ = cam is not null ? cam.GlobalTransform.Basis.Z : Vector3.Back;
        Vector3 destination = ray.GlobalPosition + (ray.TargetPosition.Z - distanceOffset) * camZ;
        return ray.IsColliding() ? ray.GetCollisionPoint() : destination;
    }

    public Vector3 GetCarryableDestinationPoint(float distanceOffset)
    {
        ResolveHost();
        if (_pic is null)
            return Vector3.Zero;

        Node3D? carryablePos = _pic.Get(PropCarryablePosition).AsGodotObject() as Node3D;
        if (carryablePos is null)
        {
            GD.Print("PIC: Error, no carryable position reference set!");
            return _pic.GlobalPosition;
        }

        Camera3D? cam = _pic.GetViewport()?.GetCamera3D();
        Vector3 camZ = cam is not null ? cam.GlobalTransform.Basis.Z : Vector3.Back;
        Vector3 destination = carryablePos.GlobalPosition - distanceOffset * camZ;

        RayCast3D? ray = _pic.Get(PropInteractionRaycast).AsGodotObject() as RayCast3D;
        if (ray is not null && ray.IsColliding())
        {
            Vector3 collisionPoint = ray.GetCollisionPoint();
            if (ray.GlobalPosition.DistanceSquaredTo(destination) < ray.GlobalPosition.DistanceSquaredTo(collisionPoint))
                return destination;
            return collisionPoint;
        }

        return destination;
    }

    public async void EquipWieldable(Resource? wieldableItem)
    {
        await EquipWieldableAsync(wieldableItem);
    }

    public async void ChangeWieldableTo(Resource? nextWieldable)
    {
        ResolveHost();
        if (_pic is null || IsConsumableActionActive())
            return;

        _pic.Set(PropIsChangingWieldables, true);
        ResetWieldableContainerMotion();

        GodotObject? currentItem = _pic.Get(PropEquippedWieldableItem).AsGodotObject();
        Node? currentNode = _pic.Get(PropEquippedWieldableNode).AsGodotObject() as Node;
        if (currentItem is not null)
        {
            currentItem.Set(PropIsBeingWielded, false);
            if (currentNode is not null && IsInstanceValid(currentNode))
            {
                currentNode.Call(MethodUnequip);
                await WaitForWieldTransitionAsync(currentNode);
            }
        }

        if (!IsInstanceValid(_pic))
            return;

        _pic.Set(PropEquippedWieldableItem, default);
        currentNode = _pic.Get(PropEquippedWieldableNode).AsGodotObject() as Node;
        if (currentNode is not null && IsInstanceValid(currentNode))
            currentNode.QueueFree();
        _pic.Set(PropEquippedWieldableNode, default);

        await EquipWieldableAsync(nextWieldable);
    }

    public void AttemptActionPrimary(bool isReleased)
    {
        ResolveHost();
        if (_pic is null)
            return;

        if (!isReleased && IsConsumableActionActive())
            return;
        if (VariantToBool(_pic.Get(PropIsChangingWieldables), false))
            return;

        GodotObject? wieldableNode = _pic.Get(PropEquippedWieldableNode).AsGodotObject();
        if (wieldableNode is null || !IsInstanceValid(wieldableNode))
        {
            GD.Print("Nothing equipped, but is_wielding was true. This shouldn't happen!");
            return;
        }

        if (!isReleased)
        {
            Node3D? container = _pic.Get(PropWieldableContainer).AsGodotObject() as Node3D;
            if (container is not null
                && container.HasMethod(MethodShouldBlockPrimary)
                && VariantToBool(container.Call(MethodShouldBlockPrimary), false))
            {
                return;
            }
            InterruptWieldableContainerMotion();
        }

        GodotObject? wieldableItem = _pic.Get(PropEquippedWieldableItem).AsGodotObject();
        wieldableNode.Call(MethodActionPrimary, wieldableItem is not null ? Variant.From(wieldableItem) : default, isReleased);
    }

    public void AttemptActionSecondary(bool isReleased)
    {
        ResolveHost();
        if (_pic is null)
            return;

        if (!isReleased && IsConsumableActionActive())
            return;
        if (VariantToBool(_pic.Get(PropIsChangingWieldables), false))
            return;

        GodotObject? wieldableNode = _pic.Get(PropEquippedWieldableNode).AsGodotObject();
        if (wieldableNode is null || !IsInstanceValid(wieldableNode))
        {
            GD.Print("Nothing equipped, but is_wielding was true. This shouldn't happen!");
            return;
        }

        if (!isReleased)
        {
            Node3D? container = _pic.Get(PropWieldableContainer).AsGodotObject() as Node3D;
            if (container is not null
                && container.HasMethod(MethodShouldBlockSecondary)
                && VariantToBool(container.Call(MethodShouldBlockSecondary), false))
            {
                return;
            }
        }

        wieldableNode.Call(MethodActionSecondary, isReleased);
    }

    public void AttemptReload()
    {
        ResolveHost();
        if (_pic is null || _player is null)
            return;

        if (VariantToBool(_pic.Get(PropIsChangingWieldables), false) || IsConsumableActionActive())
            return;

        GodotObject? wieldableNode = _pic.Get(PropEquippedWieldableNode).AsGodotObject();
        GodotObject? wieldableItem = _pic.Get(PropEquippedWieldableItem).AsGodotObject();
        if (wieldableNode is null || !IsInstanceValid(wieldableNode) || wieldableItem is null)
            return;

        GodotObject? inventory = _player.Get(PropInventoryData).AsGodotObject();
        if (inventory is null)
        {
            GD.Print("Player inventory was null!");
            return;
        }

        if (VariantToBool(wieldableItem.Get(PropNoReload), false))
            return;

        if (wieldableItem.Get(PropPlayerInteractionComponent).AsGodotObject() is null)
            wieldableItem.Call(MethodUpdateWieldableData, _pic);

        if (IsScriptClass(wieldableNode, ClassCogitoFirearm))
        {
            if (VariantToInt(wieldableNode.Get(PropFirearmState), -1) != FirearmStateIdle)
                return;
            wieldableNode.Call(MethodReload);
            if (VariantToInt(wieldableNode.Get(PropFirearmState), -1) != FirearmStateIdle)
            {
                InterruptWieldableContainerMotion();
                wieldableItem.Call(MethodUpdateWieldableData, _pic);
            }
            return;
        }

        if (wieldableNode.Get(PropAnimationPlayer).AsGodotObject() is AnimationPlayer anim && anim.IsPlaying())
        {
            GD.Print("Can't interrupt current action / animation");
            return;
        }

        int chargeMax = VariantToInt(wieldableItem.Call(MethodGetEffectiveChargeMax), 0);
        int chargeCur = VariantToInt(wieldableItem.Get(PropChargeCurrent), 0);
        if (Mathf.Abs(chargeMax - chargeCur) <= 0)
        {
            GD.Print("Wieldable is fully charged.");
            return;
        }

        Variant ammoName = wieldableItem.Get(PropAmmoItemName);
        if (VariantToInt(wieldableItem.Call(MethodGetItemAmountInInventory, ammoName), 0) <= 0)
        {
            GetNodeOrNull("/root/CogitoGlobals")?.Call(MethodDebugLog, true, "PIC", "You have no ammo for this wieldable.");
            return;
        }

        InterruptWieldableContainerMotion();

        if (wieldableNode.Get(PropAnimationPlayer).AsGodotObject() is AnimationPlayer animAfter && animAfter.IsPlaying())
            return;

        wieldableNode.Call(MethodReload);
        wieldableItem.Call(MethodUpdateWieldableData, _pic);
    }

    public void AttemptWeaponChamber()
    {
        ResolveHost();
        if (_pic is null || !VariantToBool(_pic.Get(PropIsWielding), false))
            return;

        GodotObject? wieldableNode = _pic.Get(PropEquippedWieldableNode).AsGodotObject();
        if (wieldableNode is null || !IsInstanceValid(wieldableNode) || !wieldableNode.HasMethod(MethodManipulateSlide))
            return;

        InterruptWieldableContainerMotion();
        GodotObject? wieldableItem = _pic.Get(PropEquippedWieldableItem).AsGodotObject();
        if (VariantToBool(wieldableNode.Call(MethodManipulateSlide), false) && wieldableItem is not null)
            wieldableItem.Call(MethodUpdateWieldableData, _pic);
    }

    public void OnDeath()
    {
        ResolveHost();
        if (_pic is null)
            return;

        CancelConsumableAction();

        GodotObject? wieldableNode = _pic.Get(PropEquippedWieldableNode).AsGodotObject();
        if (wieldableNode is not null && IsInstanceValid(wieldableNode))
        {
            AttemptActionPrimary(true);
            AttemptActionSecondary(true);
        }

        ResetWieldableContainerMotion();

        GodotObject? wieldableItem = _pic.Get(PropEquippedWieldableItem).AsGodotObject();
        wieldableItem?.Set(PropIsBeingWielded, false);

        if (_pic.Get(PropCarriedObject).AsGodotObject() is not null)
            _pic.Set(PropCarriedObject, default);
    }

    public Vector3 GetLookDirection()
    {
        ResolveHost();
        if (_pic is null)
            return Vector3.Forward;

        Viewport? viewport = _pic.GetViewport();
        Camera3D? camera = viewport?.GetCamera3D();
        if (viewport is null || camera is null)
            return Vector3.Forward;

        Vector2 size = viewport.GetVisibleRect().Size;
        return camera.ProjectRayNormal(size / 2.0f);
    }

    public Vector3 GetCameraCollision()
    {
        ResolveHost();
        if (_pic is null)
            return Vector3.Zero;

        Viewport? viewport = _pic.GetViewport();
        Camera3D? camera = viewport?.GetCamera3D();
        if (viewport is null || camera is null)
            return Vector3.Zero;

        GodotObject? wieldableItem = _pic.Get(PropEquippedWieldableItem).AsGodotObject();
        float range = wieldableItem is not null ? VariantToFloat(wieldableItem.Get(PropWieldableRange), 0.0f) : 0.0f;

        Vector2 size = viewport.GetVisibleRect().Size;
        Vector3 rayOrigin = camera.ProjectRayOrigin(size / 2.0f);
        Vector3 rayEnd = rayOrigin + camera.ProjectRayNormal(size / 2.0f) * range;

        var query = PhysicsRayQueryParameters3D.Create(rayOrigin, rayEnd);
        Variant ridVar = _pic.Get(PropPlayerRid);
        if (ridVar.VariantType == Variant.Type.Rid)
            query.Exclude = new Godot.Collections.Array<Rid> { ridVar.AsRid() };

        Godot.Collections.Dictionary hit = _pic.GetWorld3D().DirectSpaceState.IntersectRay(query);
        return hit.Count > 0 && hit.TryGetValue("position", out Variant pos) ? pos.AsVector3() : rayEnd;
    }

    public Godot.Collections.Dictionary Save()
    {
        ResolveHost();
        if (_pic is null)
            return new Godot.Collections.Dictionary();

        GodotObject? wieldableNode = _pic.Get(PropEquippedWieldableNode).AsGodotObject();
        if (wieldableNode is not null && IsInstanceValid(wieldableNode) && wieldableNode.HasMethod(MethodToggleOnOff))
            _pic.Set(PropWieldableWasOn, VariantToBool(wieldableNode.Get(PropIsOn), false));

        return new Godot.Collections.Dictionary
        {
            ["equipped_wieldable_item"] = _pic.Get(PropEquippedWieldableItem),
            ["is_wielding"] = _pic.Get(PropIsWielding),
            ["wieldable_was_on"] = _pic.Get(PropWieldableWasOn),
        };
    }

    public void SetState()
    {
        ResolveHost();
        if (_pic is null)
            return;

        _pic.EmitSignal(SignalUpdatedWieldableData, default, 0, default);
        ResetWieldableContainerMotion();

        Node3D? container = _pic.Get(PropWieldableContainer).AsGodotObject() as Node3D;
        if (container is not null)
        {
            foreach (Node child in container.GetChildren())
                child.QueueFree();
        }

        Node? existingNode = _pic.Get(PropEquippedWieldableNode).AsGodotObject() as Node;
        if (existingNode is not null && IsInstanceValid(existingNode))
            existingNode.QueueFree();
        _pic.Set(PropEquippedWieldableNode, default);

        bool isWielding = VariantToBool(_pic.Get(PropIsWielding), false);
        GodotObject? wieldableItem = _pic.Get(PropEquippedWieldableItem).AsGodotObject();
        if (isWielding && wieldableItem is not null)
        {
            _pic.Set(PropEquippedWieldableItem, default);
            wieldableItem.Set(PropIsBeingWielded, false);
            wieldableItem.Call(MethodUse, _player is not null ? Variant.From(_player) : default);

            GodotObject? equippedNode = _pic.Get(PropEquippedWieldableNode).AsGodotObject();
            bool wasOn = VariantToBool(_pic.Get(PropWieldableWasOn), false);
            if (equippedNode is not null && IsInstanceValid(equippedNode) && equippedNode.HasMethod(MethodToggleOnOff) && wasOn)
                equippedNode.Call(MethodToggleFlashlight, wasOn);
        }
    }

    public void AttemptThrow()
    {
        ResolveHost();
        if (_pic is null || _player is null || !VariantToBool(_pic.Get(PropIsCarrying), false))
            return;

        Node? carriedObj = _pic.Get(PropCarriedObject).AsGodotObject() as Node;
        float mass = GetCarriedObjectMass(carriedObj);
        float maxThrow = VariantToFloat(_pic.Get(PropMaxThrowPower), 25.0f);
        float mult = VariantToFloat(_pic.Get(PropThrowPowerMassMultiplier), 10.0f);
        float throwForce = Mathf.Clamp(mass * mult, 0.0f, maxThrow);

        GodotObject? stamina = _pic.Get(PropStaminaAttribute).AsGodotObject();
        float threshold = VariantToFloat(_pic.Get(PropThrowStaminaThreshold), 20.0f);
        float drain = VariantToFloat(_pic.Get(PropThrowStaminaDrain), 5.0f);
        if (stamina is not null && throwForce >= threshold)
        {
            if (VariantToFloat(stamina.Get(PropValueCurrent), 0.0f) < drain)
            {
                if (VariantToBool(_pic.Get(PropDropWhenCantThrow), true))
                    DropCarriedObject();
                return;
            }

            _player.Call(MethodDecreaseAttribute, stamina.Get(PropAttributeName), drain);
        }

        carriedObj?.Call(MethodThrow, throwForce);
    }

    public bool TryDropInventoryItem(Resource? slotData, float distanceOffset)
    {
        ResolveHost();
        if (_pic is null || slotData is null)
            return false;

        GodotObject? invItem = slotData.Get(PropInventoryItem).AsGodotObject();
        if (invItem is null)
            return false;

        Node? world = GetNodeOrNull("/root/CogitoSceneManager")?.Get(PropCurrentSceneRoot).AsGodotObject() as Node;
        if (_player is null
            || !IsInstanceValid(_player)
            || world is null
            || !IsInstanceValid(world)
            || world.IsQueuedForDeletion())
        {
            return false;
        }

        ShapeCast3D? shapeCast = _player.Get(PropItemDropShapeCast).AsGodotObject() as ShapeCast3D;
        if (shapeCast is null || !IsInstanceValid(shapeCast))
            return false;

        string scenePath = invItem.Get(PropDropScene).AsString();
        if (string.IsNullOrEmpty(scenePath))
        {
            GD.PushError("Drop scene is not configured on " + invItem.Get("name").AsString());
            return false;
        }

        if (!ResourceLoader.Exists(scenePath, "PackedScene"))
            return false;

        if (ResourceLoader.Load<PackedScene>(scenePath) is not PackedScene sceneToDrop)
            return false;

        Node? droppedItem = sceneToDrop.Instantiate();
        if (droppedItem is not Node3D dropped3D || !IsScriptClass(droppedItem, ClassCogitoObject))
        {
            droppedItem?.Free();
            return false;
        }

        Vector3 originalTargetPos = shapeCast.TargetPosition;
        float dropRadius = Mathf.Max(VariantToFloat(invItem.Get(PropItemDropSize), 0.05f), 0.05f);
        float playerRadius = VariantToFloat(_player.Get(PropRadius), 0.0f);
        float minimumCenterDistance = playerRadius + dropRadius;

        shapeCast.Call(MethodConfigureDropProbe, dropRadius);
        if (_player is CollisionObject3D playerCollider)
            shapeCast.AddException(playerCollider);

        shapeCast.TargetPosition = new Vector3(0.0f, 0.0f, -0.001f);
        shapeCast.ForceShapecastUpdate();
        if (shapeCast.IsColliding())
        {
            shapeCast.TargetPosition = originalTargetPos;
            dropped3D.QueueFree();
            return false;
        }

        float configuredDistance = Mathf.Abs(originalTargetPos.Z - distanceOffset);
        float probeDistance = Mathf.Max(configuredDistance, minimumCenterDistance + 0.25f);

        shapeCast.TargetPosition = new Vector3(0.0f, 0.0f, -probeDistance);
        shapeCast.ForceShapecastUpdate();
        float safeFraction = shapeCast.GetClosestCollisionSafeFraction();
        float safeDropDistance = probeDistance * safeFraction;
        if (safeDropDistance < minimumCenterDistance)
        {
            shapeCast.TargetPosition = originalTargetPos;
            dropped3D.QueueFree();
            return false;
        }

        Vector3 castForward = -shapeCast.GlobalTransform.Basis.Z;
        Vector3 finalDropPos = shapeCast.GlobalPosition + safeDropDistance * castForward;
        shapeCast.TargetPosition = originalTargetPos;

        world.AddChild(dropped3D);
        if (_player.Get(PropBody).AsGodotObject() is Node3D playerBody)
            dropped3D.GlobalRotation = playerBody.GlobalRotation;
        dropped3D.Position = finalDropPos;

        Variant soundDrop = invItem.Get(PropSoundDrop);
        if (soundDrop.AsGodotObject() is not null)
            GetNodeOrNull("/root/Audio")?.Call(MethodPlaySound, soundDrop);

        dropped3D.Call(MethodFindInteractionNodes);
        Godot.Collections.Array interactionNodes = dropped3D.Get(PropInteractionNodes).AsGodotArray();
        foreach (Variant nodeVar in interactionNodes)
        {
            if (nodeVar.AsGodotObject() is GodotObject interactionNode && HasProperty(interactionNode, PropSlotData))
            {
                interactionNode.Set(PropSlotData, slotData);
                slotData.Call(MethodBindContentsOwner, dropped3D);
            }
        }

        return true;
    }

    public void DropCarriedObject()
    {
        ResolveHost();
        if (_pic is null || !VariantToBool(_pic.Get(PropIsCarrying), false))
            return;

        Node? carriedObj = _pic.Get(PropCarriedObject).AsGodotObject() as Node;
        float mass = GetCarriedObjectMass(carriedObj);
        float maxDrop = VariantToFloat(_pic.Get(PropMaxDropPower), 1.0f);
        float mult = VariantToFloat(_pic.Get(PropDropPowerMassMultiplier), 1.0f);
        float dropForce = Mathf.Clamp(mass * mult, 0.0f, maxDrop);
        carriedObj?.Call(MethodThrow, dropForce);
    }

    public float GetCarriedObjectMass(Node? carriedObject)
    {
        if (carriedObject is null || !IsInstanceValid(carriedObject))
            return 0.0f;

        Node? parent = carriedObject.GetParent();
        if (parent is RigidBody3D rb)
            return rb.Mass;
        if (parent is PhysicalBone3D bone)
            return bone.Mass;
        return 0.0f;
    }

    private async Task EquipWieldableAsync(Resource? wieldableItem)
    {
        ResolveHost();
        if (_pic is null)
            return;

        if (IsConsumableActionActive())
            return;

        if (wieldableItem is not null)
        {
            ResetWieldableContainerMotion();
            _pic.Set(PropEquippedWieldableItem, wieldableItem);

            Node? wieldableNode = wieldableItem.Call(MethodBuildWieldableScene).AsGodotObject() as Node;
            Node3D? container = _pic.Get(PropWieldableContainer).AsGodotObject() as Node3D;
            if (wieldableNode is not null && container is not null)
            {
                container.AddChild(wieldableNode);
                _pic.Set(PropEquippedWieldableNode, wieldableNode);
                wieldableNode.Set(PropItemReference, wieldableItem);
                GD.Print("PIC: Found ", wieldableItem.Get("name").AsString(), " in wieldable node array: ", wieldableNode.Name);
                wieldableNode.Call(MethodEquip, _pic);
                wieldableItem.Call(MethodUpdateWieldableData, _pic);
                await WaitForWieldTransitionAsync(wieldableNode);
            }

            if (IsInstanceValid(_pic))
                _pic.Set(PropIsChangingWieldables, false);
        }
        else
        {
            _pic.Set(PropIsChangingWieldables, false);
        }
    }

    private async Task WaitForWieldTransitionAsync(Node wieldableNode)
    {
        if (!IsInstanceValid(wieldableNode))
            return;

        if (wieldableNode.Get(PropWieldTween).AsGodotObject() is Tween tween && tween.IsValid() && tween.IsRunning())
        {
            await ToSignal(tween, Tween.SignalName.Finished);
            return;
        }

        if (wieldableNode.Get(PropAnimationPlayer).AsGodotObject() is AnimationPlayer anim && anim.IsPlaying())
        {
            SceneTreeTimer timer = GetTree().CreateTimer(anim.CurrentAnimationLength);
            await ToSignal(timer, SceneTreeTimer.SignalName.Timeout);
        }
    }

    private void TriggerMatchingInteraction(GodotObject target, string action, bool filterPickupTake)
    {
        if (_pic is null || _player is null)
            return;

        Godot.Collections.Array nodes = target.Get(PropInteractionNodes).AsGodotArray();
        bool isShowingUi = VariantToBool(_player.Get(PropIsShowingUi), false);

        foreach (Variant nodeVar in nodes)
        {
            if (nodeVar.AsGodotObject() is not GodotObject node || !IsInstanceValid(node))
                continue;

            if (node.Get(PropInputMapAction).AsString() != action || VariantToBool(node.Get(PropIsDisabled), false))
                continue;

            if (filterPickupTake
                && !IsScriptClass(node, ClassPickupComponent)
                && !IsScriptClass(node, ClassBackpackComponent)
                && !IsScriptClass(node, ClassExtendedPickupInteraction))
            {
                continue;
            }

            if (!VariantToBool(node.Get(PropIgnoreOpenGui), false) && isShowingUi)
                return;

            node.Call(MethodInteract, _pic);

            if (IsScriptClass(node, ClassDualInteraction) || IsScriptClass(node, ClassExtendedPickupInteraction))
                AwaitInteractionComplete(node);
            else if (IsInstanceValid(_pic))
                _pic.Call(MethodRebuildInteractionPrompts);

            break;
        }
    }

    private async void AwaitInteractionComplete(GodotObject node)
    {
        if (!IsInstanceValid(node) || !node.HasSignal(SignalInteractionComplete))
            return;

        await ToSignal(node, SignalInteractionComplete);
        if (_pic is not null && IsInstanceValid(_pic) && _pic.IsInsideTree())
            _pic.Call(MethodRebuildInteractionPrompts);
    }

    private void InterruptWieldableContainerMotion()
    {
        Node3D? container = _pic?.Get(PropWieldableContainer).AsGodotObject() as Node3D;
        if (container is not null && container.HasMethod(MethodInterruptMotion))
            container.Call(MethodInterruptMotion);
    }

    private void ResetWieldableContainerMotion()
    {
        Node3D? container = _pic?.Get(PropWieldableContainer).AsGodotObject() as Node3D;
        if (container is not null && container.HasMethod(MethodResetMotion))
            container.Call(MethodResetMotion);
    }

    private void ResolveHost()
    {
        _pic ??= GetParent() as Node3D;
        if (_pic is null)
            return;

        _player = _pic.Get(PropPlayer).AsGodotObject() as Node3D ?? _pic.GetParent() as Node3D;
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

    private static bool HasProperty(GodotObject obj, StringName propertyName)
    {
        string target = propertyName.ToString();
        foreach (Godot.Collections.Dictionary prop in obj.GetPropertyList())
        {
            if (prop.TryGetValue("name", out Variant nameVar) && nameVar.AsString() == target)
                return true;
        }
        return false;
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

    private static float VariantToFloat(Variant value, float fallback)
    {
        return value.VariantType switch
        {
            Variant.Type.Float => (float)value.AsDouble(),
            Variant.Type.Int => (float)value.AsInt64(),
            _ => fallback,
        };
    }
}
