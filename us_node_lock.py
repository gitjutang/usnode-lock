#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
US Node Lock — 把 Clash Verge 的外网流量锁定到一个「美国」节点，
国内流量保持直连，并读取订阅剩余流量。

依赖：macOS + Clash Verge（外部控制端口开启）。仅用 Python 标准库。

用法：
  ./us_node_lock.py              锁定 + 显示流量
  ./us_node_lock.py --traffic    只看流量
  ./us_node_lock.py --json       输出 JSON（给菜单栏/脚本用）
  ./us_node_lock.py --monitor    静默检查，低流量时发系统通知
  ./us_node_lock.py --init       重新自动探测并写入配置
"""
import json
import os
import re
import subprocess
import sys
import time
import urllib.parse
import urllib.request
from collections import Counter

HOME = os.path.expanduser("~")
CONFIG_PATH = os.environ.get("USNODE_CONFIG") or os.path.join(
    HOME, ".config", "usnode-lock", "config.json")
VERGE_DIRS = [
    os.path.join(HOME, "Library", "Application Support",
                 "io.github.clash-verge-rev.clash-verge-rev"),
    os.path.join(HOME, "Library", "Application Support", "clash-verge"),
]

DEFAULTS = {
    "node_keyword": "美国",          # 节点名里包含这个关键词
    "prefer_tier": "1.5x",           # 同类节点里优先选带这个标记的（没有就忽略）
    "usa_markers": ["美国", "US", "United States"],
    "main_group": None,              # None = 自动探测
    "foreign_groups": [],            # 空 = 自动探测
    "ad_group": None,                # 广告拦截分组（设为 REJECT）
    "mode": "rule",                  # rule = 国内直连 / 外网走代理
    "warn_pct": 85.0,
    "urgent_pct": 95.0,
    "subscription_url": None,        # 留空则从 Clash Verge 配置里读
}
STATE_FILE = os.path.join(HOME, ".cache", "usnode-lock", "monitor.json")

_OPENER = urllib.request.build_opener(urllib.request.ProxyHandler({}))


# ---------------- 配置 ----------------
def load_config():
    cfg = dict(DEFAULTS)
    if os.path.exists(CONFIG_PATH):
        try:
            cfg.update(json.load(open(CONFIG_PATH, encoding="utf-8")))
        except Exception:
            pass
    return cfg


def save_config(cfg):
    os.makedirs(os.path.dirname(CONFIG_PATH), exist_ok=True)
    with open(CONFIG_PATH, "w", encoding="utf-8") as f:
        json.dump(cfg, f, ensure_ascii=False, indent=2)


# ---------------- Clash API ----------------
def verge_dir():
    for d in VERGE_DIRS:
        if os.path.isdir(d):
            return d
    return VERGE_DIRS[0]


def api_base():
    candidates = []
    cfg_file = os.path.join(verge_dir(), "clash-verge.yaml")
    if os.path.exists(cfg_file):
        for line in open(cfg_file, encoding="utf-8", errors="ignore"):
            m = re.match(r"\s*external-controller:\s*['\"]?([0-9.:a-z]+)['\"]?", line)
            if m:
                candidates.append(m.group(1))
    candidates += ["127.0.0.1:9097", "127.0.0.1:9090"]
    for addr in candidates:
        if not addr.startswith("http"):
            addr = "http://" + addr
        try:
            with _OPENER.open(addr + "/version", timeout=4) as r:
                if r.status == 200 and b"version" in r.read():
                    return addr.rstrip("/")
        except Exception:
            continue
    raise RuntimeError("连不上 Clash API，确认 Clash Verge 正在运行")


def get_json(base, path):
    with _OPENER.open(base + path, timeout=8) as r:
        return json.loads(r.read().decode("utf-8"))


def put(base, path, payload):
    req = urllib.request.Request(
        base + path, data=json.dumps(payload).encode("utf-8"), method="PUT",
        headers={"Content-Type": "application/json"})
    with _OPENER.open(req, timeout=8) as r:
        return r.status


def is_usa(name, cfg):
    return bool(name) and any(m.lower() in name.lower() for m in cfg["usa_markers"])


def pick_node(proxies, cfg):
    cands = [n for n in proxies if cfg["node_keyword"] in n]
    if not cands:
        cands = [n for n in proxies if is_usa(n, cfg)]
    if not cands:
        return None
    tier = cfg.get("prefer_tier") or ""
    cands.sort(key=lambda n: (0 if tier and tier in n else 1, len(n)))
    return cands[0]


def autodetect(cfg):
    base = api_base()
    proxies = get_json(base, "/proxies")["proxies"]
    rules = get_json(base, "/rules").get("rules", [])
    counts = Counter(r.get("proxy") for r in rules)

    usa_nodes = [n for n in proxies if is_usa(n, cfg)]
    if not usa_nodes:
        raise RuntimeError("节点列表里找不到美国节点")

    holders = [g for g, v in proxies.items()
               if v.get("type") == "Selector" and any(n in v.get("all", []) for n in usa_nodes)]
    main = cfg.get("main_group")
    if main not in holders:
        main = max(holders, key=lambda g: counts.get(g, 0)) if holders else None

    # 优先沿用当前已选中的节点，避免每次运行都换节点
    now = proxies.get(main, {}).get("now") if main else None
    if now and cfg["node_keyword"] in now and now in proxies:
        node = now
    else:
        node = pick_node(proxies, cfg)
    if not node:
        raise RuntimeError("节点列表里找不到匹配「%s」的节点" % cfg["node_keyword"])

    ad = cfg.get("ad_group")
    if not ad:
        for g, v in proxies.items():
            if v.get("type") == "Selector" and "REJECT" in v.get("all", []) \
                    and ("广告" in g or "ad" in g.lower()):
                ad = g
                break

    foreign = [g for g, _ in counts.most_common()
               if proxies.get(g, {}).get("type") == "Selector" and g not in (main, ad)]

    cfg.update(node_keyword=cfg["node_keyword"], main_group=main,
               foreign_groups=foreign, ad_group=ad)
    return cfg, node


def lock(cfg):
    cfg, node = autodetect(cfg)
    base = api_base()
    proxies = get_json(base, "/proxies")["proxies"]
    main = cfg["main_group"]
    changed = []

    if main and main in proxies:
        cur = proxies[main].get("now")
        if cur != node and node in proxies[main].get("all", []):
            put(base, "/proxies/" + urllib.parse.quote(main), {"name": node})
            changed.append("%s → %s" % (main, node))
        target = main
    else:
        target = node

    for g in cfg["foreign_groups"]:
        info = proxies.get(g)
        if not info or info.get("type") != "Selector" or info.get("now") == target:
            continue
        if target in info.get("all", []):
            put(base, "/proxies/" + urllib.parse.quote(g), {"name": target})
            changed.append("%s → %s" % (g, target))

    ad = cfg.get("ad_group")
    if ad and ad in proxies and "REJECT" in proxies[ad].get("all", []):
        if proxies[ad].get("now") != "REJECT":
            put(base, "/proxies/" + urllib.parse.quote(ad), {"name": "REJECT"})
            changed.append("%s → REJECT" % ad)

    g = proxies.get("GLOBAL")
    if g and g.get("type") == "Selector" and main and g.get("now") != main \
            and main in g.get("all", []):
        put(base, "/proxies/GLOBAL", {"name": main})
        changed.append("GLOBAL → %s" % main)

    try:
        mode = get_json(base, "/configs").get("mode")
        if mode != cfg["mode"]:
            put(base, "/configs", {"mode": cfg["mode"]})
            changed.append("mode %s → %s" % (mode, cfg["mode"]))
    except Exception:
        mode = None

    after = get_json(base, "/proxies")["proxies"]
    now = after.get(main, {}).get("now") if main else None
    return {
        "ok": now == node,
        "node": node,
        "now": now,
        "mode": mode,
        "changed": changed,
        "main_group": main,
    }


# ---------------- 订阅流量 ----------------
def sub_url(cfg):
    if cfg.get("subscription_url"):
        return cfg["subscription_url"]
    p = os.path.join(verge_dir(), "profiles.yaml")
    if not os.path.exists(p):
        return None
    txt = open(p, encoding="utf-8", errors="ignore").read()
    cur = re.search(r"^current:\s*(\S+)", txt, re.M)
    blocks = re.findall(r"- uid:\s*(\S+)\n(?:.*\n)*?  type:\s*remote\n(?:.*\n)*?  url:\s*(\S+)", txt)
    if not blocks:
        return None
    if cur:
        for uid, url in blocks:
            if uid == cur.group(1):
                return url
    return blocks[0][1]


def _headers(url):
    for extra in ([], ["-x", "http://127.0.0.1:7897"]):
        try:
            out = subprocess.run(
                ["curl", "-sSIL", "--max-time", "15", "-A", "clash-verge/v2.0"] + extra + [url],
                capture_output=True, text=True, timeout=25).stdout
            if "subscription-userinfo" in out.lower():
                return out
        except Exception:
            continue
    return ""


def traffic(cfg):
    url = sub_url(cfg)
    if not url:
        return {"ok": False, "msg": "找不到订阅地址，请在配置里填 subscription_url"}
    hdr = _headers(url)
    m = re.search(r"subscription-userinfo:\s*([^\n]+)", hdr, re.I)
    if not m:
        return {"ok": False, "msg": "订阅未返回用量信息"}
    info = dict(re.findall(r"(\w+)=([0-9]+)", m.group(1)))
    total = int(info.get("total", 0))
    used = int(info.get("upload", 0)) + int(info.get("download", 0))
    expire = int(info.get("expire", 0))
    if total <= 0:
        return {"ok": False, "msg": "总量为 0"}
    return {"ok": True, "total": total, "used": used, "left": total - used,
            "pct": used / total * 100, "expire": expire,
            "days": (expire - time.time()) / 86400 if expire else None}


def gb(n):
    return n / 1024 ** 3


def traffic_lines(t):
    if not t.get("ok"):
        return ["流量：" + str(t.get("msg"))]
    out = ["剩余 %.1f GB / 共 %.0f GB（已用 %.1f%%）" % (gb(t["left"]), gb(t["total"]), t["pct"])]
    if t.get("days") is not None:
        d = time.strftime("%Y-%m-%d", time.localtime(t["expire"]))
        out.append("套餐到期：%s（%s）" % (d, "还有 %.0f 天" % t["days"] if t["days"] >= 0 else "已过期"))
    return out


def notify(title, msg, sound="Basso"):
    try:
        subprocess.run(["osascript", "-e",
                        'display notification "%s" with title "%s" sound name "%s"'
                        % (msg.replace('"', " "), title.replace('"', " "), sound)],
                       capture_output=True, timeout=10)
    except Exception:
        pass


def monitor(cfg):
    t = traffic(cfg)
    if not t.get("ok"):
        return 0
    level = 2 if t["pct"] >= cfg["urgent_pct"] else (1 if t["pct"] >= cfg["warn_pct"] else 0)
    state, last, last_ts = {}, 0, 0
    if os.path.exists(STATE_FILE):
        try:
            state = json.load(open(STATE_FILE))
            last, last_ts = state.get("level", 0), state.get("ts", 0)
        except Exception:
            pass
    os.makedirs(os.path.dirname(STATE_FILE), exist_ok=True)
    if level > 0 and (level > last or time.time() - last_ts > 12 * 3600):
        notify("Clash 流量告急" if level == 2 else "Clash 流量提醒",
               "剩余 %.1f GB（%.0f%% 已用）" % (gb(t["left"]), t["pct"]),
               "Basso" if level == 2 else "Ping")
        json.dump({"level": level, "ts": time.time()}, open(STATE_FILE, "w"))
    elif level == 0:
        json.dump({"level": 0, "ts": time.time()}, open(STATE_FILE, "w"))
    return 0


def main():
    args = sys.argv[1:]
    cfg = load_config()

    if "--init" in args:
        cfg, node = autodetect(cfg)
        save_config(cfg)
        print("已写入配置：%s\n节点：%s\n主分组：%s\n对外分组 %d 个"
              % (CONFIG_PATH, node, cfg["main_group"], len(cfg["foreign_groups"])))
        return 0

    if "--monitor" in args:
        return monitor(cfg)

    if "--json" in args:
        t = traffic(cfg)
        out = {"ok": bool(t.get("ok"))}
        if t.get("ok"):
            out.update(left_gb=round(gb(t["left"]), 1), total_gb=round(gb(t["total"])),
                       pct=round(t["pct"], 1), expire=t["expire"],
                       days=round(t["days"], 1) if t["days"] is not None else None)
        else:
            out["msg"] = t.get("msg", "unknown")
        try:
            base = api_base()
            proxies = get_json(base, "/proxies")["proxies"]
            main = cfg.get("main_group")
            now = proxies.get(main, {}).get("now") if main else None
            out.update(node=now, is_us=is_usa(now, cfg), mode=get_json(base, "/configs").get("mode"))
        except Exception:
            out.update(node=None, is_us=False, mode=None)
        print(json.dumps(out, ensure_ascii=False))
        return 0

    lines, code = [], 0
    if "--traffic" not in args:
        try:
            res = lock(cfg)
            lines.append(("外网已锁定 → " + res["node"]) if res["ok"]
                         else ("锁定未完成：当前 %s" % res["now"]))
            if not res["ok"]:
                code = 1
            if res["changed"]:
                lines.append("本次调整 %d 项" % len(res["changed"]))
            lines.append("模式：%s（国内直连 / 外网走代理）" % res["mode"])
        except Exception as e:
            lines.append("锁定失败：%s" % e)
            code = 1

    t = traffic(cfg)
    lines += [""] + traffic_lines(t)
    if t.get("ok"):
        if t["pct"] >= cfg["urgent_pct"]:
            lines.append("⚠️ 流量即将用尽，尽快续费或换套餐")
            code = max(code, 2)
        elif t["pct"] >= cfg["warn_pct"]:
            lines.append("⚠️ 流量偏低，注意控制大文件下载")
            code = max(code, 1)

    print("\n".join(lines))
    return code


if __name__ == "__main__":
    sys.exit(main())
