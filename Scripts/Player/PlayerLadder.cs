using System;
using System.Collections.Generic;
using Godot;

namespace Cogito.Player;

// Handles [F]-mounted and legacy ladder climbing, procedural 3D rung bar scanning,
// rail centering, top-deck auto-vault, rung step foley, and clean [F] / Jump / ground dismounts.
public partial class PlayerLadder : Node
{
    private const float LadderJumpScale = 0.5f;
    private const float PlayerFootOffsetY = -0.80f;
    private const float DefaultRungSpacingMeters = 0.36f;
    private const float ClimberStandoffMeters = 0.30f;
    private const float SteepLookDownDot = 0.82f; // ~55 deg downward look before W inverts to descend

    private static readonly StringName ActionLeft = new("left");
    private static readonly StringName ActionRight = new("right");
    private static readonly StringName ActionForward = new("forward");
    private static readonly StringName ActionBack = new("back");
    private static readonly StringName ActionSprint = new("sprint");
    private static readonly StringName ActionJump = new("jump");

    private static readonly StringName PropValueCurrent = new("value_current");

    [Export] public Node3D? BodyNode { get; set; }
    [Export] public Camera3D? CameraNode { get; set; }
    [Export] public PlayerLook? LookNode { get; set; }
    [Export] public PlayerMovement? MovementNode { get; set; }

    public bool OnLadder
    {
        get => _onLadder;
        set
        {
            _onLadder = value;
            if (!value)
            {
                _hasMountedBounds = false;
                _topVaultActive = false;
                _lastVerticalSpeed = 0.0f;
            }
        }
    }

    public bool LadderOnCooldown { get; set; }

    public bool HasMountedZone => _hasMountedBounds;
    public bool IsTopVaulting => _topVaultActive;
    public Vector3 ActiveLadderOutwardDir => _ladderOutwardDir;
    public Vector3 RungFaceWorldXz => _rungFaceXz;
    public float RungHalfWidth => _detectedRungHalfWidth;
    public float RungBarRadius => _detectedRungRadius;
    public float ClimbVerticalSpeed => _lastVerticalSpeed;
    public ReadOnlySpan<float> DetectedRungYs => _detectedRungYs;

    private bool _onLadder;
    private bool _hasMountedBounds;
    private Vector3 _ladderOutwardDir = Vector3.Back;
    private Vector3 _climbAnchorXz = Vector3.Zero;
    private Vector3 _rungFaceXz = Vector3.Zero;
    private float _bottomY;
    private float _topBoxY;
    private bool _hasTopDeck;
    private float _topDeckY;
    private float _legacyMaxY = float.PositiveInfinity;

    private float[] _detectedRungYs = [];
    private float _detectedRungHalfWidth = 0.44f;
    private float _detectedRungRadius = 0.03f;

    private bool _topVaultActive;
    private float _topVaultElapsed;
    private const float TopVaultDuration = 0.24f;
    private Vector3 _topVaultStart;
    private Vector3 _topVaultApex;
    private Vector3 _topVaultEnd;

    private float _lastVerticalSpeed;
    private int _lastRungIndex = int.MinValue;

    private CogitoPlayer? _player;
    private Node3D? _headNode;
    private Node3D? _aimAnchor;
    private AudioStreamPlayer3D? _footstepPlayer;

    public override void _Ready()
    {
        ResolveNodes();
    }

    public float[] GetDetectedRungYs() => _detectedRungYs;

    public void ClearCooldown()
    {
        LadderOnCooldown = false;
    }

    public void DismountLadder()
    {
        if (!_onLadder)
            return;
        OnLadder = false;
        if (_player is not null)
        {
            _player.Velocity = new Vector3(_player.Velocity.X * 0.25f, Mathf.Min(_player.Velocity.Y, 0.0f), _player.Velocity.Z * 0.25f);
            if (MovementNode is not null)
                MovementNode.MainVelocity = _player.Velocity;
        }
        StartCooldown(0.25f);
    }

