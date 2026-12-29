"""FCP 7 XML, single video track. Input is an internal plan made from user-linked URLs."""
from fractions import Fraction
from functools import lru_cache
from pathlib import Path
from xml.etree import ElementTree as ET
import json
import math
import subprocess
import sys


def check(ok, why):
    if not ok:
        raise ValueError(why)


@lru_cache(None)
def probe(path):
    path = Path(path)
    check(path.is_absolute() and path.is_file(), '找不到本地文件 ' + path.name)
    args = ['ffprobe', '-v', 'error', '-protocol_whitelist', 'file', '-select_streams', 'v:0',
            '-show_entries', 'stream=avg_frame_rate,r_frame_rate,width,height,duration,nb_frames,start_time:format=duration,start_time',
            '-of', 'json', str(path)]
    data = json.loads(subprocess.check_output(args, timeout=30))
    stream = data['streams'][0]
    fps = Fraction(stream['avg_frame_rate'])
    check(fps == Fraction(stream['r_frame_rate']) and fps > 0, '检测到混合或可变帧率 ' + path.name)
    check(fps in (24, 25, 30, 48, 50, 60, Fraction(24000,1001), Fraction(30000,1001), Fraction(60000,1001)),
          '暂不支持此帧率 ' + path.name)
    # Trace uses file-relative timestamps. A shared container offset is not a video delay.
    origin = float(data['format'].get('start_time', 0))
    check(abs(float(stream.get('start_time', 0))-origin) < 0.51 / float(fps), '视频流延迟 ' + path.name)
    if stream.get('nb_frames'):
        frames = int(stream['nb_frames'])
    elif stream.get('duration'):
        frames = round(float(stream['duration'])*fps)
    else:
        # Matroska durations can include the initial PTS. Count decoded frames.
        frames = int(subprocess.check_output(['ffprobe','-v','error','-protocol_whitelist','file',
            '-threads','2','-select_streams','v:0','-count_frames','-show_entries','stream=nb_read_frames',
            '-of','csv=p=0',str(path)],timeout=90))
    check(frames > 0, '文件没有有效画面')
    return fps, frames, stream['width'], stream['height']


def tag(parent, key, value=None, **attrs):
    e = ET.SubElement(parent, key, attrs)
    if value is not None:
        e.text = str(value)
    return e


def rate(parent, fps):
    r = tag(parent, 'rate')
    tag(r, 'timebase', round(fps))
    tag(r, 'ntsc', 'TRUE' if fps.denominator != 1 else 'FALSE')


def tc(parent, fps):
    t = tag(parent, 'timecode')
    rate(t, fps)
    tag(t, 'string', '00:00:00:00')
    tag(t, 'frame', 0)
    tag(t, 'displayformat', 'NDF')


def characteristics(parent, media):
    fps, _, width, height = media
    s = tag(parent, 'samplecharacteristics')
    rate(s, fps)
    tag(s, 'width', width)
    tag(s, 'height', height)
    tag(s, 'anamorphic', 'FALSE')
    tag(s, 'pixelaspectratio', 'square')
    tag(s, 'fielddominance', 'none')


def export(plan, out):
    ref = plan['reference']
    meta = probe(ref)
    fps, total = meta[:2]
    root = ET.Element('xmeml', version='5')
    seq = tag(root, 'sequence', id='sequence-1')
    tag(seq, 'name', 'ShotDesk · ' + Path(ref).stem)
    tag(seq, 'duration', total)
    rate(seq, fps)
    tc(seq, fps)
    video = tag(tag(seq, 'media'), 'video')
    characteristics(tag(video, 'format'), meta)
    track = tag(video, 'track')
    ids = {}
    pieces = []
    cursor = 0

    def append(path, lo, hi, source, reason=''):
        check(0 <= lo < hi <= total, '时间线区间不合法')
        props = probe(path)
        check(0 <= source and source + hi - lo <= props[1], '素材区间越界')
        name = ('[待核 · '+reason+'] ' if reason else '') + Path(path).name
        clip = tag(track, 'clipitem', id='clipitem-'+str(len(pieces)+1))
        tag(clip, 'name', name)
        tag(clip, 'enabled', 'TRUE')
        tag(clip, 'duration', props[1])
        rate(clip, fps)
        for k, v in [('start', lo), ('end', hi), ('in', source), ('out', source+hi-lo)]:
            tag(clip, k, v)
        if path not in ids:
            ids[path] = 'file-'+str(len(ids)+1)
            f = tag(clip, 'file', id=ids[path])
            tag(f, 'name', Path(path).name)
            tag(f, 'pathurl', Path(path).as_uri().replace('file:///', 'file://localhost/', 1))
            rate(f, fps)
            tag(f, 'duration', props[1])
            tc(f, fps)
            characteristics(tag(tag(f, 'media'), 'video'), props)
        else:
            tag(clip, 'file', id=ids[path])
        st = tag(clip, 'sourcetrack')
        tag(st, 'mediatype', 'video')
        tag(st, 'trackindex', 1)
        pieces.append((lo,hi,reason))

    def frame(t):
        check(math.isfinite(t) and t >= 0, '非法时间')
        return round(t * float(fps))

    for e in plan['entries']:
        lo, hi = frame(e['start']), frame(e['end'])
        check(hi <= total + math.ceil(float(fps)*0.05), '区间超过粗剪长度，请核对粗剪版本')
        hi = min(hi, total)
        check(cursor <= lo < hi, '窗口重叠或不足一帧，无法导出')
        if lo > cursor:
            append(ref, cursor, lo, cursor, '缺少记录')
        path = e.get('file')
        source = frame(e['a']) if path else 0
        reason = ''
        if not path:
            reason = e['label']
        elif abs(e['speed']-1) > 0.001:
            reason = '可能变速'
        else:
            try:
                props = probe(path)
                if props[0] != fps:
                    reason = '帧率不同'
                elif source + hi-lo > props[1]:
                    reason = '源区间超界'
            except (ValueError, KeyError, IndexError, ZeroDivisionError, subprocess.SubprocessError):
                reason = '素材信息待核'
        if reason:
            append(ref,lo,hi,lo,reason)
        else:
            append(path,lo,hi,source)
        cursor = hi
    if cursor < total:
        append(ref, cursor, total, cursor, '未覆盖片尾')
    tag(track,'enabled','TRUE')
    tag(track,'locked','FALSE')
    for lo,hi,reason in pieces:
        if reason:
            m=tag(seq,'marker')
            tag(m,'name','待核 · '+reason)
            tag(m,'in',lo)
            tag(m,'out',hi)
    check(pieces and sum(b-a for a,b,_ in pieces)==total, '时间线总长不一致')
    ET.indent(root)
    data = b'<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE xmeml>\n'+ET.tostring(root,encoding='utf-8')
    ET.fromstring(data)
    Path(out).write_bytes(data)
    return len(pieces),sum(bool(p[2]) for p in pieces),total


if __name__ == '__main__':
    try:
        result=export(json.loads(Path(sys.argv[1]).read_text()),sys.argv[2])
        Path(sys.argv[3]).write_text(json.dumps(result))
    except Exception as exc:
        sys.exit('XML 导出失败，请检查素材与 FFprobe。'+str(exc))
