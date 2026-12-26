#!/bin/bash
# Sourced by installer-windows.sh. Dependencies are private to build/installers.
# Check release digests before unpacking. No host-wide dotnet or Homebrew setup.
fetch() {
    local name="$1" bits="$2" digest="$3" url="$4"
    shift 4
    if [[ ! -f "$I/$name" ]]; then
        curl -fsSL --retry 2 "$@" "$url" -o "$I/$name.part"
        mv "$I/$name.part" "$I/$name"
    fi
    echo "$digest  $I/$name" | shasum -a "$bits" -c -
}
nuget() {
    local id="$1" ver="$2" digest="$3"
    fetch "$id.zip" 256 "$digest" "https://api.nuget.org/v3-flatcontainer/$id/$ver/$id.$ver.nupkg"
    unzip -qo "$I/$id.zip" -d "$I/$id"
}
bottle() {
    local name="$1" path="$2" digest="$3" file="$4"
    fetch "$file" 256 "$digest" "https://ghcr.io/v2/homebrew/core/$name/blobs/sha256:$digest" -H 'Authorization: Bearer QQ=='
    if [[ ! -x "$I/$path" ]]; then tar -C "$I" -xzf "$I/$file"; fi
}
fetch sdk.tgz 512 c2930ce6363417165142e5610992df1430b1cf93f4b5ac31027da611a6bc089a73e7062eed0200be3e4a32db893a92c86fc27816a53521e5b041aafba0aa1215 \
    https://builds.dotnet.microsoft.com/dotnet/Sdk/8.0.428/dotnet-sdk-8.0.428-osx-arm64.tar.gz
if [[ ! -x "$I/dotnet/dotnet" ]]; then
    mkdir -p "$I/dotnet"
    tar -C "$I/dotnet" -xzf "$I/sdk.tgz"
fi
nuget microsoft.netframework.referenceassemblies.net48 1.0.3 8a7e348538e7eb91351696911689f49e3d4f63f8bab517432bbe159b8b1104a2
nuget microsoft.web.webview2 1.0.4402.50 ce932a5fc2e49a050839434eec3d31f8ff0b7cb8e2ffcc79cb541b256f4b1f2b
bottle makensis makensis/3.13/bin/makensis e7c507dc02c50a630db44948fc68ff4dea7c2bae64592d96d134952c2624ddc1 nsis.tar.gz
bottle sevenzip sevenzip/26.06_1/libexec/7zz 634f2c2ddeb348c0ed2780aa584ac3ee8d95b587f8abcc47ec5adec4860b733a sevenzip.tar.gz
