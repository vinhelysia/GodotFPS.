using Godot;

namespace Cogito.Player;

// Handles player camera yaw/pitch look, sitting look limits, gamepad look, and free-look transfer.
public partial class PlayerLook : Node
{
    private const float MaxPitchDegrees = 89.0f;
    private const float MaxFreeLookYawDegrees = 120.0f;
    private const float SlideRollDegrees = 4.0f;

    [Export] public Node3D? BodyNode { get; set; }
    [Export] public Node3D? NeckNode { get; set; }
    [Export] public Node3D? HeadNode { get; set; }
    [Export] public Node3D? EyesNode { get; set; }

    public override void _Ready()
    {
        ResolveRigNodes();
    }

    public Vector2 ApplyMouseLook(Vector2 relative, bool isFreeLooking, float mouseSens, bool invertY)
    {
        ResolveRigNodes();
        if (BodyNode is null || NeckNode is null || HeadNode is null)
            return Vector2.Zero;

        var lookMovement = Vector2.Zero;
        if (isFreeLooking)
        {
            NeckNode.RotateY(Mathf.DegToRad(-relative.X * mouseSens));
            var neckRot = NeckNode.Rotation;
            float yawLimit = Mathf.DegToRad(MaxFreeLookYawDegrees);
            neckRot.Y = Mathf.Clamp(neckRot.Y, -yawLimit, yawLimit);
            NeckNode.Rotation = neckRot;
        }
        else
        {
            BodyNode.RotateY(Mathf.DegToRad(-relative.X * mouseSens));
            lookMovement.X = -relative.X;
        }

        var headRot = HeadNode.Rotation;
        float pitchDelta = Mathf.DegToRad(-relative.Y * mouseSens);
        if (invertY)
        {
            headRot.X -= pitchDelta;
            lookMovement.Y = -relative.Y;
        }
        else
        {
            headRot.X += pitchDelta;
            lookMovement.Y = relative.Y;
        }

        float pitchLimit = Mathf.DegToRad(MaxPitchDegrees);
        headRot.X = Mathf.Clamp(headRot.X, -pitchLimit, pitchLimit);
        HeadNode.Rotation = headRot;
        return lookMovement;
    }

    public void ApplySittingMouseLook(
        Vector2 relative,
        Vector3 lookMarkerPosition,
        float horizontalLimitDeg,
        float verticalLimitDeg,
        float mouseSens,
        bool invertY)
    {
        ResolveRigNodes();
        if (NeckNode is null || HeadNode is null)
            return;

        Vector3 neckPosition = NeckNode.GlobalTransform.Origin;
        Vector2 targetDirection = new Vector2(
            lookMarkerPosition.X - neckPosition.X,
            lookMarkerPosition.Z - neckPosition.Z).Normalized();

        float yawStep = Mathf.DegToRad(-relative.X * mouseSens);
        NeckNode.RotateY(yawStep);

        Vector3 neckForward = NeckNode.GlobalTransform.Basis.Z;
        Vector2 neckDirection = new Vector2(neckForward.X, neckForward.Z).Normalized();
        float newAngleToMarker = Mathf.Wrap(Mathf.RadToDeg(neckDirection.AngleTo(targetDirection)), 0.0f, 360.0f);
        if (!(newAngleToMarker > 180.0f - horizontalLimitDeg && newAngleToMarker < 180.0f + horizontalLimitDeg))
        {
            var neckRot = NeckNode.Rotation;
            neckRot.Y -= yawStep;
            NeckNode.Rotation = neckRot;
        }

        float pitchStep = Mathf.DegToRad(-relative.Y * mouseSens);
        HeadNode.RotateX(invertY ? -pitchStep : pitchStep);

        var headRot = HeadNode.Rotation;
        float verticalLimit = Mathf.DegToRad(verticalLimitDeg);
        headRot.X = Mathf.Clamp(headRot.X, -verticalLimit, verticalLimit);
        HeadNode.Rotation = headRot;
    }

    public void ApplyGamepadLook(
        InputEventJoypadMotion? pitchEvent,
        InputEventJoypadMotion? yawEvent,
        float deadzone,
        float pitchSens,
        float yawSens,
        bool invertY)
    {
        ApplyGamepadLookInternal(
            pitchEvent,
            yawEvent,
            deadzone,
            pitchSens,
            yawSens,
            invertY,
            MaxPitchDegrees,
            MaxFreeLookYawDegrees,
            useRotateX: false);
    }

