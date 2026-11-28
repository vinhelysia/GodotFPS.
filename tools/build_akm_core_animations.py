"""Generate AKM core clips/grips from the retained Phase A reference, not the game install.

Native clip curves/events and state speeds are retained. Multi-phase operations
use project crossfades; this does not emulate EFT's gameplay-driven Animator.
Scene assembly is a separate one-time tool so regeneration preserves Inspector edits.
"""
from __future__ import annotations
import bisect
import csv
import importlib.util
import json
import math
from pathlib import Path
import re
import shutil
import sys
import zlib

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parents[1]
REF = ROOT.parent/'output/eft-firearm/akm-reference'
PORT = ROOT.parent/'output/eft-firearm/akm-port'
sys.path.insert(0,str(ROOT.parent/'output/eft-recoil/tools/python'))
import numpy as np
spec = importlib.util.spec_from_file_location('curve_math',REF.parent/'m700-reference/extract_m700_reference.py')
mathref = importlib.util.module_from_spec(spec); spec.loader.exec_module(mathref)
SKEL = 'FirstPersonArms/Model/FirstPersonArms/Skeleton3D'
WEAPON = 'Weapon_root/Weapon_root_anim/weapon'
C = np.array([[1.,0,0],[0,0,1.],[0,1.,0]])
SX = np.diag([-1.,1.,1.])
CB = np.array([[-1.,0,0],[0,0,1.],[0,-1.,0]])
SCALE = .1027002


def f(v):
    return '0' if abs(v)<1e-9 else f'{v:.9g}'


def vec(v):
    return 'Vector3('+', '.join(f(x) for x in v)+')'


def trs(matrix):
    return 'Transform3D('+', '.join(f(x) for x in [*matrix[:3,:3].flat,*matrix[:3,3]])+')'


def quat(r):
    # Stable matrix -> unit quaternion, independent of Euler branch cuts.
    m = np.array(r); trace = np.trace(m)
    if trace>0:
        s=math.sqrt(trace+1)*2; q=[(m[2,1]-m[1,2])/s,(m[0,2]-m[2,0])/s,(m[1,0]-m[0,1])/s,.25*s]
    else:
        i=int(np.argmax(np.diag(m))); j=(i+1)%3; k=(i+2)%3
        s=math.sqrt(max(0.,1+m[i,i]-m[j,j]-m[k,k]))*2
        q=[0.,0.,0.,0.];q[i]=.25*s;q[j]=(m[j,i]+m[i,j])/s;q[k]=(m[k,i]+m[i,k])/s;q[3]=(m[k,j]-m[j,k])/s
    return np.array(q)/np.linalg.norm(q)


def matrix(p,q):
    return np.array(mathref.compose_trs(p,q,[1,1,1]),dtype=float)


def rotation(q):
    return np.array(mathref.quat_to_mat3(*q))


def smooth(x):
    x=np.clip(x,0,1);return x*x*(3-2*x)


def euler_yxz_quat(rx, ry, rz, weight=1.0):
    qx = np.array([math.sin(math.radians(rx * weight) * .5), 0., 0., math.cos(math.radians(rx * weight) * .5)])
    qy = np.array([0., math.sin(math.radians(ry * weight) * .5), 0., math.cos(math.radians(ry * weight) * .5)])
    qz = np.array([0., 0., math.sin(math.radians(rz * weight) * .5), math.cos(math.radians(rz * weight) * .5)])
    return np.array(mathref.quat_mul(qy, mathref.quat_mul(qx, qz)), dtype=float)


def apply_bone_euler(ref, pose, name, eulers_deg, weight=1.0):
    if abs(weight) < 1e-6:
        return
    n = ref.by_name[name]
    v = dict(pose.get(n['path'], {}))
    r_eft = rotation(v.get('quat', n['quat']))
    q_local = euler_yxz_quat(eulers_deg[0], eulers_deg[1], eulers_deg[2], weight)
    v['quat'] = quat(r_eft @ (CB @ rotation(q_local) @ CB.T)).tolist()
    pose[n['path']] = v


