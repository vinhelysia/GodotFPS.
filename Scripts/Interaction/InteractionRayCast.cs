using Godot;

namespace Cogito.Interaction;

// Selects a target for the player interaction component and its HUD.
public partial class InteractionRayCast : RayCast3D
{
    [Signal]
    public delegate void InteractableSeenEventHandler(Node interactable);

    [Signal]
    public delegate void InteractableUnseenEventHandler();

    [Export]
    public bool ShowDebugShapes { get; set; }

    private static readonly StringName InteractableGroup = new("interactable");

    private ShapeCast3D _shapeCast = null!;
    private Node3D _hotspot = null!;
    private MeshInstance3D _raycastHighlight = null!;
    private MeshInstance3D _targetHighlight = null!;
    private Vector3 _hotspotRestPosition;
    private Node? _target;

    public override void _Ready()
    {
        _shapeCast = GetNode<ShapeCast3D>("InteractionShapecast");
        _hotspot = GetNode<Node3D>("ShapecastHotspot");
        _raycastHighlight = GetNode<MeshInstance3D>("RaycastHighlighter");
        _targetHighlight = GetNode<MeshInstance3D>("TargetHighlighter");
        _hotspotRestPosition = new Vector3(0f, 0f, _hotspot.Position.Z);
        _raycastHighlight.Hide();
        _targetHighlight.Hide();
    }

    public override void _Process(double delta)
    {
        _raycastHighlight.Hide();
        _targetHighlight.Hide();

        // Clear a departing target before publishing a replacement on the next update.
        if (_target is not null && !IsLive(_target))
        {
            ClearTarget();
            return;
        }

        Node? rayHit = GetCollider() as Node;
        bool hitLiveNode = IsLive(rayHit);
        Vector3 referencePoint = hitLiveNode ? GetCollisionPoint() : GlobalPosition;
        Node? candidate = hitLiveNode && rayHit!.IsInGroup(InteractableGroup) ? rayHit : null;
        bool rayBlocked = hitLiveNode && candidate is null;

        // A blocker moves the fallback reference to the ray's contact point.
        // For a miss the fallback is ranked from the ray origin.
        _hotspot.Position = rayBlocked ? ToLocal(referencePoint) : _hotspotRestPosition;
        if (ShowDebugShapes && rayBlocked)
        {
            _raycastHighlight.GlobalPosition = referencePoint;
            _raycastHighlight.Show();
        }

        Vector3 candidatePoint = referencePoint;
        if (candidate is null)
            candidate = FindShapeTarget(referencePoint, out candidatePoint);

        if (ShowDebugShapes && candidate is not null)
        {
            _targetHighlight.GlobalPosition = candidatePoint;
            _targetHighlight.Show();
        }

        SetTarget(candidate);
    }

    // Pickup actions clear the prompt before their world node is freed.
    public void ClearTarget()
    {
        SetTarget(null);
    }

    private Node? FindShapeTarget(Vector3 referencePoint, out Vector3 contactPoint)
    {
        Node? closestTarget = null;
        contactPoint = referencePoint;
        float closestDistance = float.PositiveInfinity;

        if (!_shapeCast.IsColliding())
            return null;

        for (int index = 0; index < _shapeCast.GetCollisionCount(); index++)
        {
            if (_shapeCast.GetCollider(index) is not Node candidate || !IsLive(candidate)
                || !candidate.IsInGroup(InteractableGroup))
                continue;

            Vector3 candidatePoint = _shapeCast.GetCollisionPoint(index);
            float distance = candidatePoint.DistanceSquaredTo(referencePoint);
            if (distance < closestDistance)
            {
                closestTarget = candidate;
                closestDistance = distance;
                contactPoint = candidatePoint;
            }
        }

        return closestTarget;
    }

    private void SetTarget(Node? candidate)
    {
        if (ReferenceEquals(_target, candidate))
            return;

        _target = candidate;
        if (candidate is null)
            EmitSignal(SignalName.InteractableUnseen);
        else
            EmitSignal(SignalName.InteractableSeen, candidate);
    }

    private static bool IsLive(Node? node)
    {
        return node is not null && IsInstanceValid(node) && node.IsInsideTree() && !node.IsQueuedForDeletion();
    }
}
