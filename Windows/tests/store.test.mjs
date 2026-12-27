import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {makeManifest, devOID, devIdentity, assertStoreVersion, msixVersion, appVersion} from '../../scripts/store-manifest.mjs';

const valid = {Name:'Example.Software',Publisher:'CN=Example',PublisherDisplayName:'Example & Co.',DisplayName:'Тестовый продукт'};
const read = path=>readFileSync(new URL('../../'+path,import.meta.url),'utf8');

test('the Windows 11 test package is isolated from Store and EXE identities',()=>{
  const xml = makeManifest(devIdentity,true);
  assert.ok(xml.includes(devOID));
  assert.ok(xml.includes('TradingAgentDesktop.DevPreview'));
  assert.ok(!xml.includes('{{'));
  assert.throws(()=>makeManifest(devIdentity));
  assert.throws(()=>makeManifest(valid,true));
  assert.throws(()=>makeManifest({...valid, Publisher:devIdentity.Publisher}));
  assert.throws(()=>makeManifest({...valid, Name:devIdentity.Name.toLowerCase()}));
});
test('Store manifest escapes identity data and declares exactly one capability',()=>{
  const xml = makeManifest(valid);
  assert.match(xml,/Example &amp; Co\./);
  assert.ok(!xml.includes('DevPreview') && !xml.includes(devOID));
  assert.match(xml,/ProcessorArchitecture="x64"/);
  assert.match(xml,/MinVersion="10\.0\.22000\.0"/);
  assert.match(xml,/TrustLevel="mediumIL"/);
  assert.deepEqual(xml.match(/<[^\s<>]*Capability\s[^>]+>/g),['<rescap:Capability Name="runFullTrust"/>']);
  assert.equal((xml.match(/Executable=/g)||[]).length,1);
  assert.match(xml,/Executable="TradingAgent\.exe"/);
});
test('placeholder, secret-shaped extra fields, malformed identity and control characters are rejected',()=>{
  for (const bad of [null,{},JSON.parse(read('Packaging/Windows/Store/identity.example.json')),
    {...valid,Name:'too long'.repeat(10)},{...valid,token:'dummy'},{...valid,Name:'bad/xml'},
    {...valid,Publisher:''},{...valid,Publisher:'CN=A\nB'},{...valid,DisplayName:' X'},{...valid,PublisherDisplayName:42}])
    assert.throws(()=>makeManifest(bad));
});
test('Store version and PE product version are checked independently',()=>{
  assertStoreVersion(msixVersion);
  for (const invalid of ['0.1.0.0','1.4.6.1','1.2','1.3.65536.0','-1.4.6.0','1.2.03.0'])
    assert.throws(()=>assertStoreVersion(invalid));
  assert.ok(read('Windows/Client.cs').includes('AssemblyInformationalVersion("'+appVersion+'")'));
  assert.ok(read('Packaging/Windows/Setup.nsi').includes('!define PEVER "'+appVersion+'"'));
  assert.ok(read('Windows/TradingAgent.manifest').includes('version="'+appVersion+'"'));
});
test('the public AI feedback template has a fixed target and no report data',()=>{
  const js=read('Windows/ui/app.js');
  assert.ok(js.includes("url:support + '/issues/new?template=ai-output.yml'"));
  assert.ok(js.includes("url:support + '/blob/main/PRIVACY.md'"));
  assert.ok(read('.github/ISSUE_TEMPLATE/ai-output.yml').includes('публичное обращение'));
});

test('SignPath templates restrict exact executable paths and match the release version',()=>{
  const stem='Packaging/Windows/SignPath/';
  const expected={'programs.xml':['TradingAgent.exe','Uninstall.exe'],
    'installer.xml':['TradingAgent-'+appVersion.split('.').slice(0,3).join('.')+'-Windows11-x64-Setup.exe']};
  for(const [file,paths] of Object.entries(expected)) {
    const xml=read(stem+file);
    const rules=Array.from(xml.matchAll(/<pe-file path="([^"]+)" product-name="Trading Agent Desktop" product-version="([^"]+)" file-version="([^"]+)">\s*<authenticode-sign\/>\s*<\/pe-file>/g));
    assert.deepEqual(rules.map(x=>x[1]),paths);
    assert.ok(rules.every(x=>x[2]===appVersion && x[3]===appVersion));
    assert.equal(xml.split('<authenticode-sign').length-1,paths.length);
  }
  const workflow=read('.github/workflows/windows-release.yml');
  assert.doesNotMatch(workflow,/secrets\.|api-token|submit-signing-request|contents: write/);
  assert.match(workflow,/workflow_dispatch:/);
  const sample=read(stem+'approval-steps.yml.example');
  assert.equal(sample.split('uses: signpath/github-action-submit-signing-request@').length-1,2);
  assert.ok(sample.includes('steps.programs.outputs.artifact-id') && sample.includes('steps.installer.outputs.artifact-id'));
  assert.ok(sample.includes(expected['installer.xml'][0]));
});

test('the preview marker and version agree across the builder and the verifier',()=>{
  const script=read('scripts/verify-msix.py');
  assert.ok(script.includes(devOID.split('.')[3].split('=')[0]));
  assert.ok(script.includes(msixVersion));
  assert.ok(script.includes(devIdentity.Name.toLowerCase()));
  const cmd=read('scripts/rebuild-store.cmd');
  assert.ok(cmd.includes('--store') && !cmd.includes('--preview'));
});
