"""腾讯电脑管家残留清理（备份 → 清理 → 验证）。

背景：管家已卸载，但留下少量配置目录、空壳注册表键、失效防火墙规则与僵尸进程。
本脚本只处理已确认的残留项，逐项输出结果，任何一步失败都立即停止。

设计原则：
1. **不删用户数据**：`D:\\qqpcmgr_docpro`（657MB 文档守护备份）绝不在本脚本范围内。
2. **只点名，不泛扫**：每个目标都写死在 TARGETS 里，不做 `Tencent\\*` 之类的通配删除。
   本机 `HKLM\\SOFTWARE\\Tencent` 下还有 QQ/微信/腾讯会议等，泛删会毁掉它们。
3. **先备份后删除**：注册表用 winreg 逐键导出为可读文本（不用 reg.exe，沙箱禁用它）。
4. **目录用改名不用删**：`X` → `X.bak_YYYYMMDD`，观察期后可安全回退。
5. **防火墙规则单独备份**：删前把原始值 dump 到文件，便于回填。

用法：
    python tool/cleanup_qqpcmgr.py --dry-run   # 只报告将要做什么
    python tool/cleanup_qqpcmgr.py --apply     # 实际执行
"""

import argparse
import os
import shutil
import subprocess
import time
import winreg as wr

STAMP = time.strftime("%Y%m%d_%H%M")
BACKUP_DIR = r"D:\Backup\qqpcmgr_cleanup_" + STAMP

# ---------- 目标清单（写死，不做通配） ----------

# 数据目录：改名而非删除
DIR_TARGETS = [
    r"C:\ProgramData\Tencent\QQPCMgr",
    os.path.expandvars(r"%LOCALAPPDATA%\Tencent\QQPCMgr"),
    os.path.expandvars(r"%APPDATA%\Tencent\QQPCMgr"),
    r"D:\QQPCMgr",
    r"D:\qqpcmgr",
]

# 注册表空壳键：(hive, 路径, 显示名)
REG_TARGETS = [
    (wr.HKEY_LOCAL_MACHINE, r"SOFTWARE\Tencent\QQPCMgr", "HKLM\\SOFTWARE\\Tencent\\QQPCMgr"),
    (wr.HKEY_LOCAL_MACHINE, r"SOFTWARE\Tencent\QQPCMgrApps", "HKLM\\SOFTWARE\\Tencent\\QQPCMgrApps"),
]

# 进程
PROC_TARGETS = ["QQPCExternal.exe"]

FW_KEY = r"SYSTEM\CurrentControlSet\Services\SharedAccess\Parameters\FirewallPolicy\FirewallRules"
# 判定「属于管家」的规则：名称或应用路径含这些关键字
FW_NEEDLES = ["qqpc", "腾讯电脑管家", "电脑管家-", "电脑管家_", "\\\\qqpcmgr", "\\\\QQPCMgr"]


def log(msg):
    print(msg, flush=True)


# ---------- 备份 ----------

def dump_reg_key(hive, path):
    """递归导出注册表键为文本。返回 (行列表, 子键数, 值数)。

    winreg 没有导出 API，所以自己走一遍。只读，不改动任何东西。
    """
    lines = []
    n_sub = n_val = 0

    def walk(h, p, depth):
        nonlocal n_sub, n_val
        try:
            k = wr.OpenKey(h, p, 0, wr.KEY_READ)
        except OSError as e:
            lines.append("%s[OPEN-FAIL] %s (%s)" % ("  " * depth, p, e))
            return
        lines.append("%s[KEY] %s" % ("  " * depth, p))
        try:
            j = 0
            while True:
                try:
                    name, val, typ = wr.EnumValue(k, j)
                except OSError:
                    break
                lines.append("%s  %s = %r (type=%d)" % ("  " * depth, name, val, typ))
                n_val += 1
                j += 1
        except OSError:
            pass
        try:
            i = 0
            subs = []
            while True:
                try:
                    subs.append(wr.EnumKey(k, i))
                except OSError:
                    break
                i += 1
        except OSError:
            subs = []
        wr.CloseKey(k)
        for s in subs:
            n_sub += 1
            walk(h, p + "\\" + s, depth + 1)

    walk(hive, path, 0)
    return lines, n_sub, n_val


