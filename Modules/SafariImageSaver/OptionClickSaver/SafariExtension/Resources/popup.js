(() => {
  'use strict';

  const radios = Array.from(document.querySelectorAll('input[name="destination"]'));
  const photoBox = document.getElementById('photoBox');
  const photoDot = document.getElementById('photoDot');
  const photoStatusText = document.getElementById('photoStatusText');
  const grantButton = document.getElementById('grantPhoto');
  const settingsButton = document.getElementById('photoSettings');
  const lastSaveEl = document.getElementById('lastSave');
  const configStoreEl = document.getElementById('configStore');
  const statusEl = document.getElementById('status');
  const prefsButton = document.getElementById('openSafariPreferences');

  function setStatus(text, isError) {
    statusEl.textContent = text || '';
    statusEl.classList.toggle('err', !!isError);
  }

  // 统一走后台脚本转发：后台是 nativeMessaging 的稳定通道，且对空响应做兜底。
  function sendNative(message) {
    return new Promise((resolve) => {
      let settled = false;
      const finish = (r) => {
        if (settled) return;
        settled = true;
        if (r && typeof r === 'object') {
          resolve(r);
        } else {
          resolve({ ok: false, message: '原生端返回异常：' + (r === undefined ? '空响应' : String(r)) });
        }
      };
      try {
        const ret = browser.runtime.sendMessage(message, finish);
        if (ret && typeof ret.then === 'function') {
          ret.then(finish, (e) => finish({ ok: false, message: '消息失败：' + String(e && e.message || e) }));
        }
      } catch (e) {
        finish({ ok: false, message: '消息异常：' + String(e && e.message || e) });
      }
      setTimeout(() => finish({ ok: false, message: '原生端无响应，请确认已启用扩展并允许未签名扩展' }), 15000);
    });
  }

  function applySettings(settings) {
    if (!settings || !settings.ok) {
      setStatus((settings && settings.message) || '无法读取设置', true);
      return;
    }
    const destination = settings.destination === 'photos' ? 'photos' : 'downloads';
    radios.forEach((radio) => { radio.checked = radio.value === destination; });
    if (configStoreEl) {
      configStoreEl.textContent = settings.userLevel === true ? '用户级（重装保留）' : '扩展本地（重装丢失）';
    }

    const isPhotos = destination === 'photos';
    photoBox.hidden = !isPhotos;
    if (!isPhotos) return;

    const granted = settings.photoGranted === true;
    const status = settings.photoStatus || 'unknown';
    photoDot.className = 'dot' + (granted ? ' ok' : (status === 'denied' || status === 'restricted' ? ' bad' : ''));
    const text = {
      authorized: '已允许保存到照片',
      limited: '已允许（有限访问）',
      notDetermined: '尚未授权照片访问',
      denied: '照片权限已被拒绝',
      restricted: '照片权限受系统限制',
      unknown: '照片权限状态未知'
    }[status] || '照片权限状态未知';
    photoStatusText.textContent = '照片权限：' + text;
    grantButton.hidden = status !== 'notDetermined';
    // 扩展进程里弹权限框未必成功，始终给一个「系统设置」兜底入口。
    settingsButton.hidden = granted || status === 'unknown';
  }

  async function refresh() {
    applySettings(await sendNative({ type: 'getSettings' }));

    try {
      const data = await browser.storage.local.get('lastSave');
      const last = data && data.lastSave;
      if (last && last.response) {
        const time = new Date(last.at).toLocaleString('zh-CN', { hour12: false });
        lastSaveEl.textContent = last.response.ok ? '成功 · ' + time : '失败 · ' + time;
      }
    } catch (_) { /* 忽略读取失败 */ }
  }

  radios.forEach((radio) => {
    radio.addEventListener('change', async () => {
      if (!radio.checked) return;
      setStatus('正在保存设置…');
      const result = await sendNative({ type: 'setSettings', destination: radio.value });
      if (result && result.ok) {
        applySettings(result);
        setStatus('设置已保存');
      } else {
        setStatus((result && result.message) || '设置保存失败', true);
      }
    });
  });

  grantButton.addEventListener('click', async () => {
    setStatus('正在请求照片权限…');
    const result = await sendNative({ type: 'requestPhotoAccess' });
    applySettings(result);
    setStatus(result && result.ok ? '权限请求已处理' : ((result && result.message) || '请求失败'), !(result && result.ok));
  });

  settingsButton.addEventListener('click', async () => {
    const result = await sendNative({ type: 'openPhotosSettings' });
    setStatus(result && result.ok ? '已打开系统设置' : '打开失败', !(result && result.ok));
  });

  prefsButton.addEventListener('click', async () => {
    setStatus('正在打开 Safari 扩展设置…');
    const result = await sendNative({ type: 'openSafariPreferences' });
    setStatus(result && result.ok ? '已打开 Safari 扩展设置' : '打开失败', !(result && result.ok));
  });

  refresh();
})();
