import Cocoa
import Darwin

final class CPUReader {
    private var previous: host_cpu_load_info_data_t?

    func sample() -> Double {
        var info = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size
        )
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }

        let current = info
        defer { previous = current }
        guard let prev = previous else { return 0 }

        let user = Double(current.cpu_ticks.0 &- prev.cpu_ticks.0)
        let system = Double(current.cpu_ticks.1 &- prev.cpu_ticks.1)
        let idle = Double(current.cpu_ticks.2 &- prev.cpu_ticks.2)
        let nice = Double(current.cpu_ticks.3 &- prev.cpu_ticks.3)
        let total = user + system + idle + nice
        return total > 0 ? (user + system + nice) / total * 100 : 0
    }
}

struct InterfaceLink {
    let connected: Bool
    let ipv4: String?
}

enum FanAnimation {
    static let frameCount = 12
    static let frames: [NSImage] = (0..<frameCount).map { makeFrame($0) }

    private static func makeFrame(_ frame: Int) -> NSImage {
        let phase = Double(frame) / Double(frameCount) * 2 * Double.pi

        let image = NSImage(size: NSSize(width: 26, height: 24), flipped: false) { _ in
            let red = NSColor.systemRed
            let center = NSPoint(x: 13, y: 13.4)
            let radius: CGFloat = 10.1

            // Small stand
            let stem = NSBezierPath()
            stem.move(to: NSPoint(x: center.x, y: 3.2))
            stem.line(to: NSPoint(x: center.x, y: 1.4))
            stem.lineWidth = 1.5
            stem.lineCapStyle = .round
            red.withAlphaComponent(0.8).setStroke()
            stem.stroke()

            let base = NSBezierPath()
            base.move(to: NSPoint(x: center.x - 4.0, y: 1.3))
            base.line(to: NSPoint(x: center.x + 4.0, y: 1.3))
            base.lineWidth = 1.5
            base.lineCapStyle = .round
            red.withAlphaComponent(0.8).setStroke()
            base.stroke()

            // Rotating fan blades
            for index in 0..<4 {
                let blade = NSBezierPath()
                blade.move(to: NSPoint(x: 0, y: 1.8))
                blade.curve(
                    to: NSPoint(x: 0, y: 9.1),
                    controlPoint1: NSPoint(x: 3.9, y: 2.6),
                    controlPoint2: NSPoint(x: 4.7, y: 7.9)
                )
                blade.curve(
                    to: NSPoint(x: 0, y: 1.8),
                    controlPoint1: NSPoint(x: -1.1, y: 7.4),
                    controlPoint2: NSPoint(x: -1.6, y: 4.0)
                )
                var transform = AffineTransform()
                transform.translate(x: center.x, y: center.y)
                transform.rotate(byRadians: phase + Double(index) * Double.pi / 2)
                blade.transform(using: transform)
                red.withAlphaComponent(index.isMultiple(of: 2) ? 0.95 : 0.78).setFill()
                blade.fill()
            }

            // Fan cage
            let cageRect = NSRect(
                x: center.x - radius,
                y: center.y - radius,
                width: radius * 2,
                height: radius * 2
            )
            let cage = NSBezierPath(ovalIn: cageRect)
            cage.lineWidth = 1.15
            red.withAlphaComponent(0.82).setStroke()
            cage.stroke()

            let innerRing = NSBezierPath(ovalIn: cageRect.insetBy(dx: 2.8, dy: 2.8))
            innerRing.lineWidth = 0.65
            red.withAlphaComponent(0.36).setStroke()
            innerRing.stroke()

            // Center hub
            let hubRect = NSRect(x: center.x - 2.0, y: center.y - 2.0, width: 4.0, height: 4.0)
            let hub = NSBezierPath(ovalIn: hubRect)
            red.setFill()
            hub.fill()
            hub.lineWidth = 0.8
            NSColor.white.withAlphaComponent(0.75).setStroke()
            hub.stroke()

            return true
        }
        image.isTemplate = false
        return image
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let statusAutosaveName = "USNodeLock"
    var item: NSStatusItem!
    var timer: Timer?
    var lockItem: NSMenuItem!
    var cpuItem: NSMenuItem!
    var leftItem: NSMenuItem!
    var nodeItem: NSMenuItem!
    var expireItem: NSMenuItem!
    var statusLine: NSMenuItem!
    var busy = false
    var lastLeft: Double?
    var lastPct: Double?
    var lastDays: Double?
    var lastExpire: Double?
    var cpuReader = CPUReader()
    var cpuPercent = 0.0
    var animationTimer: Timer?
    var animationIntervalValue: TimeInterval = 0
    var cpuTimer: Timer?
    var fanFrame = 0
    var nodeKnown = false
    var currentIsUS = false
    var currentTrafficText = ""
    var currentTrafficPct: Double?
    var networkItem: NSMenuItem!
    var networkTimer: Timer?
    var networkLabelTimer: Timer?
    var networkLabelIndex = 0
    var wiredLink = InterfaceLink(connected: false, ipv4: nil)
    var zteLink = InterfaceLink(connected: false, ipv4: nil)
    var wifiLink = InterfaceLink(connected: false, ipv4: nil)
    var defaultNetworkDevice: String?
    var lastNetworkPriority: Bool?

    let wiredDevice = "en8"
    let backupDevice = "en7"
    let wifiDevice = "en0"
    let wiredService = "SZNX LAN 100M"
    let backupService = "直连路由器"

    var scriptPath: String {
        let bundle = Bundle.main.bundleURL
        return bundle.deletingLastPathComponent().appendingPathComponent("us_node_lock.py").path
    }
    let python = "/usr/bin/python3"

    func applicationDidFinishLaunching(_ n: Notification) {
        let defaults = UserDefaults.standard
        let positionKey = "NSStatusItem Preferred Position \(statusAutosaveName)"
        if defaults.object(forKey: positionKey) == nil {
            defaults.set(220, forKey: positionKey)
        }

        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = statusAutosaveName
        item.isVisible = true
        item.button?.title = "…"
        item.button?.image = FanAnimation.frames[0]
        item.button?.imagePosition = .imageLeading
        item.button?.imageScaling = .scaleProportionallyDown
        item.button?.imageHugsTitle = true
        item.button?.toolTip = "CPU · 美国专线状态"

        let menu = NSMenu()
        cpuItem = NSMenuItem(title: "CPU：读取中…", action: nil, keyEquivalent: "")
        cpuItem.isEnabled = false
        menu.addItem(cpuItem)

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

        networkItem = NSMenuItem(title: "网络：检测中…", action: nil, keyEquivalent: "")
        networkItem.isEnabled = false
        menu.addItem(networkItem)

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
        _ = cpuReader.sample()
        cpuTimer = Timer.scheduledTimer(timeInterval: 1.0, target: self, selector: #selector(updateCPU), userInfo: nil, repeats: true)
        restartAnimationTimer(force: true)
        updateNetworkStatus()
        networkTimer = Timer.scheduledTimer(timeInterval: 2.0, target: self, selector: #selector(updateNetworkStatus), userInfo: nil, repeats: true)
        networkLabelTimer = Timer.scheduledTimer(timeInterval: 3.0, target: self, selector: #selector(rotateNetworkLabel), userInfo: nil, repeats: true)
        renderStatusTitle()
    }

    @objc func refreshNow() { refresh() }

    func animationInterval() -> TimeInterval {
        let cpu = min(max(cpuPercent, 0), 100)
        return 0.22 - 0.17 * (cpu / 100)
    }

    func restartAnimationTimer(force: Bool = false) {
        let next = animationInterval()
        if !force, animationTimer?.isValid == true, abs(animationIntervalValue - next) < 0.03 {
            return
        }
        animationTimer?.invalidate()
        animationIntervalValue = next
        animationTimer = Timer.scheduledTimer(
            timeInterval: next,
            target: self,
            selector: #selector(tickAnimation),
            userInfo: nil,
            repeats: true
        )
    }

    @objc func updateCPU() {
        cpuPercent = cpuReader.sample()
        cpuItem.title = String(format: "CPU：%.1f%%（每秒刷新）", cpuPercent)
        restartAnimationTimer()
        renderStatusTitle()
    }

    @objc func tickAnimation() {
        fanFrame = (fanFrame + 1) % FanAnimation.frameCount
        item.button?.image = FanAnimation.frames[fanFrame]
    }

    @objc func rotateNetworkLabel() {
        networkLabelIndex = (networkLabelIndex + 1) % 3
        renderStatusTitle()
    }

    @objc func updateNetworkStatus() {
        wiredLink = interfaceLink(device: wiredDevice)
        zteLink = interfaceLink(device: backupDevice)
        wifiLink = interfaceLink(device: wifiDevice)
        defaultNetworkDevice = defaultInterface()

        let desiredPriority: Bool?
        if wiredLink.connected {
            desiredPriority = true
        } else if zteLink.connected {
            desiredPriority = false
        } else {
            desiredPriority = nil
        }

        if let primaryFirst = desiredPriority,
           lastNetworkPriority != primaryFirst,
           applyNetworkPriority(primaryFirst: primaryFirst) {
            lastNetworkPriority = primaryFirst
        }

        let wiredText = wiredLink.connected
            ? "有线 \(wiredLink.ipv4 ?? "-")"
            : "有线断线"
        let zteText = zteLink.connected
            ? "ZTE \(zteLink.ipv4 ?? "-")"
            : "ZTE 断线"
        let wifiText = wifiLink.connected
            ? "WiFi \(wifiLink.ipv4 ?? "-")"
            : "WiFi 断线"
        let defaultText: String
        switch defaultNetworkDevice {
        case wiredDevice: defaultText = "默认有线"
        case backupDevice: defaultText = "默认 ZTE"
        case wifiDevice: defaultText = "默认 WiFi"
        default: defaultText = "默认未知"
        }
        networkItem.title = "网络：\(wiredText) · \(zteText) · \(wifiText) · \(defaultText)"
        renderStatusTitle()
    }

    func interfaceLink(device: String) -> InterfaceLink {
        let result = runCommand("/sbin/ifconfig", [device])
        let connected = result.output.contains("status: active")
        var ipv4: String?
        for rawLine in result.output.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("inet ") else { continue }
            ipv4 = line.split(separator: " ").dropFirst().first.map(String.init)
            break
        }
        return InterfaceLink(connected: connected && ipv4 != nil, ipv4: ipv4)
    }

    func defaultInterface() -> String? {
        let result = runCommand("/sbin/route", ["-n", "get", "default"])
        for rawLine in result.output.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("interface:") {
                return line.replacingOccurrences(of: "interface:", with: "")
                    .trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    func serviceOrder() -> [String] {
        let result = runCommand("/usr/sbin/networksetup", ["-listnetworkserviceorder"])
        var services: [String] = []
        for rawLine in result.output.split(separator: "\n") {
            let line = String(rawLine)
            guard line.hasPrefix("("), let close = line.firstIndex(of: ")") else { continue }
            let name = line[line.index(after: close)...].trimmingCharacters(in: .whitespaces)
            if !name.isEmpty { services.append(name) }
        }
        return services
    }

    @discardableResult
    func applyNetworkPriority(primaryFirst: Bool) -> Bool {
        let existing = serviceOrder()
        guard existing.contains(wiredService), existing.contains(backupService) else { return false }
        let first = primaryFirst ? wiredService : backupService
        let second = primaryFirst ? backupService : wiredService
        let desired = [first, second] + existing.filter { $0 != first && $0 != second }
        guard desired != existing else { return true }
        let result = runCommand("/usr/sbin/networksetup", ["-ordernetworkservices"] + desired)
        return result.status == 0
    }

    func runCommand(_ path: String, _ arguments: [String]) -> (output: String, status: Int32) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return ("", -1) }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (String(data: data, encoding: .utf8) ?? "", process.terminationStatus)
    }

    @objc func refresh() {
        guard !busy else { return }
        busy = true
        guard let data = run(arguments: ["--json"]),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            nodeKnown = false
            renderStatusTitle()
            leftItem.title = "读取失败（Clash 未运行？）"
            busy = false
            return
        }
        let isUS = (obj["is_us"] as? Bool) ?? false
        let node = (obj["node"] as? String) ?? "未知"
        nodeKnown = true
        nodeItem.title = "节点：" + (isUS ? "美国 ✔" : "非美国 ✘") + "  " + node

        guard (obj["ok"] as? Bool) == true else {
            let msg = (obj["msg"] as? String) ?? "未知"
            statusLine.title = "流量读取失败：" + msg
            if let left = lastLeft {
                setStatus(us: isUS, value: String(format: "%.0fG", left), pct: lastPct)
                leftItem.title = String(format: "上次：剩余 %.1f GB（已用 %.1f%%）", left, lastPct ?? 0)
            } else {
                setStatus(us: isUS, value: "", pct: nil)
                leftItem.title = isUS ? "美国节点正常，订阅用量暂时读取失败" : "当前不是美国节点"
            }
            if let expire = lastExpire, expire > 0, let days = lastDays {
                let df = DateFormatter()
                df.dateFormat = "yyyy-MM-dd"
                expireItem.title = "到期（上次）：\(df.string(from: Date(timeIntervalSince1970: expire)))（\(Int(days)) 天）"
            } else {
                expireItem.title = "到期：暂时无法读取"
            }
            busy = false
            return
        }
        let left = obj["left_gb"] as? Double ?? 0
        let pct = obj["pct"] as? Double ?? 0
        let days = obj["days"] as? Double ?? 0
        let expire = obj["expire"] as? Double ?? 0

        lastLeft = left
        lastPct = pct
        lastDays = days
        lastExpire = expire
        setStatus(us: isUS, value: String(format: "%.0fG", left), pct: pct)
        statusLine.title = String(format: "剩余 %.1f GB（已用 %.1f%%）", left, pct)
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

    func setStatus(us: Bool, value: String, pct: Double?) {
        nodeKnown = true
        currentIsUS = us
        currentTrafficText = value
        currentTrafficPct = pct
        renderStatusTitle()
    }

    func renderStatusTitle() {
        guard let button = item.button else { return }
        let label = NSMutableAttributedString()

        label.append(NSAttributedString(string: String(format: "CPU %.0f%%", cpuPercent), attributes: [
            .foregroundColor: NSColor.white,
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
        ]))

        if nodeKnown {
            label.append(NSAttributedString(string: "\u{2009}"))
            label.append(NSAttributedString(string: currentIsUS ? "美国" : "非美国", attributes: [
                .foregroundColor: currentIsUS ? NSColor.systemGreen : NSColor.systemRed,
                .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
            ]))
            if !currentTrafficText.isEmpty {
                let valueColor: NSColor
                if let pct = currentTrafficPct {
                    valueColor = pct >= 95 ? .systemRed : (pct >= 90 ? .systemOrange : .white)
                } else {
                    valueColor = .white
                }
                label.append(NSAttributedString(string: "\u{2009}" + currentTrafficText, attributes: [
                    .foregroundColor: valueColor,
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
                ]))
            }
        }

        let networkNames = ["有线", "ZTE", "WiFi"]
        let networkDevices = [wiredDevice, backupDevice, wifiDevice]
        let networkLinks = [wiredLink, zteLink, wifiLink]
        let networkIndex = networkLabelIndex % networkNames.count
        let networkLink = networkLinks[networkIndex]
        let networkColor: NSColor
        if !networkLink.connected {
            networkColor = .systemRed
        } else if defaultNetworkDevice == networkDevices[networkIndex] {
            networkColor = .systemGreen
        } else {
            networkColor = NSColor.white.withAlphaComponent(0.55)
        }
        label.append(NSAttributedString(string: "\u{2009}" + networkNames[networkIndex], attributes: [
            .foregroundColor: networkColor,
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
        ]))
        button.attributedTitle = label

        var tip = String(format: "CPU %.0f%%", cpuPercent)
        if nodeKnown {
            tip += currentIsUS ? " · 美国" : " · 非美国"
            if !currentTrafficText.isEmpty {
                tip += " · 剩余 \(currentTrafficText)"
            } else {
                tip += " · 流量暂时读取失败"
            }
        }
        tip += wiredLink.connected ? " · 有线在线" : " · 有线断线"
        tip += zteLink.connected ? " · ZTE 在线" : " · ZTE 断线"
        tip += wifiLink.connected ? " · WiFi 在线" : " · WiFi 断线"
        button.toolTip = tip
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