    /// <summary>
    /// Explicit [F] interaction mount from LadderZone: scans physical 3D ladder rungs and mounts cleanly.
    /// </summary>
    public void MountLadder(CollisionShape3D? ladder, Vector3 ladderDir)
    {
        ResolveNodes();
        if (_player is null || ladder is null || BodyNode is null)
            return;

        Vector3 flatOutward = new Vector3(ladderDir.X, 0.0f, ladderDir.Z);
        if (flatOutward.LengthSquared() < 0.0001f)
            flatOutward = Vector3.Back;
        flatOutward = flatOutward.Normalized();

        Vector3 boxSize = ladder.Shape is BoxShape3D box ? box.Size : new Vector3(1.0f, 4.0f, 0.6f);
        Vector3 zoneCenter = ladder.GlobalPosition;

        _ladderOutwardDir = flatOutward;
        _rungFaceXz = zoneCenter - flatOutward * 0.26f;
        _bottomY = zoneCenter.Y - boxSize.Y * 0.5f;
        _topBoxY = zoneCenter.Y + boxSize.Y * 0.5f;

        // Procedurally scan nearby ladder meshes/colliders to measure exact 3D rung positions and center XZ
        ScanLadderRungs(ladder, flatOutward);

        _climbAnchorXz = _rungFaceXz + flatOutward * ClimberStandoffMeters;
        ProbeTopLandingDeck();

        _player.try_crouch = false;
        _player.is_crouching = false;

        float footY = _player.GlobalPosition.Y + PlayerFootOffsetY;
        float topRefY = _hasTopDeck ? _topDeckY : _topBoxY;
        bool mountingFromTop = footY >= topRefY - 0.35f;

        Vector3 targetPos;
        if (mountingFromTop)
        {
            float safeUpperOriginY = topRefY - 0.32f;
            targetPos = new Vector3(_climbAnchorXz.X, safeUpperOriginY, _climbAnchorXz.Z);
        }
        else
        {
            float clampedOriginY = Mathf.Clamp(_player.GlobalPosition.Y, _bottomY - PlayerFootOffsetY + 0.06f, topRefY - PlayerFootOffsetY - 0.05f);
            targetPos = new Vector3(_climbAnchorXz.X, clampedOriginY, _climbAnchorXz.Z);
        }

        _player.GlobalPosition = targetPos;
        _player.Velocity = Vector3.Zero;
        if (MovementNode is not null)
        {
            MovementNode.MainVelocity = Vector3.Zero;
            MovementNode.IsSprinting = false;
        }

        float desiredYaw = Mathf.Atan2(flatOutward.X, flatOutward.Z);
        BodyNode.GlobalRotation = new Vector3(0.0f, desiredYaw, 0.0f);
        if (mountingFromTop && _headNode is not null)
            _headNode.Rotation = new Vector3(Mathf.Clamp(_headNode.Rotation.X, Mathf.DegToRad(-35.0f), Mathf.DegToRad(-12.0f)), 0.0f, 0.0f);

        _onLadder = true;
        _hasMountedBounds = true;
        _topVaultActive = false;
        _lastVerticalSpeed = 0.0f;
        _lastRungIndex = FindClosestRungIndex(_player.GlobalPosition.Y + PlayerFootOffsetY);
        StartCooldown(0.30f);
    }

