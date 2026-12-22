"""iOS 端解析桥接。

把用户粘贴的分享文本 / 链接交给 yt-dlp，整理成 Swift 端可以直接使用的 JSON。
所有对外的函数（parse / ping）都返回 JSON 字符串，不会把 Python 异常抛到 C 层。

设计参考了 MoyerZhang-Claude/link-downloader（GPL-3.0）的解析层：
原项目用 Python 桌面版 + Chaquopy 安卓版，这里换成 iOS 内嵌 CPython 的最小实现，
只保留 yt-dlp 的解析能力，下载交给 Swift 的 URLSession。
"""
from __future__ import annotations

import functools
import json
import os
import re
import sys
import time
import traceback
import urllib.parse
import urllib.request

BRIDGE_VERSION = '1.0.5'

_URL_RE = re.compile(r"https?://[A-Za-z0-9\-._~:/?#\[\]@!$&'()*+,;=%]+", re.I)
_BV_RE = re.compile(r'(?<![A-Za-z0-9])(BV1[0-9A-Za-z]{9})(?![A-Za-z0-9])')
# B 站 AV 号：av170001 / AV170001（前后不能紧挨字母数字，避免误伤普通单词）
_AV_RE = re.compile(r'(?<![A-Za-z0-9])[aA][vV](\d{1,12})(?![A-Za-z0-9])')
_BILI_AV_PATH_RE = re.compile(r'/video/av(\d+)', re.I)
_BILI_BV_PATH_RE = re.compile(r'/video/(BV1[0-9A-Za-z]{9})(?![0-9A-Za-z])')

PLATFORM_NAMES = {
    'Youtube': 'YouTube', 'YoutubeTab': 'YouTube', 'YoutubePlaylist': 'YouTube',
    'BiliBili': 'B站', 'BilibiliBangumi': 'B站番剧', 'BiliBiliBangumi': 'B站番剧',
    'BiliBiliPlayer': 'B站', 'BilibiliSpaceVideo': 'B站', 'BilibiliOpus': 'B站',
    'BiliBiliDynamic': 'B站', 'BilibiliDynamic': 'B站',
    'Twitter': 'X', 'TwitterBroadcast': 'X', 'TwitterShortener': 'X',
    'TikTok': 'TikTok', 'TikTokPhoto': 'TikTok', 'DouyinShare': '抖音', 'DouyinMix': '抖音',
    'Douyin': '抖音', 'KuaishouShare': '快手', 'Kuaishou': '快手',
    'XiaoHongShuNote': '小红书', 'XiaoHongShu': '小红书',
    'Instagram': 'Instagram', 'InstagramIOS': 'Instagram', 'Weibo': '微博', 'WeiboVideo': '微博',
    'Vimeo': 'Vimeo', 'Facebook': 'Facebook', 'Reddit': 'Reddit', 'Twitch': 'Twitch',
    'TwitchStream': 'Twitch', 'TwitchVod': 'Twitch', 'TwitchClips': 'Twitch',
    'BiliLive': 'B站', 'HuyaLive': '虎牙', 'DouyuTV': '斗鱼',
    'Ixigua': '西瓜视频', 'Youku': '优酷', 'IqiyiIE': '爱奇艺',
    'Generic': '网页', 'HTML5MediaEmbed': '网页', 'WeixinChannels': '视频号',
    'BilibiliSpaceAudio': 'B站', 'BilibiliSpacePlaylist': 'B站',
}

_VIDEO_EXTS = ('mp4', 'mov', 'm4v', 'webm', 'mkv', 'flv', '3gp')
_AUDIO_EXTS = ('m4a', 'mp3', 'aac', 'wav', 'flac', 'opus', 'ogg')
_PHOTOS_OK_EXTS = ('mp4', 'mov', 'm4v')
_HEADER_SKIP = {'host', 'content-length', 'accept-encoding', 'connection', 'range'}

_QUIET = {'warnings': []}
_COOKIE_FILE = ''  # 由 set_cookies() 设置：Swift 端每次解析前写入的临时 cookies.txt 路径


class _Logger:
    """把 yt-dlp 的日志收起来：只留最后几条警告，出错时写进 detail 方便排查。"""

    def debug(self, msg):
        pass

    def info(self, msg):
        pass

    def warning(self, msg):
        if len(_QUIET['warnings']) < 8 and not msg.startswith('[debug] '):
            _QUIET['warnings'].append(str(msg)[:240])

    def error(self, msg):
        self.warning(msg)


def _json_entry(func):
    @functools.wraps(func)
    def wrapper(*args, **kwargs):
        try:
            return func(*args, **kwargs)
        except Exception as exc:  # noqa: BLE001 - 任何异常都要变成 JSON 回到 Swift
            tb = traceback.format_exc()
            return json.dumps({
                'ok': False,
                'error': '解析内核异常',
                'detail': f'{type(exc).__name__}: {exc}'[:400],
                'traceback': tb[-1800:],
            }, ensure_ascii=False)
    return wrapper


# --------------------------------------------------------------------------- 链接提取

def extract_urls(text):
    """从分享文案里找出链接（去重、保持顺序）。没有链接时，单独的 B 站 BV 号 / av 号也补成视频链接。"""
    urls, seen = [], set()
    for m in _URL_RE.finditer(text or ''):
        u = m.group(0)
        # 去掉结尾粘上的标点；括号只去不配对的那一个
        while u and u[-1] in '.,;:!?\'")]}':
            close = u[-1]
            pair = {')': '(', ']': '[', '}': '{'}.get(close)
            if pair and u.count(pair) >= u.count(close):
                break
            u = u[:-1]
        if len(u) > 10 and u not in seen:
            seen.add(u)
            urls.append(u)
    if not urls:
        candidates = []
        for m in _BV_RE.finditer(text or ''):
            candidates.append(f'https://www.bilibili.com/video/{m.group(1)}')
        # av 号：av170001、AV170001 → https://www.bilibili.com/video/av170001
        for m in _AV_RE.finditer(text or ''):
            candidates.append(f'https://www.bilibili.com/video/av{m.group(1)}')
        for u in candidates:
            if u not in seen:
                seen.add(u)
                urls.append(u)
    return urls


# --------------------------------------------------------------------------- 工具函数

def _num(value):
    try:
        if value is None:
            return 0
        return float(value)
    except (TypeError, ValueError):
        return 0


def _fmt_size(n):
    n = int(n or 0)
    if n <= 0:
        return ''
    for unit in ('B', 'KB', 'MB', 'GB'):
        if n < 1024 or unit == 'GB':
            return f'{n:.0f} {unit}' if unit in ('B', 'KB') else f'{n:.1f} {unit}'
        n /= 1024.0
    return ''


def _platform(info):
    key = info.get('extractor_key') or info.get('ie_key') or ''
    return PLATFORM_NAMES.get(key, key or '未知')


