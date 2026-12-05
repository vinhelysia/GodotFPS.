using Godot;

namespace Cogito.Enemies.Tactics;

/// <summary>
/// Per-NPC C# tactical coordinator attached as BotTactics under HostileNPC.
/// Owns BotAimController and exposes cover, squad, flank, disengage, and
/// suppression helpers to HostileNPC, ScavPerception, and thin BT adapters.
/// </summary>
public partial class BotTacticsController : Node
{
    private const uint ShotMask = (1u << 0) | (1u << 1) | (1u << 4);

    private readonly BotAimController _aim = new();
    private CharacterBody3D? _ownerNpc;
    private float _strafeSideSign = 1.0f;

    public override void _Ready()
    {
        _ownerNpc = GetParent() as CharacterBody3D;
        _strafeSideSign = (GetInstanceId() % 2 == 0) ? 1.0f : -1.0f;
        if (_ownerNpc is not null)
            BotSquadCoordinator.RegisterMember(_ownerNpc);
    }

    public override void _ExitTree()
    {
        if (_ownerNpc is not null)
        {
            BotCoverQuery.ReleaseCover(_ownerNpc);
            BotSquadCoordinator.UnregisterMember(_ownerNpc);
        }
    }

    public void OnOwnerDied()
    {
        if (_ownerNpc is not null)
            BotSquadCoordinator.OnMemberDied(_ownerNpc);
    }

    public void TickAim(float delta, Node3D? target, bool isVisible, Resource? profile)
    {
        _aim.Tick(delta, target, isVisible, profile);
    }

    public void SetAiming(bool aiming, float delta) => _aim.SetAimingDesired(aiming, delta);

    public bool IsAiming() => _aim.IsAiming;

    public float GetAdsWeight() => _aim.AdsWeight;

    public bool ShouldUseAds(float targetDist, bool isSprinting, bool isReloading, Resource? profile)
    {
        if (isSprinting || isReloading)
            return false;
        float minRange = 6.0f;
        if (profile is not null)
        {
            Variant v = profile.Get("ads_min_range");
            if (v.VariantType is Variant.Type.Float or Variant.Type.Int)
                minRange = v.AsSingle();
        }
        float effectiveThreshold = _aim.IsAiming ? Mathf.Max(minRange - 1.2f, 2.0f) : minRange;
        return targetDist >= effectiveThreshold;
    }

    public void OnHitFlinch() => _aim.OnHitFlinch();

    public void OnShotFired() => _aim.OnShotFired();

    public float GetAimSpreadMultiplier(Resource? profile) => _aim.GetAimSpreadMultiplier(profile);

    public Vector3 SelectAimPosition(Node3D target, int recognizedParts) =>
        _aim.SelectAimPosition(target, recognizedParts);

    public Godot.Collections.Dictionary FindCover(
        Vector3 threatPos,
        float searchRadius = 12.0f,
        float preferFlankSign = 0.0f,
        float preferredRange = 15.0f,
        bool preferRetreat = false)
    {
        BotCoverQuery.CoverResult res = BotCoverQuery.FindCover(
            _ownerNpc, threatPos, searchRadius, preferFlankSign, preferredRange, preferRetreat);
        return new Godot.Collections.Dictionary
        {
            ["found"] = res.Found,
            ["pos"] = res.Position,
            ["kind"] = (int)res.Kind,
            ["stance"] = res.RecommendedStance,
            ["score"] = res.Score,
        };
    }

    public int IsPositionInCover(Vector3 pos, Vector3 threatPos) =>
        (int)BotCoverQuery.IsPositionInCover(_ownerNpc, pos, threatPos);

    public void ReserveCover(Vector3 pos, float durationSec = 8.0f) =>
        BotCoverQuery.ReserveCover(_ownerNpc, pos, durationSec);

    public void ReleaseCover() =>
        BotCoverQuery.ReleaseCover(_ownerNpc);

