using Godot;

namespace Cogito.Player;

// Handles player sitting, seat-to-seat moves, stand-up placement tweens, and fall ejection.
public partial class PlayerSeat : Node
{
    private const int PlacementOriginal = 0;
    private const int PlacementAuto = 1;
    private const int PlacementTransform = 2;
    private const int PlacementDisplacement = 3;

    private static readonly StringName MethodDebugLog = new("debug_log");
    private static readonly StringName MethodInteract = new("interact");

    private static readonly StringName PropCurrentSittableNode = new("_current_sittable_node");
    private static readonly StringName PropSitPositionNode = new("sit_position_node");
    private static readonly StringName PropLookMarkerNode = new("look_marker_node");
    private static readonly StringName PropHorizontalLookAngle = new("horizontal_look_angle");
    private static readonly StringName PropPhysicsSittable = new("physics_sittable");
    private static readonly StringName PropTweenDuration = new("tween_duration");
    private static readonly StringName PropRotationTweenDuration = new("rotation_tween_duration");
    private static readonly StringName PropPlacementOnLeave = new("placement_on_leave");
    private static readonly StringName PropLeaveNodePath = new("leave_node_path");
    private static readonly StringName PropEjectOnFall = new("eject_on_fall");
    private static readonly StringName PropEjectAngle = new("eject_angle");

    private static readonly StringName PropIsMovementPaused = new("is_movement_paused");
    private static readonly StringName PropJoystickHEvent = new("joystick_h_event");
    private static readonly StringName PropJoystickVEvent = new("joystick_v_event");
    private static readonly StringName PropJoyDeadzone = new("JOY_DEADZONE");
    private static readonly StringName PropJoyHSens = new("JOY_H_SENS");
    private static readonly StringName PropJoyVSens = new("JOY_V_SENS");
    private static readonly StringName PropInvertYAxis = new("INVERT_Y_AXIS");
    private static readonly StringName PropInteractionComponent = new("player_interaction_component");

    [Export] public Node3D? NeckNode { get; set; }
    [Export] public CollisionShape3D? StandingCollisionShape { get; set; }
    [Export] public CollisionShape3D? CrouchingCollisionShape { get; set; }
    [Export] public NavigationAgent3D? NavigationAgent { get; set; }
    [Export] public PlayerLook? LookNode { get; set; }

    public Transform3D OriginalPosition { get; set; } = Transform3D.Identity;
    public Vector3 DisplacementPosition { get; set; } = Vector3.Zero;
    public bool IsSitting { get; set; }
    public Vector3 SittableLookMarker { get; set; } = Vector3.Zero;
    public float SittableLookAngle { get; set; }
    public bool MovingSeat { get; set; }
    public Basis OriginalNeckBasis { get; set; } = Basis.Identity;
    public bool IsEjected { get; set; }
    public bool CurrentlyTweening { get; set; }

    private CharacterBody3D? _player;

    public override void _Ready()
    {
        ResolveNodes();
    }

    public void ToggleSitting()
    {
        if (IsSitting)
            StandUp();
        else
            SitDown();
    }

    public void OnSitRequested(Node? _sittable)
    {
        if (!IsSitting)
            SitDown();
    }

    public void OnStandRequested()
    {
        if (IsSitting)
            StandUp();
    }

    public void OnSeatMoveRequested(Node? _sittable)
    {
        MovingSeat = true;
        SitDown();
    }