def _thumbnail(info):
    thumb = info.get('thumbnail')
    if isinstance(thumb, str) and thumb.startswith('http'):
        return thumb
    thumbs = info.get('thumbnails') or []
    for t in reversed(thumbs):
        if isinstance(t, dict) and isinstance(t.get('url'), str) and t['url'].startswith('http'):
            return t['url']
    return ''


def _codec_family(vcodec):
    v = (vcodec or '').lower()
    if v.startswith(('avc', 'h264')):
        return 'H.264'
    if v.startswith(('hvc', 'hev', 'h265')):
        return 'H.265'
    if v.startswith(('vp09', 'vp9')):
        return 'VP9'
    if v.startswith('vp8'):
        return 'VP8'
    if v.startswith(('av01', 'av1')):
        return 'AV1'
    return ''


def _headers(info, fmt):
    merged = {}
    for src in (info.get('http_headers') or {}, fmt.get('http_headers') or {}):
        if isinstance(src, dict):
            for k, v in src.items():
                if isinstance(k, str) and isinstance(v, str) and k.strip():
                    merged[k.strip()] = v
    return {k: v for k, v in merged.items() if k.lower() not in _HEADER_SKIP}


def _is_direct(fmt):
    """只接受一条 https 直链就能下载的格式（排除 m3u8 / DASH 分片 / 网页等）。"""
    url = fmt.get('url') or ''
    if not isinstance(url, str) or not url.startswith(('http://', 'https://')):
        return False
    proto = (fmt.get('protocol') or '').lower()
    return proto in ('', 'http', 'https')


def _size_of(fmt, duration):
    size = fmt.get('filesize') or fmt.get('filesize_approx')
    approx = not fmt.get('filesize') and bool(fmt.get('filesize_approx'))
    if not size:
        # 视频用 tbr，纯音频提取器有时只给 abr
        rate = _num(fmt.get('tbr')) or _num(fmt.get('abr'))
        if rate and duration:
            size = rate * 1000 / 8 * duration
            approx = True
    return int(size or 0), approx


def _res_short(fmt):
    h = int(_num(fmt.get('height')))
    w = int(_num(fmt.get('width')))
    if h and w:
        # 竖屏视频按短边算（1080x1920 -> 1080P），与平台习惯一致
        h = min(h, w)
    if h:
        if h >= 4320:
            return '8K'
        if h >= 2160:
            return '4K'
        return f'{h}P'
    note = (fmt.get('format_note') or '').strip()
    return note[:10] if note else '视频'


def _fps_short(fmt):
    fps = _num(fmt.get('fps'))
    return '60fps' if fps >= 50 else ''


# --------------------------------------------------------------------------- 格式整理

def _video_fields(f, duration, kind='video'):
    ext = (f.get('ext') or '').lower()
    size, approx = _size_of(f, duration)
    res = _res_short(f)
    codec = _codec_family(f.get('vcodec'))
    parts = [res, ext.upper()]
    if codec:
        parts.append(codec)
    if _fps_short(f):
        parts.append(_fps_short(f))
    # 文件大小不拼进 label：Swift 端用独立的 filesize / approx 字段展示占用空间，避免重复
    return {
        'kind': kind,
        'transport': 'direct',
        'format_id': str(f.get('format_id') or ''),
        'short': res,
        'label': ' · '.join(x for x in parts if x),
        'ext': ext,
        'height': int(_num(f.get('height'))),
        'width': int(_num(f.get('width'))),
        'fps': _num(f.get('fps')),
        'vcodec': f.get('vcodec') or '',
        'acodec': f.get('acodec') or '',
        'tbr': _num(f.get('tbr')),
        'filesize': size,
        'approx': approx,
        'url': f.get('url'),
        'http_headers': _headers({}, f),
        'photos_ok': ext in _PHOTOS_OK_EXTS and codec in ('H.264', 'H.265', ''),
    }


def _audio_fields(f, duration):
    ext = (f.get('ext') or '').lower()
    size, approx = _size_of(f, duration)
    abr = int(_num(f.get('abr')) or _num(f.get('tbr')) or 0)
    parts = ['仅音频', ext.upper()]
    if abr:
        parts.append(f'{abr}kbps')
    # 文件大小由 filesize / approx 字段单独返回，Swift 端展示「占用约 X MB」
    return {
        'kind': 'audio',
        'transport': 'direct',
        'format_id': str(f.get('format_id') or ''),
        'short': f'{abr}kbps' if abr else '音频',
        'label': ' · '.join(parts),
        'ext': ext,
        'height': 0,
        'width': 0,
        'fps': 0,
        'vcodec': 'none',
        'acodec': f.get('acodec') or '',
        'tbr': _num(f.get('tbr')),
        'filesize': size,
        'approx': approx,
        'url': f.get('url'),
        'http_headers': _headers({}, f),
        'photos_ok': False,
    }