    /// <summary>
    /// Legacy API preserved for isolated unit fixtures (player_traversal_check.gd / movement_check.gd).
    /// </summary>
    public void EnterLadder(CollisionShape3D? ladder, Vector3 ladderDir)
    {
        ResolveNodes();
        if (_player is null || ladder is null || CameraNode is null)
            return;

        Basis lookVector = _aimAnchor?.GlobalBasis.Orthonormalized() ?? CameraNode.GetCameraTransform().Basis;
        bool lookingAway = lookVector.Z.Dot(ladderDir) < 0.33f;
        bool lookingDown = lookVector.Z.Dot(Vector3.Up) > 0.5f;
        if (lookingDown || !lookingAway)
        {
            Vector3 offset = _player.GlobalPosition - ladder.GlobalPosition;
            if (offset.Dot(ladderDir) < -0.1f)
                _player.GlobalTranslate(ladderDir * offset.Length() / 4.0f);

            float halfH = ladder.Shape is BoxShape3D b ? b.Size.Y * 0.5f : 2.5f;
            _legacyMaxY = ladder.GlobalPosition.Y + halfH + 1.5f;
            Vector3 flatOut = new Vector3(ladderDir.X, 0.0f, ladderDir.Z);
            _ladderOutwardDir = flatOut.LengthSquared() > 0.0001f ? flatOut.Normalized() : Vector3.Back;
            _rungFaceXz = _player.GlobalPosition - _ladderOutwardDir * ClimberStandoffMeters;
            _bottomY = ladder.GlobalPosition.Y - halfH;
            _topBoxY = ladder.GlobalPosition.Y + halfH;
            BuildFallbackRungs();

            _hasMountedBounds = false;
            _topVaultActive = false;
            _lastRungIndex = FindClosestRungIndex(_player.GlobalPosition.Y + PlayerFootOffsetY);

            StartCooldown(_player.LADDER_COOLDOWN);
            _onLadder = true;
        }
    }

