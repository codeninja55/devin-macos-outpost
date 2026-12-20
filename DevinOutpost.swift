import AppKit
import OSLog
import ServiceManagement

private let capacity = 8
private let logger = Logger(subsystem: "local.devin-outpost", category: "status")
private let home = FileManager.default.homeDirectoryForCurrentUser
private let devin = home.appendingPathComponent(".local/bin/devin")

private struct Outpost: Decodable {
    let api_url: URL
    let outpost_id: String
    let token: String

    static func load() throws -> Outpost {
        let url = home.appendingPathComponent(".devin/worker/outposts_auth.json")
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(Self.self, from: data)
    }

    func queueRequest() -> URLRequest? {
        guard api_url.scheme == "https", api_url.host == "api.devin.ai",
              api_url.port == nil || api_url.port == 443,
              !outpost_id.isEmpty, !token.isEmpty,
              !token.contains(where: { $0.isWhitespace || $0.isNewline })
        else { return nil }

        var url = URLComponents()
        url.scheme = "https"
        url.host = "api.devin.ai"
        url.path = "/opbeta/outposts/devins"
        url.queryItems = [
            URLQueryItem(name: "outpost", value: outpost_id),
            URLQueryItem(name: "limit", value: "100"),
        ]
        guard let endpoint = url.url else { return nil }
        var request = URLRequest(url: endpoint, timeoutInterval: 8)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }
}

private final class RejectRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

private struct Queue: Decodable {
    struct Item: Decodable {
        struct Status: Decodable {
            let phase: String
            let acceptor_id: String?
        }
        let status: Status
    }
    let items: [Item]
    let has_next_page: Bool

    func usage(for id: String?) -> Int? {
        guard let id, !id.isEmpty, !has_next_page else { return nil }
        let slots = Set((1...capacity).map { $0 == 1 ? id : "\(id)-\($0)" })
        let claimed = items.filter { $0.status.phase == "claimed" }
        let owners = claimed.compactMap { $0.status.acceptor_id }
        guard owners.count == claimed.count else { return nil }
        return slots.intersection(owners).count
    }
}

