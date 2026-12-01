/*
 * Option Click Saver - 后台脚本
 * Safari 不支持 browser.downloads API，所有保存动作都通过原生消息交给容器 App 完成。
 */
(() => {
  'use strict';

  const NATIVE_APP_ID = 'com.optionclicksaver.app'; // Safari 会忽略此参数，仅作占位
  const HANDLED = new Set([
    'saveImage', 'getSettings', 'setSettings',
    'requestPhotoAccess', 'openPhotosSettings', 'openSafariPreferences', 'openSettings'
  ]);

  function sendNative(message) {
    return new Promise((resolve) => {
      let settled = false;
      const finish = (result) => {
        if (settled) return;
        settled = true;
        resolve(result || { ok: false, message: '原生端未返回结果' });
      };
      try {
        const ret = browser.runtime.sendNativeMessage(NATIVE_APP_ID, message, finish);
        if (ret && typeof ret.then === 'function') {
          ret.then(finish, (err) => finish({ ok: false, message: String(err && err.message || err) }));
        }
      } catch (err) {
        finish({ ok: false, message: String(err && err.message || err) });
      }
      setTimeout(() => finish({ ok: false, message: '原生端响应超时，请确认已安装并启用 App' }), 25000);
    });
  }

  browser.runtime.onMessage.addListener((message, sender, sendResponse) => {
    if (!message || !HANDLED.has(message.type)) return false;

    sendNative(message).then((response) => {
      if (message.type === 'saveImage') {
        try {
          browser.storage.local.set({ lastSave: { at: Date.now(), response: response } });
        } catch (_) { /* 存储失败不影响保存结果 */ }
      }
      sendResponse(response);
    });
    return true;
  });

  console.debug('[OptionClickSaver] background ready');
})();
