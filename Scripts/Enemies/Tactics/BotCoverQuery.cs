using System;
using System.Collections.Generic;
using Godot;

namespace Cogito.Enemies.Tactics;

/// <summary>
/// Discovers, classifies (LowCover / FullCover), scores, and reserves tactical
/// cover positions against a threat without requiring hand-authored cover nodes
/// (while respecting optional "ai_cover_point" group markers if placed).
/// </summary>
public static class BotCoverQuery
{
    public enum CoverKind
    {
        None = 0,
        LowCover = 1,
        FullCover = 2,
    }

    public readonly record struct CoverResult(
        bool Found,
        Vector3 Position,
        CoverKind Kind,
        int RecommendedStance, // 0 = STAND, 1 = CROUCH
        float Score
    );

    private sealed class CoverReservation
    {
        public ulong OwnerId;
        public WeakRef? OwnerRef;
        public Vector3 Position;
        public double ExpiresAt;
    }

    private const uint CoverCollisionMask = (1u << 0) | (1u << 1);
    private const float CrouchEyeHeight = 1.0f;
    private const float StandEyeHeight = 1.58f;
    private const float ThreatEyeHeight = 1.45f;
    private const float MinAllySpacing = 2.0f;

    private static readonly float[] SampleRadii = [3.5f, 6.5f, 10.0f];
    private const int SampleAngles = 12;

    private static readonly Dictionary<ulong, Dictionary<ulong, CoverReservation>> ReservationsByWorld = new();

    public static CoverResult FindCover(
        CharacterBody3D? npc,
        Vector3 threatPos,
        float searchRadius = 12.0f,
        float preferFlankSign = 0.0f,
        float preferredRange = 15.0f,
        bool preferRetreat = false)
    {
        if (npc is null || !GodotObject.IsInstanceValid(npc) || !npc.IsInsideTree())
            return default;

        World3D? world = npc.GetWorld3D();
        if (world is null)
            return default;

        PhysicsDirectSpaceState3D space = world.DirectSpaceState;
        Rid npcRid = npc.GetRid();
        ulong worldId = world.GetInstanceId();
        double now = Time.GetTicksMsec() / 1000.0;
        PruneWorldReservations(worldId, now);

        Vector3 origin = npc.GlobalPosition;
        Vector3 threatEye = threatPos + Vector3.Up * ThreatEyeHeight;
        Vector3 toThreat = threatPos - origin;
        toThreat.Y = 0.0f;
        Vector3 forward = toThreat.LengthSquared() > 0.001f ? toThreat.Normalized() : Vector3.Forward;
        Vector3 right = forward.Cross(Vector3.Up).Normalized();

        var candidates = new List<Vector3>(48);

        // Optional authored cover markers in the scene.
        SceneTree? tree = npc.GetTree();
        if (tree is not null)
        {
            foreach (Node node in tree.GetNodesInGroup("ai_cover_point"))
            {
                if (node is Node3D marker && GodotObject.IsInstanceValid(marker))
                {
                    if (marker.GlobalPosition.DistanceTo(origin) <= searchRadius)
                        candidates.Add(marker.GlobalPosition);
                }
            }
        }

        // Procedural sample rings projected onto navmesh (or grounded floor raycast).
        Rid navMap = NavigationServer3D.MapGetRegions(world.NavigationMap).Count > 0
            ? world.NavigationMap
            : new Rid();

        foreach (float radius in SampleRadii)
        {
            if (radius > searchRadius)
                continue;
            for (int i = 0; i < SampleAngles; i++)
            {
                float angle = (i / (float)SampleAngles) * Mathf.Tau;
                Vector3 sample = origin + new Vector3(Mathf.Cos(angle), 0.0f, Mathf.Sin(angle)) * radius;
                if (TrySnapGround(space, navMap, npcRid, sample, origin.Y, out Vector3 snapped))
                    candidates.Add(snapped);
            }
        }

        CoverResult best = default;
        float bestScore = float.NegativeInfinity;

        foreach (Vector3 candidate in candidates)
        {
            float travelDist = origin.DistanceTo(candidate);
            if (travelDist > searchRadius + 1.5f)
                continue;

            float threatDist = threatPos.DistanceTo(candidate);
            if (threatDist < 2.2f)
                continue;

            if (IsCoverTakenInternal(worldId, npc, candidate, MinAllySpacing, now))
                continue;

            CoverKind kind = ClassifyCover(space, npcRid, candidate, threatEye, right);
            if (kind == CoverKind.None)
                continue;

            bool canPeek = kind == CoverKind.LowCover || HasLateralPeek(space, npcRid, candidate, threatEye, right);
            int recStance = (kind == CoverKind.LowCover || preferRetreat) ? 1 : 0;

            float score = 0.0f;
            score += kind == CoverKind.LowCover ? 14.0f : (canPeek ? 11.0f : 6.0f);
            score -= travelDist * 0.9f;
            score -= Mathf.Abs(threatDist - preferredRange) * 0.45f;
            if (threatDist < 4.5f)
                score -= (4.5f - threatDist) * 3.0f;
            if (preferRetreat)
                score += Mathf.Clamp(threatDist - origin.DistanceTo(threatPos), -6.0f, 12.0f) * 1.4f;

            if (Mathf.Abs(preferFlankSign) > 0.1f)
            {
                float lateralDot = (candidate - origin).Dot(right * Mathf.Sign(preferFlankSign));
                score += Mathf.Clamp(lateralDot, -6.0f, 6.0f) * 0.9f;
            }

            if (score > bestScore)
            {
                bestScore = score;
                best = new CoverResult(true, candidate, kind, recStance, score);
            }
        }

        return best;
    }

