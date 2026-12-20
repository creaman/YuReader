#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
sed 's/@main struct YuReaderApp/struct YuReaderApp/' Sources/App/App.swift > "$work/App.swift"
export TEST_LIBRARY="$work/library"
sed -e 's@static let root = .*@static let root = URL(fileURLWithPath:ProcessInfo.processInfo.environment["TEST_LIBRARY"]!)@' \
    -e 's@static let logs = .*@static let logs = root.appendingPathComponent("Logs")@' Sources/Library/Storage.swift > "$work/Storage.swift"
sources=()
for file in Sources/*/*.swift; do
    [[ $file == Sources/App/App.swift || $file == Sources/Library/Storage.swift ]] || sources+=("$file")
done
swiftc -parse-as-library -swift-version 5 -whole-module-optimization -Onone -module-cache-path "$work/cache" -target arm64-apple-macos14.0 "${sources[@]}" "$work/App.swift" "$work/Storage.swift" Tests/TransportTests.swift -o "$work/check"
node - "$work/check" <<'NODE'
const http = require('node:http')
let count = 0, failures = 0
const server = http.createServer((req, res) => {
    const route = req.url.split('/')[1]
    if (route === 'audit') return res.end(count + '/' + failures)
    if (route === 'protocol') {
        if (req.headers.authorization !== 'Bearer sentinel') return res.writeHead(401).end()
        if (req.url === '/protocol/models' && req.method === 'GET')
            return res.end(JSON.stringify({data:[{id:'b'},{id:'a'},{id:'b'}]}))
        let input = ''
        req.on('data', chunk => input += chunk)
        req.on('end', () => {
            const body = JSON.parse(input)
            const modern = ['gpt-6.3-astra','qwen4-max'].includes(body.model)
            const limit = modern ? body.max_completion_tokens : body.max_tokens
            if (!limit || (modern ? body.max_tokens : body.max_completion_tokens) ||
                'temperature' in body || 'thinking' in body || 'enable_thinking' in body ||
                (!body.stream && body.response_format?.type !== 'json_object'))
                return res.writeHead(400).end('bad protocol')
            if (body.stream) return res.end('data: {"choices":[{"delta":{"role":"assistant"}}]}\n\ndata: {"choices":[{"delta":{"content":"o"}}]}\n\ndata: {"choices":[{"delta":{"content":"k"}}]}\n\ndata: [DONE]\n\n')
            res.end(JSON.stringify({choices:[{message:{content:'{}'}}]}))
        })
        return
    }
    if (route === 'sse') return res.end('data: {"error":{"message":"upstream SSE failure"}}\n\n')
    if (route.startsWith('error-')) {
        res.writeHead(Number(route.slice(6)), {'Retry-After':'120'})
        return res.end(JSON.stringify({error:{message:'vendor error / 原始错误 sentinel'}}))
    }
    count++
    if (route === 'trap' || req.method !== 'POST' || req.headers.authorization !== 'Bearer sentinel' || req.headers.cookie) failures++
    let body = ''
    req.on('data', part => body += part)
    req.on('end', () => {
        res.setHeader('Set-Cookie', 'persist=1; Path=/')
        if (route !== 'direct') {
            res.writeHead(Number(route) || 400, {Location:'/trap'})
            return res.end(JSON.stringify({error:{code:'sentinel'}}))
        }
        if (JSON.parse(body).stream) return res.end('data: {"choices":[{"delta":{"content":"ok"}}]}\n\ndata: [DONE]\n\n')
        res.end(JSON.stringify({data:[{index:0,embedding:[0,1]}],choices:[{message:{content:'ok'}}]}))
    })
})
server.listen(0,'127.0.0.1', () => {
    const child = require('node:child_process').spawn(process.argv[2], ['http://127.0.0.1:'+server.address().port], {stdio:'inherit',timeout:60000})
    child.on('exit', code => {process.exitCode = code ?? 1; server.close()})
})
NODE