def _build_formats(info):
    """把 yt-dlp 的格式列表整理成 App 可下载的选项。

    三类：
    - 音视频合一的直链（最省事，下载完就能存相册）；
    - 只有画面 / 只有声音的分轨直链：配成「自动合并」选项，Swift 端下载两路后用 AVFoundation 合成 MP4；
    - 仅音频直链。
    只有分片流媒体（m3u8 / DASH 分片 / 直播）时没有可直接下载的选项，会返回提示。
    """
    duration = _num(info.get('duration'))
    formats = info.get('formats') or []
    muxed, video_only, audio_only = [], [], []
    blocked_video_only = False

    for f in formats:
        if not isinstance(f, dict) or not _is_direct(f):
            continue
        ext = (f.get('ext') or '').lower()
        if ext in ('mhtml', 'jpg', 'jpeg', 'png', 'webp', 'gif') or f.get('format_note') == 'storyboard':
            continue
        vcodec = f.get('vcodec')
        acodec = f.get('acodec')
        # yt-dlp 约定：'none' 表示「明确没有」，None / '' 表示提取器没给出（未知）。
        # 未知不能当成没有：例如 X/Twitter 的 http-* 直链只填了 url / format_id / tbr，
        # 实际是带声音的 H.264 + AAC MP4；当成纯画面分轨会因为配不到音频而被整条丢掉。
        unknown_vcodec = vcodec in (None, '')
        has_video = vcodec != 'none'
        has_audio = acodec != 'none'

        if has_video and has_audio:
            if ext in _VIDEO_EXTS:
                muxed.append(f)
            elif ext in _AUDIO_EXTS and unknown_vcodec:
                # 少数提取器的纯音频格式没写 vcodec
                audio_only.append(f)
        elif has_video and not has_audio:
            codec = _codec_family(vcodec)
            # 目前只用系统 AVFoundation 合并 H.264 / H.265 的 MP4 系视频
            if ext in _PHOTOS_OK_EXTS and codec in ('H.264', 'H.265', ''):
                video_only.append(f)
            else:
                blocked_video_only = True
        elif has_audio and not has_video:
            if ext in _AUDIO_EXTS:
                audio_only.append(f)

    def video_rank(f):
        ext = (f.get('ext') or '').lower()
        codec = _codec_family(f.get('vcodec'))
        return (
            int(_num(f.get('height'))),
            1 if _num(f.get('fps')) >= 50 else 0,
            1 if ext in _PHOTOS_OK_EXTS else 0,
            {'H.264': 3, 'H.265': 2}.get(codec, 1),
            _num(f.get('tbr')),
            _size_of(f, duration)[0],
        )

    # 1) 音视频合一
    muxed_picked, seen = [], set()
    for f in sorted(muxed, key=video_rank, reverse=True):
        key = (int(_num(f.get('height'))), 1 if _num(f.get('fps')) >= 50 else 0)
        if key in seen:
            continue
        seen.add(key)
        muxed_picked.append(f)
        if len(muxed_picked) >= 10:
            break

    # 2) 仅音频：同一扩展名只留码率最高的一条，最多两条
    audio_rank = lambda f: (_num(f.get('abr')) or _num(f.get('tbr')), _size_of(f, duration)[0])
    audio_sorted = sorted(audio_only, key=audio_rank, reverse=True)
    audio_picked, seen_ext = [], set()
    for f in audio_sorted:
        ext = (f.get('ext') or '').lower()
        if ext in seen_ext:
            continue
        seen_ext.add(ext)
        audio_picked.append(f)
        if len(audio_picked) >= 2:
            break

    # 给合并选项挑一条音频：优先 m4a / aac（AVFoundation 最稳），否则码率最高
    pair_audio = next((f for f in audio_sorted if (f.get('ext') or '').lower() in ('m4a', 'aac')), None)
    if pair_audio is None and audio_sorted:
        pair_audio = audio_sorted[0]

    # 3) 分轨视频 + 音频 = 自动合并选项
    muxed_heights = {int(_num(f.get('height'))) for f in muxed_picked}
    video_picked, seen_v = [], set()
    for f in sorted(video_only, key=video_rank, reverse=True):
        height = int(_num(f.get('height')))
        if height <= 0:
            continue
        key = (height, 1 if _num(f.get('fps')) >= 50 else 0)
        if key in seen_v:
            continue
        seen_v.add(key)
        video_picked.append(f)
        if len(video_picked) >= 10:
            break

    def make_merged(vf, af):
        item = _video_fields(vf, duration)
        aitem = _audio_fields(af, duration)
        total = int(item['filesize'] or 0) + int(aitem['filesize'] or 0)
        item.update({
            'transport': 'merge',
            'url': vf.get('url'),
            'http_headers': _headers(info, vf),
            'filesize': total or None,
            'approx': bool(item['approx'] or aitem['approx']),
            'audio_url': af.get('url'),
            'audio_format_id': str(af.get('format_id') or ''),
            'audio_ext': aitem['ext'],
            'audio_headers': _headers(info, af),
            'audio_filesize': aitem['filesize'] or None,
        })
        return item

    # 音视频合一优先：同一清晰度已经有合一格式的，就不再放合并选项
    muxed_out = []
    for f in muxed_picked:
        item = _video_fields(f, duration)
        item['http_headers'] = _headers(info, f)
        muxed_out.append(item)
    merged_out = []
    if pair_audio is not None:
        for f in video_picked:
            height = int(_num(f.get('height')))
            if height in muxed_heights:
                continue
            merged_out.append(make_merged(f, pair_audio))

    video_out = sorted(muxed_out + merged_out, key=lambda x: (x['height'], x['fps'] >= 50, x['tbr']), reverse=True)
    audio_out = [_audio_fields(f, duration) for f in audio_picked]
    for f in audio_out:
        f['http_headers'] = _headers(info, next((x for x in audio_picked if str(x.get('format_id') or '') == f['format_id']), {}))

    formats_out = video_out + audio_out
    for i, f in enumerate(formats_out):
        f['index'] = i

    notice = ''
    if not video_out:
        if blocked_video_only and audio_out:
            notice = ('这个视频的高清画面是 VP9 / AV1 编码（或分片流媒体），iOS 版无法在设备上合并。'
                      '下方只列出了音频；可以换一个链接，或者用电脑版下载。')
        elif audio_out:
            notice = '没有找到可直接下载的视频画面，下方只列出了音频。'
        else:
            notice = '没有找到可以直接下载的格式（可能是直播、需要登录，或只有分片流媒体 / 网页播放）。'
    elif not muxed_out:
        pass  # 全部是自动合并选项，界面上每个格式都带「需合并」标记，无需额外提示

    return formats_out, notice, any(f['transport'] == 'merge' for f in formats_out)


