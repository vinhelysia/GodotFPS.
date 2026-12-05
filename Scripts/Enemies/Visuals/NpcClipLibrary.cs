using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using Godot;

namespace Cogito.Enemies.Visuals;

/// <summary>
/// Loads extracted Escape from Tarkov 3PV clips (`eft_3pv_clips.bin`) once and
/// provides zero-allocation pose sampling and additive overlay evaluation for
/// BlankTarkovBase (`PlayerSuperior`) Skeleton3D instances.
/// </summary>
public sealed class NpcClipLibrary
{
    public const string DefaultBinPath = "res://Assets/Characters/BlankTarkovBase/eft_3pv_clips.bin";

    private static readonly object LoadLock = new();
    private static NpcClipLibrary? _shared;

    public struct BoneTransform
    {
        public Vector3 Pos;
        public Quaternion Rot;
        public bool HasPos;
        public bool HasRot;
    }

    public sealed class TrackData
    {
        public int BoneTableIndex { get; init; }
        public Vector3[]? Positions { get; init; }
        public Quaternion[]? Rotations { get; init; }
        public bool HasPos => Positions is not null;
        public bool HasRot => Rotations is not null;
    }

    public sealed class ClipData
    {
        public string Name { get; init; } = string.Empty;
        public float Duration { get; init; }
        public float SampleRate { get; init; }
        public bool IsLooping { get; init; }
        public int FrameCount { get; init; }
        public TrackData[] Tracks { get; init; } = Array.Empty<TrackData>();
    }

    public string[] BoneNames { get; }
    private readonly Dictionary<string, ClipData> _clips = new(StringComparer.Ordinal);

    public int ClipCount => _clips.Count;

    private NpcClipLibrary(string[] boneNames, List<ClipData> clips)
    {
        BoneNames = boneNames;
        foreach (ClipData clip in clips)
            _clips[clip.Name] = clip;
    }

    public static NpcClipLibrary? GetShared()
    {
        if (_shared is not null)
            return _shared;

        lock (LoadLock)
        {
            if (_shared is not null)
                return _shared;

            if (!Godot.FileAccess.FileExists(DefaultBinPath))
            {
                GD.PushWarning($"NpcClipLibrary: clip archive missing at {DefaultBinPath}");
                return null;
            }

            byte[] bytes = Godot.FileAccess.GetFileAsBytes(DefaultBinPath);
            if (bytes.Length < 16)
            {
                GD.PushWarning($"NpcClipLibrary: invalid clip archive size ({bytes.Length} bytes).");
                return null;
            }

            _shared = ParseBinary(bytes);
            return _shared;
        }
    }

    public bool TryGetClip(string name, out ClipData? clip) => _clips.TryGetValue(name, out clip);

    public int[] BindBoneIndices(Skeleton3D skeleton)
    {
        var map = new int[BoneNames.Length];
        for (int i = 0; i < BoneNames.Length; i++)
            map[i] = skeleton.FindBone(BoneNames[i]);
        return map;
    }

    public static void SampleClip(ClipData clip, float timeSec, ReadOnlySpan<int> boneMap, Span<BoneTransform> outPose)
    {
        GetSampleFrames(clip, timeSec, out int f0, out int f1, out float frac);
        foreach (TrackData tr in clip.Tracks)
        {
            int skelIdx = boneMap[tr.BoneTableIndex];
            if (skelIdx < 0 || skelIdx >= outPose.Length)
                continue;

            ref BoneTransform dst = ref outPose[skelIdx];
            if (tr.Positions is Vector3[] posArr)
            {
                dst.Pos = posArr[f0].Lerp(posArr[f1], frac);
                dst.HasPos = true;
            }
            if (tr.Rotations is Quaternion[] rotArr)
            {
                dst.Rot = NlerpSafe(rotArr[f0], rotArr[f1], frac);
                dst.HasRot = true;
            }
        }
    }

    /// <summary>
    /// Blends pose B onto pose A in place (`poseA = Lerp(poseA, poseB, t)`).
    /// </summary>
    public static void BlendPoses(Span<BoneTransform> poseA, ReadOnlySpan<BoneTransform> poseB, float t)
    {
        t = Mathf.Clamp(t, 0.0f, 1.0f);
        if (t <= 0.0001f)
            return;

        int len = Math.Min(poseA.Length, poseB.Length);
        for (int i = 0; i < len; i++)
        {
            ref BoneTransform a = ref poseA[i];
            ref readonly BoneTransform b = ref poseB[i];
            if (b.HasPos)
            {
                a.Pos = a.HasPos ? a.Pos.Lerp(b.Pos, t) : b.Pos;
                a.HasPos = true;
            }
            if (b.HasRot)
            {
                a.Rot = a.HasRot ? NlerpSafe(a.Rot, b.Rot, t) : b.Rot;
                a.HasRot = true;
            }
        }
    }

