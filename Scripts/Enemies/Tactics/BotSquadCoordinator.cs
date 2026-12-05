using System.Collections.Generic;
using Godot;

namespace Cogito.Enemies.Tactics;

/// <summary>
/// Scene-local Tarkov squad coordinator: manages dynamic squad grouping, leader
/// election/handoff on death, delayed contact report delivery without omniscience,
/// anti-echo callout cooldowns, and deterministic Assault/Suppress/Flank roles.
/// </summary>
public static class BotSquadCoordinator
{
    public enum SquadRole
    {
        Assault = 0,
        Suppress = 1,
        FlankLeft = 2,
        FlankRight = 3,
        Cover = 4,
    }

    private sealed class MemberEntry
    {
        public ulong InstanceId;
        public WeakRef? Ref;
        public double LastBroadcastTime = -999.0;
    }

    private sealed class TreeState
    {
        public readonly Dictionary<ulong, MemberEntry> Members = new();
        public readonly Dictionary<string, ulong> LeaderByKey = new();
        public readonly Dictionary<string, double> LeaderDiedTimeByKey = new();
    }

    private const float AutoSquadRadius = 22.0f;
    private const double ContactCooldownSec = 3.0;
    private const double UnderFireCooldownSec = 2.0;

    private static readonly Dictionary<ulong, TreeState> StatesByTree = new();

    public static void RegisterMember(CharacterBody3D? npc)
    {
        if (!IsLiveNpc(npc))
            return;
        TreeState state = GetTreeState(npc!);
        ulong id = npc!.GetInstanceId();
        state.Members[id] = new MemberEntry
        {
            InstanceId = id,
            Ref = GodotObject.WeakRef(npc),
        };
        EnsureLeaderFor(state, npc);
    }

    public static void UnregisterMember(CharacterBody3D? npc)
    {
        if (npc is null)
            return;
        ulong id = npc.GetInstanceId();
        foreach (TreeState state in StatesByTree.Values)
            state.Members.Remove(id);
    }

    public static void OnMemberDied(CharacterBody3D? npc)
    {
        if (npc is null)
            return;

        BotCoverQuery.ReleaseCover(npc);
        if (!npc.IsInsideTree())
        {
            UnregisterMember(npc);
            return;
        }

        TreeState state = GetTreeState(npc);
        string key = SquadBucketKey(npc);
        ulong deadId = npc.GetInstanceId();
        Vector3 deadPos = npc.GlobalPosition;

        state.Members.Remove(deadId);

        if (state.LeaderByKey.TryGetValue(key, out ulong currentLeaderId) && currentLeaderId == deadId)
        {
            state.LeaderByKey.Remove(key);
            state.LeaderDiedTimeByKey[key] = Time.GetTicksMsec() / 1000.0;

            List<CharacterBody3D> survivors = GetSquadMembers(npc);
            CharacterBody3D? newLeader = null;
            float bestDist = float.PositiveInfinity;
            foreach (CharacterBody3D member in survivors)
            {
                if (member.GetInstanceId() == deadId)
                    continue;
                float d = member.GlobalPosition.DistanceTo(deadPos);
                if (d < bestDist)
                {
                    bestDist = d;
                    newLeader = member;
                }
            }
            if (newLeader is not null)
                state.LeaderByKey[key] = newLeader.GetInstanceId();
        }
    }

    public static List<CharacterBody3D> GetSquadMembers(CharacterBody3D? npc)
    {
        var result = new List<CharacterBody3D>();
        if (!IsLiveNpc(npc))
            return result;

        TreeState state = GetTreeState(npc!);
        PruneTreeState(state);

        Resource? myFaction = npc!.Get("faction").As<Resource>();
        if (myFaction is null)
        {
            result.Add(npc);
            return result;
        }

        StringName mySquadId = ReadSquadId(npc);
        foreach (MemberEntry entry in state.Members.Values)
        {
            if (entry.Ref?.GetRef().AsGodotObject() is not CharacterBody3D other || !IsLiveNpc(other))
                continue;
            Resource? otherFaction = other.Get("faction").As<Resource>();
            if (otherFaction != myFaction)
                continue;

            StringName otherSquadId = ReadSquadId(other);
            if (!mySquadId.IsEmpty || !otherSquadId.IsEmpty)
            {
                if (mySquadId == otherSquadId)
                    result.Add(other);
            }
            else if (other == npc || other.GlobalPosition.DistanceTo(npc.GlobalPosition) <= AutoSquadRadius)
            {
                result.Add(other);
            }
        }

        result.Sort((a, b) => a.GetInstanceId().CompareTo(b.GetInstanceId()));
        return result;
    }

    public static CharacterBody3D? GetLeader(CharacterBody3D? npc)
    {
        if (!IsLiveNpc(npc))
            return null;

        TreeState state = GetTreeState(npc!);
        return EnsureLeaderFor(state, npc!);
    }

    public static double GetLeaderDiedTime(CharacterBody3D? npc)
    {
        if (!IsLiveNpc(npc))
            return -999.0;
        TreeState state = GetTreeState(npc!);
        string key = SquadBucketKey(npc!);
        return state.LeaderDiedTimeByKey.TryGetValue(key, out double t) ? t : -999.0;
    }