def _error_from_exception(exc, url=''):
    raw = str(exc) or type(exc).__name__
    low = raw.lower()
    head, detail = '解析失败', raw[:300]
    need_login = False

    # B 站 av / BV 号不存在：yt-dlp 可能报 "deleted or geo-restricted"，也可能报 KeyError('bvid')
    bili_id = ''
    m = _BILI_AV_PATH_RE.search(url or '')
    if m:
        bili_id = 'av' + m.group(1)
    else:
        m = _BILI_BV_PATH_RE.search(url or '')
        if m:
            bili_id = m.group(1)
    missing_markers = ('deleted or geo-restricted', "keyerror('bvid')", 'keyerror("bvid")',
                       'does not exist', 'not found', 'http error 404', 'has been removed', 'been deleted')
    if bili_id and any(k in low for k in missing_markers):
        kind = 'av 号' if bili_id.startswith('av') else 'BV 号'
        return json.dumps({
            'ok': False,
            'error': f'{bili_id} 不存在',
            'detail': f'请检查 {kind}是否输入正确；如果号码无误，可能是视频已被删除或当前地区不可用。',
            'raw': raw[:500],
            'warnings': ' / '.join(_QUIET['warnings'][-3:])[:500],
            'url': url,
            'need_login': False,
        }, ensure_ascii=False)

    if 'unsupported url' in low:
        head = '暂不支持这个链接'
        detail = '解析内核里没有这个网站的规则。可以换成网页版的分享链接，或者换一个网站试试。'
    elif 'is not a valid url' in low:
        head = '链接格式不对'
        detail = '请粘贴完整的 http(s) 链接。'
    elif any(k in low for k in ('http error 404', 'not found', 'does not exist', 'has been removed', 'been deleted',
                                'deleted or geo-restricted', "keyerror('bvid')")):
        head = '内容不可用'
        detail = '这个内容可能已被删除、设为私密，或者链接有误。'
    elif any(k in low for k in ('not a bot', 'unusual traffic', 'bot check')):
        head = '需要登录或人机验证'
        detail = ('YouTube 等平台要求登录或人机验证（常见于共享代理 IP）。'
                  '可以到「设置 → 登录与 Cookie」保存登录状态后再试，或者换一个网络环境。')
        need_login = True
    elif any(k in low for k in ('sign in', 'login required', 'cookies', 'logged in', 'log in', 'authentication',
                                'http error 401', 'members only', 'join this channel', 'premium members')):
        head = '需要登录后才能解析'
        detail = ('这个内容需要登录 / 会员才能查看。可以到「设置 → 登录与 Cookie」应用内登录，'
                  '或导入电脑浏览器的 cookies.txt 后再解析。')
        need_login = True
    elif any(k in low for k in ('private', 'unavailable', 'not available', 'http error 403', 'http error 451')):
        head = '内容不可用'
        detail = '这个内容可能已被删除、设为私密，或者在你的地区不可用。'
    elif 'geo' in low and ('restrict' in low or 'block' in low):
        head = '地区限制'
        detail = '这个内容在当前网络所在地区不可用，开启对应地区的代理后再试。'
    elif any(k in low for k in ('timed out', 'timeout', 'connection', 'network', 'temporary failure',
                                'name or service not known', 'nodename nor servname', 'econnrefused',
                                'econnreset', 'remote end closed', 'unable to download webpage', 'ssl')):
        head = '网络连接失败'
        detail = '检查网络后再试。YouTube、X、TikTok、Instagram 等网站需要开启代理（VPN）才能解析。'
    elif any(k in low for k in ('no video formats', 'requested format', 'no formats')):
        head = '没有可下载的格式'
        detail = '解析成功，但没有找到可以直接下载的文件（可能是直播或分片流媒体）。'
    warnings = _QUIET['warnings'][-3:]
    tb = ' / '.join(warnings)
    return json.dumps({
        'ok': False,
        'error': head,
        'detail': detail,
        'raw': raw[:500],
        'warnings': tb[:500],
        'url': url,
        'need_login': need_login,
    }, ensure_ascii=False)


# --------------------------------------------------------------------------- 对外接口

def _ydl_opts():
    opts = {
        'quiet': True,
        'no_warnings': True,
        'noprogress': True,
        'noplaylist': False,
        'playlistend': 60,
        'extract_flat': 'in_playlist',
        'skip_download': True,
        'cachedir': False,
        'socket_timeout': 20,
        'retries': 3,
        'fragment_retries': 3,
        'extractor_retries': 2,
        'color': {'stdout': 'no_color', 'stderr': 'no_color'},
        'nocolor': True,
        'windowsfilenames': False,
        'logger': _Logger(),
    }
    if _COOKIE_FILE and os.path.isfile(_COOKIE_FILE):
        # Netscape 格式 cookies.txt；有登录 Cookie 时 yt-dlp 会自动切到已登录的 YouTube 客户端
        opts['cookiefile'] = _COOKIE_FILE
    return opts


def _carry_param(url):
    """把 yt-dlp 的 extract_flat 结果里那种不完整条目转成可再次解析的链接。"""
    if not isinstance(url, str):
        return ''
    if url.startswith(('http://', 'https://')):
        return url
    return ''


def _playlist_result(info, url):
    entries_out = []
    for e in (info.get('entries') or []):
        if not isinstance(e, dict):
            continue
        link = _carry_param(e.get('webpage_url')) or _carry_param(e.get('original_url')) or _carry_param(e.get('url'))
        if not link and e.get('ie_key') == 'Youtube' and e.get('id'):
            link = f"https://www.youtube.com/watch?v={e['id']}"
        if not link:
            continue
        title = (e.get('title') or '').strip()
        if not title:
            # B 站多 P 合集在 extract_flat 下只给 ?p=N 链接、没有标题
            m = re.search(r'[?&]p=(\d+)', link)
            title = f'P{m.group(1)}' if m else ''
        entries_out.append({
            'title': (title or '未命名')[:200],
            'url': link,
            'duration': _num(e.get('duration')),
            'thumbnail': _thumbnail(e),
            'uploader': e.get('uploader') or e.get('channel') or info.get('uploader') or info.get('channel') or '',
        })
        if len(entries_out) >= 60:
            break
    return json.dumps({
        'ok': True,
        'kind': 'playlist',
        'title': (info.get('title') or '播放列表').strip()[:200],
        'uploader': info.get('uploader') or info.get('channel') or '',
        'platform': _platform(info),
        'count': len(entries_out),
        'entries': entries_out,
        'webpage_url': info.get('webpage_url') or url,
    }, ensure_ascii=False)


# --------------------------------------------------------------------------- 抖音分享页解析

_MOBILE_UA = ('Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 '
              '(KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1')
_DOUYIN_HOSTS = ('douyin.com', 'iesdouyin.com')
_DOUYIN_ID_RES = (
    re.compile(r'/(?:share/)?video/(\d{15,25})'),
    re.compile(r'/(?:share/)?note/(\d{15,25})'),
    re.compile(r'[?&](?:modal_id|aweme_id|vid)=(\d{15,25})'),
)
_DOUYIN_HTML_ID_RE = re.compile(r'"(?:aweme_id|awemeId|group_id|groupId)"\s*:\s*"?(\d{15,25})')


def _is_douyin_url(url):
    try:
        host = (urllib.parse.urlparse(url).hostname or '').lower()
    except Exception:  # noqa: BLE001
        return False
    return any(host == h or host.endswith('.' + h) for h in _DOUYIN_HOSTS)


def _douyin_video_id(url):
    for pattern in _DOUYIN_ID_RES:
        m = pattern.search(url or '')
        if m:
            return m.group(1)
    return ''


def _http_get_text(url, timeout=15, max_bytes=400000):
    req = urllib.request.Request(url, headers={
        'User-Agent': _MOBILE_UA,
        'Accept': 'text/html,application/xhtml+xml,application/json;q=0.9,*/*;q=0.8',
        'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
    })
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        final_url = resp.geturl() or url
        raw = resp.read(max_bytes)
    return final_url, raw.decode('utf-8', errors='replace')


def _slice_json_object(text, start):
    """从 text[start]（应为 '{'）开始截取括号配对的完整 JSON 对象。"""
    depth, in_str, esc = 0, False, False
    for i in range(start, len(text)):
        ch = text[i]
        if in_str:
            if esc:
                esc = False
            elif ch == '\\':
                esc = True
            elif ch == '"':
                in_str = False
            continue
        if ch == '"':
            in_str = True
        elif ch == '{':
            depth += 1
        elif ch == '}':
            depth -= 1
            if depth == 0:
                return text[start:i + 1]
    return ''


