using Godot;

namespace Cogito.Player;

// Handles player ground and air movement, stance/crouch/slide/sprint/bunnyhop,
// gravity, headbob, jump, landing contact/damage/roll, rigidbody push, and footsteps.
public partial class PlayerMovement : Node
{
    private const float RollImpactFallbackThreshold = -5.0f;

    private static readonly StringName ActionCrouch = new("crouch");
    private static readonly StringName ActionSprint = new("sprint");
    private static readonly StringName ActionJump = new("jump");
    private static readonly StringName AnimRoll = new("roll");
    private static readonly StringName AnimLanding = new("landing");
    private static readonly StringName AnimJump = new("jump");

    private static readonly StringName MethodPlayInteraction = new("_play_interaction");
    private static readonly StringName MethodPlaySound = new("play_sound");
    private static readonly StringName MethodDebugLog = new("debug_log");

    private static readonly StringName PropValueCurrent = new("value_current");
    private static readonly StringName PropJumpExhaustion = new("jump_exhaustion");

    [Export] public Node3D? BodyNode { get; set; }
    [Export] public Node3D? HeadNode { get; set; }
    [Export] public Node3D? EyesNode { get; set; }
    [Export] public AnimationPlayer? AnimationPlayerNode { get; set; }
    [Export] public CollisionShape3D? StandingCollisionShape { get; set; }
    [Export] public CollisionShape3D? CrouchingCollisionShape { get; set; }
    [Export] public RayCast3D? CrouchRayCast { get; set; }
    [Export] public Timer? SlidingTimer { get; set; }
    [Export] public Timer? JumpTimer { get; set; }
    [Export] public AudioStreamPlayer3D? FootstepPlayer { get; set; }

    public Vector3 MainVelocity { get; set; } = Vector3.Zero;
    public Vector3 Direction { get; set; } = Vector3.Zero;
    public Vector3 GravityVec { get; set; } = Vector3.Zero;
    public Vector3 LastVelocity { get; set; } = Vector3.Zero;
    public float Gravity { get; set; } = 9.8f;
    public Vector3 GravityVector { get; set; } = Vector3.Down;
    public float CurrentSpeed { get; set; } = 5.0f;
    public float BunnyHopSpeed { get; set; } = 8.0f;
    public bool BunnyHopAirborne { get; set; }
    public bool IsWalking { get; set; }
    public bool IsSprinting { get; set; }
    public bool IsCrouching { get; set; }
    public bool TryCrouch { get; set; }
    public bool IsJumping { get; set; }
    public bool IsInAir { get; set; }
    public bool IsFreeFalling { get; set; }
    public bool JumpedFromSlide { get; set; }
    public bool WasInAir { get; set; }
    public Vector2 SlideVector { get; set; } = Vector2.Zero;
    public Vector2 WiggleVector { get; set; } = Vector2.Zero;
    public float WiggleIndex { get; set; }
    public float WiggleCurrentIntensity { get; set; }
    public bool CanPlayFootstep { get; set; } = true;
    public float LandingPitch { get; set; } = 1.0f;
    public float LandingVolume { get; set; } = 0.8f;

    private CogitoPlayer? _player;

    public override void _Ready()
    {
        ResolveNodes();

        Variant gravitySetting = ProjectSettings.GetSetting("physics/3d/default_gravity");
        Gravity = VariantToFloat(gravitySetting, 9.8f);

        Variant gravityVectorSetting = ProjectSettings.GetSetting("physics/3d/default_gravity_vector");
        GravityVector = gravityVectorSetting.VariantType == Variant.Type.Vector3
            ? gravityVectorSetting.AsVector3()
            : Vector3.Down;

        if (_player is not null)
            BunnyHopSpeed = _player.SPRINTING_SPEED;
    }

    public bool IsLandingRollActive()
    {
        ResolveNodes();
        return AnimationPlayerNode is not null
            && AnimationPlayerNode.IsPlaying()
            && AnimationPlayerNode.CurrentAnimation == AnimRoll;
    }

    public void ClearAirborneTraversalState()
    {
        IsFreeFalling = false;
        BunnyHopAirborne = false;
    }

