#!/usr/bin/env python3
"""本地开发用：不启动 iOS 工程，直接跑 Python 解析桥接，检查 JSON 输出是否正常。

用法（需要先准备 yt-dlp 和 certifi，例如 pip install --target .devdeps yt-dlp certifi）：

    PYTHONPATH=.devdeps python tools/dev_test.py "https://www.bilibili.com/video/BV1xx411c7mD"

不传链接时只跑 ping。
"""
import json
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, 'ios', 'app'))

import ld_ios  # noqa: E402


def main():
    urls = sys.argv[1:]
    if not urls:
        print(json.dumps(json.loads(ld_ios.ping()), ensure_ascii=False, indent=2))
        return
    for url in urls:
        result = json.loads(ld_ios.parse(url))
        print('=' * 72)
        print('URL:', url)
        if not result.get('ok'):
            print(json.dumps(result, ensure_ascii=False, indent=2)[:1500])
            continue
        if result.get('kind') == 'playlist':
            print(f"播放列表: {result['title']} · {result['count']} 项 · {result['platform']}")
            for e in result['entries'][:8]:
                print('  -', e['title'][:50], '|', e['url'][:80])
            continue
        print(f"{result['title'][:60]} | {result['uploader']} | {result['platform']} | {result['duration']}s")
        print('封面:', (result['thumbnail'] or '')[:90])
        if result.get('notice'):
            print('提示:', result['notice'])
        for f in result['formats']:
            print(f"  [{f['index']}] {f['kind']:5s} {f['label']}  photos_ok={f['photos_ok']}  url={f['url'][:60]}…")
            print('       headers:', {k: v[:30] for k, v in f['http_headers'].items()})
        print('耗时:', result.get('elapsed'))


if __name__ == '__main__':
    main()
