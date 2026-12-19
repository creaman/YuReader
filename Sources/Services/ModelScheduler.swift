import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// All clients including translation share three slots. Background work leaves one free.
actor ModelScheduler {
    static let shared=ModelScheduler()
    @TaskLocal static var interactive=false
    private var running=0
    private var background=0
    private var hosts=[UUID:String]()
    private var waiting=[UUID]()
    private var urgent=[UUID]()
    private var blocked=[String:Date]()
    private var nextStart=Date.distantPast

    private func acquire(_ service:String,_ high:Bool) async throws {
        let id=UUID()
        hosts[id]=service
        if high {urgent.append(id)} else {waiting.append(id)}
        defer {hosts[id]=nil;urgent.removeAll{$0==id};waiting.removeAll{$0==id}}
        while true {
            try Task.checkCancellation()
            let now=Date()
            let ready:(UUID)->Bool = { (self.blocked[self.hosts[$0] ?? ""] ?? .distantPast)<=now }
            if (urgent.first(where:ready) ?? waiting.first(where:ready))==id,running<3,high || background<2,
               now>=nextStart,now >= (blocked[service] ?? .distantPast) {
                running+=1
                if !high {background+=1}
                nextStart=now.addingTimeInterval(0.12)
                return
            }
            try await Task.sleep(nanoseconds:40_000_000)
        }
    }
    private func release(_ high:Bool) {
        running-=1
        if !high {background-=1}
    }
    static func delay(_ header:String?,attempt:Int)->TimeInterval {
        if let header {
            if let seconds=Double(header),seconds.isFinite,seconds>=0 {return max(1,seconds)}
            let formatter=DateFormatter()
            formatter.locale=Locale(identifier:"en_US_POSIX")
            formatter.dateFormat="EEE, dd MMM yyyy HH:mm:ss z"
            if let date=formatter.date(from:header) {return max(1,date.timeIntervalSinceNow)}
        }
        return pow(2,Double(attempt+1))+Double.random(in:0...0.4)
    }

    func request<T>(_ url:URL,operation:() async throws -> (T,URLResponse)) async throws ->(T,URLResponse) {
        let service=url.host ?? url.absoluteString
        let high=Self.interactive
        // Only retry connection errors before delivery. A timeout or broken stream
        // can mean the provider has already processed a billable request.
        for attempt in 0...3 {
            var pause:TimeInterval?
            do {
                try await acquire(service,high)
                defer {release(high)}
                try Task.checkCancellation()
                let result=try await operation()
                guard let http=result.1 as? HTTPURLResponse,
                      [408,429,500,502,503,504].contains(http.statusCode) else {return result}
                let seconds=Self.delay(http.value(forHTTPHeaderField:"Retry-After"),attempt:attempt)
                if http.statusCode==429 || http.statusCode==503 {
                    blocked[service]=max(blocked[service] ?? .distantPast,Date().addingTimeInterval(min(seconds,90)))
                    if attempt==3 || seconds>90 {return result}
                    continue
                }
                guard attempt<3,seconds<=90 else {return result}
                pause=seconds
            } catch let error as URLError {
                try Task.checkCancellation()
                guard attempt<3,[.notConnectedToInternet,.cannotFindHost,.cannotConnectToHost,.dnsLookupFailed].contains(error.code) else {throw error}
            }
            try await Task.sleep(nanoseconds:UInt64((pause ?? Self.delay(nil,attempt:attempt))*1e9))
        }
        throw URLError(.badServerResponse)
    }
}

// A redirect could replay a paper excerpt or image to an unconfigured destination.
final class ModelTransport: NSObject, URLSessionTaskDelegate {
    static func session(_ configuration: URLSessionConfiguration = .ephemeral) -> URLSession {
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        return URLSession(configuration: configuration, delegate: ModelTransport(), delegateQueue: nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
