// Run manually on x64 Windows 11 or a GitHub-hosted Windows runner.
// No installed SDK, trusted root, execution-policy change or secrets needed.
import {execFileSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import {copyFileSync,existsSync,mkdirSync,mkdtempSync,readFileSync,readdirSync,renameSync,rmSync,writeFileSync} from 'node:fs';
import {join,resolve,basename} from 'node:path';
import {fileURLToPath} from 'node:url';
import {appVersion,devIdentity,makeManifest,msixVersion} from './store-manifest.mjs';

const root=fileURLToPath(new URL('../',import.meta.url));
const args=process.argv.slice(2);
const preview=args.length===1 && args[0]==='--preview';
const store=args.length===2 && args[0]==='--store';
const assemble=args.length===2 && args[0]==='--assemble-approved';
const verify=args.length===2 && args[0]==='--verify-approved';
const standalone=assemble || verify || (args.length===1 && args[0]==='--standalone');
const setupName='TradingAgent-0.4.6-Windows11-x64-Setup.exe';
const approvedInputs=(assemble || verify)?resolve(args[1]):null;
const certPin=process.env.SIGNPATH_CERT_SHA256||'';
if(approvedInputs && (!/^[a-f0-9]{64}$/i.test(certPin) || /^0+$/.test(certPin)))
  throw Error('Set SIGNPATH_CERT_SHA256 from the independently confirmed public certificate.');
if(!preview && !store && !standalone)
  throw Error('Usage: node scripts/windows-build.mjs --preview | --store <identity.json> | --standalone | --assemble-approved <dir> | --verify-approved <dir>');
const manifest=standalone?null:makeManifest(preview?devIdentity:JSON.parse(readFileSync(resolve(args[1]),'utf8').replace(/^\uFEFF/,'')),preview);
if (process.platform!=='win32'||process.arch!=='x64'||Number(process.versions.node.split('.')[0])<22)
  throw Error('Use 64-bit Node.js 22 or later on Windows.');
process.chdir(root);
const mode=preview?'preview':store?'store':assemble?'pending-setup':verify?'verified':'standalone';
const out=resolve('dist/windows',mode);
const cache=resolve('build/windows-cache');
mkdirSync(cache,{recursive:true});
const work=mkdtempSync(resolve('build','windows-'));
const app=join(work,'app'), deliver=join(work,'output');
const native=join(app,'runtimes/win-x64/native');
const system=join(process.env.SystemRoot,'System32');
const sha=b=>createHash('sha256').update(b).digest('hex');
const digest=path=>sha(readFileSync(path));
const check=(condition,message)=>{if(!condition)throw Error(message);};
const run=(exe,a,options={})=>execFileSync(exe,a,{stdio:'inherit',windowsHide:true,...options});
// A pwsh parent may export its own incompatible PSModulePath. Load only
// Windows PowerShell's built-in modules when checking the Microsoft SDK.
const psHome=join(system,'WindowsPowerShell/v1.0');
const ps=(cmd,variables={})=>run(join(psHome,'powershell.exe'),
  ['-NoLogo','-NoProfile','-NonInteractive','-Command',"$ErrorActionPreference='Stop'; "+cmd],
  {env:{...Object.fromEntries(Object.entries(process.env).filter(([k])=>k.toLowerCase()!=='psmodulepath')),
    PSModulePath:join(psHome,'Modules'),...variables}});
function dependency(name,url,expected) {
  const zip=join(cache,name+'.zip');
  if(!existsSync(zip) || digest(zip)!==expected) {
    const temp=join(work,name+'.zip');
    run(join(system,'curl.exe'),['-q','-fsSL','--proto','=https','--proto-redir','=https','--connect-timeout','20','--max-time','240','--retry','2','-o',temp,url]);
    check(digest(temp)===expected,'Unexpected package digest for '+name);
    renameSync(temp,zip);
  }
  check(digest(zip)===expected,'Unexpected package digest for '+name);
  console.log('SHA-256 OK',name,expected);
  const dest=join(work,name);
  mkdirSync(dest);
  run(join(system,'tar.exe'),['-xf',zip,'-C',dest]);
  return dest;
}
function nuget(name,id,version,hash) {
  return dependency(name,'https://api.nuget.org/v3-flatcontainer/'+id+'/'+version+'/'+id+'.'+version+'.nupkg',hash);
}
function sourceIcon() {
  const icns=readFileSync('TradingAgent/TradingAgent.icns');
  const icons=new Map();
  for(let pos=8;pos<icns.length;) {
    const size=icns.readUInt32BE(pos+4);
    check(size>=8 && pos+size<=icns.length,'Bad icns chunk');
    const png=icns.subarray(pos+8,pos+size);
    if (png.subarray(1,4).toString()==='PNG') {
      const width=png.readUInt32BE(16);
      check(png.readUInt32BE(20)===width,'Non-square app icon');
      icons.set(width,png);
    }
    pos+=size;
  }
  check(icons.has(1024) && icons.has(256),'Missing icon sizes');
  const source=join(work,'icon.png'),icon=join(work,'TradingAgent.ico');
  writeFileSync(source,icons.get(1024));
  const png=icons.get(256);
  const header=Buffer.from([0,0,1,0,1,0, 0,0,0,0, 1,0,32,0, 0,0,0,0,22,0,0,0]);
  header.writeUInt32LE(png.length,14);
  writeFileSync(icon,Buffer.concat([header,png]));
  return {source,icon};
}
function buildApp(icon) {
  const compiler=nuget('compiler','microsoft.net.compilers.toolset','4.11.0','db165c75f0d0386d078d01448f96c93f8222320633e4fe828f5d1bf8c99b7d6f');
  const ref=nuget('ref48','microsoft.netframework.referenceassemblies.net48','1.0.3','8a7e348538e7eb91351696911689f49e3d4f63f8bab517432bbe159b8b1104a2');
  const web=nuget('webview','microsoft.web.webview2','1.0.4402.50','ce932a5fc2e49a050839434eec3d31f8ff0b7cb8e2ffcc79cb541b256f4b1f2b');
  const refs='mscorlib System System.Core System.Drawing System.Windows.Forms System.Net.Http System.Security System.Web.Extensions System.IO.Compression System.IO.Compression.FileSystem System.Xml System.Web System.Data'.split(' ')
    .map(s=>join(ref,'build/.NETFramework/v4.8',s+'.dll'));
  for(const name of ['Core','WinForms']){
    const path=join(web,'lib/net462/Microsoft.Web.WebView2.'+name+'.dll');
    refs.push(path);
    copyFileSync(path,join(app,basename(path)));
  }
  copyFileSync(join(web,'runtimes/win-x64/native/WebView2Loader.dll'),join(native,'WebView2Loader.dll'));
  for(const file of ['LICENSE.txt','NOTICE.txt']) copyFileSync(join(web,file),join(app,file));
  check(digest('TradingAgent/MoexRoot.crt')==='936a43fea6e8e525bcc0f81acd9c3d21b4fc4b9b68acea7906d698005afc6504','Unexpected CA file');
  copyFileSync('TradingAgent/MoexRoot.crt',join(app,'MoexRoot.crt'));
  copyFileSync('LICENSE',join(app,'LICENSE-TradingAgent.txt'));
  copyFileSync('THIRD_PARTY_NOTICES.md',join(app,'THIRD_PARTY_NOTICES.md'));
  writeFileSync(join(app,'PRIVACY.md'),'\uFEFF'+readFileSync('PRIVACY.md','utf8').replace(/^\uFEFF/,''));
  const artifacts='index.html styles.css app.js engine.js host.js market.js public.js almanac.js broker.js office.js quality.js xsearch.js'.split(' ');
  const exe=join(app,'TradingAgent.exe');
  run(join(compiler,'tasks/net472/csc.exe'),[
    '/nologo','/noconfig','/nostdlib+','/target:winexe','/platform:x64','/optimize+','/deterministic+','/langversion:latest','/warnaserror+','/codepage:65001',
    '/out:'+exe,'/win32manifest:Windows/TradingAgent.manifest','/win32icon:'+icon,
    ...refs.map(path=>'/r:'+path),...artifacts.map(path=>'/resource:Windows/ui/'+path+',ui.'+path),
    ...['Client','Internet','Moex','Network','Store'].map(path=>'Windows/'+path+'.cs')
  ]);
  const bytes=readFileSync(exe);
  for (const item of artifacts) check(bytes.includes(readFileSync('Windows/ui/'+item)),'Missing UI resource: '+item);
  console.log('Embedded UI verified. Application SHA-256',sha(bytes));
}
function checkPE(dir) {
  ps([
    '$files=@(Get-ChildItem -LiteralPath $env:CHECKDIR -File -Filter *.exe)',
    'if($files.Count -ne [int]$env:COUNT){throw "Unexpected PE count"}',
    'foreach ($file in $files){$i=$file.VersionInfo; if($i.ProductName -cne "Trading Agent Desktop" -or $i.ProductVersion -cne $env:APPVER -or $i.FileVersion -cne $env:APPVER){throw ("Unexpected PE metadata: " + $file.Name + " " + $i.ProductName + " " + $i.ProductVersion + " " + $i.FileVersion)}; Write-Host $file.Name $i.ProductName $i.ProductVersion}'
  ].join('; '),{CHECKDIR:dir,APPVER:appVersion,COUNT:dir===app?'1':'3'});
}
function storeAssets(source) {
  const assets=join(app,'Assets');
  mkdirSync(assets);
  const names={'Square44x44Logo.png':44,'Square44x44Logo.targetsize-44_altform-unplated.png':44,
    'Square150x150Logo.png':150,'StoreLogo.png':50};
  ps([
    'Add-Type -AssemblyName System.Drawing',
    '$image=[System.Drawing.Image]::FromFile($env:ICON_SOURCE)',
    '$items=$env:ICONS|ConvertFrom-Json',
    'try { foreach($item in $items.PSObject.Properties){$n=[int]$item.Value; $pic=[Drawing.Bitmap]::new($n,$n); $g=[Drawing.Graphics]::FromImage($pic); try {$g.InterpolationMode="HighQualityBicubic"; $g.PixelOffsetMode="HighQuality"; $g.DrawImage($image,0,0,$n,$n); $pic.Save((Join-Path $env:ASSETS $item.Name),[Drawing.Imaging.ImageFormat]::Png)} finally {$g.Dispose(); $pic.Dispose()}} } finally {$image.Dispose()}'
  ].join('; '),{ICON_SOURCE:source,ICONS:JSON.stringify({...names,'AppTile-300.png':300}),ASSETS:assets});
  renameSync(join(assets,'AppTile-300.png'),join(deliver,'AppTile-300.png'));
  for(const [name,n] of Object.entries(names)){
    const file=readFileSync(join(assets,name));
    check(file.readUInt32BE(16)===n && file.readUInt32BE(20)===n,'Wrong icon size: '+name);
  }
}
function sdkTool(filename) {
  const sdk=nuget('sdk','microsoft.windows.sdk.buildtools','10.0.28000.3231','8a4264ae5b6294fbe74718f954fe276a5ee88c0df2b2483a6e5f53ce2be963d0');
  const tool=join(sdk,'bin/10.0.28000.0/x64',filename);
  ps('Import-Module (Join-Path $PSHOME Modules/Microsoft.PowerShell.Security/Microsoft.PowerShell.Security.psd1) -ErrorAction Stop; $s=Get-AuthenticodeSignature -LiteralPath $env:SDKFILE; if($s.Status -ne "Valid" -or $s.SignerCertificate.Subject -notmatch "^CN=Microsoft Corporation,"){throw "Invalid Microsoft SDK signature"}',{SDKFILE:tool});
  return tool;
}
function buildMsix(source) {
  const tool=sdkTool('makeappx.exe');
  storeAssets(source);
  const name='TradingAgentDesktop-'+msixVersion+'-x64-'+(preview?'DEV-ONLY':'Store')+'.msix';
  writeFileSync(join(app,'AppxManifest.xml'),manifest);
  const unpacked=join(work,'unpacked');
  run(tool,['pack','/o','/h','SHA256','/d',app,'/p',join(deliver,name)]);
  run(tool,['unpack','/o','/p',join(deliver,name),'/d',unpacked]);
  for(const f of readdirSync(app,{recursive:true,withFileTypes:true}).filter(i=>i.isFile())) {
    const path=join(f.parentPath,f.name);
    check(digest(path)===digest(join(unpacked,path.slice(app.length+1))),'Package roundtrip failed: '+f.name);
  }
  check(!existsSync(join(unpacked,'AppxSignature.p7x')),'Unexpected signature');
  copyFileSync(join(app,'AppxManifest.xml'),join(deliver,'AppxManifest.xml'));
  console.log('Verified unpacked files. '+(preview?'Local development identity only. Do not submit to Store.':'Confirm the exact identity in Partner Center before submission.'));
}
function approvedFiles(names) {
  const entries=readdirSync(approvedInputs,{withFileTypes:true});
  check(entries.length===names.length && entries.every(e=>e.isFile() && names.includes(e.name)),
    'Unexpected contents in the signing result.');
  // Verify a private staging copy before any use by the packager.
  for(const name of names)copyFileSync(join(approvedInputs,name),join(deliver,name));
  const signer=sdkTool('signtool.exe');
  for(const name of names) {
    const path=join(deliver,name);
    run(signer,['verify','/pa','/all','/tw',path]);
    ps([
      'Import-Module (Join-Path $PSHOME Modules/Microsoft.PowerShell.Security/Microsoft.PowerShell.Security.psd1) -ErrorAction Stop',
      '$s=Get-AuthenticodeSignature -LiteralPath $env:PEFILE',
      'if($s.Status -ne "Valid" -or $s.SignatureType -ne "Authenticode" -or !$s.TimeStamperCertificate){throw "Missing trusted signature or timestamp"}',
      '$hash=[Security.Cryptography.SHA256]::Create()',
      'try {$pin=[BitConverter]::ToString($hash.ComputeHash($s.SignerCertificate.RawData)).Replace("-","")} finally {$hash.Dispose()}',
      'if($pin -ne $env:EXPECTED_CERT){throw "Wrong signing certificate"}',
      '$i=(Get-Item -LiteralPath $env:PEFILE).VersionInfo',
      'if($i.ProductName -cne "Trading Agent Desktop" -or $i.ProductVersion -cne $env:APPVER -or $i.FileVersion -cne $env:APPVER){throw "Incorrect product or version"}'
    ].join('; '),{PEFILE:path,EXPECTED_CERT:certPin,APPVER:appVersion});
    console.log('Signature, timestamp, publisher certificate and version verified:',name);
  }
}
function buildSetup(icon) {
  check(!/[%!^"]/.test(work),'Use a build path without cmd.exe metacharacters.');
  const nsis=dependency('nsis','https://downloads.sourceforge.net/project/nsis/NSIS%203/3.13/nsis-3.13.zip','ba63dffc4410ee89193e1cb5a41989991bd77c61068da17e3156d136b7b0b3d8');
  const tool=join(nsis,'nsis-3.13/Bin/makensis.exe');
  const setup=join(deliver,setupName);
  if(assemble) {
    approvedFiles(['TradingAgent.exe','Uninstall.exe']);
    const approved=join(deliver,'TradingAgent.exe');
    const signedBytes=readFileSync(approved);
    for(const f of readdirSync('Windows/ui')) {
      if(/\.(js|css|html)$/.test(f))
        check(signedBytes.includes(readFileSync(join('Windows/ui',f))),'Different embedded UI: '+f);
    }
    copyFileSync(approved,join(app,'TradingAgent.exe'));
  } else copyFileSync(join(app,'TradingAgent.exe'),join(deliver,'TradingAgent.exe'));
  run(tool,['/NOCONFIG','/WX','/V3','/INPUTCHARSET','UTF8','/DAPPDIR='+app,'/DAPPICON='+icon,
    (assemble?'/DIMPORT_UNINSTALLER=':'/DEXPORT_UNINSTALLER=')+join(deliver,'Uninstall.exe'),'/DOUTPUT='+setup,'Packaging/Windows/Setup.nsi']);
  checkPE(deliver);
  console.log(assemble?'Setup still requires a separate approval and signature.':'Unsigned internal build for signing review. Do not publish these files as signed.');
}
try {
  mkdirSync(native,{recursive:true});
  mkdirSync(deliver);
  if(verify) approvedFiles([setupName]);
  else {
    const {icon,source}=sourceIcon();
    buildApp(icon);
    checkPE(app);
    if(standalone)buildSetup(icon);else buildMsix(source);
  }
  const sums=readdirSync(deliver).sort().map(name=>digest(join(deliver,name))+'  '+name+'\n').join('');
  writeFileSync(join(deliver,'SHA256SUMS'),sums);
  mkdirSync(out,{recursive:true});
  for(const file of readdirSync(deliver)) copyFileSync(join(deliver,file),join(out,file));
  console.log('Built '+mode+' in '+out+'\n'+sums);
} finally {
  rmSync(work,{recursive:true,force:true});
}