    public static void BroadcastContact(CharacterBody3D? reporter, Node3D? enemy, Vector3 enemyPos, float delaySec = 0.35f)
    {
        if (!IsLiveNpc(reporter))
            return;

        TreeState state = GetTreeState(reporter!);
        ulong repId = reporter!.GetInstanceId();
        double now = Time.GetTicksMsec() / 1000.0;

        if (!state.Members.TryGetValue(repId, out MemberEntry? repEntry))
        {
            RegisterMember(reporter);
            repEntry = state.Members[repId];
        }

        if (now - repEntry.LastBroadcastTime < ContactCooldownSec)
            return;
        repEntry.LastBroadcastTime = now;

        DeliverReportToSquad(reporter, enemy, enemyPos, now, delaySec);
    }

    public static void ReportUnderFire(CharacterBody3D? npc, Node3D? attacker)
    {
        if (!IsLiveNpc(npc) || attacker is null || !GodotObject.IsInstanceValid(attacker))
            return;

        TreeState state = GetTreeState(npc!);
        ulong id = npc!.GetInstanceId();
        double now = Time.GetTicksMsec() / 1000.0;
        if (state.Members.TryGetValue(id, out MemberEntry? entry))
        {
            if (now - entry.LastBroadcastTime < UnderFireCooldownSec)
                return;
            entry.LastBroadcastTime = now;
        }

        DeliverReportToSquad(npc, attacker, attacker.GlobalPosition, now, 0.35f);
    }

    public static SquadRole AssignRole(CharacterBody3D? npc)
    {
        if (!IsLiveNpc(npc))
            return SquadRole.Assault;

        List<CharacterBody3D> members = GetSquadMembers(npc);
        if (members.Count <= 1)
            return SquadRole.Assault;

        int idx = members.IndexOf(npc!);
        if (idx < 0)
            return SquadRole.Assault;

        return (idx % 4) switch
        {
            0 => SquadRole.Assault,
            1 => SquadRole.Suppress,
            2 => SquadRole.FlankLeft,
            _ => SquadRole.FlankRight,
        };
    }

    private static void DeliverReportToSquad(
        CharacterBody3D sender,
        Node3D? enemy,
        Vector3 enemyPos,
        double now,
        float delaySec)
    {
        List<CharacterBody3D> members = GetSquadMembers(sender);
        foreach (CharacterBody3D member in members)
        {
            if (member == sender)
                continue;
            Node? perception = member.GetNodeOrNull("Perception");
            if (perception is null || !perception.HasMethod("receive_squad_report"))
                continue;

            var report = new Godot.Collections.Dictionary
            {
                ["pos"] = enemyPos,
                ["reported_at"] = now,
                ["deliver_at"] = now + Mathf.Max(0.0f, delaySec),
                ["reporter"] = sender,
            };
            if (enemy is not null && GodotObject.IsInstanceValid(enemy))
                report["enemy"] = enemy;

            perception.Call("receive_squad_report", report);
        }
    }

    private static CharacterBody3D? EnsureLeaderFor(TreeState state, CharacterBody3D npc)
    {
        string key = SquadBucketKey(npc);
        List<CharacterBody3D> members = GetSquadMembers(npc);
        if (state.LeaderByKey.TryGetValue(key, out ulong leaderId))
        {
            foreach (CharacterBody3D member in members)
            {
                if (member.GetInstanceId() == leaderId)
                    return member;
            }
        }

        if (members.Count > 0)
        {
            state.LeaderByKey[key] = members[0].GetInstanceId();
            return members[0];
        }
        return null;
    }

    private static string SquadBucketKey(CharacterBody3D npc)
    {
        Resource? faction = npc.Get("faction").As<Resource>();
        ulong factionId = faction is not null ? faction.GetInstanceId() : 0;
        StringName squadId = ReadSquadId(npc);
        return squadId.IsEmpty
            ? $"{factionId}:proximity"
            : $"{factionId}:{squadId}";
    }

    private static StringName ReadSquadId(CharacterBody3D npc)
    {
        Variant v = npc.Get("squad_id");
        return v.VariantType == Variant.Type.StringName ? v.AsStringName() : new StringName();
    }

    private static TreeState GetTreeState(Node node)
    {
        ulong treeId = node.GetTree().GetInstanceId();
        if (!StatesByTree.TryGetValue(treeId, out TreeState? state))
        {
            state = new TreeState();
            StatesByTree[treeId] = state;
        }
        return state;
    }

    private static void PruneTreeState(TreeState state)
    {
        var stale = new List<ulong>();
        foreach (KeyValuePair<ulong, MemberEntry> kvp in state.Members)
        {
            GodotObject? obj = kvp.Value.Ref?.GetRef().AsGodotObject();
            if (obj is not CharacterBody3D body || !IsLiveNpc(body))
                stale.Add(kvp.Key);
        }
        foreach (ulong id in stale)
            state.Members.Remove(id);
    }

    private static bool IsLiveNpc(CharacterBody3D? npc)
    {
        if (npc is null || !GodotObject.IsInstanceValid(npc) || npc.IsQueuedForDeletion() || !npc.IsInsideTree())
            return false;
        return npc.ProcessMode != Node.ProcessModeEnum.Disabled;
    }
}