    public void UpdateFreeFallState()
    {
        ResolveNodes();
        if (_player is null)
            return;

        IsFreeFalling = !_player.IsOnFloor() && MainVelocity.Y <= -_player.free_fall_speed;
    }

    public void ResetForMantle()
    {
        ResolveNodes();
        SlidingTimer?.Stop();
        JumpTimer?.Start();
        BunnyHopAirborne = false;
        if (_player is not null)
            BunnyHopSpeed = _player.SPRINTING_SPEED;
        Direction = Vector3.Zero;
        MainVelocity = Vector3.Zero;
        GravityVec = Vector3.Zero;
        if (_player is not null)
            _player.Velocity = Vector3.Zero;
    }

    public void UpdateLandingContact()
    {
        ResolveNodes();
        if (_player is null)
            return;

        if (_player.IsOnFloor())
        {
            float landingThreshold = _player.landing_threshold;
            if (WasInAir && LastVelocity.Y < landingThreshold)
            {
                float minLandingVel = _player.min_landing_velocity;
                float maxLandingVel = _player.max_landing_velocity;
                float denom = maxLandingVel - minLandingVel;
                float velocityRatio = Mathf.IsZeroApprox(denom)
                    ? 0.0f
                    : Mathf.Clamp((LastVelocity.Y - minLandingVel) / denom, 0.0f, 1.0f);

                float minVolDb = _player.min_volume_db;
                float maxVolDb = _player.max_volume_db;
                float minPitch = _player.min_pitch;
                float maxPitch = _player.max_pitch;

                LandingVolume = Mathf.Lerp(minVolDb, maxVolDb, velocityRatio);
                LandingPitch = Mathf.Lerp(maxPitch, minPitch, velocityRatio);
                FootstepPlayer?.Call(MethodPlayInteraction, "landing");
            }

            bool onLadder = _player.on_ladder;
            int fallDamage = _player.fall_damage;
            float fallDamageThreshold = _player.fall_damage_threshold;
            if (WasInAir && !onLadder && fallDamage > 0 && LastVelocity.Y <= fallDamageThreshold)
            {
                _player.decrease_attribute("health", fallDamage);
            }

            bool isDead = _player.is_dead;
            if (WasInAir && !onLadder && !isDead)
            {
                float rollImpactSpeed = _player.roll_impact_speed;
                bool disableRollAnim = _player.disable_roll_anim;
                bool isShowingUi = _player.is_showing_ui;
                if (LastVelocity.Y <= -rollImpactSpeed && !disableRollAnim && !IsCrouching && !isShowingUi)
                {
                    AnimationPlayerNode?.Play(AnimRoll);
                }
                else if (LastVelocity.Y <= RollImpactFallbackThreshold)
                {
                    AnimationPlayerNode?.Play(AnimLanding);
                }
            }

            WasInAir = false;
        }
        else
        {
            WasInAir = true;
        }
    }