    public void SitDown()
    {
        ResolveNodes();
        if (_player is null)
            return;

        if (StandingCollisionShape is not null)
            StandingCollisionShape.Disabled = true;
        if (CrouchingCollisionShape is not null)
            CrouchingCollisionShape.Disabled = true;
        IsEjected = false;

        Node3D? sittable = GetCurrentSittable();
        if (sittable is null)
            return;

        IsSitting = true;
        _player.SetPhysicsProcess(false);

        if (sittable.Get(PropLookMarkerNode).AsGodotObject() is Node3D lookMarker)
            SittableLookMarker = lookMarker.GlobalTransform.Origin;
        SittableLookAngle = GetObjectFloat(sittable, PropHorizontalLookAngle, 120.0f);

        if (!MovingSeat)
        {
            OriginalPosition = _player.GlobalTransform;
            if (NeckNode is not null)
                OriginalNeckBasis = NeckNode.GlobalTransform.Basis;
            DisplacementPosition = sittable.GlobalTransform.Origin - _player.GlobalTransform.Origin;
        }

        bool physicsSittable = GetObjectBool(sittable, PropPhysicsSittable, false);
        Node3D? sitPositionNode = sittable.Get(PropSitPositionNode).AsGodotObject() as Node3D;
        double tweenDuration = GetObjectFloat(sittable, PropTweenDuration, 0.8f);

        CurrentlyTweening = true;
        if (physicsSittable)
            _player.SetPhysicsProcess(true);

        if (sitPositionNode is not null)
        {
            Tween tween = _player.CreateTween();
            tween.TweenProperty(_player, "global_transform", sitPositionNode.GlobalTransform, tweenDuration);
            tween.TweenCallback(Callable.From(SitDownFinished));
        }
        else
        {
            SitDownFinished();
        }
    }

    public void StandUp()
    {
        ResolveNodes();
        if (_player is null)
            return;

        Node3D? sittable = GetCurrentSittable();
        if (sittable is null)
            return;

        IsSitting = false;
        _player.SetPhysicsProcess(false);

        int placementOnLeave = GetObjectInt(sittable, PropPlacementOnLeave, PlacementOriginal);
        switch (placementOnLeave)
        {
            case PlacementOriginal:
                MoveToOriginalPosition(sittable);
                break;
            case PlacementAuto:
                MoveToNearbyLocation(sittable);
                break;
            case PlacementTransform:
                MoveToLeaveNode(sittable);
                break;
            case PlacementDisplacement:
                MoveToDisplacementPosition(sittable);
                break;
        }

        MovingSeat = false;
    }

    public void ProcessOnSittable(double _delta)
    {
        ResolveNodes();
        if (_player is null)
            return;

        Node3D? sittable = GetCurrentSittable();
        if (sittable is null)
            return;

        if (!GetPlayerBool(PropIsMovementPaused, false) && LookNode is not null)
        {
            float horizontalAngle = GetObjectFloat(sittable, PropHorizontalLookAngle, 120.0f);
            LookNode.ApplySittingGamepadLook(
                _player.Get(PropJoystickHEvent).AsGodotObject() as InputEventJoypadMotion,
                _player.Get(PropJoystickVEvent).AsGodotObject() as InputEventJoypadMotion,
                GetPlayerFloat(PropJoyDeadzone, 0.25f),
                GetPlayerFloat(PropJoyHSens, 2.0f),
                GetPlayerFloat(PropJoyVSens, 2.0f),
                GetPlayerBool(PropInvertYAxis, true),
                horizontalAngle,
                180.0f);
        }

        if (!CurrentlyTweening && sittable.Get(PropSitPositionNode).AsGodotObject() is Node3D sitPositionNode)
            _player.GlobalTransform = sitPositionNode.GlobalTransform;

        if (GetObjectBool(sittable, PropEjectOnFall, false) && !IsEjected)
        {
            Vector3 chairUp = sittable.GlobalTransform.Basis.Y;
            float angleToUp = Mathf.RadToDeg(chairUp.AngleTo(Vector3.Up));
            float ejectAngle = GetObjectFloat(sittable, PropEjectAngle, 45.0f);
            if (angleToUp > ejectAngle)
            {
                IsEjected = true;
                GodotObject? interactionComponent = _player.Get(PropInteractionComponent).AsGodotObject();
                sittable.Call(MethodInteract, interactionComponent);
            }
        }
    }

