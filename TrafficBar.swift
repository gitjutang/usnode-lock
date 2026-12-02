import Cocoa

final class AppDelegate: NSObject, NSApplicationDelegate {
    var item: NSStatusItem!
    var timer: Timer?
    var lockItem: NSMenuItem!
    var leftItem: NSMenuItem!
    var nodeItem: NSMenuItem!
    var expireItem: NSMenuItem!
    var statusLine: NSMenuItem!
    var busy = false

    var scriptPath: String {
        let bundle = Bundle.main.bundleURL
        return bundle.deletingLastPathComponent().appendingPathComponent("us_node_lock.py").path
    }
    let python = "/usr/bin/python3"

    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "…"

        let menu = NSMenu()
        statusLine = NSMenuItem(title: "读取中…", action: nil, keyEquivalent: "")
        statusLine.isEnabled = false
        menu.addItem(statusLine)

        leftItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        leftItem.isEnabled = false
        menu.addItem(leftItem)

        nodeItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        nodeItem.isEnabled = false
        menu.addItem(nodeItem)

        expireItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        expireItem.isEnabled = false
        menu.addItem(expireItem)

        menu.addItem(NSMenuItem.separator())

        lockItem = NSMenuItem(title: "重新锁定美国专线", action: #selector(relock), keyEquivalent: "l")
        lockItem.target = self
        menu.addItem(lockItem)

        let refreshItem = NSMenuItem(title: "立即刷新", action: #selector(refreshNow), keyEquivalent: "r")
        refreshItem.target = self
        menu.addItem(refreshItem)

        let openDir = NSMenuItem(title: "打开所在文件夹", action: #selector(openFolder), keyEquivalent: "")
        openDir.target = self
        menu.addItem(openDir)

        menu.addItem(NSMenuItem.separator())
        let quit = NSMenuItem(title: "退出", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)

        item.menu = menu

        refresh()
        timer = Timer.scheduledTimer(timeInterval: 600, target: self, selector: #selector(refreshNow), userInfo: nil, repeats: true)
    }

    @objc func refreshNow() { refresh() }

    @objc func refresh() {
        guard !busy else { return }
        busy = true
        guard let data = run(arguments: ["--json"]),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            setTitle("—", color: .secondaryLabelColor)
            leftItem.title = "读取失败（Clash 未运行？）"
            busy = false
            return
        }
        guard (obj["ok"] as? Bool) == true else {
            setTitle("—", color: .secondaryLabelColor)
            leftItem.title = "流量：" + ((obj["msg"] as? String) ?? "未知")
            busy = false
            return
        }
        let left = obj["left_gb"] as? Double ?? 0
        let pct = obj["pct"] as? Double ?? 0
        let days = obj["days"] as? Double ?? 0
        let expire = obj["expire"] as? Double ?? 0
        let isUS = (obj["is_us"] as? Bool) ?? false
        let node = (obj["node"] as? String) ?? "未知"

        let color: NSColor = !isUS ? .systemRed
            : (pct >= 95 ? .systemRed : (pct >= 85 ? .systemOrange : .systemGreen))
        setTitle(us: isUS, value: String(format: "%.0fG", left), color: color)
        statusLine.title = String(format: "剩余 %.1f GB（已用 %.1f%%）", left, pct)
        nodeItem.title = "节点：" + (isUS ? "美国 ✔" : "非美国 ✘") + "  " + node
        if expire > 0 {
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd"
            let date = Date(timeIntervalSince1970: expire)
            expireItem.title = "到期：\(df.string(from: date))（\(Int(days)) 天）"
        } else {
            expireItem.title = "到期：未知"
        }
        leftItem.title = pct >= 95 ? "⚠️ 流量即将用尽" : (pct >= 85 ? "⚠️ 流量偏低" : "流量正常")
        busy = false
    }

    func setTitle(_ text: String, color: NSColor) {
        guard let button = item.button else { return }
        button.attributedTitle = NSAttributedString(string: text, attributes: [
            .foregroundColor: color,
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
        ])
    }

    func setTitle(us: Bool, value: String, color: NSColor) {
        guard let button = item.button else { return }
        let label = NSMutableAttributedString()
        label.append(NSAttributedString(string: us ? "美国" : "非美国", attributes: [
            .foregroundColor: us ? NSColor.systemGreen : NSColor.systemRed,
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
        ]))
        label.append(NSAttributedString(string: " " + value, attributes: [
            .foregroundColor: color,
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
        ]))
        button.attributedTitle = label
    }

    func run(arguments: [String]) -> Data? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: python)
        p.arguments = [scriptPath] + arguments
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        do { try p.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return data
    }

    @objc func relock() {
        busy = true
        let data = run(arguments: []) ?? Data()
        busy = false
        let text = String(data: data, encoding: .utf8) ?? "锁定失败"
        let alert = NSAlert()
        alert.messageText = "美国专线锁定"
        alert.informativeText = text
        alert.alertStyle = .informational
        alert.addButton(withTitle: "好")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
        refresh()
    }

    @objc func openFolder() {
        let dir = (scriptPath as NSString).deletingLastPathComponent
        NSWorkspace.shared.open(URL(fileURLWithPath: dir))
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
