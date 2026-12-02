# US Node Lock · 美国专线锁定

把 **Clash Verge** 的外网流量锁定到一个美国节点，国内流量保持直连；菜单栏常驻显示红色风扇、CPU、美国状态、剩余流量，以及轮流显示的「有线 / ZTE / WiFi」网络状态，流量快用完时提醒。

> Lock all foreign traffic to a single US node in Clash Verge, keep domestic traffic direct, and watch the remaining quota from the macOS menu bar.

![菜单栏：红色风扇、CPU、美国状态、剩余流量，以及轮流显示的网络状态](screenshot.png)

## 功能

- **锁定节点**：主分组固定到指定美国节点，所有对外分组（谷歌／AI／流媒体／TikTok／电报／网飞／油管／苹果／微软／漏网之鱼）全部指向它
- **国内直连**：强制 `rule` 模式，`GeoIP CN → DIRECT`，不浪费流量
- **广告本地拦截**：广告分组设为 `REJECT`，不再把广告送去美国
- **菜单栏**：`[红色风扇] CPU 24% 美国 56.7G`；风扇转速随 CPU 升高而加快，CPU 每秒刷新。美国节点正常时显示绿色，切到非美国节点时显示红色 `非美国`；余量正常为白色，已用 90% 显示橙色、95% 显示红色
- **网络状态与自动切换**：菜单栏每 3 秒按「有线 / ZTE / WiFi」轮流显示。有线固定为绿色，ZTE 固定为橙色，WiFi 固定为红色。有线是 SZNX 电信有线 `en8`，ZTE 是直连路由器 `en7`；有线在线时自动优先走 `en8`，断线后自动切到 ZTE，恢复后自动切回
- **状态稳定**：余量每分钟刷新，菜单详情显示最近刷新时间；优先读 Clash Verge 本地缓存，订阅接口暂时失败也不会丢失美国状态
- **流量提醒**：已用 85% 起发送系统通知，95% 时告急；可选每小时检查
- **自动探测**：首次运行自动识别节点、主分组、对外分组，写入 `~/.config/usnode-lock/config.json`

## 环境要求

- macOS 11+
- [Clash Verge](https://github.com/clash-verge-rev/clash-verge-rev) 正在运行（开启外部控制端口）
- 菜单栏 App 需要 Xcode Command Line Tools：`xcode-select --install`
- Python 3（系统自带 `/usr/bin/python3` 即可）

## 安装

```bash
git clone https://github.com/gitjutang/usnode-lock.git
cd usnode-lock
bash install.sh
```

或下载 zip 解压后：

- 双击 `安装.command`，或
- 终端运行 `bash install.sh`

安装到 `~/Applications/USNodeLock`，完成后：

```bash
open ~/Applications/USNodeLock/美国专线锁定.app   # 锁定一次
open ~/Applications/USNodeLock/流量菜单.app       # 菜单栏常驻
```

需要每小时流量检查：

```bash
bash install.sh --agents
```

自定义安装目录：`bash install.sh --prefix /path/to/dir`

## 使用

```bash
# 命令行
/usr/bin/python3 ~/Applications/USNodeLock/us_node_lock.py            # 锁定 + 看流量
/usr/bin/python3 ~/Applications/USNodeLock/us_node_lock.py --traffic  # 只看流量
/usr/bin/python3 ~/Applications/USNodeLock/us_node_lock.py --json     # 机器可读
/usr/bin/python3 ~/Applications/USNodeLock/us_node_lock.py --init     # 重新探测并写配置
```

## 配置

`~/.config/usnode-lock/config.json`（首次运行自动生成）：

| 字段 | 说明 |
|---|---|
| `node_keyword` | 节点名关键词，例如 `美国AT&T静态家宽-06`；填 `美国` 则从所有美国节点里挑 |
| `prefer_tier` | 同类节点优先项，如 `1.5x`（没有则忽略） |
| `usa_markers` | 判定“是不是美国”的关键词，默认 `["美国","US","United States"]` |
| `main_group` | 主分组名，`null` 自动探测 |
| `foreign_groups` | 需要锁定的对外分组，空数组自动探测 |
| `ad_group` | 广告拦截分组，自动设为 `REJECT` |
| `mode` | 固定为 `rule`（国内直连） |
| `warn_pct` / `urgent_pct` | 提醒阈值，默认 85 / 95 |
| `subscription_url` | 订阅地址；留空则从 Clash Verge 配置读取（需与服务商一致才拿到用量） |

## 流量用量从哪来

订阅响应头里的 `subscription-userinfo`（`upload/download/total/expire`）。如果你的机场不返回这个头，只能显示节点状态，无法显示剩余流量。

## 常见问题

**找不到节点**：改 `node_keyword` 为你订阅里的实际名称，或直接 `--init` 重新探测。

**分组名不一样**：把 `main_group`、`foreign_groups` 改成你订阅里的名字；留空则自动探测。

**用的是 ClashX / Mihomo 而不是 Clash Verge**：把 `subscription_url` 填进配置即可用锁定与查询功能；订阅地址自动读取只支持 Clash Verge。

**菜单栏没出现**：`xcode-select --install` 后重跑 `bash install.sh`。

**订阅更新后分组被重建**：打开一次「美国专线锁定.app」重新锁定即可。

## 卸载

```bash
bash uninstall.sh
```

## License

MIT