    public void UpdateStanceAndSpeed(double delta, Vector2 inputDir)
    {
        ResolveNodes();
        if (_player is null)
            return;

        float dt = (float)delta;
        bool isMovementPaused = _player.is_movement_paused;
        bool isShowingUi = _player.is_showing_ui;
        bool toggleCrouch = _player.TOGGLE_CROUCH;

        float lerpSpeed = _player.LERP_SPEED;
        float crouchingSpeed = _player.CROUCHING_SPEED;
        float crouchingDepth = _player.CROUCHING_DEPTH;
        float walkingSpeed = _player.WALKING_SPEED;
        float sprintingSpeed = _player.SPRINTING_SPEED;
        bool canBunnyhop = _player.CAN_BUNNYHOP;
        int headbobble = _player.HEADBOBBLE;

        bool crouchedJump = false;
        if (_player.IsOnFloor())
        {
            JumpedFromSlide = false;
        }
        else
        {
            crouchedJump = IsCrouching && !JumpedFromSlide;
        }

        if (!isMovementPaused)
        {
            if (toggleCrouch && Input.IsActionJustPressed(ActionCrouch))
            {
                TryCrouch = !TryCrouch;
            }
            else if (!toggleCrouch)
            {
                TryCrouch = Input.IsActionPressed(ActionCrouch);
            }
        }

        bool crouchBlockedByCeiling = CrouchRayCast is not null && CrouchRayCast.IsColliding();
        if (crouchedJump || ((!JumpedFromSlide && _player.IsOnFloor() && TryCrouch) || crouchBlockedByCeiling))
        {
            if (IsSprinting && inputDir != Vector2.Zero && _player.IsOnFloor())
            {
                SlidingTimer?.Start();
                SlideVector = inputDir;
            }
            else if (!Input.IsActionPressed(ActionSprint))
            {
                SlidingTimer?.Stop();
            }

            if (!JumpedFromSlide && (SlidingTimer is null || SlidingTimer.IsStopped()))
            {
                CurrentSpeed = Mathf.Lerp(CurrentSpeed, crouchingSpeed, dt * lerpSpeed);
            }

            if (HeadNode is not null)
            {
                var headPos = HeadNode.Position;
                headPos.Y = Mathf.Lerp(headPos.Y, crouchingDepth, dt * lerpSpeed);
                HeadNode.Position = headPos;
            }

            if (StandingCollisionShape is not null)
                StandingCollisionShape.Disabled = true;
            if (CrouchingCollisionShape is not null)
                CrouchingCollisionShape.Disabled = false;

            WiggleCurrentIntensity = _player.WIGGLE_ON_CROUCHING_INTENSITY;
            WiggleIndex += _player.WIGGLE_ON_CROUCHING_SPEED * dt;
            IsWalking = false;
            IsSprinting = false;
            IsCrouching = true;
            return;
        }

        if (!isShowingUi || !isMovementPaused)
        {
            if (HeadNode is not null)
            {
                var headPos = HeadNode.Position;
                headPos.Y = Mathf.Lerp(headPos.Y, 0.0f, dt * lerpSpeed);
                HeadNode.Position = headPos;

                if (headPos.Y < crouchingDepth / 4.0f)
                {
                    if (CrouchingCollisionShape is not null)
                        CrouchingCollisionShape.Disabled = false;
                    if (StandingCollisionShape is not null)
                        StandingCollisionShape.Disabled = true;
                }
                else
                {
                    if (StandingCollisionShape is not null)
                        StandingCollisionShape.Disabled = false;
                    if (CrouchingCollisionShape is not null)
                        CrouchingCollisionShape.Disabled = true;
                }
            }

            SlidingTimer?.Stop();
        }

        GodotObject? staminaAttr = _player.stamina_attribute;
        if (Input.IsActionPressed(ActionSprint) && staminaAttr is not null && GetObjectFloat(staminaAttr, PropValueCurrent, 0.0f) > 0.0f)
        {
            if (!Input.IsActionPressed(ActionJump) && canBunnyhop)
            {
                BunnyHopSpeed = sprintingSpeed;
                CurrentSpeed = Mathf.Lerp(CurrentSpeed, BunnyHopSpeed, dt * lerpSpeed);
            }
            else if (!Input.IsActionPressed(ActionJump) && !canBunnyhop)
            {
                CurrentSpeed = Mathf.Lerp(CurrentSpeed, sprintingSpeed, dt * lerpSpeed);
            }

            WiggleCurrentIntensity = _player.WIGGLE_ON_SPRINTING_INTENSITY * headbobble;
            WiggleIndex += _player.WIGGLE_ON_SPRINTING_SPEED * dt;
            IsWalking = false;
            if (_player.IsOnFloor())
                IsSprinting = true;
            if (IsCrouching)
            {
                IsCrouching = false;
                TryCrouch = false;
            }
        }
        else if (Input.IsActionPressed(ActionSprint) && staminaAttr is null)
        {
            if (!Input.IsActionPressed(ActionJump) && canBunnyhop)
            {
                BunnyHopSpeed = sprintingSpeed;
                CurrentSpeed = Mathf.Lerp(CurrentSpeed, BunnyHopSpeed, dt * lerpSpeed);
            }
            else if (!Input.IsActionPressed(ActionJump) && !canBunnyhop)
            {
                CurrentSpeed = Mathf.Lerp(CurrentSpeed, sprintingSpeed, dt * lerpSpeed);
            }

            WiggleCurrentIntensity = _player.WIGGLE_ON_SPRINTING_INTENSITY * headbobble;
            WiggleIndex += _player.WIGGLE_ON_SPRINTING_SPEED * dt;
            IsWalking = false;
            IsSprinting = true;
            if (IsCrouching)
            {
                IsCrouching = false;
                TryCrouch = false;
            }
        }
        else if (!isShowingUi || !isMovementPaused)
        {
            DebugLog("606 standing up...");
            CurrentSpeed = Mathf.Lerp(CurrentSpeed, walkingSpeed, dt * lerpSpeed);
            WiggleCurrentIntensity = _player.WIGGLE_ON_WALKING_INTENSITY * headbobble;
            WiggleIndex += _player.WIGGLE_ON_WALKING_SPEED * dt;
            IsWalking = true;
            IsSprinting = false;
            if (IsCrouching)
            {
                IsCrouching = false;
                TryCrouch = false;
            }
        }
    }