    public void ApplySittingGamepadLook(
        InputEventJoypadMotion? pitchEvent,
        InputEventJoypadMotion? yawEvent,
        float deadzone,
        float pitchSens,
        float yawSens,
        bool invertY,
        float pitchLimitDeg,
        float yawLimitDeg)
    {
        ApplyGamepadLookInternal(
            pitchEvent,
            yawEvent,
            deadzone,
            pitchSens,
            yawSens,
            invertY,
            pitchLimitDeg,
            yawLimitDeg,
            useRotateX: true);
    }

    private void ApplyGamepadLookInternal(
        InputEventJoypadMotion? pitchEvent,
        InputEventJoypadMotion? yawEvent,
        float deadzone,
        float pitchSens,
        float yawSens,
        bool invertY,
        float pitchLimitDeg,
        float yawLimitDeg,
        bool useRotateX)
    {
        ResolveRigNodes();
        if (NeckNode is null || HeadNode is null)
            return;

        if (pitchEvent is not null && Mathf.Abs(pitchEvent.GetAxisValue()) > deadzone)
        {
            float delta = Mathf.DegToRad(pitchEvent.GetAxisValue() * pitchSens);
            float signedDelta = invertY ? delta : -delta;
            if (useRotateX)
            {
                HeadNode.RotateX(signedDelta);
            }
            else
            {
                var rot = HeadNode.Rotation;
                rot.X += signedDelta;
                HeadNode.Rotation = rot;
            }

            var headRot = HeadNode.Rotation;
            float pitchLimit = Mathf.DegToRad(pitchLimitDeg);
            headRot.X = Mathf.Clamp(headRot.X, -pitchLimit, pitchLimit);
            HeadNode.Rotation = headRot;
        }

        if (yawEvent is not null && Mathf.Abs(yawEvent.GetAxisValue()) > deadzone)
        {
            NeckNode.RotateY(Mathf.DegToRad(-yawEvent.GetAxisValue() * yawSens));
            var neckRot = NeckNode.Rotation;
            float yawLimit = Mathf.DegToRad(yawLimitDeg);
            neckRot.Y = Mathf.Clamp(neckRot.Y, -yawLimit, yawLimit);
            NeckNode.Rotation = neckRot;
        }
    }

    public bool UpdateFreeLook(
        double delta,
        bool freeLookPressed,
        bool isSliding,
        bool isMovementPaused,
        float freeLookTiltAmount,
        float lerpSpeed)
    {
        ResolveRigNodes();
        if (BodyNode is null || NeckNode is null || EyesNode is null)
            return false;

        bool active = freeLookPressed || (isSliding && !isMovementPaused);
        var eyesRot = EyesNode.Rotation;
        if (active)
        {
            if (!isSliding)
            {
                eyesRot.Z = -Mathf.DegToRad(NeckNode.Rotation.Y * freeLookTiltAmount);
            }
            else
            {
                eyesRot.Z = Mathf.Lerp(eyesRot.Z, Mathf.DegToRad(SlideRollDegrees), (float)delta * lerpSpeed);
            }
        }
        else
        {
            var bodyRot = BodyNode.Rotation;
            var neckRot = NeckNode.Rotation;
            bodyRot.Y += neckRot.Y;
            neckRot.Y = 0.0f;
            BodyNode.Rotation = bodyRot;
            NeckNode.Rotation = neckRot;
            eyesRot.Z = Mathf.Lerp(eyesRot.Z, 0.0f, (float)delta * lerpSpeed);
        }

        EyesNode.Rotation = eyesRot;
        return active;
    }

    private void ResolveRigNodes()
    {
        var parent = GetParent();
        if (parent is null)
            return;

        BodyNode ??= parent.GetNodeOrNull<Node3D>("Body");
        NeckNode ??= parent.GetNodeOrNull<Node3D>("Body/Neck");
        HeadNode ??= parent.GetNodeOrNull<Node3D>("Body/Neck/Head");
        EyesNode ??= parent.GetNodeOrNull<Node3D>("Body/Neck/Head/Eyes");
    }
}
