using Godot;

namespace Cogito.Player;

// Owns one pending consumable animation, context validation, and cancellation without holding UI/movement state.
public partial class DrinkAction : Node
{
    private const int ConsumableValueTypeCurrent = 0;

    private static readonly StringName AnimDrink = new("drink");
    private static readonly StringName BackpackSlot = new("backpack");

    private static readonly StringName SignalPlayerStateLoaded = new("player_state_loaded");
    private static readonly StringName SignalDeath = new("death");
    private static readonly StringName SignalInventoryUpdated = new("inventory_updated");

    private static readonly StringName MethodAttemptPrimary = new("attempt_action_primary");
    private static readonly StringName MethodAttemptSecondary = new("attempt_action_secondary");
    private static readonly StringName MethodApplyCompletedUse = new("apply_completed_use");
    private static readonly StringName MethodNullOutSlots = new("null_out_slots");
    private static readonly StringName MethodGetEquipped = new("get_equipped");

    private static readonly StringName PropUseScene = new("use_scene");
    private static readonly StringName PropInventoryItem = new("inventory_item");
    private static readonly StringName PropQuantity = new("quantity");
    private static readonly StringName PropInventorySlots = new("inventory_slots");
    private static readonly StringName PropInventoryData = new("inventory_data");
    private static readonly StringName PropOwner = new("owner");
    private static readonly StringName PropEquipment = new("equipment");
    private static readonly StringName PropContents = new("contents");
    private static readonly StringName PropPlayerAttributes = new("player_attributes");
    private static readonly StringName PropAttributeName = new("attribute_name");
    private static readonly StringName PropValueToChange = new("value_to_change");
    private static readonly StringName PropAttributeChangeAmount = new("attribute_change_amount");
    private static readonly StringName PropIsLocked = new("is_locked");
    private static readonly StringName PropValueCurrent = new("value_current");
    private static readonly StringName PropValueMax = new("value_max");
    private static readonly StringName PropIsDead = new("is_dead");
    private static readonly StringName PropIsCarrying = new("is_carrying");
    private static readonly StringName PropIsChangingWieldables = new("is_changing_wieldables");
    private static readonly StringName PropEquippedWieldableNode = new("equipped_wieldable_node");
    private static readonly StringName PropAnimationPlayer = new("animation_player");

    [Signal]
    public delegate void FinishedEventHandler(bool completed);

    [Export] public Camera3D? Camera { get; set; }
    [Export] public Node3D? InteractionComponent { get; set; }

    public bool IsActive { get; private set; }

    private Node? _player;
    private GodotObject? _playerInventory;
    private GodotObject? _inventory;
    private GodotObject? _sourceOwner;
    private GodotObject? _slot;
    private GodotObject? _item;
    private Node3D? _view;
    private Node3D? _weapon;
    private bool _weaponWasVisible;

    public override void _Ready()
    {
        ResolveReferences();
        if (_player is null)
            return;

        Callable cancelCallable = Callable.From(Cancel);
        if (_player.HasSignal(SignalPlayerStateLoaded) && !_player.IsConnected(SignalPlayerStateLoaded, cancelCallable))
            _player.Connect(SignalPlayerStateLoaded, cancelCallable);

        Node? health = _player.GetNodeOrNull("HealthAttribute");
        if (health is not null && health.HasSignal(SignalDeath) && !health.IsConnected(SignalDeath, cancelCallable))
            health.Connect(SignalDeath, cancelCallable);
    }

    public override void _ExitTree()
    {
        Cancel();
    }

    public bool Begin(Resource? item, Resource? inventory, Resource? slot)
    {
        ResolveReferences();
        if (IsActive || !IsAlive() || Camera is null || !IsInstanceValid(Camera)
            || InteractionComponent is null || !IsInstanceValid(InteractionComponent))
        {
            return false;
        }

        if (item is null || inventory is null || slot is null)
            return false;

        if (item.Get(PropUseScene).AsGodotObject() is not PackedScene useScene)
            return false;

        if (slot.Get(PropInventoryItem).AsGodotObject() != item)
            return false;

        if (VariantToInt(slot.Get(PropQuantity), 0) <= 0)
            return false;

        Godot.Collections.Array slots = inventory.Get(PropInventorySlots).AsGodotArray();
        if (!slots.Contains(Variant.From(slot)))
            return false;

        if (VariantToBool(InteractionComponent.Get(PropIsCarrying), false)
            || VariantToBool(InteractionComponent.Get(PropIsChangingWieldables), false)
            || !CanRecover(item))
        {
            return false;
        }

        Node3D? weapon = InteractionComponent.Get(PropEquippedWieldableNode).AsGodotObject() as Node3D;
        if (weapon is not null && IsInstanceValid(weapon))
        {
            if (weapon.Get(PropAnimationPlayer).AsGodotObject() is AnimationPlayer weaponAnimator
                && weaponAnimator.IsPlaying())
            {
                return false;
            }
        }
        else
        {
            weapon = null;
        }

        Node? sceneNode = useScene.Instantiate();
        if (sceneNode is not Node3D view)
        {
            sceneNode?.Free();
            return false;
        }

        AnimationPlayer? animator = view.GetNodeOrNull<AnimationPlayer>("AnimationPlayer");
        if (animator is null || !animator.HasAnimation(AnimDrink))
        {
            view.Free();
            return false;
        }

        // Releases must reach the weapon before active guards begin rejecting presses.
        if (weapon is not null)
        {
            InteractionComponent.Call(MethodAttemptPrimary, true);
            InteractionComponent.Call(MethodAttemptSecondary, true);
            _weapon = weapon;
            _weaponWasVisible = _weapon.Visible;
            _weapon.Hide();
        }
        else
        {
            _weapon = null;
        }

        _item = item;
        _inventory = inventory;
        _sourceOwner = inventory.Get(PropOwner).AsGodotObject();
        _playerInventory = _player?.Get(PropInventoryData).AsGodotObject();
        _slot = slot;
        _view = view;
        IsActive = true;

        animator.AnimationFinished += animName => OnAnimationFinished(animName, view);
        Camera.AddChild(view);
        animator.Play(AnimDrink);
        return true;
    }