def digit_joint_eulers(spec, digit):
    if isinstance(spec, dict):
        return spec[str(digit)]
    return [[0.0, float(deg), 0.0] for deg in spec]


def fitted_pose(ref, base_pose, fit, include_left=False, include_right_grip=False, include_trigger=False, trigger_weight=1.0):
    pose = dict(base_pose)
    if include_left:
        for joint, eul in enumerate(fit.get('left_thumb_deg', []), 1):
            apply_bone_euler(ref, pose, f'Base HumanLDigit1{joint}', eul)
        for digit in range(2, 6):
            for joint, eul in enumerate(digit_joint_eulers(fit['left_fingers_2_to_5_deg'], digit), 1):
                apply_bone_euler(ref, pose, f'Base HumanLDigit{digit}{joint}', eul)
    if include_right_grip:
        for joint, eul in enumerate(fit.get('right_thumb_deg', []), 1):
            apply_bone_euler(ref, pose, f'Base HumanRDigit1{joint}', eul)
        for digit in range(3, 6):
            for joint, eul in enumerate(digit_joint_eulers(fit['right_fingers_3_to_5_deg'], digit), 1):
                apply_bone_euler(ref, pose, f'Base HumanRDigit{digit}{joint}', eul)
    if include_trigger:
        for joint, eul in enumerate(fit.get('right_index_trigger_deg', []), 1):
            apply_bone_euler(ref, pose, f'Base HumanRDigit2{joint}', eul, trigger_weight)
    return pose


