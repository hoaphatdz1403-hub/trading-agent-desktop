#!/bin/bash
# Loopback-only TLS test. The temporary certificate is never installed.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
dir="$(mktemp -d "$PWD/build/reuse.XXXXXX")"
trap 'if [[ -n "${server:-}" ]]; then kill "$server" 2>/dev/null || true; wait "$server" 2>/dev/null || true; fi; rm -rf "$dir"' EXIT
cat > "$dir/config" <<'CONF'
[req]
distinguished_name=subject
x509_extensions = v3
prompt=no
[subject]
CN=localhost
[v3]
subjectAltName=DNS:localhost
basicConstraints=critical,CA:TRUE
keyUsage=digitalSignature,keyEncipherment,keyCertSign
extendedKeyUsage=serverAuth
CONF
openssl req -newkey rsa:2048 -x509 -nodes -keyout "$dir/local.key" -out "$dir/local.crt" -days 1 -config "$dir/config" 2>"$dir/openssl.log"
cat > "$dir/loop.py" <<'PY'
import ssl, http.server, pathlib, sys
d=pathlib.Path(sys.argv[1])
class Handler(http.server.BaseHTTPRequestHandler):
 protocol_version="HTTP/1.1"
 def do_GET(self):
  b=b'{"ok":true}'
  self.send_response(200)
  self.send_header("Content-Type","application/json")
  self.send_header('Content-Length',str(len(b)))
  self.end_headers()
  self.wfile.write(b)
  with (d/'connections').open('a') as f:print(self.client_address[1],self.path,file=f)
s=http.server.ThreadingHTTPServer(('127.0.0.1',0),Handler)
context=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain(str(d/'local.crt'),str(d/'local.key'))
s.socket=context.wrap_socket(s.socket,server_side=True)
(d/'port').write_text(str(s.server_port))
s.serve_forever()
PY
python3 "$dir/loop.py" "$dir" >"$dir/server.log" 2>&1 &
server=$!
cp TradingAgent/Data/MoexHTTPClient.swift "$dir/Test.swift"
cat >> "$dir/Test.swift" <<'SWIFT'
@main
struct CheckDirect {
    static func main() async throws {
        let session = DirectISS()
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let port = CommandLine.arguments[2]
        for i in 1...5 {
            let url = URL(string: "https://localhost:\(port)/iss/\(i)")!
            let t = try await session.read(url:url,root:root,timeout:6)
            print("request", i, "status", t.status, String(decoding: t.bytes, as: UTF8.self))
            guard t.status == 0, String(decoding:t.bytes,as:UTF8.self) == "{\"ok\":true}200" else { exit(1) }
        }
        let badURL = URL(string: "https://127.0.0.1:\(port)/iss/novalidname")!
        let bad = try await session.read(url:badURL,root:root,timeout:4)
        print("wrong host", bad.status)
        guard bad.status == 60 else { exit(2) }
        let untrusted = try await DirectISS().read(url:URL(string: "https://localhost:\(port)/iss/noanchor")!,
                                root:URL(fileURLWithPath:"TradingAgent/MoexRoot.crt"),timeout:4)
        print("untrusted certificate", untrusted.status)
        guard untrusted.status == 60 else { exit(3) }
    }
}
SWIFT
xcrun swiftc -I TradingAgent/ISSConnection -parse-as-library -swift-version 5 -warnings-as-errors -target arm64-apple-macosx14.0 "$dir/Test.swift" TradingAgent/Data/HTTPClient.swift -o "$dir/Test"
"$dir/Test" "$dir/local.crt" "$(cat "$dir/port")"
cat "$dir/connections"
[[ $(cut -d' ' -f1 "$dir/connections"|sort -u|wc -l) -eq 1 ]]