    public void UpdateGroundedGravity(double delta)
    {
        ResolveNodes();
        if (_player is null)
            return;

        if (_player.IsOnFloor())
        {
            IsJumping = false;
            IsInAir = false;
            var vel = MainVelocity;
            vel.Y = 0.0f;
            MainVelocity = vel;
            GravityVec = Vector3.Zero;
        }
        else
        {
            IsInAir = true;
            GravityVec = GravityVector * Gravity * (float)delta;
        }
    }

    public void UpdateHeadbob(double delta, Vector2 inputDir, bool isAdsActive)
    {
        ResolveNodes();
        if (_player is null || EyesNode is null)
            return;

        if (IsLandingRollActive() || !_player.IsOnFloor())
            return;

        float dt = (float)delta;
        float lerpSpeed = _player.LERP_SPEED;
        var eyesPos = EyesNode.Position;

        if ((SlidingTimer is null || SlidingTimer.IsStopped()) && inputDir != Vector2.Zero)
        {
            float wiggleY = Mathf.Sin(WiggleIndex);
            float wiggleX = Mathf.Sin(WiggleIndex / 2.0f) + 0.5f;
            WiggleVector = new Vector2(wiggleX, wiggleY);

            float bobIntensity = isAdsActive
                ? WiggleCurrentIntensity * _player.ads_headbob_multiplier
                : WiggleCurrentIntensity;

            eyesPos.Y = Mathf.Lerp(eyesPos.Y, wiggleY * (bobIntensity / 2.0f), dt * lerpSpeed);
            eyesPos.X = Mathf.Lerp(eyesPos.X, wiggleX * bobIntensity, dt * lerpSpeed);
            EyesNode.Position = eyesPos;
        }
        else
        {
            bool isMovementPaused = _player.is_movement_paused;
            bool isShowingUi = _player.is_showing_ui;
            if (!isMovementPaused || !isShowingUi)
            {
                eyesPos.Y = Mathf.Lerp(eyesPos.Y, 0.0f, dt * lerpSpeed);
                eyesPos.X = Mathf.Lerp(eyesPos.X, 0.0f, dt * lerpSpeed);
                EyesNode.Position = eyesPos;
            }
        }
    }

