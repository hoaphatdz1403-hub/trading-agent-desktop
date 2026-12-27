#!/bin/bash
# Cross-build an x64 Windows 11 app on an Apple silicon Mac, without user data.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "$(uname -sm)" == "Darwin arm64" ]]
if (( $# > 1 )) || [[ $# == 1 && "$1" != "--prepare-signing" ]]; then
    echo "Usage: $0 [--prepare-signing]" >&2
    exit 2
fi
I="$PWD/build/installers"
OUT="$PWD/dist/TradingAgent-0.4.6-Windows11-x64-Setup.exe"
mkdir -p "$I" "$PWD/dist"
export DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1 DOTNET_CLI_HOME="$I"
source scripts/windows-tools.sh
stage=$(mktemp -d "$I/stage.XXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/win"
mkdir -p "$app/runtimes/win-x64/native"
R="$I/microsoft.netframework.referenceassemblies.net48/build/.NETFramework/v4.8"
W="$I/microsoft.web.webview2"
export NSISDIR="$I/makensis/3.13/share/nsis"
seven="$I/sevenzip/26.06_1/libexec/7zz"
sips -s format png -z 256 256 TradingAgent/TradingAgent.icns --out "$stage/icon.png" >/dev/null
python3 - "$stage" <<'PY'
import pathlib, struct, sys
p = pathlib.Path(sys.argv[1])
data = (p/'icon.png').read_bytes()
assert struct.unpack('>II',data[16:24]) == (256,256)
(p/'TradingAgent.ico').write_bytes(struct.pack('<HHHBBBBHHII',0,1,1,0,0,0,0,1,32,len(data),22)+data)
PY
refs=()
for f in mscorlib System System.Core System.Drawing System.Windows.Forms System.Net.Http System.Security System.Web.Extensions System.IO.Compression System.IO.Compression.FileSystem System.Xml System.Web System.Data; do
    refs+=("-r:$R/$f.dll")
done
for f in Core WinForms; do
    lib="$W/lib/net462/Microsoft.Web.WebView2.$f.dll"
    refs+=("-r:$lib")
    cp "$lib" "$app/"
done
cp "$W/runtimes/win-x64/native/WebView2Loader.dll" "$app/runtimes/win-x64/native/"
cp "$W/LICENSE.txt" "$W/NOTICE.txt" TradingAgent/MoexRoot.crt "$app/"
root="$PWD"
nsis_args=("-WX" "-V3")
if [[ ${1:-} == --prepare-signing ]]; then
    # Reproduce only the reviewed v0.4.5 Windows client, never newer sources
    # under a pinned old build number.
    echo "b931f32c2b41315daf952f9decaf515da8a9d5498cd30f857d2081bd5b39dd21  release/TradingAgent-source.zip" | shasum -a 256 -c -
    unzip -qo release/TradingAgent-source.zip 'TradingAgentDesktop/Windows/*' -d "$stage/old"
    cd "$stage/old/TradingAgentDesktop"
    nsis_args+=("-DLEGACY_045")
else
    cp LICENSE "$app/LICENSE-TradingAgent.txt"
    cp THIRD_PARTY_NOTICES.md "$app/"
    # Unicode NSIS uses the BOM to identify a UTF-8 license page.
    { printf '\357\273\277'; cat PRIVACY.md; } > "$app/PRIVACY.md"
fi
files=()
for f in index.html styles.css app.js engine.js host.js market.js public.js almanac.js broker.js office.js quality.js xsearch.js; do
    files+=("-resource:Windows/ui/$f,ui.$f")
done
"$I/dotnet/dotnet" "$I/dotnet/sdk/8.0.428/Roslyn/bincore/csc.dll" \
    -nologo -noconfig -nostdlib+ -target:winexe -platform:x64 -optimize+ -deterministic+ -langversion:latest -warnaserror+ \
    -out:"$app/TradingAgent.exe" -win32manifest:Windows/TradingAgent.manifest -win32icon:"$stage/TradingAgent.ico" \
    "${refs[@]}" "${files[@]}" Windows/*.cs
"$I/makensis/3.13/bin/makensis" "${nsis_args[@]}" "-DAPPDIR=$app" "-DOUTPUT=$stage/TradingAgent.exe" "-DAPPICON=$stage/TradingAgent.ico" "$root/Packaging/Windows/Setup.nsi"
"$seven" t "$stage/TradingAgent.exe" >/dev/null
"$seven" x -y -o"$stage/check" "$stage/TradingAgent.exe" >/dev/null
python3 - "$app" "$stage/check" <<'PY'
from pathlib import Path
import sys
app, check = map(Path,sys.argv[1:])
for f in app.rglob('*'):
    if f.is_file():
        assert f.read_bytes()==(check/f.relative_to(app)).read_bytes(), f
exe=(check/'TradingAgent.exe').read_bytes()
assert exe[:2]==b'MZ' and (check/'Uninstall.exe').is_file()
for f in Path('Windows/ui').glob('*'):
    if f.suffix in {'.js','.html','.css'}:
        assert f.read_bytes() in exe, f
print('Installer payload, uninstaller and embedded UI verified')
PY
cd "$root"
file "$app/TradingAgent.exe"
if [[ ${1:-} == --prepare-signing ]]; then
    # This signing path targets the already reviewed v0.4.5 payload only.
    echo "337f42639b4e39b0d5063ebfb63620388bc3e0e9bbebc20566af0440b39b25a7  release/TradingAgent-0.4.5-Windows11-x64-Setup.exe" | shasum -a 256 -c -
    "$seven" x -y -o"$stage/published" release/TradingAgent-0.4.5-Windows11-x64-Setup.exe >/dev/null
    for f in "$app"/* "$app"/runtimes/win-x64/native/*.dll; do
        [[ -f "$f" ]] || continue
        cmp "$f" "$stage/published/${f#"$app"/}"
    done
    # Transport only the validated payload and icon. The Windows signer uses the
    # build scripts in its own trusted checkout, never scripts from the archive.
    input="$PWD/build/TradingAgent-Windows-signing-input.zip"
    (cd "$stage" && zip -Xqr signing-input.zip win TradingAgent.ico)
    mv "$stage/signing-input.zip" "$input"
    shasum -a 256 "$input"
    exit 0
fi
mv "$stage/TradingAgent.exe" "$OUT"
echo "$OUT"
