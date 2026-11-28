using Godot;

namespace Cogito.Player;

// Handles stair step-up and step-down collision checks, camera offset smoothing,
// and integration of MovementNode gravity and MoveAndSlide.
public partial class PlayerStairStep : Node
{
    private const float WallMargin = 0.001f;
    private const float StepDownMargin = 0.01f;
    private const int StepCheckCount = 2;
    private const float SpeedClampAfterJumpCoefficient = 0.3f;

    private static readonly StringName PropStepHeightDefault = new("STEP_HEIGHT_DEFAULT");
    private static readonly StringName PropStepHeightInAirDefault = new("STEP_HEIGHT_IN_AIR_DEFAULT");
    private static readonly StringName PropStepMaxSlopeDegree = new("STEP_MAX_SLOPE_DEGREE");
    private static readonly StringName PropStepHeightCameraLerp = new("step_height_camera_lerp");
    private static readonly StringName PropLerpSpeed = new("LERP_SPEED");

    [Export] public Node3D? HeadNode { get; set; }
    [Export] public PlayerMovement? MovementNode { get; set; }

    public Vector3 HeadOffset { get; set; } = Vector3.Zero;
    public bool IsEnabledStairSteppingInAir { get; set; } = true;

    private CharacterBody3D? _player;
    private readonly PhysicsTestMotionParameters3D _testMotionParams = new();
    private readonly PhysicsTestMotionResult3D _testMotionResult = new();

    private struct StepResult
    {
        public Vector3 DiffPosition;
        public Vector3 Normal;
        public bool IsStepUp;
    }

    public override void _Ready()
    {
        ResolveNodes();
    }

    public void MoveWithStairStep(double delta)
    {
        ResolveNodes();
        if (_player is null || HeadNode is null || MovementNode is null)
            return;

        float dt = (float)delta;
        float stepHeightCameraLerp = GetPlayerFloat(PropStepHeightCameraLerp, 2.5f);
        float lerpSpeed = GetPlayerFloat(PropLerpSpeed, 10.0f);

        bool isStep = StepCheck(dt, MovementNode.IsJumping, out StepResult stepResult);

        if (isStep)
        {
            bool isEnabledStairStepping = !(stepResult.IsStepUp && MovementNode.IsInAir && !IsEnabledStairSteppingInAir);
            if (isEnabledStairStepping)
            {
                Transform3D gt = _player.GlobalTransform;
                gt.Origin += stepResult.DiffPosition;
                _player.GlobalTransform = gt;

                HeadOffset = stepResult.DiffPosition;
                HeadNode.Position -= HeadOffset;
                Vector3 headPos = HeadNode.Position;
                headPos.Y = Mathf.Lerp(headPos.Y, 0.0f, dt * stepHeightCameraLerp);
                HeadNode.Position = headPos;
            }
        }
        else
        {
            HeadOffset = HeadOffset.Lerp(Vector3.Zero, dt * lerpSpeed);
            Vector3 headPos = HeadNode.Position;
            headPos.Y = Mathf.Lerp(headPos.Y, 0.0f, dt * stepHeightCameraLerp);
            HeadNode.Position = headPos;
        }

        MovementNode.MainVelocity += MovementNode.GravityVec;
        _player.Velocity = MovementNode.MainVelocity;
        _player.MoveAndSlide();

        if (isStep && stepResult.IsStepUp && IsEnabledStairSteppingInAir)
        {
            if (MovementNode.IsInAir || MovementNode.Direction.Dot(stepResult.Normal) > 0.0f)
            {
                MovementNode.MainVelocity *= SpeedClampAfterJumpCoefficient;
                MovementNode.GravityVec *= SpeedClampAfterJumpCoefficient;
            }
        }

        if (MovementNode.IsJumping)
        {
            MovementNode.IsJumping = false;
            MovementNode.IsInAir = true;
        }
    }

