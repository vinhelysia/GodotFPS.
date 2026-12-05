using Godot;

namespace Cogito.Enemies.Tactics;

/// <summary>
/// Models Tarkov AI aiming progression: initial target acquisition widens spread
/// before tightening over aim_settle_time, flinches on incoming hits, blooms
/// slightly during bursts, and picks exposed body parts from the recognized mask.
/// </summary>
public sealed class BotAimController
{
    private const float DefaultAimSettleTime = 1.2f;
    private const float DefaultFirstShotSpreadMult = 1.6f;
    private const float AdsTransitionSeconds = 0.4667f;

    private ulong _trackedTargetId;
    private float _aimElapsed;
    private float _aimPunch;
    private float _shotBloom;
    private bool _isAiming;
    private float _adsWeight;

    public float AimElapsed => _aimElapsed;
    public bool IsAiming => _isAiming;
    public float AdsWeight => _adsWeight;

    public void SetAimingDesired(bool wantAds, float delta)
    {
        _isAiming = wantAds;
        float rate = delta > 0.0f ? delta / AdsTransitionSeconds : 0.0f;
        _adsWeight = Mathf.MoveToward(_adsWeight, wantAds ? 1.0f : 0.0f, rate);
    }

    public void Tick(float delta, Node3D? target, bool isVisible, Resource? profile)
    {
        if (delta <= 0.0f)
            return;

        _aimPunch = Mathf.MoveToward(_aimPunch, 0.0f, delta * 1.8f);
        _shotBloom = Mathf.MoveToward(_shotBloom, 0.0f, delta * 1.2f);

        if (target is null || !GodotObject.IsInstanceValid(target))
        {
            _trackedTargetId = 0;
            _aimElapsed = 0.0f;
            return;
        }

        ulong tid = target.GetInstanceId();
        if (tid != _trackedTargetId)
        {
            _trackedTargetId = tid;
            _aimElapsed = 0.0f;
        }

        float settleTime = ReadProfileFloat(profile, "aim_settle_time", DefaultAimSettleTime);
        if (isVisible)
            _aimElapsed = Mathf.Min(_aimElapsed + delta, Mathf.Max(settleTime, 0.05f));
        else
            _aimElapsed = Mathf.Max(_aimElapsed - delta * 0.65f, 0.0f);
    }

    public void OnHitFlinch()
    {
        _aimPunch = Mathf.Clamp(_aimPunch + 0.5f, 0.0f, 1.0f);
    }

    public void OnShotFired()
    {
        _shotBloom = Mathf.Clamp(_shotBloom + 0.08f, 0.0f, 0.35f);
    }

    public float GetAimSpreadMultiplier(Resource? profile)
    {
        float settleTime = Mathf.Max(ReadProfileFloat(profile, "aim_settle_time", DefaultAimSettleTime), 0.05f);
        float firstShotMult = Mathf.Max(ReadProfileFloat(profile, "first_shot_spread_mult", DefaultFirstShotSpreadMult), 1.0f);
        float settleT = Mathf.Clamp(_aimElapsed / settleTime, 0.0f, 1.0f);
        float baseCurve = Mathf.Lerp(firstShotMult, 1.0f, settleT);
        float adsSpread = Mathf.Clamp(ReadProfileFloat(profile, "ads_spread_mult", 0.55f), 0.1f, 1.0f);
        float adsFactor = Mathf.Lerp(1.0f, adsSpread, _adsWeight);
        return (baseCurve + _aimPunch + _shotBloom) * adsFactor;
    }

    public Vector3 SelectAimPosition(Node3D target, int recognizedParts)
    {
        // Preserve crouched-player contract tested by tools/ai_check.gd.
        Variant crouchShapeVar = target.Get("crouching_collision_shape");
        if (crouchShapeVar.AsGodotObject() is CollisionShape3D crouchShape &&
            GodotObject.IsInstanceValid(crouchShape) &&
            !crouchShape.Disabled)
        {
            return crouchShape.GlobalPosition;
        }

        // CogitoPlayer has a waist/center origin (~0.95 m above floor), whereas HostileNPC has a foot origin (0 m).
        Variant standShapeVar = target.Get("standing_collision_shape");
        if (standShapeVar.AsGodotObject() is CollisionShape3D standShape &&
            GodotObject.IsInstanceValid(standShape))
        {
            if ((recognizedParts & 2) != 0)
                return standShape.GlobalPosition + new Vector3(0.0f, 0.25f, 0.0f);

            if ((recognizedParts & 1) != 0)
            {
                Variant headVar = target.Get("head");
                if (headVar.AsGodotObject() is Node3D headNode && GodotObject.IsInstanceValid(headNode))
                    return headNode.GlobalPosition;
                return standShape.GlobalPosition + new Vector3(0.0f, 0.65f, 0.0f);
            }

            if ((recognizedParts & 4) != 0)
                return standShape.GlobalPosition + new Vector3(0.0f, -0.45f, 0.0f);

            return standShape.GlobalPosition + new Vector3(0.0f, 0.15f, 0.0f);
        }

        // Foot-origin actors (HostileNPC / generic Node3D).
        // bit 0 (1) = head (~1.6 m), bit 1 (2) = chest (~1.0 m), bit 2 (4) = legs (~0.4 m).
        if ((recognizedParts & 2) != 0)
            return target.GlobalPosition + new Vector3(0.0f, 1.05f, 0.0f);

        if ((recognizedParts & 1) != 0)
        {
            Variant headVar = target.Get("head");
            if (headVar.AsGodotObject() is Node3D headNode && GodotObject.IsInstanceValid(headNode))
                return headNode.GlobalPosition;
            return target.GlobalPosition + new Vector3(0.0f, 1.55f, 0.0f);
        }

        if ((recognizedParts & 4) != 0)
            return target.GlobalPosition + new Vector3(0.0f, 0.45f, 0.0f);

        // Preserve existing standing fallback height when called outside full part recognition.
        return target.GlobalPosition + new Vector3(0.0f, 0.5f, 0.0f);
    }

    private static float ReadProfileFloat(Resource? profile, string prop, float fallback)
    {
        if (profile is null)
            return fallback;
        Variant v = profile.Get(prop);
        return v.VariantType is Variant.Type.Float or Variant.Type.Int ? v.AsSingle() : fallback;
    }
}
