import Foundation

@main struct UpdateCheck {
    static func main() async throws {
        func sample(_ tag:String, pre:Bool = false, draft:Bool = false, host:String = "github.com") throws -> AppRelease {
            let data = """
            {"tag_name":"\(tag)","draft":\(draft),"prerelease":\(pre),"assets":[
              {"name":"YuReader.dmg","size":42,"state":"uploaded","browser_download_url":"https://\(host)/creaman/YuReader/releases/download/\(tag)/YuReader.dmg"}]}
            """
            return try JSONDecoder().decode(AppRelease.self, from:Data(data.utf8))
        }
        let next = try sample("v1.10.0")
        precondition((try? next.compare(to:"1.9.9")) == .orderedDescending)
        precondition((try? next.compare(to:"1.10.0")) == .orderedSame)
        precondition((try? next.compare(to:"2.0.0")) == .orderedAscending)
        precondition(next.download != nil && next.body == nil)
        let invalid = try sample("v1.10.0",host:"example.org")
        precondition(invalid.download == nil)
        for bad in try [sample("v1.1.0",pre:true),sample("v1.1.0",draft:true),sample("v1.1.0-beta"),sample("v1..0")] {
            precondition((try? bad.compare(to:"1.0.0")) == nil)
        }
        let missing = try JSONDecoder().decode(AppRelease.self, from:Data(#"{"tag_name":"v1.1.0","draft":false,"prerelease":false,"assets":[]}"#.utf8))
        precondition(missing.download == nil)
        let revised = try sample("v1.0.0-build.100")
        precondition(revised.version == "1.0.0" && revised.download != nil)
        precondition((try? revised.compare(to:"1.0.0",build:99)) == .orderedDescending)
        precondition((try? revised.compare(to:"1.0.0",build:100)) == .orderedSame)
        precondition((try? revised.compare(to:"1.0.0",build:101)) == .orderedAscending)
        precondition((try? revised.compare(to:"1.0.1",build:1)) == .orderedAscending)
        for tag in ["v1.0.0-build.0","v1.0.0-build.100-rc","v1.0.0-build.2-build.3"] {
            precondition((try? sample(tag).compare(to:"1.0.0",build:99)) == nil)
        }
        func message(_ status:Int, _ headers:[String:String] = [:]) -> String {
            let response = HTTPURLResponse(url:AppRelease.history,statusCode:status,httpVersion:nil,headerFields:headers)!
            return AppRelease.failureMessage(AppRelease.ResponseError(response:response))
        }
        precondition(message(429).contains("限流"))
        precondition(message(403,["X-RateLimit-Remaining":"0","X-RateLimit-Reset":String(Int(Date().timeIntervalSince1970)+900)]).contains("后重试"))
        precondition(message(403).contains("HTTP 403"))
        precondition(message(503).contains("HTTP 503"))
        precondition(AppRelease.failureMessage(URLError(.timedOut)).contains(URLError(.timedOut).localizedDescription))
        precondition(AppRelease.failureMessage(URLError(.cannotParseResponse)).contains("无法解析"))
        print("PASS update fixtures")
        if CommandLine.arguments.contains("--live") {
            let live = try await AppRelease.latest()
            _ = try live.compare(to:"1.0.0")
            precondition(live.download != nil && live.body?.isEmpty == false)
            print("PASS",live.version,live.download!,live.body!.count)
        }
    }
}