    public void HandleJumpInput()
    {
        ResolveNodes();
        if (_player is null)
            return;

        bool isMovementPaused = _player.is_movement_paused;
        if (!Input.IsActionPressed(ActionJump)
            || isMovementPaused
            || !_player.IsOnFloor()
            || (JumpTimer is not null && !JumpTimer.IsStopped())
            || IsLandingRollActive())
        {
            return;
        }

        JumpTimer?.Start();
        IsJumping = true;
        IsInAir = false;

        GodotObject? staminaAttr = _player.stamina_attribute;
        float jumpExhaustion = staminaAttr is not null ? GetObjectFloat(staminaAttr, PropJumpExhaustion, 0.0f) : 0.0f;
        bool doesntNeedStamina = staminaAttr is null || GetObjectFloat(staminaAttr, PropValueCurrent, 0.0f) >= jumpExhaustion;
        bool crouchJump = !IsCrouching || _player.CAN_CROUCH_JUMP;

        float jumpVelocity = _player.JUMP_VELOCITY;
        float crouchJumpVelocity = _player.CROUCH_JUMP_VELOCITY;
        float jumpVel = IsCrouching ? crouchJumpVelocity : jumpVelocity;

        if (doesntNeedStamina && crouchJump)
        {
            if (staminaAttr is not null)
                _player.decrease_attribute("stamina", jumpExhaustion);

            AnimationPlayerNode?.Play(AnimJump);

            GodotObject? jumpSound = _player.jump_sound;
            if (jumpSound is not null)
                GetNodeOrNull("/root/Audio")?.Call(MethodPlaySound, jumpSound);

            var vel = MainVelocity;
            if (SlidingTimer is not null && !SlidingTimer.IsStopped())
            {
                vel.Y = jumpVelocity * _player.SLIDE_JUMP_MOD;
                JumpedFromSlide = true;
                SlidingTimer.Stop();
            }
            else
            {
                vel.Y = jumpVel;
            }
            MainVelocity = vel;

            if (_player.PlatformOnLeave != CharacterBody3D.PlatformOnLeaveEnum.DoNothing)
            {
                var platformVelocity = _player.GetPlatformVelocity();
                platformVelocity.X = 0.0f;
                platformVelocity.Z = 0.0f;
                MainVelocity += platformVelocity;
            }

            if (IsSprinting && _player.CAN_BUNNYHOP)
            {
                BunnyHopAirborne = true;
                float bunnyAccel = _player.BUNNY_HOP_ACCELERATION;
                float maxSpeed = _player.MAX_SPEED;
                BunnyHopSpeed = Mathf.Min(BunnyHopSpeed + bunnyAccel, maxSpeed);
            }

            if (IsCrouching)
            {
                if (StandingCollisionShape is not null)
                    StandingCollisionShape.Disabled = false;
                if (CrouchingCollisionShape is not null)
                    CrouchingCollisionShape.Disabled = true;
            }
        }
        else if (!doesntNeedStamina)
        {
            DebugLog("Not enough stamina to jump.");
        }
    }

    public void UpdateHorizontalVelocity(double delta, Vector2 inputDir)
    {
        ResolveNodes();
        if (_player is null || BodyNode is null)
            return;

        float dt = (float)delta;
        float lerpSpeed = _player.LERP_SPEED;
        float airLerpSpeed = _player.AIR_LERP_SPEED;
        Basis bodyBasis = BodyNode.GlobalTransform.Basis;

        if (SlidingTimer is null || SlidingTimer.IsStopped())
        {
            if (_player.IsOnFloor())
            {
                Vector3 targetDir = (bodyBasis * new Vector3(inputDir.X, 0.0f, inputDir.Y)).Normalized();
                Direction = Direction.Lerp(targetDir, dt * lerpSpeed);
            }
            else if (inputDir != Vector2.Zero)
            {
                Vector3 targetDir = (bodyBasis * new Vector3(inputDir.X, 0.0f, inputDir.Y)).Normalized();
                Direction = Direction.Lerp(targetDir, dt * airLerpSpeed);
            }
        }
        else
        {
            Direction = (bodyBasis * new Vector3(SlideVector.X, 0.0f, SlideVector.Y)).Normalized();
            float waitTime = (float)SlidingTimer.WaitTime;
            float ratio = Mathf.IsZeroApprox(waitTime) ? 0.0f : (float)SlidingTimer.TimeLeft / waitTime;
            CurrentSpeed = (ratio + 0.5f) * _player.SLIDING_SPEED;
        }

        if (BunnyHopAirborne && IsSprinting && (SlidingTimer is null || SlidingTimer.IsStopped()))
            CurrentSpeed = Mathf.Max(CurrentSpeed, BunnyHopSpeed);

        float minSpeed = _player.MIN_SPEED;
        float maxSpeed = _player.MAX_SPEED;
        CurrentSpeed = Mathf.Clamp(CurrentSpeed, Mathf.Min(minSpeed, maxSpeed), maxSpeed);

        var vel = MainVelocity;
        if (Direction != Vector3.Zero)
        {
            vel.X = Direction.X * CurrentSpeed;
            vel.Z = Direction.Z * CurrentSpeed;
        }
        else
        {
            vel.X = Mathf.MoveToward(vel.X, 0.0f, CurrentSpeed);
            vel.Z = Mathf.MoveToward(vel.Z, 0.0f, CurrentSpeed);
        }
        MainVelocity = vel;
    }