    public static CoverKind IsPositionInCover(CharacterBody3D? npc, Vector3 pos, Vector3 threatPos)
    {
        if (npc is null || !GodotObject.IsInstanceValid(npc) || !npc.IsInsideTree())
            return CoverKind.None;

        World3D? world = npc.GetWorld3D();
        if (world is null)
            return CoverKind.None;

        Vector3 threatEye = threatPos + Vector3.Up * ThreatEyeHeight;
        Vector3 fwd = threatPos - pos;
        fwd.Y = 0.0f;
        fwd = fwd.LengthSquared() > 0.001f ? fwd.Normalized() : Vector3.Forward;
        Vector3 right = fwd.Cross(Vector3.Up).Normalized();
        return ClassifyCover(world.DirectSpaceState, npc.GetRid(), pos, threatEye, right);
    }

    public static void ReserveCover(CharacterBody3D? npc, Vector3 pos, float durationSec = 8.0f)
    {
        if (npc is null || !GodotObject.IsInstanceValid(npc) || !npc.IsInsideTree())
            return;

        World3D? world = npc.GetWorld3D();
        if (world is null)
            return;

        ulong worldId = world.GetInstanceId();
        double now = Time.GetTicksMsec() / 1000.0;
        PruneWorldReservations(worldId, now);

        if (!ReservationsByWorld.TryGetValue(worldId, out Dictionary<ulong, CoverReservation>? map))
        {
            map = new Dictionary<ulong, CoverReservation>();
            ReservationsByWorld[worldId] = map;
        }

        ulong npcId = npc.GetInstanceId();
        map[npcId] = new CoverReservation
        {
            OwnerId = npcId,
            OwnerRef = GodotObject.WeakRef(npc),
            Position = pos,
            ExpiresAt = now + MathF.Max(0.5f, durationSec),
        };
    }

    public static void ReleaseCover(CharacterBody3D? npc)
    {
        if (npc is null)
            return;
        ulong npcId = npc.GetInstanceId();
        foreach (Dictionary<ulong, CoverReservation> map in ReservationsByWorld.Values)
            map.Remove(npcId);
    }

    public static bool IsCoverTaken(CharacterBody3D? npc, Vector3 pos, float minSpacing = MinAllySpacing)
    {
        if (npc is null || !GodotObject.IsInstanceValid(npc) || !npc.IsInsideTree())
            return false;

        World3D? world = npc.GetWorld3D();
        if (world is null)
            return false;

        ulong worldId = world.GetInstanceId();
        double now = Time.GetTicksMsec() / 1000.0;
        PruneWorldReservations(worldId, now);
        return IsCoverTakenInternal(worldId, npc, pos, minSpacing, now);
    }

    public static bool GetReservedPosition(CharacterBody3D? npc, out Vector3 pos)
    {
        pos = Vector3.Zero;
        if (npc is null || !GodotObject.IsInstanceValid(npc) || !npc.IsInsideTree())
            return false;

        World3D? world = npc.GetWorld3D();
        if (world is null)
            return false;

        ulong worldId = world.GetInstanceId();
        double now = Time.GetTicksMsec() / 1000.0;
        PruneWorldReservations(worldId, now);

        if (ReservationsByWorld.TryGetValue(worldId, out var map) &&
            map.TryGetValue(npc.GetInstanceId(), out CoverReservation? res))
        {
            pos = res.Position;
            return true;
        }
        return false;
    }