    public void ProcessOnLadder(double delta)
    {
        ResolveNodes();
        if (_player is null || BodyNode is null || CameraNode is null || MovementNode is null)
            return;

        float dt = Mathf.Max((float)delta, 0.0001f);

        if (_topVaultActive)
        {
            AdvanceTopVault(dt);
            return;
        }

        bool isMovementPaused = _player.is_movement_paused;
        Vector2 inputDir = !isMovementPaused
            ? Input.GetVector(ActionLeft, ActionRight, ActionForward, ActionBack)
            : Vector2.Zero;

        float ladderSpeed = _player.LADDER_SPEED;
        bool canSprintOnLadder = _player.CAN_SPRINT_ON_LADDER;
        if (canSprintOnLadder && Input.IsActionPressed(ActionSprint) && inputDir.LengthSquared() > 0.1f)
        {
            MovementNode.IsSprinting = true;
            GodotObject? staminaAttr = _player.stamina_attribute;
            if (staminaAttr is not null && VariantToFloat(staminaAttr.Get(PropValueCurrent), 0.0f) > 0.0f)
                ladderSpeed = _player.LADDER_SPRINT_SPEED;
        }
        else
        {
            MovementNode.IsSprinting = false;
        }

        if (!isMovementPaused && LookNode is not null)
        {
            LookNode.ApplyGamepadLook(
                _player.joystick_h_event,
                _player.joystick_v_event,
                _player.JOY_DEADZONE,
                _player.JOY_H_SENS,
                _player.JOY_V_SENS,
                _player.INVERT_Y_AXIS);
        }

        Basis lookVector = _aimAnchor?.GlobalBasis.Orthonormalized() ?? CameraNode.GetCameraTransform().Basis;
        bool jump = !isMovementPaused && Input.IsActionPressed(ActionJump);
        if (jump)
        {
            Vector3 pushVel;
            if (_hasMountedBounds)
            {
                pushVel = _ladderOutwardDir * 3.0f + Vector3.Up * (_player.JUMP_VELOCITY * 0.45f);
            }
            else
            {
                float jumpVel = _player.JUMP_VELOCITY * LadderJumpScale;
                pushVel = lookVector * new Vector3(jumpVel, jumpVel, jumpVel);
            }

            MovementNode.MainVelocity = pushVel;
            _player.Velocity = pushVel;
            OnLadder = false;
            StartCooldown(0.35f);
            _player.MoveAndSlide();
            return;
        }

        bool lookingDown = lookVector.Z.Dot(Vector3.Up) > SteepLookDownDot;
        float yDir = lookingDown ? 1.0f : -1.0f;

        if (_hasMountedBounds)
        {
            float ladderYaw = Mathf.Atan2(_ladderOutwardDir.X, _ladderOutwardDir.Z);
            float yawDiff = Mathf.Wrap(BodyNode.GlobalRotation.Y - ladderYaw, -Mathf.Pi, Mathf.Pi);
            float clampedDiff = Mathf.Clamp(yawDiff, Mathf.DegToRad(-55.0f), Mathf.DegToRad(55.0f));
            if (Mathf.Abs(yawDiff - clampedDiff) > 0.001f)
                BodyNode.GlobalRotation = new Vector3(0.0f, ladderYaw + clampedDiff, 0.0f);

            float verticalFactor = inputDir.Y * yDir;
            float vy = verticalFactor * ladderSpeed;
            float footY = _player.GlobalPosition.Y + PlayerFootOffsetY;

            if (vy > 0.05f)
            {
                if (_hasTopDeck && footY >= _topDeckY - 0.22f)
                {
                    BeginTopVault();
                    return;
                }
                if (!_hasTopDeck && footY >= _topBoxY)
                {
                    vy = 0.0f;
                }
            }

            // Keep climber centered squarely in front of the detected rungs so hands never drift off the bars
            Vector3 rightAxis = Vector3.Up.Cross(_ladderOutwardDir).Normalized();
            Vector3 desiredXz = _climbAnchorXz + rightAxis * (inputDir.X * 0.04f);
            Vector3 curPos = _player.GlobalPosition;
            float vx = Mathf.Clamp((desiredXz.X - curPos.X) * 16.0f, -4.5f, 4.5f);
            float vz = Mathf.Clamp((desiredXz.Z - curPos.Z) * 16.0f, -4.5f, 4.5f);

            _lastVerticalSpeed = vy;
            MovementNode.Direction = Mathf.Abs(vy) > 0.01f ? new Vector3(0.0f, Mathf.Sign(vy), 0.0f) : Vector3.Zero;
            MovementNode.MainVelocity = new Vector3(vx, vy, vz);
            _player.Velocity = MovementNode.MainVelocity;
            _player.MoveAndSlide();

            EmitRungStepIfCrossed();

            float newFootY = _player.GlobalPosition.Y + PlayerFootOffsetY;
            if ((_player.IsOnFloor() && (!LadderOnCooldown || vy < -0.1f))
                || (vy < -0.1f && newFootY <= _bottomY + 0.05f))
            {
                DismountLadder();
            }
            return;
        }

        // Legacy unmounted path
        MovementNode.Direction = (BodyNode.GlobalTransform.Basis * new Vector3(inputDir.X, inputDir.Y * yDir, 0.0f)).Normalized();
        MovementNode.MainVelocity = MovementNode.Direction * ladderSpeed;
        if (_player.GlobalPosition.Y >= _legacyMaxY && MovementNode.MainVelocity.Y > 0.0f)
            MovementNode.MainVelocity = new Vector3(MovementNode.MainVelocity.X, 0.0f, MovementNode.MainVelocity.Z);

        _lastVerticalSpeed = MovementNode.MainVelocity.Y;
        _player.Velocity = MovementNode.MainVelocity;
        _player.MoveAndSlide();
        EmitRungStepIfCrossed();

        if (_player.IsOnFloor() && !LadderOnCooldown)
            OnLadder = false;
    }

