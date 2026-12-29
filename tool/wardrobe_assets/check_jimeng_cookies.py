# -*- coding: utf-8 -*-
"""检查即梦 Cookies 库新鲜度，诊断 jimeng_status 误报 0 积分。

用法：python tool/wardrobe_assets/check_jimeng_cookies.py
退出码 0 = 当日已同步；1 = Cookies 过期（需打开即梦桌面端刷新后再退出）。
"""
import datetime
import os
import sys
from pathlib import Path

ROAMING = Path(os.environ.get("APPDATA") or (Path.home() / "AppData" / "Roaming"))
CANDIDATES = [
    ROAMING / "dreamina-desktop" / "Partitions" / "dreamina-web" / "Network" / "Cookies",
    ROAMING / "dreamina-desktop" / "Network" / "Cookies",
]


def main():
    today = datetime.date.today()
    active = None
    for path in CANDIDATES:
        if not path.exists():
            print("MISSING %s" % path)
            continue
        st = path.stat()
        mtime = datetime.datetime.fromtimestamp(st.st_mtime)
        fresh = mtime.date() == today
        print("%s %s mtime=%s size=%d" % (
            "FRESH" if fresh else "STALE", path, mtime.strftime("%Y-%m-%d %H:%M:%S"), st.st_size))
        if active is None:
            active = (path, fresh)

    if active is None:
        print("VERDICT=NO_COOKIES")
        return 1
    verdict = "FRESH" if active[1] else "STALE"
    print("VERDICT=%s ACTIVE=%s" % (verdict, active[0]))
    if verdict == "STALE":
        print("修复：打开即梦 AI 桌面端刷新登录态与积分，确认 Cookies mtime 为今天后完全退出客户端，再重新调用 jimeng_status。")
    return 0 if active[1] else 1


if __name__ == "__main__":
    sys.exit(main())