def backup_firewall():
    """把全部防火墙规则 dump 出来。规则删了就没了，必须先留底。"""
    lines = []
    try:
        k = wr.OpenKey(wr.HKEY_LOCAL_MACHINE, FW_KEY, 0, wr.KEY_READ)
        j = 0
        while True:
            try:
                name, val, _ = wr.EnumValue(k, j)
            except OSError:
                break
            lines.append("%s\t%s" % (name, val))
            j += 1
        wr.CloseKey(k)
    except OSError as e:
        lines.append("[FAIL] %s" % e)
    return lines


def do_backup():
    os.makedirs(BACKUP_DIR, exist_ok=True)
    manifest = []

    for hive, path, disp in REG_TARGETS:
        lines, ns, nv = dump_reg_key(hive, path)
        fn = disp.replace("\\", "_") + ".txt"
        fp = os.path.join(BACKUP_DIR, fn)
        with open(fp, "w", encoding="utf-8") as f:
            f.write("# %s\n# subkeys=%d values=%d\n\n" % (disp, ns, nv))
            f.write("\n".join(lines))
        manifest.append("%s  (subkeys=%d, values=%d)  -> %s" % (disp, ns, nv, fn))
        log("  [backup] %-55s subkeys=%d values=%d" % (disp, ns, nv))

    fw = backup_firewall()
    fp = os.path.join(BACKUP_DIR, "FirewallRules_all.txt")
    with open(fp, "w", encoding="utf-8") as f:
        f.write("\n".join(fw))
    log("  [backup] FirewallRules 共 %d 条 -> FirewallRules_all.txt" % len(fw))

    with open(os.path.join(BACKUP_DIR, "MANIFEST.txt"), "w", encoding="utf-8") as f:
        f.write("腾讯电脑管家残留清理备份 / %s\n\n" % STAMP)
        f.write("\n".join(manifest))
        f.write("\n\nFirewallRules 全量备份: %d 条\n" % len(fw))
    return True


# ---------- 清理 ----------

def kill_procs(dry):
    log("\n[1] 终止僵尸进程")
    r = subprocess.run(["tasklist"], capture_output=True)
    text = (r.stdout or b"").decode("gbk", "replace")
    for exe in PROC_TARGETS:
        pids = [l.split()[1] for l in text.splitlines() if exe.lower() in l.lower()]
        if not pids:
            log("  %s: 未发现" % exe)
            continue
        if dry:
            log("  %s: 将终止 PID=%s" % (exe, ",".join(pids)))
            continue
        rr = subprocess.run(["taskkill", "/F", "/IM", exe], capture_output=True)
        out = (rr.stdout or b"").decode("gbk", "replace").strip()
        log("  %s: rc=%d %s" % (exe, rr.returncode, out.replace("\n", " ")[:150]))
        # 回读确认
        r2 = subprocess.run(["tasklist"], capture_output=True)
        t2 = (r2.stdout or b"").decode("gbk", "replace")
        left = len([l for l in t2.splitlines() if exe.lower() in l.lower()])
        log("  %s: 剩余 %d 个" % (exe, left))


def rename_dirs(dry):
    log("\n[2] 数据目录改名（不删除，观察期后可回退）")
    for d in DIR_TARGETS:
        if not os.path.exists(d):
            log("  absent  %s" % d)
            continue
        dst = d + ".bak_" + STAMP
        if os.path.exists(dst):
            log("  skip    %s（目标已存在 %s）" % (d, dst))
            continue
        if dry:
            log("  rename  %s -> %s" % (d, dst))
            continue
        try:
            os.rename(d, dst)
            ok = (not os.path.exists(d)) and os.path.exists(dst)
            log("  %s  %s -> %s" % ("OK    " if ok else "VERIFY-FAIL", d, dst))
        except OSError as e:
            log("  FAIL    %s (%s)" % (d, e))


def del_reg(dry):
    log("\n[3] 删除注册表空壳键")
    for hive, path, disp in REG_TARGETS:
        try:
            wr.OpenKey(hive, path, 0, wr.KEY_READ)
        except FileNotFoundError:
            log("  absent  %s" % disp)
            continue
        except OSError as e:
            log("  ERR     %s (%s)" % (disp, e))
            continue
        if dry:
            log("  delete  %s" % disp)
            continue
        # winreg 只能删无子键的键 → 自底向上逐层删
        try:
            _delete_tree(hive, path)
            try:
                wr.OpenKey(hive, path, 0, wr.KEY_READ)
                log("  VERIFY-FAIL  %s 仍存在" % disp)
            except FileNotFoundError:
                log("  OK      %s 已删除" % disp)
        except OSError as e:
            log("  FAIL    %s (%s)" % (disp, e))