    private void ScanLadderRungs(CollisionShape3D ladder, Vector3 flatOutward)
    {
        Vector3 climberRight = Vector3.Up.Cross(flatOutward).Normalized();
        var rawYs = new List<float>(24);
        Vector3 sumCenters = Vector3.Zero;
        float sumSpan = 0.0f;
        float sumRadius = 0.0f;
        int foundBars = 0;

        Node? searchRoot = ladder.GetParent()?.GetParent() ?? ladder.GetParent();
        if (searchRoot is not null)
        {
            var stack = new Stack<Node>();
            stack.Push(searchRoot);
            while (stack.Count > 0)
            {
                Node cur = stack.Pop();
                if (cur is MeshInstance3D { Visible: true, Mesh: not null } mi)
                {
                    Aabb worldBox = TransformAabb(mi.GlobalTransform, mi.Mesh.GetAabb());
                    Vector3 center = worldBox.GetCenter();
                    float dx = center.X - _rungFaceXz.X;
                    float dz = center.Z - _rungFaceXz.Z;
                    float horizDist = MathF.Sqrt(dx * dx + dz * dz);

                    if (horizDist <= 0.75f && center.Y >= _bottomY - 0.15f && center.Y <= _topBoxY + 0.35f)
                    {
                        float span = MathF.Abs(climberRight.X) * worldBox.Size.X + MathF.Abs(climberRight.Z) * worldBox.Size.Z;
                        float depth = MathF.Abs(flatOutward.X) * worldBox.Size.X + MathF.Abs(flatOutward.Z) * worldBox.Size.Z;
                        if (worldBox.Size.Y <= 0.20f && span >= 0.35f && depth <= 0.28f)
                        {
                            rawYs.Add(center.Y);
                            sumCenters += center;
                            sumSpan += span;
                            sumRadius += MathF.Max(worldBox.Size.Y, depth) * 0.5f;
                            foundBars++;
                        }
                    }
                }

                foreach (Node ch in cur.GetChildren())
                    stack.Push(ch);
            }
        }

        if (foundBars >= 2)
        {
            Vector3 avgCenter = sumCenters / foundBars;
            _rungFaceXz = new Vector3(avgCenter.X, _rungFaceXz.Y, avgCenter.Z);
            _detectedRungHalfWidth = Mathf.Clamp((sumSpan / foundBars) * 0.5f, 0.18f, 0.46f);
            _detectedRungRadius = Mathf.Clamp(sumRadius / foundBars, 0.02f, 0.06f);

            rawYs.Sort();
            var merged = new List<float>(rawYs.Count);
            foreach (float y in rawYs)
            {
                if (merged.Count == 0 || MathF.Abs(y - merged[^1]) > 0.10f)
                    merged.Add(y);
            }
            _detectedRungYs = merged.ToArray();
            return;
        }

        BuildFallbackRungs();
    }

    private void BuildFallbackRungs()
    {
        _detectedRungHalfWidth = 0.44f;
        _detectedRungRadius = 0.03f;
        var list = new List<float>(16);
        for (float y = _bottomY + 0.32f; y <= _topBoxY + 0.05f; y += DefaultRungSpacingMeters)
            list.Add(y);
        if (list.Count < 2)
        {
            list.Clear();
            list.Add(_bottomY + 0.32f);
            list.Add(_bottomY + 0.68f);
        }
        _detectedRungYs = list.ToArray();
    }

    private static Aabb TransformAabb(Transform3D xf, Aabb local)
    {
        Vector3 min = local.Position;
        Vector3 max = local.End;
        Aabb res = new(xf * min, Vector3.Zero);
        for (int i = 1; i < 8; i++)
        {
            Vector3 corner = new(
                (i & 1) != 0 ? max.X : min.X,
                (i & 2) != 0 ? max.Y : min.Y,
                (i & 4) != 0 ? max.Z : min.Z);
            res = res.Expand(xf * corner);
        }
        return res;
    }

    private int FindClosestRungIndex(float worldY)
    {
        if (_detectedRungYs.Length == 0)
            return 0;
        int best = 0;
        float bestDiff = MathF.Abs(_detectedRungYs[0] - worldY);
        for (int i = 1; i < _detectedRungYs.Length; i++)
        {
            float d = MathF.Abs(_detectedRungYs[i] - worldY);
            if (d < bestDiff)
            {
                bestDiff = d;
                best = i;
            }
        }
        return best;
    }

    private void ProbeTopLandingDeck()
    {
        _hasTopDeck = false;
        _topDeckY = _topBoxY;
        if (_player is null)
            return;

        World3D? world = _player.GetWorld3D();
        if (world is null)
            return;

        Vector3 forwardInward = -_ladderOutwardDir;
        Vector3 rayOrigin = new Vector3(
            _rungFaceXz.X + forwardInward.X * 0.72f,
            _topBoxY + 0.95f,
            _rungFaceXz.Z + forwardInward.Z * 0.72f);
        Vector3 rayEnd = rayOrigin + Vector3.Down * 2.10f;

        var exclude = new Godot.Collections.Array<Rid> { _player.GetRid() };
        var query = PhysicsRayQueryParameters3D.Create(rayOrigin, rayEnd, 1, exclude);
        var hit = world.DirectSpaceState.IntersectRay(query);
        if (hit.Count > 0 && hit["normal"].AsVector3().Y > 0.7f)
        {
            _hasTopDeck = true;
            _topDeckY = hit["position"].AsVector3().Y;
        }
    }

