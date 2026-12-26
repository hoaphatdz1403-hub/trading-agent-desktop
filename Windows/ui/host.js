// Only the native window has the WebView2 bridge. The tests inject their own transport in Node.
const bridge = globalThis.chrome?.webview;
const pending = new Map();
let sequence = 0;
bridge?.addEventListener('message', ({data}) => {
  const call = pending.get(data.id);
  if (!call) return;
  pending.delete(data.id);
  if (data.error) call.reject(new Error(data.error));
  else call.resolve(data.value);
});
export async function host(action, payload = {}) {
  if (!bridge && typeof globalThis.__testHost === 'function') return globalThis.__testHost(action, payload);
  if (!bridge) throw new Error('Откройте приложение Trading Agent через меню «Пуск».');
  const id = ++sequence;
  return new Promise((resolve,reject) => {
    pending.set(id,{resolve,reject});
    try { bridge.postMessage({id,action,payload}); }
    catch (err) { pending.delete(id); reject(err); }
  });
}