private func queueStatus(_ outpost: Outpost) async -> (status: String, used: Int?) {
    guard let request = outpost.queueRequest() else { return ("Unsupported Outpost configuration", nil) }
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForResource = 8
    let session = URLSession(configuration: configuration, delegate: RejectRedirects(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }

    do {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { return ("Queue unavailable", nil) }
        if http.statusCode == 200, http.mimeType == "application/json" {
            let file = home.appendingPathComponent(".devin/worker/acceptor_id")
            let id = try? String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
            let queue = try? JSONDecoder().decode(Queue.self, from: data)
            return ("Connected", queue?.usage(for: id))
        }
        if http.statusCode == 401 || http.statusCode == 403 { return ("Outpost credentials rejected", nil) }
        return ("Queue unavailable (HTTP \(http.statusCode))", nil)
    } catch {
        return ("Queue unavailable", nil)
    }
}

private func existingWorker() -> Bool? {
    let lookup = Process()
    lookup.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
    lookup.arguments = ["-u", String(getuid()), "-f", "^(.*[/])?devin worker start([[:space:]]|$)"]
    lookup.standardInput = FileHandle.nullDevice
    lookup.standardOutput = FileHandle.nullDevice
    lookup.standardError = FileHandle.nullDevice
    do {
        try lookup.run()
        lookup.waitUntilExit()
        guard lookup.terminationReason == .exit else { return nil }
        switch lookup.terminationStatus {
        case 0: return true
        case 1: return false
        default: return nil
        }
    } catch {
        return nil
    }
}

@MainActor
private final class MenuBar: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private var worker: Process?
    private var timer: Timer?
    private var probe: Task<Void, Never>?
    private var manualStop = false
    private var status = "Starting"
    private var applicationIsQuitting = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        menu.delegate = self
        item.menu = menu
        setStatus("Checking worker")
        start()
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !applicationIsQuitting { start() }
        return false
    }

    private func setStatus(_ value: String, used: Int? = nil) {
        status = value
        let connected = value == "Connected"
        let symbol = connected ? "checkmark.circle.fill" : "circle.dashed"
        item.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Devin Outpost: \(value)")
        item.button?.image?.isTemplate = !connected
        item.button?.contentTintColor = connected ? .systemGreen : nil
        let count = "\(used.map(String.init) ?? "?")/\(capacity)"
        item.button?.imagePosition = .imageLeading
        item.button?.title = connected ? " \(count)" : ""
        item.button?.toolTip = connected ? "Devin Outpost: \(value), \(count) sessions in use" : "Devin Outpost: \(value)"
        logger.info("Status: \(value, privacy: .public)")
    }

    @objc private func start() {
        guard worker == nil else { return }
        manualStop = false

        guard let running = existingWorker() else {
            setStatus("Worker detection unavailable")
            return
        }
        guard !running else {
            setStatus("External worker running")
            return
        }
        guard let outpost = try? Outpost.load(), outpost.queueRequest() != nil else {
            setStatus("Outpost setup required")
            return
        }

        guard FileManager.default.isExecutableFile(atPath: devin.path) else {
            setStatus("Devin CLI unavailable")
            return
        }

        let process = Process()
        process.executableURL = devin
        process.arguments = ["worker", "start", "--concurrency", String(capacity)]
        process.currentDirectoryURL = home
        var environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("DEVIN_") }
        environment["PATH"] = "\(home.path)/.local/bin:/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] exited in
            Task { @MainActor in self?.workerExited(exited) }
        }

        do {
            try process.run()
            worker = process
            setStatus("Connecting")
            refresh()
        } catch {
            setStatus("Worker could not start")
        }
    }

    private func refresh() {
        guard !applicationIsQuitting else { return }
        guard let worker else {
            if status == "Outpost setup required", let outpost = try? Outpost.load(), outpost.queueRequest() != nil {
                start()
            } else if status == "External worker running", existingWorker() == false, !manualStop {
                start()
            }
            return
        }
        guard worker.isRunning, !manualStop, probe == nil else { return }
        guard let outpost = try? Outpost.load() else {
            setStatus("Saved Outpost configuration unavailable")
            return
        }

        probe = Task {
            let result = await queueStatus(outpost)
            guard !Task.isCancelled, self.worker === worker else { return }
            probe = nil
            if worker.isRunning { setStatus(result.status, used: result.used) }
        }
    }

    private func workerExited(_ process: Process) {
        guard worker === process else { return }
        probe?.cancel()
        probe = nil
        worker = nil
        if applicationIsQuitting {
            NSApp.reply(toApplicationShouldTerminate: true)
            return
        }
        setStatus(manualStop ? "Stopped" : "Worker exited (\(process.terminationStatus))")
    }

    @objc private func stop() {
        guard let worker, worker.isRunning, !manualStop else { return }
        let alert = NSAlert()
        alert.messageText = "Stop the Outpost worker?"
        alert.informativeText = "This can interrupt active Devin sessions."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Stop Worker")
        activateForAlert()
        guard alert.runModal() == .alertSecondButtonReturn, worker.isRunning else { return }
        manualStop = true
        probe?.cancel()
        probe = nil
        setStatus("Stopping")
        worker.interrupt()
    }

    @objc private func login() {
        let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        guard let script = Bundle.main.url(forResource: "Devin Login", withExtension: "command") else {
            showLoginLaunchError()
            return
        }
        NSWorkspace.shared.open([script], withApplicationAt: terminal, configuration: .init()) { [weak self] _, error in
            guard error != nil else { return }
            Task { @MainActor in self?.showLoginLaunchError() }
        }
    }

    private func showLoginLaunchError() {
        let alert = NSAlert()
        alert.messageText = "Could not open Devin sign-in in Terminal."
        activateForAlert()
        alert.runModal()
    }

    private func activateForAlert() {
        if #available(macOS 14, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let heading = menu.addItem(withTitle: status, action: nil, keyEquivalent: "")
        heading.isEnabled = false
        menu.addItem(.separator())
        if worker != nil {
            if !manualStop { addMenuItem("Stop Worker…", #selector(stop)) }
        } else if status != "External worker running" {
            addMenuItem("Start Worker", #selector(start))
        }
        if FileManager.default.isExecutableFile(atPath: devin.path) {
            addMenuItem("Log In to Devin…", #selector(login))
        }
        let login = addMenuItem("Open at Login", #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(.separator())
        addMenuItem("Quit Devin Outpost", #selector(quit))
    }

    @discardableResult
    private func addMenuItem(_ title: String, _ action: Selector) -> NSMenuItem {
        let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        entry.target = self
        return entry
    }

    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled: try service.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default: try service.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "macOS could not change Open at Login."
            activateForAlert()
            alert.runModal()
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let worker, worker.isRunning else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Quit Devin Outpost?"
        alert.informativeText = "Quitting stops the worker and can interrupt active Devin sessions."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Quit and Stop Worker")
        activateForAlert()
        guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        guard worker.isRunning else { return .terminateNow }
        applicationIsQuitting = true
        setStatus("Stopping")
        worker.interrupt()
        return .terminateLater
    }
}

@main
private enum DevinOutpost {
    static func main() async {
        if CommandLine.arguments.dropFirst().first == "--check-queue" {
            guard let outpost = try? Outpost.load() else {
                print("Saved Outpost configuration unavailable")
                exit(1)
            }
            let result = await queueStatus(outpost)
            print(result.status)
            if let used = result.used { print("\(used)/\(capacity) sessions in use") }
            exit(result.status == "Connected" ? 0 : 1)
        }

        let app = NSApplication.shared
        let menuBar = MenuBar()
        app.delegate = menuBar
        app.setActivationPolicy(.accessory)
        app.run()
        withExtendedLifetime(menuBar) {}
    }
}