    private void BeginTopVault()
    {
        if (_player is null)
            return;

        _topVaultActive = true;
        _topVaultElapsed = 0.0f;
        _topVaultStart = _player.GlobalPosition;
        float standOriginY = _topDeckY - PlayerFootOffsetY + 0.03f;
        Vector3 forwardInward = -_ladderOutwardDir;
        _topVaultApex = new Vector3(_climbAnchorXz.X, standOriginY + 0.08f, _climbAnchorXz.Z);
        _topVaultEnd = new Vector3(
            _rungFaceXz.X + forwardInward.X * 0.78f,
            standOriginY,
            _rungFaceXz.Z + forwardInward.Z * 0.78f);
        _lastVerticalSpeed = _player.LADDER_SPEED;
    }

    private void AdvanceTopVault(float dt)
    {
        if (_player is null || MovementNode is null)
            return;

        _topVaultElapsed += dt;
        float t = Mathf.Clamp(_topVaultElapsed / TopVaultDuration, 0.0f, 1.0f);
        float smoothT = t * t * (3.0f - 2.0f * t);

        Vector3 a = _topVaultStart.Lerp(_topVaultApex, smoothT);
        Vector3 b = _topVaultApex.Lerp(_topVaultEnd, smoothT);
        Vector3 nextPos = a.Lerp(b, smoothT);

        _player.GlobalPosition = nextPos;
        _player.Velocity = Vector3.Zero;
        MovementNode.MainVelocity = Vector3.Zero;
        EmitRungStepIfCrossed();

        if (t >= 1.0f)
        {
            OnLadder = false;
            StartCooldown(0.35f);
        }
    }

    private void EmitRungStepIfCrossed()
    {
        if (_player is null)
            return;
        int curRung = _detectedRungYs.Length >= 2
            ? FindClosestRungIndex(_player.GlobalPosition.Y + PlayerFootOffsetY)
            : Mathf.FloorToInt(_player.GlobalPosition.Y / DefaultRungSpacingMeters);
        if (curRung == _lastRungIndex)
            return;
        _lastRungIndex = curRung;
        if (_footstepPlayer is not null && IsInstanceValid(_footstepPlayer))
        {
            _footstepPlayer.PitchScale = (float)GD.RandRange(0.92, 1.08);
            _footstepPlayer.Play();
        }
    }

    private void StartCooldown(float seconds)
    {
        LadderOnCooldown = true;
        SceneTree? tree = GetTree();
        if (tree is not null)
        {
            SceneTreeTimer timer = tree.CreateTimer(Mathf.Max(seconds, 0.05f));
            timer.Timeout += ClearCooldown;
        }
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

    private void ResolveNodes()
    {
        _player ??= GetParent() as CogitoPlayer;
        if (_player is null)
            return;

        BodyNode ??= _player.GetNodeOrNull<Node3D>("Body");
        _headNode ??= _player.GetNodeOrNull<Node3D>("Body/Neck/Head");
        CameraNode ??= _player.GetNodeOrNull<Camera3D>("Body/Neck/Head/Eyes/Camera");
        _aimAnchor ??= _player.GetNodeOrNull<Node3D>("Body/Neck/Head/Eyes/AimAnchor");
        LookNode ??= _player.GetNodeOrNull<PlayerLook>("PlayerLook");
        MovementNode ??= _player.GetNodeOrNull<PlayerMovement>("PlayerMovement");
        _footstepPlayer ??= _player.GetNodeOrNull<AudioStreamPlayer3D>("FootstepPlayer");
    }
}