def _find_douyin_item(html):
    """从抖音分享页的 window._ROUTER_DATA 里取出作品信息。返回 (item, filter_list)。"""
    idx = html.find('window._ROUTER_DATA')
    if idx < 0:
        return None, []
    brace = html.find('{', idx)
    if brace < 0:
        return None, []
    raw = _slice_json_object(html, brace)
    if not raw:
        return None, []
    data = json.loads(raw)
    loader = data.get('loaderData') or {}
    for page in loader.values():
        if not isinstance(page, dict):
            continue
        res = page.get('videoInfoRes')
        if not isinstance(res, dict):
            continue
        items = res.get('item_list') or []
        if items and isinstance(items[0], dict):
            return items[0], res.get('filter_list') or []
        return None, res.get('filter_list') or []
    return None, []


def _douyin_images(item):
    """图文作品的图片列表：优先 url_list（无水印 WebP），download_url_list 只作兜底（带水印）。"""
    out = []
    for idx, img in enumerate(item.get('images') or []):
        if not isinstance(img, dict):
            continue
        url = ''
        for key in ('url_list', 'download_url_list'):
            for u in img.get(key) or []:
                if isinstance(u, str) and u.startswith(('http://', 'https://', '//')):
                    url = ('https:' + u) if u.startswith('//') else u
                    break
            if url:
                break
        if not url:
            continue
        path = url.split('?', 1)[0].lower()
        if path.endswith('.webp'):
            ext = 'webp'
        elif path.endswith('.png'):
            ext = 'png'
        else:
            ext = 'jpg'
        out.append({
            'index': idx + 1,
            'url': url,
            'width': int(_num(img.get('width'))),
            'height': int(_num(img.get('height'))),
            'ext': ext,
            'http_headers': {'User-Agent': _MOBILE_UA, 'Referer': 'https://www.douyin.com/'},
        })
    return out


def _douyin_music(item):
    """图文作品的背景音乐：分享页把 MP3 直链放在 video.play_addr.uri 里（不是视频 id）。"""
    video = item.get('video') or {}
    uri = str((video.get('play_addr') or {}).get('uri') or '').strip()
    if not uri.startswith(('http://', 'https://')):
        return None
    path = uri.split('?', 1)[0].lower()
    if not path.endswith(('.mp3', '.m4a', '.aac', '.wav', '.ogg')):
        return None
    music = item.get('music') or {}
    duration = _num(music.get('duration'))
    if duration > 10000:  # 个别接口返回毫秒
        duration /= 1000.0
    return {
        'url': uri,
        'title': str(music.get('title') or '').strip()[:200],
        'duration': duration,
    }


def _douyin_photos_result(video_id, item, images):
    author = item.get('author') or {}
    title = (item.get('desc') or '').strip() or '抖音图文'
    music = _douyin_music(item)
    notice = f'抖音图文作品，共 {len(images)} 张无水印图片'
    if music:
        notice += '；可一并下载背景音乐'
    result = {
        'ok': True,
        'kind': 'photos',
        'title': title[:200],
        'uploader': (author.get('nickname') or '').strip() or (author.get('unique_id') or ''),
        'duration': 0,
        'thumbnail': images[0]['url'],
        'platform': '抖音',
        'extractor': 'DouyinShare',
        'webpage_url': f'https://www.douyin.com/note/{video_id}',
        'photos': images,
        'count': len(images),
        'notice': notice,
        'is_live': False,
        'elapsed': 0,
    }
    if music:
        result['music'] = music
    return result


def _douyin_formats(item):
    """把抖音作品整理成无水印 MP4 直链（play 接口按清晰度 302 到 CDN）。"""
    video = item.get('video') or {}
    play_addr = video.get('play_addr') or {}
    uri = str(play_addr.get('uri') or '').strip()
    if not uri:
        for u in play_addr.get('url_list') or []:
            m = re.search(r'[?&]video_id=([^&]+)', str(u))
            if m:
                uri = m.group(1)
                break
    if not uri or uri.startswith(('http://', 'https://')):
        # 图文作品的 video.play_addr.uri 是背景音乐直链，不是视频 id
        return []

    width = int(_num(video.get('width')))
    height = int(_num(video.get('height')))
    base_short = min(width, height) if width and height else 0
    picked, seen = [], set()
    for name, value in (('1080p', 1080), ('720p', 720), ('540p', 540)):
        if base_short and value > base_short:
            continue
        target = min(value, base_short) if base_short else value
        if target in seen:
            continue
        seen.add(target)
        picked.append((name, target))
    if not picked:
        picked.append(('540p', base_short or 540))

    headers = {'User-Agent': _MOBILE_UA, 'Referer': 'https://www.douyin.com/'}
    formats = []
    for name, target in picked:
        if width and height and base_short:
            scale = target / float(base_short)
            w = max(1, int(round(width * scale)))
            h = max(1, int(round(height * scale)))
        else:
            w, h = target, target
        formats.append({
            'format_id': f'douyin-{name}',
            'url': f'https://aweme.snssdk.com/aweme/v1/play/?video_id={uri}&ratio={name}&line=0',
            'ext': 'mp4',
            'width': w,
            'height': h,
            'vcodec': 'avc1',
            'acodec': 'mp4a',
            'http_headers': headers,
        })
    return formats


def _douyin_result(video_id, item):
    # 图文作品同样带 video 字段（play_addr.uri 是背景音乐 MP3），必须先按 images 识别，
    # 否则会被误当成视频（列表里出现一个实际是音频的「1080P 视频」）。
    images = _douyin_images(item)
    if images:
        return _douyin_photos_result(video_id, item, images)
    formats = _douyin_formats(item)
    if not formats:
        if item.get('images'):
            return {'ok': False, 'error': '图文作品解析失败',
                    'detail': '找到了图片列表，但没有可用的图片地址，请稍后重试。'}
        return None

    video = item.get('video') or {}
    duration = _num(video.get('duration')) / 1000.0
    cover = ''
    for u in (video.get('cover') or {}).get('url_list') or []:
        if isinstance(u, str) and u:
            cover = ('https:' + u) if u.startswith('//') else u
            break
    author = item.get('author') or {}
    parsed_formats, notice, needs_merge = _build_formats({'duration': duration, 'formats': formats})
    title = (item.get('desc') or '').strip() or '抖音视频'
    return {
        'ok': True,
        'kind': 'video',
        'title': title[:200],
        'uploader': (author.get('nickname') or '').strip() or (author.get('unique_id') or ''),
        'duration': duration,
        'thumbnail': cover,
        'platform': '抖音',
        'extractor': 'DouyinShare',
        'webpage_url': f'https://www.douyin.com/video/{video_id}',
        'formats': parsed_formats,
        'notice': notice,
        'needs_merge': needs_merge,
        'is_live': False,
        'elapsed': 0,
    }


