import SwiftUI

struct AppRelease: Decodable {
    struct Asset: Decodable {
        let name, state: String
        let size: Int
        let browser_download_url: String
        let digest: String?
    }
    let tag_name: String
    let draft, prerelease: Bool
    let body: String?
    let assets: [Asset]

    static let history = URL(string:"https://github.com/creaman/YuReader/releases")!
    private var parts: [String] {
        let tag = tag_name.hasPrefix("v") ? String(tag_name.dropFirst()) : tag_name
        return tag.components(separatedBy:"-build.")
    }
    var version: String { parts[0] }
    var displayVersion: String { parts.count == 2 ? "\(version) · Build \(parts[1])" : version }
    var page: URL { Self.history.appendingPathComponent("tag").appendingPathComponent(tag_name) }
    var download: URL? {
        let url = Self.history.appendingPathComponent("download").appendingPathComponent(tag_name).appendingPathComponent("YuReader.dmg")
        return assets.contains {
            $0.name == "YuReader.dmg" && $0.state == "uploaded" && $0.size > 0 &&
            $0.browser_download_url == url.absoluteString
        } ? url : nil
    }

    func compare(to installed: String, build: Int? = nil) throws -> ComparisonResult {
        func numbers(_ text: String) -> [Int]? {
            let parts = text.split(separator:".", omittingEmptySubsequences:false)
            let values = parts.compactMap { Int($0) }
            guard parts.count == 3, values.count == 3, values.allSatisfy({ $0 >= 0 }),
                  values.map(String.init).joined(separator:".") == text else { return nil }
            return values
        }
        guard !draft, !prerelease, let remote = numbers(version), let local = numbers(installed) else {
            throw URLError(.cannotParseResponse)
        }
        if parts.count > 1 {
            guard parts.count == 2, let number = Int(parts[1]), number > 0, String(number) == parts[1] else {
                throw URLError(.cannotParseResponse)
            }
            if remote == local, let build, number != build {
                return number > build ? .orderedDescending : .orderedAscending
            }
        }
        if remote == local { return .orderedSame }
        return remote.lexicographicallyPrecedes(local) ? .orderedAscending : .orderedDescending
    }

    struct ResponseError: LocalizedError {
        let response: HTTPURLResponse
        var errorDescription: String? {
            let code = response.statusCode
            if code == 429 || (code == 403 && (response.value(forHTTPHeaderField:"X-RateLimit-Remaining") == "0" || response.value(forHTTPHeaderField:"Retry-After") != nil)) {
                if let value = response.value(forHTTPHeaderField:"X-RateLimit-Reset"), let seconds = TimeInterval(value),
                   seconds > Date().timeIntervalSince1970, seconds < Date().timeIntervalSince1970 + 86400 {
                    let time = Date(timeIntervalSince1970:seconds).formatted(date:.omitted,time:.shortened)
                    return "GitHub 请求已限流，请在 \(time) 后重试，或查看历史版本。"
                }
                return "GitHub 请求已限流，请稍后重试或查看历史版本。"
            }
            return "GitHub 更新接口返回 HTTP \(code)，请稍后重试或查看历史版本。"
        }
    }

    static func failureMessage(_ error: Error) -> String {
        if error is DecodingError || (error as? URLError)?.code == .cannotParseResponse {
            return "无法解析 GitHub 版本信息，请查看历史版本。"
        }
        if let http = error as? ResponseError { return http.localizedDescription }
        return "检查失败：\(error.localizedDescription)"
    }

    static func latest() async throws -> AppRelease {
        let endpoint = URL(string:"https://api.github.com/repos/creaman/YuReader/releases/latest")!
        var request = URLRequest(url:endpoint, cachePolicy:.reloadIgnoringLocalCacheData, timeoutInterval:15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField:"Accept")
        request.setValue("YuReader", forHTTPHeaderField:"User-Agent")
        let session = URLSession(configuration:.ephemeral)
        defer { session.invalidateAndCancel() }
        let (data,response) = try await session.data(for:request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        guard http.statusCode == 200 else { throw ResponseError(response:http) }
        return try JSONDecoder().decode(Self.self, from:data)
    }
}

@MainActor final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()
    @Published var showAbout = false
    @Published var expanded = false
    @Published private(set) var isChecking = false
    @Published private(set) var status = "手动检查 GitHub 上的最新正式版。"
    @Published private(set) var release: AppRelease?
    @Published private(set) var newer = false