    private void SitDownFinished()
    {
        ResolveNodes();
        if (_player is null)
            return;

        IsSitting = true;
        _player.SetPhysicsProcess(true);
        Node3D? sittable = GetCurrentSittable();
        if (StandingCollisionShape is not null)
            StandingCollisionShape.Disabled = true;
        if (CrouchingCollisionShape is not null)
            CrouchingCollisionShape.Disabled = true;
        CurrentlyTweening = false;

        if (SittableLookMarker != Vector3.Zero && NeckNode is not null && sittable is not null)
        {
            double rotationTweenDuration = GetObjectFloat(sittable, PropRotationTweenDuration, 0.4f);
            Tween tween = _player.CreateTween();
            Transform3D targetTransform = NeckNode.GlobalTransform.LookingAt(SittableLookMarker, Vector3.Up);
            tween.TweenProperty(NeckNode, "global_transform:basis", targetTransform.Basis, rotationTweenDuration);
        }
    }

    private void MoveToOriginalPosition(Node3D sittable)
    {
        if (_player is null || NeckNode is null)
            return;

        CurrentlyTweening = true;
        double tweenDuration = GetObjectFloat(sittable, PropTweenDuration, 0.8f);
        double rotationTweenDuration = GetObjectFloat(sittable, PropRotationTweenDuration, 0.4f);

        Tween tween = _player.CreateTween();
        tween.TweenProperty(_player, "global_transform", OriginalPosition, tweenDuration);
        tween.TweenProperty(NeckNode, "global_transform:basis", OriginalNeckBasis, rotationTweenDuration);
        tween.TweenCallback(Callable.From(StandUpFinished));
    }

    private void MoveToLeaveNode(Node3D sittable)
    {
        if (_player is null || NeckNode is null)
            return;

        CurrentlyTweening = true;
        NodePath leavePath = sittable.Get(PropLeaveNodePath).AsNodePath();
        if (!leavePath.IsEmpty)
        {
            if (sittable.GetNodeOrNull(leavePath) is Node3D leaveNode)
            {
                double tweenDuration = GetObjectFloat(sittable, PropTweenDuration, 0.8f);
                double rotationTweenDuration = GetObjectFloat(sittable, PropRotationTweenDuration, 0.4f);
                Tween tween = _player.CreateTween();
                tween.TweenProperty(_player, "global_transform", leaveNode.GlobalTransform, tweenDuration);
                tween.TweenProperty(NeckNode, "global_transform:basis", OriginalNeckBasis, rotationTweenDuration);
                tween.TweenCallback(Callable.From(StandUpFinished));
            }
            else
            {
                DebugLogAlways("CogitoProjectile", "No leave node found. Returning to Original position");
                MoveToOriginalPosition(sittable);
            }
        }
    }

    private void MoveToNearbyLocation(Node3D sittable)
    {
        if (_player is null || NeckNode is null)
            return;

        DebugLogAlways("CogitoPlayer", "Attempting to find available locations to move player to");
        Vector3 seatPosition = sittable.GlobalTransform.Origin;
        float exitDistance = 1.0f;
        const float maxDistance = 10.0f;
        const float stepIncrease = 0.5f;
        const int maxAttempts = 10;
        const float navmeshOffsetY = 0.25f;
        int attempts = 0;

        if (NavigationAgent is not null)
        {
            while (attempts < maxAttempts)
            {
                Vector3 randomDir = new Vector3(
                    (float)GD.RandRange(-0.1, 0.1),
                    (float)GD.RandRange(-0.1, 0.1),
                    (float)GD.RandRange(-0.1, 0.1)).Normalized();

                Vector3 candidatePos = seatPosition + randomDir * exitDistance;
                candidatePos.Y = navmeshOffsetY;
                NavigationAgent.TargetPosition = candidatePos;

                if (NavigationAgent.IsNavigationFinished())
                {
                    CurrentlyTweening = true;
                    Vector3 targetPos = NavigationAgent.TargetPosition;
                    targetPos.Y += 1.0f;
                    NavigationAgent.TargetPosition = targetPos;

                    double tweenDuration = GetObjectFloat(sittable, PropTweenDuration, 0.8f);
                    double rotationTweenDuration = GetObjectFloat(sittable, PropRotationTweenDuration, 0.4f);
                    Tween tween = _player.CreateTween();
                    tween.TweenProperty(_player, "global_transform:origin", targetPos, tweenDuration);
                    tween.TweenProperty(NeckNode, "global_transform:basis", OriginalNeckBasis, rotationTweenDuration);
                    tween.TweenCallback(Callable.From(StandUpFinished));
                    return;
                }

                exitDistance += stepIncrease;
                attempts++;
                if (exitDistance > maxDistance)
                    exitDistance = 1.0f;
            }
        }

        DebugLogAlways("CogitoPlayer", $"No available location found after {attempts} tries. Testing for leave node.");
        MoveToLeaveNode(sittable);
    }