    private bool StepCheck(float delta, bool isJumping, out StepResult stepResult)
    {
        stepResult = default;
        if (_player is null || MovementNode is null)
            return false;

        bool isStep = false;
        Vector3 stepHeightDefault = GetPlayerVector3(PropStepHeightDefault, new Vector3(0.0f, 0.5f, 0.0f));
        Vector3 stepHeightInAirDefault = GetPlayerVector3(PropStepHeightInAirDefault, stepHeightDefault);
        float stepMaxSlopeRad = Mathf.DegToRad(GetPlayerFloat(PropStepMaxSlopeDegree, 0.0f));

        Vector3 stepHeightMain = stepHeightDefault;
        Vector3 stepIncrementalCheckHeight = stepHeightDefault / StepCheckCount;

        if (MovementNode.IsInAir && IsEnabledStairSteppingInAir)
        {
            stepHeightMain = stepHeightInAirDefault;
            stepIncrementalCheckHeight = stepHeightInAirDefault / StepCheckCount;
        }

        Rid playerRid = _player.GetRid();
        Vector3 horizontalMotion = MovementNode.MainVelocity * delta;

        if (MovementNode.MainVelocity.Y >= 0.0f)
        {
            for (int i = 0; i < StepCheckCount; i++)
            {
                Vector3 stepHeight = stepHeightMain - i * stepIncrementalCheckHeight;
                Transform3D transform3d = _player.GlobalTransform;

                _testMotionParams.From = transform3d;
                _testMotionParams.Motion = stepHeight;
                _testMotionParams.RecoveryAsCollision = false;

                bool collided = PhysicsServer3D.BodyTestMotion(playerRid, _testMotionParams, _testMotionResult);
                if (collided && _testMotionResult.GetCollisionNormal().Y < 0.0f)
                    continue;

                transform3d.Origin += stepHeight;
                _testMotionParams.From = transform3d;
                _testMotionParams.Motion = horizontalMotion;

                collided = PhysicsServer3D.BodyTestMotion(playerRid, _testMotionParams, _testMotionResult);
                if (!collided)
                {
                    transform3d.Origin += horizontalMotion;
                    _testMotionParams.From = transform3d;
                    _testMotionParams.Motion = -stepHeight;

                    collided = PhysicsServer3D.BodyTestMotion(playerRid, _testMotionParams, _testMotionResult);
                    if (collided && _testMotionResult.GetCollisionNormal().AngleTo(Vector3.Up) <= stepMaxSlopeRad)
                    {
                        isStep = true;
                        stepResult.IsStepUp = true;
                        stepResult.DiffPosition.Y = -_testMotionResult.GetRemainder().Y;
                        stepResult.Normal = _testMotionResult.GetCollisionNormal();
                        break;
                    }
                }
                else
                {
                    Vector3 wallNormal = _testMotionResult.GetCollisionNormal();
                    transform3d.Origin += wallNormal * WallMargin;
                    Vector3 slideMotion = horizontalMotion.Slide(wallNormal);
                    _testMotionParams.From = transform3d;
                    _testMotionParams.Motion = slideMotion;

                    collided = PhysicsServer3D.BodyTestMotion(playerRid, _testMotionParams, _testMotionResult);
                    if (!collided)
                    {
                        transform3d.Origin += slideMotion;
                        _testMotionParams.From = transform3d;
                        _testMotionParams.Motion = -stepHeight;

                        collided = PhysicsServer3D.BodyTestMotion(playerRid, _testMotionParams, _testMotionResult);
                        if (collided && _testMotionResult.GetCollisionNormal().AngleTo(Vector3.Up) <= stepMaxSlopeRad)
                        {
                            isStep = true;
                            stepResult.IsStepUp = true;
                            stepResult.DiffPosition.Y = -_testMotionResult.GetRemainder().Y;
                            stepResult.Normal = _testMotionResult.GetCollisionNormal();
                            break;
                        }
                    }
                }
            }
        }

        if (!isJumping && !isStep && _player.IsOnFloor())
        {
            stepResult.IsStepUp = false;
            Transform3D transform3d = _player.GlobalTransform;

            _testMotionParams.From = transform3d;
            _testMotionParams.Motion = horizontalMotion;
            _testMotionParams.RecoveryAsCollision = true;

            bool collided = PhysicsServer3D.BodyTestMotion(playerRid, _testMotionParams, _testMotionResult);
            if (!collided)
            {
                transform3d.Origin += horizontalMotion;
                _testMotionParams.From = transform3d;
                _testMotionParams.Motion = -stepHeightMain;
                _testMotionParams.RecoveryAsCollision = false;

                collided = PhysicsServer3D.BodyTestMotion(playerRid, _testMotionParams, _testMotionResult);
                if (collided
                    && _testMotionResult.GetTravel().Y < -StepDownMargin
                    && _testMotionResult.GetCollisionNormal().AngleTo(Vector3.Up) <= stepMaxSlopeRad)
                {
                    isStep = true;
                    stepResult.DiffPosition.Y = _testMotionResult.GetTravel().Y;
                    stepResult.Normal = _testMotionResult.GetCollisionNormal();
                }
            }
            else if (Mathf.IsZeroApprox(_testMotionResult.GetCollisionNormal().Y))
            {
                Vector3 wallNormal = _testMotionResult.GetCollisionNormal();
                transform3d.Origin += wallNormal * WallMargin;
                Vector3 slideMotion = horizontalMotion.Slide(wallNormal);
                _testMotionParams.From = transform3d;
                _testMotionParams.Motion = slideMotion;
                _testMotionParams.RecoveryAsCollision = false;

                collided = PhysicsServer3D.BodyTestMotion(playerRid, _testMotionParams, _testMotionResult);
                if (!collided)
                {
                    transform3d.Origin += slideMotion;
                    _testMotionParams.From = transform3d;
                    _testMotionParams.Motion = -stepHeightMain;

                    collided = PhysicsServer3D.BodyTestMotion(playerRid, _testMotionParams, _testMotionResult);
                    if (collided
                        && _testMotionResult.GetTravel().Y < -StepDownMargin
                        && _testMotionResult.GetCollisionNormal().AngleTo(Vector3.Up) <= stepMaxSlopeRad)
                    {
                        isStep = true;
                        stepResult.DiffPosition.Y = _testMotionResult.GetTravel().Y;
                        stepResult.Normal = _testMotionResult.GetCollisionNormal();
                    }
                }
            }
        }

        return isStep;
    }

    private float GetPlayerFloat(StringName prop, float fallback)
    {
        if (_player is null)
            return fallback;
        Variant value = _player.Get(prop);
        return value.VariantType switch
        {
            Variant.Type.Float => (float)value.AsDouble(),
            Variant.Type.Int => (float)value.AsInt64(),
            _ => fallback,
        };
    }

    private Vector3 GetPlayerVector3(StringName prop, Vector3 fallback)
    {
        if (_player is null)
            return fallback;
        Variant value = _player.Get(prop);
        return value.VariantType == Variant.Type.Vector3 ? value.AsVector3() : fallback;
    }

    private void ResolveNodes()
    {
        _player ??= GetParent() as CharacterBody3D;
        if (_player is null)
            return;

        HeadNode ??= _player.GetNodeOrNull<Node3D>("Body/Neck/Head");
        MovementNode ??= _player.GetNodeOrNull<PlayerMovement>("PlayerMovement");
    }
}