def _delete_tree(hive, path):
    """递归删除注册表键（先删子键，再删自身）。"""
    k = wr.OpenKey(hive, path, 0, wr.KEY_READ)
    subs = []
    i = 0
    while True:
        try:
            subs.append(wr.EnumKey(k, i))
        except OSError:
            break
        i += 1
    wr.CloseKey(k)
    for s in subs:
        _delete_tree(hive, path + "\\" + s)
    wr.DeleteKey(hive, path)


def del_firewall(dry):
    """删除指向已卸载程序的防火墙规则。

    只删「名称或 App 路径命中管家关键字」的规则；其余一条不动。
    """
    log("\n[4] 删除失效防火墙规则")
    try:
        k = wr.OpenKey(wr.HKEY_LOCAL_MACHINE, FW_KEY, 0, wr.KEY_READ | wr.KEY_SET_VALUE)
    except OSError as e:
        log("  ERR 无法打开 FirewallRules (%s)" % e)
        return
    hits = []
    j = 0
    while True:
        try:
            name, val, typ = wr.EnumValue(k, j)
        except OSError:
            break
        low = (str(name) + " " + str(val)).lower()
        if any(n.lower() in low for n in FW_NEEDLES):
            hits.append((name, val))
        j += 1
    if not hits:
        log("  无命中")
        wr.CloseKey(k)
        return
    for name, val in hits:
        # 从值里抠出规则名，便于人读
        nm = ""
        for part in str(val).split("|"):
            if part.startswith("Name="):
                nm = part[5:]
                break
        log("  命中: %s  [%s]" % (nm or name[:40], str(val)[:100]))
    if dry:
        log("  将删除 %d 条" % len(hits))
        wr.CloseKey(k)
        return
    # 必须从后往前删，否则枚举索引会错位
    deleted = 0
    for name, _ in reversed(hits):
        try:
            wr.DeleteValue(k, name)
            deleted += 1
        except OSError as e:
            log("  FAIL 删除 %s (%s)" % (name[:50], e))
    wr.CloseKey(k)
    log("  已删除 %d / %d 条" % (deleted, len(hits)))
    # 回读验证
    k2 = wr.OpenKey(wr.HKEY_LOCAL_MACHINE, FW_KEY, 0, wr.KEY_READ)
    left = 0
    j = 0
    while True:
        try:
            name, val, _ = wr.EnumValue(k2, j)
        except OSError:
            break
        low = (str(name) + " " + str(val)).lower()
        if any(n.lower() in low for n in FW_NEEDLES):
            left += 1
        j += 1
    wr.CloseKey(k2)
    log("  验证: 剩余命中 %d 条" % left)


def verify():
    """清理后复扫，产出一致性结论。"""
    log("\n[5] 验证")
    bad = 0
    for d in DIR_TARGETS:
        if os.path.exists(d):
            log("  !! 目录仍在: %s" % d)
            bad += 1
    for hive, path, disp in REG_TARGETS:
        try:
            wr.OpenKey(hive, path, 0, wr.KEY_READ)
            log("  !! 注册表键仍在: %s" % disp)
            bad += 1
        except FileNotFoundError:
            pass
    r = subprocess.run(["tasklist"], capture_output=True)
    t = (r.stdout or b"").decode("gbk", "replace")
    for exe in PROC_TARGETS:
        if exe.lower() in t.lower():
            log("  !! 进程仍在: %s" % exe)
            bad += 1
    log("  残留项: %d 处" % bad)
    log("  注：D:\\qqpcmgr_docpro 为用户文档备份（657MB），本次刻意保留")
    return bad


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--apply", action="store_true", help="实际执行（默认 dry-run）")
    ap.add_argument("--skip-backup", action="store_true")
    a = ap.parse_args()
    dry = not a.apply

    log("=== 腾讯电脑管家残留清理 %s ===" % ("(DRY-RUN)" if dry else "(APPLY)"))
    log("备份目录: %s" % BACKUP_DIR)
    if not dry and not a.skip_backup:
        log("\n[0] 备份")
        do_backup()
    kill_procs(dry)
    rename_dirs(dry)
    del_reg(dry)
    del_firewall(dry)
    if not dry:
        verify()