    private void MoveToDisplacementPosition(Node3D sittable)
    {
        if (_player is null || NeckNode is null)
            return;

        double tweenDuration = GetObjectFloat(sittable, PropTweenDuration, 0.8f);
        double rotationTweenDuration = GetObjectFloat(sittable, PropRotationTweenDuration, 0.4f);
        Transform3D newTransform = _player.GlobalTransform;
        newTransform.Origin = sittable.GlobalTransform.Origin - DisplacementPosition;

        Tween tween = _player.CreateTween();
        tween.TweenProperty(_player, "global_transform", newTransform, tweenDuration);
        tween.TweenProperty(NeckNode, "global_transform:basis", OriginalNeckBasis, rotationTweenDuration);
        tween.TweenCallback(Callable.From(StandUpFinished));
    }

    private void StandUpFinished()
    {
        ResolveNodes();
        if (_player is null)
            return;

        IsSitting = false;
        _player.SetPhysicsProcess(true);
        if (StandingCollisionShape is not null)
            StandingCollisionShape.Disabled = false;

        Transform3D gt = _player.GlobalTransform;
        gt.Basis = Basis.Identity;
        _player.GlobalTransform = gt;

        if (NeckNode is not null)
        {
            Transform3D nt = NeckNode.GlobalTransform;
            nt.Basis = OriginalNeckBasis;
            NeckNode.GlobalTransform = nt;
        }

        CurrentlyTweening = false;
    }

    private Node3D? GetCurrentSittable()
    {
        return GetNodeOrNull("/root/CogitoSceneManager")?.Get(PropCurrentSittableNode).AsGodotObject() as Node3D;
    }

    private void DebugLogAlways(string source, string message)
    {
        GetNodeOrNull("/root/CogitoGlobals")?.Call(MethodDebugLog, true, source, message);
    }

    private float GetPlayerFloat(StringName prop, float fallback)
    {
        return _player is null ? fallback : GetObjectFloat(_player, prop, fallback);
    }

    private bool GetPlayerBool(StringName prop, bool fallback)
    {
        return _player is null ? fallback : GetObjectBool(_player, prop, fallback);
    }

    private static float GetObjectFloat(GodotObject obj, StringName prop, float fallback)
    {
        Variant value = obj.Get(prop);
        return value.VariantType switch
        {
            Variant.Type.Float => (float)value.AsDouble(),
            Variant.Type.Int => (float)value.AsInt64(),
            _ => fallback,
        };
    }

    private static int GetObjectInt(GodotObject obj, StringName prop, int fallback)
    {
        Variant value = obj.Get(prop);
        return value.VariantType switch
        {
            Variant.Type.Int => (int)value.AsInt64(),
            Variant.Type.Float => (int)value.AsDouble(),
            _ => fallback,
        };
    }

    private static bool GetObjectBool(GodotObject obj, StringName prop, bool fallback)
    {
        Variant value = obj.Get(prop);
        return value.VariantType == Variant.Type.Bool ? value.AsBool() : fallback;
    }

    private void ResolveNodes()
    {
        _player ??= GetParent() as CharacterBody3D;
        if (_player is null)
            return;

        NeckNode ??= _player.GetNodeOrNull<Node3D>("Body/Neck");
        StandingCollisionShape ??= _player.GetNodeOrNull<CollisionShape3D>("StandingCollisionShape");
        CrouchingCollisionShape ??= _player.GetNodeOrNull<CollisionShape3D>("CrouchingCollisionShape");
        NavigationAgent ??= _player.GetNodeOrNull<NavigationAgent3D>("NavigationAgent3D");
        LookNode ??= _player.GetNodeOrNull<PlayerLook>("PlayerLook");
    }
}