class Reference:
    def __init__(self, fit=None):
        self.fit = fit or {}
        self.nodes=json.loads((REF/'source_hierarchy.json').read_text())['AKM']['nodes']
        self.by_name={n['name']:n for n in self.nodes}
        self.paths={int(k):v for k,v in json.loads((REF/'avatar_path_map.json').read_text())['paths'].items()}
        self.paths.update({zlib.crc32(n['path'].encode())&0xffffffff:n['path'] for n in self.nodes})
        self.clips={}
        for p in (REF/'raw/clips').glob('*.json'):
            tr=json.loads(p.read_text())['tree']
            self.clips[tr['m_Name']]=mathref.ClipEvaluator(tr,self.paths)
        self.states=list(csv.DictReader((REF/'controller_states.csv').open(encoding='utf-8')))
        self.events=list(csv.DictReader((REF/'event_timeline.csv').open(encoding='utf-8')))
        self.raw_idle=self.pose('akm_idle_armed',0)
        self.idle=fitted_pose(self,self.raw_idle,self.fit,include_left=True,include_right_grip=True,include_trigger=True)
        self.world_idle=self.fk(self.raw_idle)
        self.w0=self.world_idle[WEAPON]
        # Match the existing mesh muzzle, preserving its 0.87m held size.
        muzzle=np.array([-.013999939,.18399996,-4.3802786])*SCALE
        self.shift=muzzle-C@np.array(self.by_name['fireport']['pos'])
        self.A=np.eye(4);self.A[:3,:3]=C/SCALE;self.A[:3,3]=self.shift/SCALE
        self.H=self.A@np.linalg.inv(self.w0)
        self.FPA=self.H.copy();self.FPA[:3,:3]=self.H[:3,:3]@SX
        self.inv_fpa=np.linalg.inv(self.FPA)
        self.palm_offsets_wb={
            'L':np.array(self.fit.get('left_palm_offset_wb',[0.,0.,0.]),dtype=float),
            'R':np.array(self.fit.get('right_palm_offset_wb',[0.,0.,0.]),dtype=float),
        }
        self.idle_local_hand={
            side:self.A@np.linalg.inv(self.w0)@self.world_idle[self.by_name[f'Base Human{side}Palm']['path']]
            for side in ['R','L']
        }
        self.base_targets={}
        for side in ['R','L']:
            target=self.palm(self.world_idle,side)
            target[:3,3]+=self.palm_offsets_wb[side]
            self.base_targets[side]=target

    def pose(self,name,time):
        return self.clips[name].eval_pose(time)

    def fk(self,pose):
        out={}
        for n in self.nodes:
            v=pose.get(n['path'],{})
            local=matrix(v.get('pos',n['pos']),v.get('quat',n['quat']))
            out[n['path']]=out[n['parent']]@local if n['parent'] is not None else local
        return out

    def palm(self,world,side):
        source=world[self.by_name[f'Base Human{side}Palm']['path']]
        out=self.H@source
        out[:3,:3]=out[:3,:3]@CB
        # H includes unit conversion; hand marker basis must stay orthonormal.
        out[:3,:3]*=SCALE
        return out

    def source_bone(self,pose,name):
        n=self.by_name[name];v=pose.get(n['path'],{})
        r=rotation(v.get('quat',n['quat']))
        p=np.array(v.get('pos',n['pos']))
        if n['parent'] is None or n['parent']=='':
            world=self.fk(pose)[n['path']]
            return SX@world[:3,3], SX@world[:3,:3]@CB
        return CB.T@p, CB.T@r@CB

    def hold_weight(self,world,weapon,side):
        local_hand=self.A@np.linalg.inv(weapon)@world[self.by_name[f'Base Human{side}Palm']['path']]
        dist_m=float(np.linalg.norm((local_hand[:3,3]-self.idle_local_hand[side][:3,3])*SCALE))
        return float(1.0-smooth((dist_m-0.015)/0.045))

    def frame(self,pose,fire_only=False,trigger_scale=0.0,fit_grips=False):
        world=self.fk(pose); weapon=world[WEAPON]
        delta=self.H@weapon@np.linalg.inv(self.A)
        delta_rot=delta[:3,:3]
        if fit_grips:
            pose=fitted_pose(self,pose,self.fit,include_left=True,include_right_grip=True)
        if trigger_scale>1e-6:
            w_trigger=self.hold_weight(world,weapon,'R')*trigger_scale
            pose=fitted_pose(self,pose,self.fit,include_trigger=True,trigger_weight=w_trigger)
        # Receiver body is authored in gun-root coordinates at idle.
        desired=self.inv_fpa@delta
        result={SKEL+':weapon':(desired[:3,3],quat(desired[:3,:3]/SCALE)), 'bones':{}}
        for side in ['L','R']:
            palm=self.palm(world,side)
            w_hold=self.hold_weight(world,weapon,side)
            palm[:3,3]+=w_hold*(delta_rot@self.palm_offsets_wb[side])
            motion=np.linalg.inv(self.base_targets[side])@palm
            result[f'Hands/{"Left" if side=="L" else "Right"}HandGrip/{"ReloadMotion" if side=="L" else "ClipMotion"}']=(motion[:3,3],quat(motion[:3,:3]))
            upper,forearm,palm_pos=[SX@world[self.by_name[f'Base Human{side}'+bone]['path']][:3,3]
                                    for bone in ['Upperarm','Forearm1','Palm']]
            axis=palm_pos-upper
            projection=upper+axis*np.dot(forearm-upper,axis)/max(np.dot(axis,axis),1e-8)
            bend=forearm-projection;length=np.linalg.norm(bend)
            pole=projection+bend/max(length,1e-8)*max(.35,length*2)
            result[f'FirstPersonArms/{"Left" if side=="L" else "Right"}Elbow']=(pole,np.array([0,0,0,1.]))
            for name in [f'Base Human{side}Collarbone']+[f'Base Human{side}Forearm{i}' for i in [2,3]]+[f'Base Human{side}Digit{d}{j}' for d in range(1,6) for j in range(1,4)]:
                p,r=self.source_bone(pose,name); result['bones'][name]=(p,quat(r))
        # Independent control deltas copied locally to visual pivots below WeaponBone.
        # AKM reuses mod_magazine for both out/in clips; mod_magazine_new is static here.
        for source,target in [('weapon_bolt','Bolt'),('weapon_selector','Selector'),('weapon_release','MagazineRelease'),('mod_magazine','Magazine'),('mod_magazine','ReplacementMagazine')]:
            path=self.by_name[source]['path']
            local=np.linalg.inv(weapon)@world[path]
            rest=np.linalg.inv(self.w0)@self.world_idle[path]
            d=self.A@local@np.linalg.inv(rest)@np.linalg.inv(self.A)
            if source in ['weapon_selector','weapon_release']:
                d[:3,3]=0 # Existing pivot location stays authored in the scene.
            result['Rig/'+target]=(d[:3,3],quat(d[:3,:3]))
        return result