    public void PushCollidingRigidBodies()
    {
        ResolveNodes();
        if (_player is null)
            return;

        float pushForce = _player.PLAYER_PUSH_FORCE;
        int count = _player.GetSlideCollisionCount();
        for (int i = 0; i < count; i++)
        {
            KinematicCollision3D col = _player.GetSlideCollision(i);
            if (col.GetCollider() is RigidBody3D rb)
                rb.ApplyCentralImpulse(-col.GetNormal() * pushForce);
        }
    }

    public void UpdateMovementFootsteps(AudioStreamPlayer3D? slideAudioPlayer)
    {
        ResolveNodes();
        if (_player is null)
            return;

        if (_player.IsOnFloor() && MainVelocity.Length() >= 0.2f)
        {
            if (SlidingTimer is not null && !SlidingTimer.IsStopped())
            {
                if (slideAudioPlayer is not null && !slideAudioPlayer.Playing)
                    slideAudioPlayer.Play();
            }
            else
            {
                if (slideAudioPlayer is not null)
                    slideAudioPlayer.Stop();
                ProcessLocalFootsteps();
            }
        }
        else if (slideAudioPlayer is not null)
        {
            slideAudioPlayer.Stop();
        }
    }

    public void ApplyExternalForce(Vector3 forceVector)
    {
        ResolveNodes();
        if (_player is null)
            return;

        if (forceVector.Length() > 0.0f)
        {
            DebugLog("Applying external force " + forceVector);
            _player.Velocity += forceVector;
            _player.MoveAndSlide();
        }
    }

    public void OverrideGravity(float externalGravityForce, Vector3 externalGravityVector)
    {
        ResolveNodes();
        if (_player is null)
            return;

        GetNodeOrNull("/root/CogitoGlobals")?.Call(
            MethodDebugLog,
            true,
            nameof(PlayerMovement),
            "override gravity with " + externalGravityForce + ", " + externalGravityVector);

        Gravity = externalGravityForce;
        GravityVector = externalGravityVector;
        GravityVec = GravityVector * Gravity;
        _player.Velocity += GravityVec;
        _player.MoveAndSlide();
    }

    private void ProcessLocalFootsteps()
    {
        if (_player is null || FootstepPlayer is null)
            return;

        if (CanPlayFootstep && WiggleVector.Y > 0.9f)
        {
            if (IsWalking)
                FootstepPlayer.VolumeDb = _player.walk_volume_db;
            else if (IsCrouching)
                FootstepPlayer.VolumeDb = _player.crouch_volume_db;
            else if (IsSprinting)
                FootstepPlayer.VolumeDb = _player.sprint_volume_db;

            FootstepPlayer.Call(MethodPlayInteraction, "footstep");
            CanPlayFootstep = false;
        }

        if (!CanPlayFootstep && WiggleVector.Y < 0.9f)
            CanPlayFootstep = true;
    }

    private void DebugLog(string message)
    {
        if (_player?.is_logging != true)
            return;
        GetNodeOrNull("/root/CogitoGlobals")?.Call(MethodDebugLog, true, nameof(PlayerMovement), message);
    }

    private static float GetObjectFloat(GodotObject obj, StringName prop, float fallback)
    {
        return VariantToFloat(obj.Get(prop), fallback);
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
        HeadNode ??= _player.GetNodeOrNull<Node3D>("Body/Neck/Head");
        EyesNode ??= _player.GetNodeOrNull<Node3D>("Body/Neck/Head/Eyes");
        AnimationPlayerNode ??= _player.GetNodeOrNull<AnimationPlayer>("Body/Neck/Head/Eyes/AnimationPlayer");
        StandingCollisionShape ??= _player.GetNodeOrNull<CollisionShape3D>("StandingCollisionShape");
        CrouchingCollisionShape ??= _player.GetNodeOrNull<CollisionShape3D>("CrouchingCollisionShape");
        CrouchRayCast ??= _player.GetNodeOrNull<RayCast3D>("CrouchRayCast");
        SlidingTimer ??= _player.GetNodeOrNull<Timer>("SlidingTimer");
        JumpTimer ??= _player.GetNodeOrNull<Timer>("JumpCooldownTimer");
        FootstepPlayer ??= _player.GetNodeOrNull<AudioStreamPlayer3D>("FootstepPlayer");
    }
}
