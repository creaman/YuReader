import Foundation
import SwiftUI

@MainActor final class UpdateChecker: ObservableObject {
    @Published private(set) var isChecking = false
    @Published private(set) var status = ""
    @Published private(set) var latestVersion: String?
    @Published private(set) var releaseURL: URL?

    private struct Release: Decodable {
        let tagName: String
        let htmlURL: URL
        let draft: Bool
        let prerelease: Bool

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case htmlURL = "html_url"
            case draft, prerelease
        }
    }

    private var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    func check() {
        guard !isChecking else { return }
        isChecking = true
        status = "正在检查更新…"
        latestVersion = nil
        releaseURL = nil
        Task {
            defer { isChecking = false }
            do {
                let endpoint = URL(string: "https://api.github.com/repos/creaman/YuReader/releases/latest")!
                var request = URLRequest(url: endpoint)
                request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                request.setValue("YuReader/\(currentVersion)", forHTTPHeaderField: "User-Agent")
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                    throw URLError(.badServerResponse)
                }
                let release = try JSONDecoder().decode(Release.self, from: data)
                guard !release.draft, !release.prerelease else {
                    status = "当前没有可用的正式更新。"
                    return
                }
                let version = release.tagName.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
                latestVersion = version
                releaseURL = release.htmlURL
                if isNewer(version, than: currentVersion) {
                    status = "发现新版本 (version)"
                } else {
                    status = "当前已是最新版本。"
                    latestVersion = nil
                    releaseURL = nil
                }
            } catch is CancellationError {
                status = "检查已取消。"
            } catch {
                status = "检查更新失败，请稍后重试。"
            }
        }
    }

    private func isNewer(_ candidate: String, than current: String) -> Bool {
        let lhs = candidate.split(separator: ".").map { Int($0) ?? 0 }
        let rhs = current.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0..<max(lhs.count, rhs.count) {
            let left = index < lhs.count ? lhs[index] : 0
            let right = index < rhs.count ? rhs[index] : 0
            if left != right { return left > right }
        }
        return false
    }
}