def transform_tracks(path,times,positions,quaternions,include_position=True):
    tracks=[]
    if include_position:
        tracks.append(('position_3d',path,[v for t,p in zip(times,positions) for v in [t,1,*p]]))
    qs=[];previous=None
    for t,q in zip(times,quaternions):
        q=np.array(q)
        if previous is not None and np.dot(q,previous)<0:q=-q
        previous=q;qs.extend([t,1,*q])
    tracks.append(('rotation_3d',path,qs))
    return tracks


def animation(name,times,frames,events,fire_only=False,patrol_only=False):
    tracks=[]
    if not fire_only and not patrol_only:
        for key in frames[0]:
            if key=='bones':continue
            tracks+=transform_tracks(key,times,[r[key][0] for r in frames],[r[key][1] for r in frames])
    for bone in frames[0]['bones']:
        if fire_only and ('RDigit2' in bone or 'Forearm' in bone or 'Collarbone' in bone):continue
        if patrol_only and 'RDigit2' not in bone:continue
        tracks+=transform_tracks(SKEL+':'+bone,times,[r['bones'][bone][0] for r in frames],[r['bones'][bone][1] for r in frames],include_position='Collarbone' in bone and not (fire_only or patrol_only))
    lines=[f'[sub_resource type="Animation" id="Animation_{name}"]',f'resource_name = "{name}"',f'length = {f(times[-1])}']
    gameplay=[{'time':t,'method':method,'args':args} for t,method,args in events if method in ['on_anim_mag_out','on_anim_mag_in','on_anim_chamber_feed','rack_open','rack_close']]
    def variant(value):
        if isinstance(value,bool):return str(value).lower()
        if isinstance(value,str):return json.dumps(value)
        if isinstance(value,list):return '['+', '.join(variant(v) for v in value)+']'
        if isinstance(value,dict):return '{'+', '.join(json.dumps(k)+': '+variant(v) for k,v in value.items())+'}'
        return f(value)
    lines.append('metadata/gameplay_events = '+variant(gameplay))
    for i,(typ,path,values) in enumerate(tracks):
        lines += [f'tracks/{i}/type = "{typ}"',f'tracks/{i}/path = NodePath("{path}")',f'tracks/{i}/interp = 1',f'tracks/{i}/keys = PackedFloat32Array('+', '.join(f(v) for v in values)+')']
    if events:
        i=len(tracks);ev=sorted(events)
        lines += [f'tracks/{i}/type = "method"',f'tracks/{i}/path = NodePath(".")',f'tracks/{i}/keys = {{"times": PackedFloat32Array('+', '.join(f(t) for t,_,_ in ev)+'), "transitions": PackedFloat32Array('+', '.join('1' for _ in ev)+'), "values": '+variant([{'method':method,'args':args} for _,method,args in ev])+'}']
    return '\n'.join(lines)


def blend_transform(a,b,w):
    """Linearly blend position and shortest-path nlerp rotation between two (pos, quat) transforms."""
    p0,q0=a;p1,q1=b
    qq=q1 if np.dot(q1,q0)>=0 else -q1
    q=q0*(1-w)+qq*w
    return (p0*(1-w)+p1*w,q/np.linalg.norm(q))