    func check() {
        guard !busy else { return }
        isChecking = true
        status = "正在检查更新…"
        release = nil
        phase = .idle
        received = 0
        newer = false
        Task {
            defer { isChecking = false }
            do {
                let latest = try await AppRelease.latest()
                let current = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? ""
                let build = Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String
                switch try latest.compare(to:current, build:build.flatMap(Int.init)) {
                case .orderedDescending:
                    newer = true
                    status = "发现新版本 \(latest.displayVersion)"
                case .orderedSame: status = "已是最新正式版。"
                case .orderedAscending: status = "当前版本高于最新正式版。"
                }
                expanded = newer
                release = latest
                if let package {
                    received=package.saved
                    if received>0 {phase = .paused; status = received==package.size ? "已下载，等待校验。":"下载已暂停。"}
                }
            } catch {
                status = AppRelease.failureMessage(error)
            }
        }
    }

    enum Phase { case idle, downloading, stopping, paused, verifying, ready, failed }
    @Published private(set) var phase:Phase = .idle
    @Published private(set) var received=0
    private var worker:Task<Void,Never>?
    var busy:Bool {isChecking || phase == .downloading || phase == .stopping || phase == .verifying}
    var package:UpdatePackage? {
        guard newer,let release else {return nil}
        return UpdatePackage(release,directory:Library.updates)
    }

    func clearProgress() {
        guard !busy,let release,newer else {return}
        received=0
        phase = .idle
        status="发现新版本 \(release.displayVersion)"
    }

    func pause() {
        guard phase == .downloading else {return}
        phase = .stopping
        status="正在暂停…"
        worker?.cancel()
    }

    func install(blocked: @escaping @MainActor () -> String?) {
        guard !busy, phase == .ready, let package, let release else { return }
        if let reason = blocked() { status = reason; return }
        guard AppDialog.confirm("退出柚读并安装更新？", "请先保存工作。打开安装磁盘后，将柚读拖入「应用程序」并选择「替换」。",
                                subtitle:"柚读 " + release.displayVersion,action:"退出并安装",destructive:false) else { return }
        phase = .verifying
        status = "正在校验并打开安装磁盘…"
        worker = Task {
            defer { worker = nil }
            do {
                let volume = try await UpdateInstallation.prepare(package,release:release)
                phase = .ready
                if let reason = blocked() { status = reason; return }
                guard NSWorkspace.shared.open(volume) else {
                    status = "无法打开安装磁盘，请在访达中查看安装包。"
                    return
                }
                if let reason = blocked() { status = reason; return }
                status = "安装磁盘已打开。"
                NSApp.terminate(nil)
            } catch {
                received = package.saved
                phase = .failed
                status = error.localizedDescription
            }
        }
    }

    func download() {
        guard !busy,let package else {return}
        let verifying=package.saved==package.size
        phase=verifying ? .verifying:.downloading
        status=verifying ? "正在校验安装包…":"正在下载更新…"
        worker=Task { [self] in
            defer {worker=nil}
            do {
                try await package.fetch { [weak self] value in
                    await self?.progress(value)
                }
                try Task.checkCancellation()
                phase = .verifying
                status="正在校验安装包…"
                _ = try await package.verify()
                received = package.size
                phase = .ready
                status="安装包已通过校验。"
            } catch {
                received=package.saved
                if Task.isCancelled {
                    phase = .paused
                    status="下载已暂停。"
                } else {
                    phase = .failed
                    status=error.localizedDescription
                }
            }
        }
    }

    private func progress(_ value:Int) {received=value}
}