    private static CoverKind ClassifyCover(
        PhysicsDirectSpaceState3D space,
        Rid npcRid,
        Vector3 candidate,
        Vector3 threatEye,
        Vector3 _right)
    {
        bool crouchBlocked = IsSightBlocked(space, candidate + Vector3.Up * CrouchEyeHeight, threatEye, npcRid);
        if (!crouchBlocked)
            return CoverKind.None;

        bool standBlocked = IsSightBlocked(space, candidate + Vector3.Up * StandEyeHeight, threatEye, npcRid);
        return standBlocked ? CoverKind.FullCover : CoverKind.LowCover;
    }

    private static bool HasLateralPeek(
        PhysicsDirectSpaceState3D space,
        Rid npcRid,
        Vector3 candidate,
        Vector3 threatEye,
        Vector3 right)
    {
        foreach (float sign in new[] { -1.0f, 1.0f })
        {
            Vector3 peekOrigin = candidate + right * (0.75f * sign) + Vector3.Up * StandEyeHeight;
            if (!IsSightBlocked(space, peekOrigin, threatEye, npcRid))
                return true;
        }
        return false;
    }

    private static bool IsSightBlocked(PhysicsDirectSpaceState3D space, Vector3 from, Vector3 to, Rid npcRid)
    {
        var exclude = new Godot.Collections.Array<Rid> { npcRid };
        for (int i = 0; i < 4; i++)
        {
            var query = PhysicsRayQueryParameters3D.Create(from, to, CoverCollisionMask, exclude);
            query.CollideWithAreas = false;
            Godot.Collections.Dictionary hit = space.IntersectRay(query);
            if (hit.Count == 0)
                return false;

            if (hit.TryGetValue("collider", out Variant colVar) && colVar.AsGodotObject() is Node colNode)
            {
                if (colNode.IsInGroup("ai_vision_transparent"))
                {
                    if (hit.TryGetValue("rid", out Variant ridVar))
                        exclude.Add(ridVar.AsRid());
                    continue;
                }
            }
            return true;
        }
        return false;
    }

    private static bool TrySnapGround(
        PhysicsDirectSpaceState3D space,
        Rid navMap,
        Rid npcRid,
        Vector3 sample,
        float fallbackY,
        out Vector3 grounded)
    {
        grounded = sample;
        Vector3 candidate = sample;
        if (navMap.IsValid)
        {
            Vector3 closest = NavigationServer3D.MapGetClosestPoint(navMap, sample);
            if (closest.DistanceSquaredTo(sample) > 9.0f)
                return false;
            candidate = closest;
        }
        else
        {
            candidate.Y = fallbackY;
        }

        // Confirm solid floor beneath the candidate so cover spots don't float over voids.
        var query = PhysicsRayQueryParameters3D.Create(
            candidate + Vector3.Up * 1.4f,
            candidate + Vector3.Down * 2.2f,
            CoverCollisionMask,
            new Godot.Collections.Array<Rid> { npcRid }
        );
        Godot.Collections.Dictionary floorHit = space.IntersectRay(query);
        if (floorHit.Count == 0)
            return false;

        Vector3 hitPos = floorHit["position"].AsVector3();
        if (Mathf.Abs(hitPos.Y - candidate.Y) > 1.8f)
            return false;

        grounded = hitPos;
        return true;
    }

    private static bool IsCoverTakenInternal(
        ulong worldId,
        CharacterBody3D requester,
        Vector3 pos,
        float minSpacing,
        double now)
    {
        ulong reqId = requester.GetInstanceId();
        float minSq = minSpacing * minSpacing;

        if (ReservationsByWorld.TryGetValue(worldId, out var map))
        {
            foreach (CoverReservation res in map.Values)
            {
                if (res.OwnerId == reqId || res.ExpiresAt <= now)
                    continue;
                if (res.Position.DistanceSquaredTo(pos) < minSq)
                    return true;
            }
        }

        SceneTree? tree = requester.GetTree();
        if (tree is not null)
        {
            foreach (Node node in tree.GetNodesInGroup("hostile_npc"))
            {
                if (node == requester || node is not Node3D ally || !GodotObject.IsInstanceValid(ally))
                    continue;
                if (ally.GlobalPosition.DistanceSquaredTo(pos) < minSq)
                    return true;
            }
        }
        return false;
    }

    private static void PruneWorldReservations(ulong worldId, double now)
    {
        if (!ReservationsByWorld.TryGetValue(worldId, out var map))
            return;

        var toRemove = new List<ulong>();
        foreach (KeyValuePair<ulong, CoverReservation> kvp in map)
        {
            CoverReservation res = kvp.Value;
            GodotObject? owner = res.OwnerRef?.GetRef().AsGodotObject();
            if (res.ExpiresAt <= now || owner is null || !GodotObject.IsInstanceValid(owner))
                toRemove.Add(kvp.Key);
        }

        foreach (ulong id in toRemove)
            map.Remove(id);
    }
}