    /// <summary>
    /// Applies an EFT Additive_ISaim overlay (`delta = frame(t) - frame(refFrame)`) weighted by `weight`.
    /// </summary>
    public static void ApplyAdditiveOverlay(
        ClipData clip,
        float timeSec,
        int refFrame,
        float weight,
        ReadOnlySpan<int> boneMap,
        Span<BoneTransform> pose)
    {
        weight = Mathf.Clamp(weight, 0.0f, 1.0f);
        if (weight <= 0.001f || clip.FrameCount <= 0)
            return;

        int safeRef = Math.Clamp(refFrame, 0, clip.FrameCount - 1);
        GetSampleFrames(clip, timeSec, out int f0, out int f1, out float frac);

        foreach (TrackData tr in clip.Tracks)
        {
            int skelIdx = boneMap[tr.BoneTableIndex];
            if (skelIdx < 0 || skelIdx >= pose.Length)
                continue;

            ref BoneTransform dst = ref pose[skelIdx];
            if (tr.Positions is Vector3[] posArr && dst.HasPos)
            {
                Vector3 samplePos = posArr[f0].Lerp(posArr[f1], frac);
                Vector3 deltaPos = samplePos - posArr[safeRef];
                if (deltaPos.LengthSquared() > 1e-9f)
                    dst.Pos += deltaPos * weight;
            }
            if (tr.Rotations is Quaternion[] rotArr && dst.HasRot)
            {
                Quaternion sampleRot = NlerpSafe(rotArr[f0], rotArr[f1], frac);
                Quaternion deltaRot = (rotArr[safeRef].Inverse() * sampleRot).Normalized();
                if (deltaRot.W < 0.0f)
                    deltaRot = new Quaternion(-deltaRot.X, -deltaRot.Y, -deltaRot.Z, -deltaRot.W);
                if (deltaRot.W < 0.999999f)
                {
                    Quaternion scaled = NlerpSafe(Quaternion.Identity, deltaRot, weight);
                    dst.Rot = (dst.Rot * scaled).Normalized();
                }
            }
        }
    }

    public static void ClearPose(Span<BoneTransform> pose)
    {
        for (int i = 0; i < pose.Length; i++)
            pose[i] = default;
    }

    public static void CopyPose(ReadOnlySpan<BoneTransform> src, Span<BoneTransform> dst)
    {
        int len = Math.Min(src.Length, dst.Length);
        src[..len].CopyTo(dst[..len]);
    }

    public static Quaternion NlerpSafe(Quaternion a, Quaternion b, float t)
    {
        float sign = a.Dot(b) < 0.0f ? -1.0f : 1.0f;
        return new Quaternion(
            Mathf.Lerp(a.X, b.X * sign, t),
            Mathf.Lerp(a.Y, b.Y * sign, t),
            Mathf.Lerp(a.Z, b.Z * sign, t),
            Mathf.Lerp(a.W, b.W * sign, t)
        ).Normalized();
    }

    private static void GetSampleFrames(ClipData clip, float timeSec, out int f0, out int f1, out float frac)
    {
        int count = clip.FrameCount;
        if (count <= 1 || clip.Duration <= 1e-5f)
        {
            f0 = 0;
            f1 = 0;
            frac = 0.0f;
            return;
        }

        float normTime = clip.IsLooping
            ? Mathf.PosMod(timeSec, clip.Duration)
            : Mathf.Clamp(timeSec, 0.0f, clip.Duration);
        float fpos = (normTime / clip.Duration) * (count - 1);
        f0 = Math.Clamp((int)Mathf.Floor(fpos), 0, count - 1);
        f1 = Math.Clamp(f0 + 1, 0, count - 1);
        frac = Mathf.Clamp(fpos - f0, 0.0f, 1.0f);
    }

    private static NpcClipLibrary ParseBinary(byte[] bytes)
    {
        using var ms = new MemoryStream(bytes, writable: false);
        using var br = new BinaryReader(ms, Encoding.UTF8);

        byte[] magic = br.ReadBytes(4);
        if (magic.Length != 4 || magic[0] != (byte)'E' || magic[1] != (byte)'F' || magic[2] != (byte)'T' || magic[3] != (byte)'3')
            throw new InvalidDataException("Invalid EFT3 clip pack magic.");

        uint version = br.ReadUInt32();
        if (version != 1)
            throw new InvalidDataException($"Unsupported EFT3 version {version}.");

        uint boneCount = br.ReadUInt32();
        var boneNames = new string[boneCount];
        for (uint i = 0; i < boneCount; i++)
        {
            ushort len = br.ReadUInt16();
            boneNames[i] = Encoding.UTF8.GetString(br.ReadBytes(len));
        }

        uint clipCount = br.ReadUInt32();
        var clips = new List<ClipData>((int)clipCount);
        for (uint ci = 0; ci < clipCount; ci++)
        {
            ushort nameLen = br.ReadUInt16();
            string name = Encoding.UTF8.GetString(br.ReadBytes(nameLen));
            float dur = br.ReadSingle();
            float sr = br.ReadSingle();
            bool isLoop = br.ReadByte() != 0;
            int frameCount = br.ReadUInt16();
            int trackCount = br.ReadUInt16();

            var tracks = new TrackData[trackCount];
            for (int ti = 0; ti < trackCount; ti++)
            {
                int boneIdx = br.ReadUInt16();
                byte flags = br.ReadByte();
                bool hasPos = (flags & 1) != 0;
                bool hasRot = (flags & 2) != 0;

                Vector3[]? posArr = hasPos ? new Vector3[frameCount] : null;
                Quaternion[]? rotArr = hasRot ? new Quaternion[frameCount] : null;

                for (int fi = 0; fi < frameCount; fi++)
                {
                    if (posArr is not null)
                        posArr[fi] = new Vector3(br.ReadSingle(), br.ReadSingle(), br.ReadSingle());
                    if (rotArr is not null)
                        rotArr[fi] = new Quaternion(br.ReadSingle(), br.ReadSingle(), br.ReadSingle(), br.ReadSingle()).Normalized();
                }

                tracks[ti] = new TrackData
                {
                    BoneTableIndex = boneIdx,
                    Positions = posArr,
                    Rotations = rotArr,
                };
            }

            clips.Add(new ClipData
            {
                Name = name,
                Duration = dur,
                SampleRate = sr,
                IsLooping = isLoop,
                FrameCount = frameCount,
                Tracks = tracks,
            });
        }

        return new NpcClipLibrary(boneNames, clips);
    }
}