def _douyin_share_result(url):
    """抖音专用解析：走分享页 _ROUTER_DATA，不依赖 yt-dlp 的签名接口和登录 Cookie。

    返回结果 dict；不是抖音或无法识别时返回 None（调用方会回退到 yt-dlp）；
    明确不可用（已删除 / 私密）时返回 ok=False 的 dict。视频返回 kind=video，图文返回 kind=photos。
    """
    video_id = _douyin_video_id(url)
    if not video_id:
        # 短链（v.douyin.com/xxxx/）先跟随跳转，再尝试从地址或落地页里找作品 id
        final_url, landing = _http_get_text(url)
        video_id = _douyin_video_id(final_url)
        if not video_id:
            m = _DOUYIN_HTML_ID_RE.search(landing or '')
            if m:
                video_id = m.group(1)
        if not video_id:
            return None

    _, html = _http_get_text(f'https://www.iesdouyin.com/share/video/{video_id}/')
    item, filters = _find_douyin_item(html)
    if not item:
        if filters:
            return {'ok': False, 'error': '内容不可用',
                    'detail': '这个抖音作品可能已被删除、设为私密，或仅作者可见。'}
        return None
    return _douyin_result(video_id, item)


# --------------------------------------------------------------------------- 对外接口

@_json_entry
def set_cookies(path=''):
    """设置 Netscape 格式 cookies.txt 的路径；空字符串表示不使用 Cookie。

    Swift 端每次解析前会把已保存的登录 Cookie 写到一个临时文件再调用这里。
    """
    global _COOKIE_FILE
    path = (path or '').strip()
    if path and os.path.isfile(path) and os.path.getsize(path) > 0:
        _COOKIE_FILE = path
        return json.dumps({'ok': True, 'cookies': True, 'bridge': BRIDGE_VERSION}, ensure_ascii=False)
    _COOKIE_FILE = ''
    return json.dumps({'ok': True, 'cookies': False, 'bridge': BRIDGE_VERSION}, ensure_ascii=False)


@_json_entry
def parse(text=''):
    """解析分享文本：返回视频信息 + 可选格式列表，或者播放列表，或者错误。"""
    _QUIET['warnings'] = []
    urls = extract_urls(text or '')
    if not urls:
        return json.dumps({
            'ok': False,
            'error': '没有找到链接',
            'detail': '把视频页面上的分享链接粘贴进来，比如 https://www.bilibili.com/video/BV… ，也可以直接输入 B 站 BV 号或 av 号（如 av170001），或粘贴抖音分享文案。',
        }, ensure_ascii=False)
    url = urls[0]

    started = time.time()
    if _is_douyin_url(url):
        try:
            douyin = _douyin_share_result(url)
        except Exception as exc:  # noqa: BLE001 - 分享页失败时回退到 yt-dlp
            douyin = None
            _QUIET['warnings'].append(f'douyin share fallback: {type(exc).__name__}: {exc}'[:240])
        if isinstance(douyin, dict):
            if douyin.get('ok'):
                douyin['elapsed'] = round(time.time() - started, 2)
            return json.dumps(douyin, ensure_ascii=False)

    import yt_dlp  # 延迟导入：让 App 启动更快，第一次解析时再加载

    started = time.time()
    try:
        with yt_dlp.YoutubeDL(_ydl_opts()) as ydl:
            info = ydl.extract_info(url, download=False)
    except Exception as exc:  # noqa: BLE001
        return _error_from_exception(exc, url)

    if not isinstance(info, dict):
        return json.dumps({'ok': False, 'error': '解析失败', 'detail': '解析内核没有返回内容'}, ensure_ascii=False)

    if info.get('_type') in ('playlist', 'multi_video'):
        return _playlist_result(info, url)

    formats, notice, needs_merge = _build_formats(info)
    is_live = bool(info.get('is_live'))
    if is_live and not formats:
        notice = '这是直播，iOS 版暂不支持录制直播。'
    result = {
        'ok': True,
        'kind': 'video',
        'title': (info.get('title') or '').strip() or '未命名',
        'uploader': info.get('uploader') or info.get('channel') or info.get('creator') or '',
        'duration': _num(info.get('duration')),
        'thumbnail': _thumbnail(info),
        'platform': _platform(info),
        'extractor': info.get('extractor_key') or '',
        'webpage_url': info.get('webpage_url') or url,
        'formats': formats,
        'notice': notice,
        'needs_merge': needs_merge,
        'is_live': bool(info.get('is_live')),
        'elapsed': round(time.time() - started, 2),
    }
    return json.dumps(result, ensure_ascii=False)


@_json_entry
def ping(_=''):
    """自测：汇报 Python / yt-dlp / SSL 状态，并确认 yt-dlp 能正常导入。"""
    info = {
        'ok': True,
        'bridge': BRIDGE_VERSION,
        'python': sys.version.split()[0],
        'platform': sys.platform,
        'machine': getattr(os, 'uname', lambda: None)().machine if hasattr(os, 'uname') else '',
    }
    try:
        import ssl
        info['openssl'] = ssl.OPENSSL_VERSION
    except Exception as exc:  # noqa: BLE001
        info['openssl'] = f'error: {exc}'
    try:
        import certifi
        info['certifi'] = certifi.where()
    except Exception as exc:  # noqa: BLE001
        info['certifi_error'] = repr(exc)
    try:
        import yt_dlp
        import yt_dlp.version as yv
        info['yt_dlp'] = yv.__version__
        try:
            info['extractors'] = len(list(yt_dlp.extractor.gen_extractor_classes()))
        except Exception:  # noqa: BLE001
            info['extractors'] = -1
    except Exception as exc:  # noqa: BLE001
        info['ok'] = False
        info['yt_dlp_error'] = f'{type(exc).__name__}: {exc}'
        info['traceback'] = traceback.format_exc()[-1500:]
    return json.dumps(info, ensure_ascii=False)


