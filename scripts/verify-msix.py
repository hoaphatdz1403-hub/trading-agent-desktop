"""Independently check an unsigned Trading Agent MSIX, without running its contents."""
import argparse
from base64 import b64decode
from hashlib import sha256
from pathlib import Path
from xml.etree import ElementTree as ET
from zipfile import ZipFile

PAYLOAD = {
    'AppxManifest.xml', 'TradingAgent.exe', 'MoexRoot.crt',
    'Microsoft.Web.WebView2.Core.dll', 'Microsoft.Web.WebView2.WinForms.dll',
    'runtimes/win-x64/native/WebView2Loader.dll',
    'LICENSE.txt', 'NOTICE.txt', 'LICENSE-TradingAgent.txt', 'THIRD_PARTY_NOTICES.md', 'PRIVACY.md',
    'Assets/Square44x44Logo.png', 'Assets/Square44x44Logo.targetsize-44_altform-unplated.png',
    'Assets/Square150x150Logo.png', 'Assets/StoreLogo.png',
}
FOOTPRINT = {'AppxBlockMap.xml', '[Content_Types].xml'}
DEV_OID = '311729368913984317654407730594956997722'


def require(condition, message):
    if not condition:
        raise ValueError(message)


def verify(path, mode, standalone=None, manifest=None):
    with ZipFile(path) as z:
        files = z.namelist()
        require(len(files) == len(set(files)) and set(files) == PAYLOAD | FOOTPRINT, 'Unexpected package content')
        require(sum(f.file_size for f in z.infolist()) < 32 * 1024**2, 'Unexpected package size')
        require(z.testzip() is None, 'Package CRC mismatch')
        block_map = ET.fromstring(z.read('AppxBlockMap.xml'))
        require(block_map.get('HashMethod') == 'http://www.w3.org/2001/04/xmlenc#sha256', 'Expected SHA-256')
        seen = set()
        count = 0
        for entry in block_map.findall('{*}File'):
            name = entry.attrib['Name'].replace('\\', '/')
            require(name in PAYLOAD and name not in seen, 'Unexpected block map entry')
            seen.add(name)
            data = z.read(name)
            require(len(data) == int(entry.attrib['Size']), 'Size mismatch for ' + name)
            blocks = entry.findall('{*}Block')
            require(len(blocks) == (len(data) + 65535) // 65536, 'Wrong number of blocks for ' + name)
            for i, block in enumerate(blocks):
                digest = sha256(data[i * 65536:(i + 1) * 65536]).digest()
                require(digest == b64decode(block.attrib['Hash'], validate=True), 'Invalid block digest for ' + name)
                count += 1
            for field in entry.findall('{*}FileHash'):
                require(sha256(data).digest() == b64decode(field.attrib['Hash'], validate=True), 'File digest mismatch')
        require(seen == PAYLOAD, 'Missing block map entry')
        xml = z.read('AppxManifest.xml')
        if manifest:
            require(xml == manifest.read_bytes(), 'Manifest mismatch')
        doc = ET.fromstring(xml)
        identity = doc.find('{*}Identity')
        require(identity.get('ProcessorArchitecture') == 'x64', 'Unexpected architecture')
        require(identity.get('Version') == '1.4.6.0', 'Unexpected package version')
        app = doc.findall('{*}Applications/{*}Application')
        require(len(app) == 1 and app[0].get('Executable') == 'TradingAgent.exe', 'Unexpected entry point')
        caps = list(doc.find('{*}Capabilities'))
        require(len(caps) == 1 and caps[0].get('Name') == 'runFullTrust', 'Unexpected capabilities')
        dev = mode == 'preview'
        require((identity.get('Name', '').lower() == 'tradingagentdesktop.devpreview') == dev, 'Wrong package identity')
        require((DEV_OID in identity.get('Publisher', '')) == dev, 'Wrong publisher type')
        require(b'REPLACE-WITH-' not in xml and b'{{' not in xml, 'Placeholder in manifest')
        program = z.read('TradingAgent.exe')
        if standalone:
            require(program == standalone.read_bytes(), 'MSIX and standalone binaries do not match')
        print(f'OK {mode}: {len(seen)} files, {count} SHA-256 blocks, x64. No publisher signature.')
        print('TradingAgent.exe SHA-256', sha256(program).hexdigest())
        print('MSIX SHA-256', sha256(path.read_bytes()).hexdigest())


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('mode', choices=['preview', 'store'])
    parser.add_argument('package', type=Path)
    parser.add_argument('--standalone', type=Path)
    parser.add_argument('--manifest', type=Path)
    args = parser.parse_args()
    verify(args.package, args.mode, args.standalone, args.manifest)