    public bool IsCoverTaken(Vector3 pos, float minSpacing = 2.0f) =>
        BotCoverQuery.IsCoverTaken(_ownerNpc, pos, minSpacing);

    public void BroadcastContact(Node3D? enemy, Vector3 enemyPos, float delaySec = 0.35f) =>
        BotSquadCoordinator.BroadcastContact(_ownerNpc, enemy, enemyPos, delaySec);

    public void ReportUnderFire(Node3D? attacker) =>
        BotSquadCoordinator.ReportUnderFire(_ownerNpc, attacker);

    public int GetSquadRole() =>
        (int)BotSquadCoordinator.AssignRole(_ownerNpc);

    public float GetFlankSign()
    {
        BotSquadCoordinator.SquadRole role = BotSquadCoordinator.AssignRole(_ownerNpc);
        return role switch
        {
            BotSquadCoordinator.SquadRole.FlankLeft => -1.0f,
            BotSquadCoordinator.SquadRole.FlankRight => 1.0f,
            _ => _strafeSideSign,
        };
    }

    public Node? GetSquadLeader() =>
        BotSquadCoordinator.GetLeader(_ownerNpc);

    public int GetSquadMemberCount() =>
        BotSquadCoordinator.GetSquadMembers(_ownerNpc).Count;

    public Vector3 ComputeRetreatPoint(Vector3 threatPos, float desiredDist)
    {
        if (_ownerNpc is null)
            return Vector3.Zero;

        Vector3 away = _ownerNpc.GlobalPosition - threatPos;
        away.Y = 0.0f;
        away = away.LengthSquared() > 0.001f ? away.Normalized() : Vector3.Back;
        return threatPos + away * Mathf.Max(desiredDist, 8.0f);
    }

    public Vector3 ComputeFlankPoint(Vector3 threatPos, float minDist, float maxDist, float flankSign)
    {
        if (_ownerNpc is null)
            return Vector3.Zero;

        Vector3 origin = _ownerNpc.GlobalPosition;
        Vector3 toThreat = threatPos - origin;
        toThreat.Y = 0.0f;
        Vector3 forward = toThreat.LengthSquared() > 0.001f ? toThreat.Normalized() : Vector3.Forward;
        Vector3 right = forward.Cross(Vector3.Up).Normalized();
        float sign = Mathf.Abs(flankSign) > 0.1f ? Mathf.Sign(flankSign) : _strafeSideSign;
        _strafeSideSign = -sign;

        float dist = (minDist + maxDist) * 0.5f;
        // Lateral flank arc biased slightly perpendicular + forward/hold range.
        Vector3 lateral = (right * sign + forward * 0.2f).Normalized();
        return origin + lateral * dist;
    }

    public bool CanSuppressPosition(Vector3 muzzlePos, Vector3 lastKnownPos, float engageRange, float rangeMargin)
    {
        if (_ownerNpc is null || !_ownerNpc.IsInsideTree())
            return false;

        Vector3 targetPoint = lastKnownPos + new Vector3(0.0f, 1.1f, 0.0f);
        float dist = muzzlePos.DistanceTo(targetPoint);
        if (dist > engageRange + rangeMargin || dist < 2.5f)
            return false;

        World3D? world = _ownerNpc.GetWorld3D();
        if (world is null)
            return false;

        var query = PhysicsRayQueryParameters3D.Create(
            muzzlePos,
            targetPoint,
            ShotMask,
            new Godot.Collections.Array<Rid> { _ownerNpc.GetRid() }
        );
        Godot.Collections.Dictionary hit = world.DirectSpaceState.IntersectRay(query);
        if (hit.Count == 0)
            return true;

        // Require at least 2.5 m clearance before hitting intermediate cover so
        // the bot doesn't shoot point-blank into its own chest-high wall.
        Vector3 hitPos = hit["position"].AsVector3();
        return muzzlePos.DistanceTo(hitPos) >= 2.5f;
    }
}