@_json_entry
def selftest(_=''):
    """离线自检：不访问网络，用合成的 yt-dlp 格式列表验证格式分类逻辑。

    重点覆盖 X/Twitter 的情况：http-* 直链只填了 url / format_id / tbr，
    没有 vcodec / acodec，实际是带声音的 MP4，必须被当成音视频合一保留下来，
    而不是当成分轨视频因为配不到音频被丢掉。
    """
    twitter = {
        'duration': 40,
        'formats': [
            {'format_id': 'http-2176', 'ext': 'mp4', 'width': 1080, 'height': 1920, 'tbr': 2176.0,
             'url': 'https://video.twimg.com/ext_tw_video/1/pu/vid/avc1/1080x1920/a.mp4'},
            {'format_id': 'http-832', 'ext': 'mp4', 'width': 544, 'height': 960, 'tbr': 832.0,
             'url': 'https://video.twimg.com/ext_tw_video/1/pu/vid/avc1/544x960/b.mp4'},
            {'format_id': 'hls-2176', 'ext': 'mp4', 'protocol': 'm3u8_native',
             'width': 1080, 'height': 1920, 'tbr': 2176.0,
             'url': 'https://video.twimg.com/ext_tw_video/1/pu/pl/c.m3u8'},
        ],
    }
    split = {
        'duration': 100,
        'formats': [
            {'format_id': '137', 'ext': 'mp4', 'width': 1920, 'height': 1080, 'fps': 30,
             'vcodec': 'avc1.640028', 'acodec': 'none', 'tbr': 4000.0,
             'url': 'https://example.com/v.mp4'},
            {'format_id': '140', 'ext': 'm4a', 'vcodec': 'none', 'acodec': 'mp4a.40.2',
             'abr': 128.0, 'url': 'https://example.com/a.m4a'},
        ],
    }

    tw_formats, tw_notice, tw_merge = _build_formats(twitter)
    sp_formats, sp_notice, sp_merge = _build_formats(split)

    # 提取器：B 站 BV 号 / av 号都能补成可解析的视频链接，且不误伤普通单词
    bv_urls = extract_urls('BV1GJ411x7h7')
    av_urls = extract_urls('av170001')
    av_upper_urls = extract_urls('AV170001')
    av_link_urls = extract_urls('https://www.bilibili.com/video/av170001?p=1')
    false_av_urls = extract_urls('have123')
    extract_bv_ok = bv_urls == ['https://www.bilibili.com/video/BV1GJ411x7h7']
    extract_av_ok = (av_urls == ['https://www.bilibili.com/video/av170001']
                     and av_upper_urls == ['https://www.bilibili.com/video/av170001']
                     and av_link_urls == ['https://www.bilibili.com/video/av170001?p=1']
                     and false_av_urls == [])

    # 文件大小：每个格式都要有正数大小（由 filesize / filesize_approx / 码率×时长估算），且 label 里不再重复写大小
    sizes_ok = (bool(tw_formats) and all((f.get('filesize') or 0) > 0 for f in tw_formats)
                and bool(sp_formats) and all((f.get('filesize') or 0) > 0 for f in sp_formats)
                and all(f['approx'] for f in tw_formats + sp_formats)
                and all(' MB' not in f['label'] and ' KB' not in f['label'] for f in tw_formats + sp_formats))

    # 多 P 合集：只有 ?p=N 链接时也能显示「P1 / P2」而不是「未命名」
    pl_info = {'title': '自检合集', 'entries': [
        {'title': None, 'url': 'https://www.bilibili.com/video/BV17x411w7KC?p=2', 'ie_key': 'BiliBili'},
    ]}
    pl_result = json.loads(_playlist_result(pl_info, 'https://www.bilibili.com/video/av170001'))

    # 不存在的 av / BV 号：提示检查输入是否正确，而不是「地区限制」或「解析失败」
    av_missing = json.loads(_error_from_exception(
        Exception('ERROR: [BiliBili] 9999999999: This video may be deleted or geo-restricted. '
                  'You might want to try a VPN or a proxy server (with --proxy)'),
        'https://www.bilibili.com/video/av9999999999'))
    av0_missing = json.loads(_error_from_exception(
        Exception("ERROR: 0: An extractor error has occurred. (caused by KeyError('bvid'))"),
        'https://www.bilibili.com/video/av0'))
    bv_missing = json.loads(_error_from_exception(
        Exception("ERROR: 1GJ411x7h8: An extractor error has occurred. (caused by KeyError('bvid'))"),
        'https://www.bilibili.com/video/BV1GJ411x7h8'))
    bili_deleted = json.loads(_error_from_exception(
        Exception('ERROR: [SomeSite] This video may be deleted or geo-restricted.'),
        'https://example.com/watch?v=1'))
    bili_errors_ok = (
        av_missing.get('error') == 'av9999999999 不存在' and '输入正确' in (av_missing.get('detail') or '')
        and av0_missing.get('error') == 'av0 不存在' and '输入正确' in (av0_missing.get('detail') or '')
        and bv_missing.get('error') == 'BV1GJ411x7h8 不存在' and '输入正确' in (bv_missing.get('detail') or '')
        and bili_deleted.get('error') == '内容不可用'
        and all(x.get('need_login') is False for x in (av_missing, av0_missing, bv_missing, bili_deleted))
    )

    checks = {
        'twitter_count': len(tw_formats) == 2,
        'twitter_direct': all(f['transport'] == 'direct' for f in tw_formats),
        'twitter_photos_ok': all(f['photos_ok'] for f in tw_formats),
        'twitter_short': [f['short'] for f in tw_formats] == ['1080P', '544P'],
        'twitter_no_merge': tw_merge is False,
        'twitter_notice_empty': tw_notice == '',
        'split_count': len(sp_formats) == 2,
        'split_merge': bool(sp_formats) and sp_formats[0]['transport'] == 'merge',
        'split_short': bool(sp_formats) and sp_formats[0]['short'] == '1080P',
        'split_audio': len(sp_formats) > 1 and sp_formats[1]['kind'] == 'audio' and sp_formats[1]['short'] == '128kbps',
        'split_needs_merge': sp_merge is True,
        'split_notice_empty': sp_notice == '',
        'extract_bv': extract_bv_ok,
        'extract_av': extract_av_ok,
        'size_fields': sizes_ok,
        'playlist_p_title': bool(pl_result.get('entries')) and pl_result['entries'][0]['title'] == 'P2',
        'bili_missing_errors': bili_errors_ok,
    }

    # 抖音分享页：合成一份 _ROUTER_DATA，验证不依赖网络也能整理出无水印直链
    dy_item = {
        'aweme_id': '7000000000000000001',
        'desc': '自检用抖音视频',
        'author': {'nickname': '测试作者'},
        'video': {
            'duration': 15000, 'width': 1080, 'height': 1920,
            'play_addr': {'uri': 'v0300selftest',
                          'url_list': ['https://aweme.snssdk.com/aweme/v1/playwm/?video_id=v0300selftest&ratio=720p&line=0']},
            'cover': {'url_list': ['https://p3.douyinpic.com/cover.jpeg']},
        },
    }
    dy_html = ('<html><script>window._ROUTER_DATA = ' + json.dumps(
        {'loaderData': {'video_(id)/page': {'videoInfoRes': {'item_list': [dy_item], 'filter_list': []}}}},
        ensure_ascii=False) + ';</script></html>')
    dy_found, _ = _find_douyin_item(dy_html)
    dy = _douyin_result('7000000000000000001', dy_found) if dy_found else None
    dy_formats = (dy or {}).get('formats') or []
    checks.update({
        'douyin_ok': bool(dy and dy.get('ok')),
        'douyin_short': [f['short'] for f in dy_formats] == ['1080P', '720P', '540P'],
        'douyin_direct_photos': bool(dy_formats) and all(
            f['transport'] == 'direct' and f['photos_ok'] for f in dy_formats),
        'douyin_no_watermark': bool(dy_formats) and all(
            '/aweme/v1/play/' in f['url'] and 'playwm' not in f['url'] for f in dy_formats),
        'douyin_duration': abs(_num((dy or {}).get('duration')) - 15.0) < 0.01,
    })

    # 抖音图文：带 images 且 video.play_addr.uri 是背景音乐 MP3（真实图文就是这种结构），
    # 必须识别成图文（kind=photos），不能当成视频
    dy_photo_item = {
        'aweme_id': '7000000000000000002',
        'aweme_type': 2,
        'desc': '自检用抖音图文',
        'author': {'nickname': '测试作者'},
        'images': [
            {'uri': 'tos-cn-i-selftest/photo1', 'width': 1440, 'height': 1920,
             'url_list': ['https://p3-sign.douyinpic.com/tos-cn-i-selftest/photo1~tplv-dy-lqen-new:1440:1920:q80.webp?x=1'],
             'download_url_list': ['https://p3-sign.douyinpic.com/tos-cn-i-selftest/photo1~tplv-dy-lqen-new-water:1440:1920:q80.webp?x=1']},
            {'uri': 'tos-cn-i-selftest/photo2', 'width': 1738, 'height': 1440,
             'url_list': ['https://p3-sign.douyinpic.com/tos-cn-i-selftest/photo2~tplv-dy-lqen-new:1738:1440:q80.webp?x=1']},
        ],
        'video': {
            'duration': 0, 'width': 1440, 'height': 1920,
            'play_addr': {'uri': 'https://lf9-music-east.douyinstatic.com/obj/ies-music-hj/7000000000000000002.mp3',
                          'url_list': ['https://aweme.snssdk.com/aweme/v1/playwm/?video_id=x&ratio=720p&line=0']},
        },
        'music': {'title': '自检用背景音乐', 'duration': 165},
    }
    dy_photo_html = ('<html><script>window._ROUTER_DATA = ' + json.dumps(
        {'loaderData': {'note_(id)/page': {'videoInfoRes': {'item_list': [dy_photo_item], 'filter_list': []}}}},
        ensure_ascii=False) + ';</script></html>')
    dy_photo_found, _ = _find_douyin_item(dy_photo_html)
    dy_photo = _douyin_result('7000000000000000002', dy_photo_found) if dy_photo_found else None
    dy_photos = (dy_photo or {}).get('photos') or []
    dy_music = (dy_photo or {}).get('music') or {}
    checks.update({
        'douyin_photo_kind': bool(dy_photo and dy_photo.get('ok')) and dy_photo.get('kind') == 'photos',
        'douyin_photo_count': len(dy_photos) == 2 and all(p.get('width', 0) > 0 for p in dy_photos),
        'douyin_photo_no_watermark': bool(dy_photos) and all(
            'tplv-dy-lqen-new' in p['url'] and 'water' not in p['url'] and 'douyinpic.com' in p['url']
            for p in dy_photos),
        'douyin_photo_index': [p['index'] for p in dy_photos] == [1, 2],
        'douyin_photo_headers': bool(dy_photos) and all(
            (p.get('http_headers') or {}).get('Referer') == 'https://www.douyin.com/' for p in dy_photos),
        'douyin_photo_music': dy_music.get('url', '').endswith('.mp3') and abs(_num(dy_music.get('duration')) - 165) < 0.01,
        'douyin_photo_webpage': (dy_photo or {}).get('webpage_url') == 'https://www.douyin.com/note/7000000000000000002',
    })

    # Cookie 注入：确认 yt-dlp 能从 Netscape cookies.txt 里读到 YouTube 登录 Cookie
    cookie_ok, cookie_detail = False, ''
    try:
        import tempfile
        import yt_dlp
        with tempfile.NamedTemporaryFile('w', suffix='.txt', delete=False, encoding='utf-8') as fp:
            fp.write('# Netscape HTTP Cookie File\n')
            fp.write('.youtube.com\tTRUE\t/\tTRUE\t4102444800\tSAPISID\tsapisid_selftest\n')
            fp.write('#HttpOnly_.youtube.com\tTRUE\t/\tTRUE\t4102444800\tLOGIN_INFO\tlogin_selftest\n')
            cookie_path = fp.name
        try:
            set_cookies(cookie_path)
            opts = _ydl_opts()
            with yt_dlp.YoutubeDL(opts) as ydl:
                loaded = {c.name: c.value for c in ydl.cookiejar}
            cookie_ok = (opts.get('cookiefile') == cookie_path
                         and loaded.get('SAPISID') == 'sapisid_selftest'
                         and loaded.get('LOGIN_INFO') == 'login_selftest')
        finally:
            set_cookies('')
            try:
                os.unlink(cookie_path)
            except OSError:
                pass
    except Exception as exc:  # noqa: BLE001
        cookie_detail = f'{type(exc).__name__}: {exc}'[:160]
    checks['cookies_opt'] = cookie_ok

    failed = [name for name, passed in checks.items() if not passed]
    return json.dumps({
        'ok': not failed,
        'bridge': BRIDGE_VERSION,
        'failed': failed,
        'twitter': {
            'count': len(tw_formats),
            'notice': tw_notice,
            'needs_merge': tw_merge,
            'items': [{'short': f['short'], 'transport': f['transport'], 'photos_ok': f['photos_ok']}
                      for f in tw_formats],
        },
        'split': {
            'count': len(sp_formats),
            'needs_merge': sp_merge,
            'items': [{'short': f['short'], 'transport': f['transport']} for f in sp_formats],
        },
        'douyin': {
            'ok': bool(dy and dy.get('ok')),
            'count': len(dy_formats),
            'items': [{'short': f['short'], 'transport': f['transport'], 'photos_ok': f['photos_ok']}
                      for f in dy_formats],
        },
        'douyin_photos': {
            'ok': bool(dy_photo and dy_photo.get('ok')),
            'kind': (dy_photo or {}).get('kind') or '',
            'count': len(dy_photos),
            'has_music': bool(dy_music.get('url')),
            'items': [{'index': p['index'], 'width': p['width'], 'height': p['height'], 'ext': p['ext']}
                      for p in dy_photos],
        },
        'extract': {'bv_ok': extract_bv_ok, 'av_ok': extract_av_ok},
        'sizes': {'ok': sizes_ok, 'split': [f['filesize'] for f in sp_formats]},
        'cookies': {'ok': cookie_ok, 'detail': cookie_detail},
    }, ensure_ascii=False)