    public void Cancel()
    {
        if (IsActive)
            Finish(false);
    }

    private void OnAnimationFinished(StringName animationName, Node3D view)
    {
        if (!IsActive || view != _view || animationName != AnimDrink)
            return;

        bool completed = false;
        if (ContextIsValid() && _item is not null && CanRecover(_item) && _player is not null)
        {
            completed = VariantToBool(_item.Call(MethodApplyCompletedUse, _player), false);
            if (completed && _slot is not null && _inventory is not null)
            {
                int quantity = VariantToInt(_slot.Get(PropQuantity), 0) - 1;
                _slot.Set(PropQuantity, quantity);
                if (quantity <= 0)
                    _inventory.Call(MethodNullOutSlots, _slot);
                _inventory.EmitSignal(SignalInventoryUpdated, _inventory);
            }
        }

        Finish(completed);
    }

    private bool ContextIsValid()
    {
        if (!IsAlive() || _player is null || _player.Get(PropInventoryData).AsGodotObject() != _playerInventory)
            return false;

        if (_inventory is null || !IsInstanceValid(_inventory) || _slot is null || !IsInstanceValid(_slot))
            return false;

        if (_slot.Get(PropInventoryItem).AsGodotObject() != _item || VariantToInt(_slot.Get(PropQuantity), 0) <= 0)
            return false;

        Godot.Collections.Array slots = _inventory.Get(PropInventorySlots).AsGodotArray();
        if (!slots.Contains(Variant.From(_slot)))
            return false;

        GodotObject? invOwner = _inventory.Get(PropOwner).AsGodotObject();
        if (_inventory == _playerInventory)
            return invOwner == _player;

        if (invOwner == _player)
        {
            GodotObject? equipment = _player.Get(PropEquipment).AsGodotObject();
            if (equipment is not null)
            {
                GodotObject? backpack = equipment.Call(MethodGetEquipped, BackpackSlot).AsGodotObject();
                if (backpack is not null && backpack.Get(PropContents).AsGodotObject() == _inventory)
                    return true;
            }
        }

        // An external source must still own this exact inventory after UI toggles.
        return _sourceOwner is Node sourceNode
            && IsInstanceValid(sourceNode)
            && sourceNode.IsInsideTree()
            && !sourceNode.IsQueuedForDeletion()
            && sourceNode.Get(PropInventoryData).AsGodotObject() == _inventory
            && invOwner == _sourceOwner;
    }

    private bool CanRecover(GodotObject item)
    {
        if (_player is null)
            return false;

        Godot.Collections.Dictionary attributes = _player.Get(PropPlayerAttributes).AsGodotDictionary();
        Variant attrName = item.Get(PropAttributeName);
        if (!attributes.TryGetValue(attrName, out Variant attrVar))
            return false;

        if (attrVar.AsGodotObject() is not GodotObject attribute || !IsInstanceValid(attribute))
            return false;

        bool isLocked = VariantToBool(attribute.Get(PropIsLocked), false);
        int valueToChange = VariantToInt(item.Get(PropValueToChange), -1);
        float changeAmount = VariantToFloat(item.Get(PropAttributeChangeAmount), 0.0f);
        float valueCurrent = VariantToFloat(attribute.Get(PropValueCurrent), 0.0f);
        float valueMax = VariantToFloat(attribute.Get(PropValueMax), 0.0f);

        return !isLocked
            && valueToChange == ConsumableValueTypeCurrent
            && changeAmount > 0.0f
            && valueCurrent < valueMax;
    }

    private bool IsAlive()
    {
        if (_player is null
            || !IsInstanceValid(_player)
            || !_player.IsInsideTree()
            || _player.IsQueuedForDeletion()
            || VariantToBool(_player.Get(PropIsDead), false))
        {
            return false;
        }

        Node? health = _player.GetNodeOrNull("HealthAttribute");
        return health is not null && VariantToFloat(health.Get(PropValueCurrent), 0.0f) > 0.0f;
    }

    private void Finish(bool completed)
    {
        IsActive = false;
        if (_view is not null && IsInstanceValid(_view))
        {
            AnimationPlayer? animator = _view.GetNodeOrNull<AnimationPlayer>("AnimationPlayer");
            animator?.Stop();
            _view.QueueFree();
        }

        if (IsAlive()
            && _weapon is not null
            && IsInstanceValid(_weapon)
            && InteractionComponent is not null
            && IsInstanceValid(InteractionComponent)
            && InteractionComponent.Get(PropEquippedWieldableNode).AsGodotObject() == _weapon)
        {
            _weapon.Visible = _weaponWasVisible;
        }

        _view = null;
        _weapon = null;
        _item = null;
        _slot = null;
        _inventory = null;
        _sourceOwner = null;
        _playerInventory = null;
        EmitSignal(SignalName.Finished, completed);
    }

    private void ResolveReferences()
    {
        _player ??= GetParent();
        if (_player is not null)
        {
            Camera ??= _player.GetNodeOrNull<Camera3D>("Body/Neck/Head/Eyes/Camera");
            InteractionComponent ??= _player.GetNodeOrNull<Node3D>("PlayerInteractionComponent");
        }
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
