using System.Collections.Generic;
using Godot;

namespace Cogito.Player;

// Selects and follows a mantle route using the player's standing collider.
public partial class PlayerLedgeClimb : Node
{
    private const float LandingClearance = 0.04f;
    private const float FaceClearance = 0.08f;
    private const float MaxFaceNormalY = 0.2f;
    private const float MaxApproachDot = -0.65f;

    [Export] public ShapeCast3D? ClearanceCast { get; set; }
    [Export] public CollisionShape3D? StandingShape { get; set; }
    [Export] public float MinimumHeight { get; set; } = 0.45f;
    [Export] public float MaximumHeight { get; set; } = 1.35f;
    [Export] public float Reach { get; set; } = 0.85f;
    [Export] public float ClimbSpeed { get; set; } = 3.6f;

    private readonly Queue<Vector3> _waypoints = new(3);
    private CharacterBody3D? _player;

    public override void _Ready()
    {
        _player = GetParent() as CharacterBody3D;
        if (_player is null || ClearanceCast is null || StandingShape?.Shape is not BoxShape3D)
        {
            GD.PushError("PlayerLedgeClimb requires a CharacterBody3D parent, a clearance cast, and a standing box collider.");
            return;
        }

        ClearanceCast.AddException(_player);
    }

    public bool IsActive() => _waypoints.Count > 0;

    public void Cancel() => _waypoints.Clear();

    public bool TryStart(Vector3 forward)
    {
        var player = _player;
        var clearanceCast = ClearanceCast;
        var standingShape = StandingShape;
        if (player is null || clearanceCast is null || standingShape?.Shape is not BoxShape3D box)
            return false;
        if (ClimbSpeed <= 0f || MaximumHeight <= MinimumHeight)
            return false;

        var start = player.GlobalPosition;
        var shapeCenter = standingShape.GlobalPosition - start;
        float footOffset = shapeCenter.Y - box.Size.Y * 0.5f;
        var faceStart = start + Vector3.Up * (footOffset + MinimumHeight);
        var excludePlayer = new Godot.Collections.Array<Rid> { player.GetRid() };
        var query = PhysicsRayQueryParameters3D.Create(
            faceStart, faceStart + forward * Reach, player.CollisionMask, excludePlayer);
        var face = player.GetWorld3D().DirectSpaceState.IntersectRay(query);
        if (face.Count == 0 || face["collider"].AsGodotObject() is not StaticBody3D)
            return false;

        var faceNormal = face["normal"].AsVector3();
        if (Mathf.Abs(faceNormal.Y) > MaxFaceNormalY || faceNormal.Dot(forward) > MaxApproachDot)
            return false;

        var lifted = start + Vector3.Up * (MaximumHeight + LandingClearance);
        float halfDepth = (Mathf.Abs(forward.X) * box.Size.X + Mathf.Abs(forward.Z) * box.Size.Z) * 0.5f;
        float faceDistance = faceStart.DistanceTo(face["position"].AsVector3());
        var across = lifted + forward * (faceDistance + halfDepth + FaceClearance);

        // Sweep down from above the ledge to find a floor that fits the whole standing body.
        clearanceCast.CollisionMask = player.CollisionMask;
        clearanceCast.GlobalTransform = new Transform3D(Basis.Identity, across + shapeCenter);
        float descent = MaximumHeight - MinimumHeight + LandingClearance;
        clearanceCast.TargetPosition = Vector3.Down * descent;
        clearanceCast.ForceShapecastUpdate();
        if (!clearanceCast.IsColliding() || clearanceCast.GetCollider(0) is not StaticBody3D)
            return false;
        if (clearanceCast.GetCollisionNormal(0).Dot(Vector3.Up) < Mathf.Cos(player.FloorMaxAngle))
            return false;

        float drop = descent * clearanceCast.GetClosestCollisionSafeFraction();
        var landing = across + Vector3.Down * Mathf.Max(0f, drop - LandingClearance);
        if (PathBlocked(player, start, lifted)
            || PathBlocked(player, lifted, across)
            || PathBlocked(player, across, landing))
            return false;

        _waypoints.Clear();
        _waypoints.Enqueue(lifted);
        _waypoints.Enqueue(across);
        _waypoints.Enqueue(landing);
        return true;
    }

    public void Advance(double delta)
    {
        var player = _player;
        if (player is null)
            return;

        float budget = ClimbSpeed * (float)delta;
        while (budget > 0f && _waypoints.TryPeek(out var waypoint))
        {
            var offset = waypoint - player.GlobalPosition;
            float distance = offset.Length();
            if (player.MoveAndCollide(offset.LimitLength(budget)) is not null)
            {
                Cancel();
                return;
            }

            if (distance > budget)
                return;

            budget -= distance;
            _waypoints.Dequeue();
        }
    }

    private static bool PathBlocked(CharacterBody3D player, Vector3 from, Vector3 to)
    {
        var pose = player.GlobalTransform;
        pose.Origin = from;
        return player.TestMove(pose, to - from);
    }
}
