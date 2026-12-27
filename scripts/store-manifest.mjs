// The development identity must never be submitted to the Store.
import { readFileSync } from 'node:fs';
export const appVersion = '0.4.6.0';
export const msixVersion = '1.4.6.0'; // Store requires Major > 0, Revision = 0.
export const devOID = 'OID.2.25.311729368913984317654407730594956997722=1';
export const devIdentity = Object.freeze({
  Name: 'TradingAgentDesktop.DevPreview',
  Publisher: 'CN=Trading Agent Desktop Development, '+devOID,
  PublisherDisplayName: 'Trading Agent Desktop contributors',
  DisplayName: 'Trading Agent Desktop (тест)'
});
export function assertStoreVersion(version) {
  const parts = version.split('.');
  if (parts.length !== 4 || parts[3] !== '0' || parts[0] === '0' ||
      !parts.every(n => /^(0|[1-9]\d{0,4})$/.test(n) && Number(n) <= 65535))
    throw Error('Store version requires a nonzero major, four integers and a zero revision.');
}
function escapeXML(value) {
  return value.replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;')
    .replaceAll('"','&quot;').replaceAll("'","&apos;");
}
export function makeManifest(identity, development = false) {
  assertStoreVersion(msixVersion);
  if (!identity || Array.isArray(identity) || typeof identity !== 'object' ||
      Object.keys(identity).sort().join(',') !== Object.keys(devIdentity).sort().join(','))
    throw Error('Provide only Name, Publisher, PublisherDisplayName and DisplayName.');
  for (const [key,value] of Object.entries(identity)) {
    if (typeof value !== 'string' || !value.trim() || value !== value.trim() ||
        /[\p{Cc}\p{Cs}{}]|REPLACE-WITH-|^ms-resource:/iu.test(value))
      throw Error('Missing, unsafe or placeholder value for '+key);
  }
  if (!/^[A-Za-z0-9.-]{3,50}$/.test(identity.Name) || !/^CN=\S/i.test(identity.Publisher) ||
      identity.DisplayName.length > 256 || identity.PublisherDisplayName.length > 256)
    throw Error('Invalid Partner Center identity.');
  if (development) {
    if (!Object.keys(devIdentity).every(key => identity[key] === devIdentity[key]))
      throw Error('Unexpected preview identity.');
  } else if (identity.Name.toLowerCase() === devIdentity.Name.toLowerCase() ||
             /311729368913984317654407730594956997722|Trading Agent Desktop Development/i.test(identity.Publisher) ||
             identity.DisplayName === devIdentity.DisplayName) {
    throw Error('Test identity cannot be used for Store submission.');
  }
  const values = {...identity,Version:msixVersion};
  const template = readFileSync(new URL('../Packaging/Windows/Store/AppxManifest.xml.in',import.meta.url),'utf8');
  return template.replace(/{{([A-Za-z]+)}}/g,(_,key) => escapeXML(values[key]));
}