def sample_frame(times,frames,t):
    """Sample a sampled frame sequence at time t so segment crossfades join continuously without snapping."""
    if t<=times[0]:return frames[0]
    if t>=times[-1]:return frames[-1]
    i=bisect.bisect_right(times,t)-1
    u=(t-times[i])/max(times[i+1]-times[i],1e-9)
    a,b=frames[i],frames[i+1]
    out={'bones':{bn:blend_transform(a['bones'][bn],b['bones'][bn],u) for bn in a['bones']}}
    for key in a:
        if key!='bones':out[key]=blend_transform(a[key],b[key],u)
    return out


def main():
    PORT.mkdir(exist_ok=True)
    fit=json.loads((PORT/'grip_fit.json').read_text(encoding='utf-8'))
    ref=Reference(fit)
    # shortcut: steel30 uses branch 0; resolve native RelType before adding other magazine branches.
    specs={
        'ready':[('akm_idle_armed','Hands.IDLE')],
        'fire_pose':[('akm_fire','Hands.FIRE')],
        'dry_fire':[('akm_fire_dry','Hands.DRY FIRE')],
        'reload':[('akm_hands_out_half_1','Hands.RELOAD START'),('akm_mag_out_0','Hands.RELOAD OUT'),('akm_mag_in_0','Hands.RELOAD IN'),('akm_hands_in_half_2','Hands.RELOAD END')],
        'reload_empty':[('akm_mag_out_all','Hands.RELOAD OUT ALL'),('akm_mag_in_0','Hands.RELOAD IN'),('akm_reload_charge_0','Hands.RELOAD CHARGE END')],
        'reload_no_mag':[('akm_hands_out','Hands.RELOAD START EMPTY'),('akm_mag_in_0','Hands.RELOAD IN'),('akm_reload_charge_0','Hands.RELOAD CHARGE END')],
        'reload_no_mag_tactical':[('akm_hands_out','Hands.RELOAD START EMPTY'),('akm_mag_in_0','Hands.RELOAD IN'),('akm_hands_in_half_2','Hands.RELOAD END')],
        'load_one':[('akm_ammo_in','Hands.LOAD ONE')],
        'chamber':[('akm_misfire_0','Hands.RECHAMBER')],
        'equip':[('akm_out_to_idle','Hands.OUT TO IDLE')],
        'unequip':[('akm_idle_to_out','Hands.IDLE TO OUT')],
        'patrol_finger':[('akm_patrol','Hands.PATROL')],
    }
    blocks=[];timeline_report={}
    for name,segments in specs.items():
        frames=[];times=[];events=[];spans=[];offset=0.
        mag_out_times=[];mag_out_frames=[]
        for ci,(clip,state_name) in enumerate(segments):
            source=ref.clips[clip]
            state=next(r for r in ref.states if r['full_name']==state_name)
            speed=float(state['speed']);duration=source.duration/speed
            static=name in ['ready','patrol_finger']
            if static:duration=.05
            # Short project crossfades preserve contact continuity without pretending to run EFT's Animator.
            overlap=min(.08,duration/4) if ci else 0.
            start=offset-overlap;end=start+duration
            count=max(2,math.ceil(duration*60))
            newtimes=[start+duration*k/count for k in range(count+1)]
            segment_frames=[]
            for k in range(count+1):
                t=newtimes[k]
                trig_scale=(1.0 if name in ['ready','dry_fire']
                            else (1.0-float(smooth(t/0.12)) if (ci==0 and name not in ['fire_pose','patrol_finger','equip'] and t<0.12) else 0.0))
                segment_frames.append(ref.frame(ref.pose(clip,0 if static else source.duration*k/count),trigger_scale=trig_scale,fit_grips=(name in ['ready','dry_fire','fire_pose'])))
            if name=='reload_empty' and ci==0:
                mag_out_times=list(newtimes)
                mag_out_frames=[fr['Rig/Magazine'] for fr in segment_frames]
            # Blend positions and shortest-path rotations during the overlap in sampled target transforms.
            if ci:
                old_times,old_frames=times,frames
                keep=[i for i,t in enumerate(old_times) if t<start-1e-8]
                frames=[old_frames[i] for i in keep];times=[old_times[i] for i in keep]
                for k,(t,frame) in enumerate(zip(newtimes,segment_frames)):
                    if t>=start+overlap:break
                    w=float(smooth((t-start)/overlap))
                    old=sample_frame(old_times,old_frames,t)
                    for key in frame:
                        if key=='bones':
                            for b,pair in list(frame['bones'].items()):
                                frame['bones'][b]=blend_transform(old['bones'][b],pair,w)
                        else:
                            frame[key]=blend_transform(old[key],frame[key],w)
            frames.extend(segment_frames);times.extend(newtimes);offset=end
            spans.append({'clip':clip,'state':state_name,'speed':speed,'start':start,'duration':duration,'overlap':overlap})
            if static or name=='fire_pose':continue
            for ev in ref.events:
                if ev['state']!=state_name or ev['clip']!=clip:continue
                t=start+float(ev['norm_time'])*duration;fn=ev['function'];par=json.loads(ev['parameter'])
                if fn=='Sound':events.append((t,'play_foley',[par['StringParam']]))
                if fn in ['MagShow','MagHide']:
                    # Delay outgoing empty-mag hide to 2.00s (~1.5s after MagOut) so it drops off-screen naturally.
                    ev_t=2.0 if (name=='reload_empty' and fn=='MagHide') else t
                    events.append((ev_t,'set_reload_magazine',[fn=='MagShow']))
                methods={'MagOut':'on_anim_mag_out','MagIn':'on_anim_mag_in','AddAmmoInChamber':'on_anim_chamber_feed'}
                if fn in methods and name!='chamber':events.append((t,methods[fn],[]))
                if name=='chamber' and fn=='ShellEject':events.append((t,'rack_open',[]))
                if name=='chamber' and fn=='AddAmmoInChamber':events.append((t,'rack_close',[]))
        if name in ['reload','reload_empty','reload_no_mag','reload_no_mag_tactical']:
            # Reset presentation at start; item/ammo commits remain separately guarded in Cogito.
            events.append((0.,'begin_reload_visual',[]))
        if name not in ['ready','fire_pose','patrol_finger']:
            # Avoid a discontinuity from the final native hand-on pose into ready.
            frames.append(ref.frame(ref.raw_idle,trigger_scale=1.0,fit_grips=True));times.append(offset+.12)
        if name=='reload_empty' and mag_out_times:
            # Keep outgoing empty mag on its drop path rather than blending back into the pouch during akm_mag_in_0.
            t1=mag_out_times[-1];p1,q1=mag_out_frames[-1]
            v1=(p1-mag_out_frames[-2][0])/max(t1-mag_out_times[-2],1e-6)
            gravity=np.array([0.0,-9.8/SCALE,0.0]);rest_mag=frames[-1]['Rig/Magazine']
            for idx,t in enumerate(times):
                if t<=t1:
                    k=max(0,min(len(mag_out_times)-2,bisect.bisect_right(mag_out_times,t)-1))
                    u=max(0.0,min(1.0,(t-mag_out_times[k])/max(mag_out_times[k+1]-mag_out_times[k],1e-9)))
                    frames[idx]['Rig/Magazine']=blend_transform(mag_out_frames[k],mag_out_frames[k+1],u)
                elif t<=2.05:
                    dt=t-t1
                    frames[idx]['Rig/Magazine']=(p1+v1*dt+0.5*gravity*dt*dt,q1)
                else:
                    frames[idx]['Rig/Magazine']=rest_mag
        blocks.append(animation(name,times,frames,events,name=='fire_pose',name=='patrol_finger'))
        timeline_report[name]={'duration':times[-1],'segments':spans,'events':events}
    out=ROOT/'Assets/Weapons/FirstPersonArms/akm_core_animations.tres'
    header='[gd_resource type="AnimationLibrary" format=3]\n\n'
    mappings=',\n'.join(' &"'+n+'": SubResource("Animation_'+n+'")' for n in specs)
    out.write_text(header+'\n\n'.join(blocks)+'\n\n[resource]\n_data = {\n'+mappings+'\n}\n',encoding='utf-8')
    grips=ROOT/'Assets/Weapons/FirstPersonArms/Grips'
    grip_poses={
        'L':fitted_pose(ref,ref.raw_idle,fit,include_left=True),
        'R':fitted_pose(ref,ref.raw_idle,fit,include_right_grip=True,include_trigger=True),
    }
    for side,label in [('L','left_support'),('R','right_grip')]:
        names=[f'Base Human{side}Palm']+[f'Base Human{side}Digit{d}{j}' for d in range(1,6) for j in range(1,4)]
        rotations=[quat(ref.source_bone(grip_poses[side],b)[1]) for b in names]
        content='[gd_resource type="Resource" script_class="FirearmGripPose" format=3]\n\n[ext_resource type="Script" path="res://Scripts/Weapons/Helpers/firearm_grip_pose.gd" id="1"]\n\n[resource]\nscript = ExtResource("1")\nrotations = Array[Quaternion](['+', '.join('Quaternion('+', '.join(f(v) for v in q)+')' for q in rotations)+'])\n'
        (grips/f'akm_{label}.tres').write_text(content,encoding='utf-8')
    # Selected native samples go in their own AKM folder; old AK-47 fallback files stay untouched.
    audio=list(csv.DictReader((REF/'audio_manifest.csv').open(encoding='utf-8')))
    event_map=json.loads((REF/'audio_event_map.json').read_text())
    selected={}
    used_cues={a[0] for spec in timeline_report.values() for _,method,a in spec['events'] if method=='play_foley'}
    for cue in sorted(used_cues):
        choices=event_map.get('Snd'+cue,event_map.get(cue,[]))
        if choices:selected[cue]=choices[0]
    for field in ['Body','BodySilenced']:
        candidates=[r for r in audio if 'AKM.'+field in json.loads(r['roles']) and 'close' in r['clip_name'].lower() and 'outdoor' in r['clip_name'].lower()]
        assert candidates,field
        selected[field]=candidates[0]['wav_file']
    dest=ROOT/'Assets/SFX/Firearm/AKM';dest.mkdir(exist_ok=True)
    audio_paths={}
    for cue,source in selected.items():
        row=next(r for r in audio if r['wav_file']==source)
        filename=row['clip_name']+'.wav';shutil.copyfile(REF/source,dest/filename)
        audio_paths[cue]='res://Assets/SFX/Firearm/AKM/'+filename
    cal={'scale':SCALE,'grip_fit':fit,'source_to_gun':ref.H.tolist(),'source_weapon_to_gun':ref.A.tolist(),'first_person_arms_transform':ref.FPA.tolist(),
         'hand_grips':{s:ref.base_targets[s].tolist() for s in ['L','R']},'audio':audio_paths,
         'timing':'Native clip/state speeds with project 80ms crossfades and 120ms ready settle; not native controller runtime parity.',
         'steel30_branch':'Explicit pilot branch 0; native RelType-to-template mapping not verified.',
         'animations':timeline_report}
    (PORT/'calibration.json').write_text(json.dumps(cal,indent=2),encoding='utf-8')
    assert np.max(np.abs(ref.frame(ref.idle)[SKEL+':weapon'][0]-ref.inv_fpa[:3,3]))<1e-5
    assert np.linalg.det(ref.FPA[:3,:3])>0
    print(json.dumps({'clips':len(specs),'audio_files':len(set(audio_paths.values())),'durations':{n:round(v['duration'],3) for n,v in timeline_report.items()}}))


if __name__=='__main__':main()
