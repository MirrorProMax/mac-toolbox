/*
 * Option Click Saver - 内容脚本
 * 按住 Option（macOS 上映射为 altKey）点击图片，拦截点击并把图片交给原生端保存。
 */
(() => {
  'use strict';

  const MAX_DATA_URL_BYTES = 18 * 1024 * 1024; // 超过则交给原生端按 URL 下载
  const TOAST_ID = '__option_click_saver_toast__';
  let toastTimer = null;

  function debug(...args) {
    console.debug('[OptionClickSaver]', ...args);
  }

  function showToast(text, ok = true) {
    let box = document.getElementById(TOAST_ID);
    if (!box) {
      box = document.createElement('div');
      box.id = TOAST_ID;
      Object.assign(box.style, {
        position: 'fixed',
        left: '50%',
        bottom: '28px',
        transform: 'translateX(-50%)',
        maxWidth: 'min(520px, 86vw)',
        padding: '10px 16px',
        borderRadius: '10px',
        background: 'rgba(28, 28, 30, 0.94)',
        color: '#fff',
        font: '13px/1.4 -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif',
        boxShadow: '0 8px 28px rgba(0,0,0,.35)',
        zIndex: '2147483647',
        pointerEvents: 'none',
        whiteSpace: 'nowrap',
        overflow: 'hidden',
        textOverflow: 'ellipsis',
        opacity: '0',
        transition: 'opacity .18s ease'
      });
      (document.body || document.documentElement || document.head).appendChild(box);
    }
    box.textContent = text;
    box.style.background = ok ? 'rgba(28, 28, 30, 0.94)' : 'rgba(150, 40, 40, 0.95)';
    box.style.opacity = '1';
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => { box.style.opacity = '0'; }, 2600);
  }

  function absoluteUrl(raw) {
    if (!raw || typeof raw !== 'string') return null;
    try {
      return new URL(raw, location.href).href;
    } catch (_) {
      return null;
    }
  }

  function backgroundImageUrl(el) {
    if (!(el instanceof Element)) return null;
    let bg;
    try {
      bg = getComputedStyle(el).backgroundImage;
    } catch (_) {
      return null;
    }
    if (!bg || bg === 'none') return null;
    const match = bg.match(/url\(([^)]+)\)/i);
    if (!match) return null;
    let raw = match[1].trim();
    if ((raw.startsWith('"') && raw.endsWith('"')) || (raw.startsWith("'") && raw.endsWith("'"))) {
      raw = raw.slice(1, -1);
    }
    return raw && !/^data:image\/svg\+xml/i.test(raw) ? raw : null;
  }

  function findImage(target) {
    let el = target instanceof Element ? target : null;
    while (el && el !== document.documentElement) {
      if (el instanceof HTMLImageElement) {
        return { element: el, rawUrl: el.currentSrc || el.src || el.getAttribute('src'), background: false };
      }
      if (el instanceof SVGImageElement) {
        return { element: el, rawUrl: el.getAttribute('href') || el.getAttribute('xlink:href'), background: false };
      }
      el = el.parentElement;
    }
    // 兜底：点击在一个「叶子」元素上，且它自身设置了 background-image
    const origin = target instanceof Element ? target : null;
    if (origin && origin.children.length === 0) {
      const raw = backgroundImageUrl(origin);
      if (raw) return { element: origin, rawUrl: raw, background: true };
    }
    return null;
  }

  function filenameHintFor(found, url) {
    if (!found.background && found.element instanceof HTMLImageElement) {
      const alt = (found.element.alt || '').trim();
      if (alt) return alt.slice(0, 80);
    }
    try {
      const parsed = new URL(url);
      const last = decodeURIComponent(parsed.pathname.split('/').filter(Boolean).pop() || '');
      return last.slice(0, 80);
    } catch (_) {
      return '';
    }
  }

  function blobToDataUrl(blobUrl) {
    return new Promise((resolve) => {
      fetch(blobUrl)
        .then((res) => {
          if (!res.ok) throw new Error('HTTP ' + res.status);
          return res.blob();
        })
        .then((blob) => {
          if (!/^image\//i.test(blob.type)) throw new Error('not an image');
          if (blob.size > MAX_DATA_URL_BYTES) throw new Error('blob too large');
          const reader = new FileReader();
          reader.onload = () => resolve(String(reader.result));
          reader.onerror = () => resolve(null);
          reader.readAsDataURL(blob);
        })
        .catch(() => resolve(null));
    });
  }

  function isEditable(target) {
    return target instanceof HTMLElement &&
      (target.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(target.tagName));
  }

  // Safari 的 browser.* API 同时支持 Promise 与 callback，这里做兼容封装。
  function sendMessage(message) {
    return new Promise((resolve) => {
      let settled = false;
      const finish = (result) => {
        if (settled) return;
        settled = true;
        resolve(result);
      };
      try {
        const ret = browser.runtime.sendMessage(message, finish);
        if (ret && typeof ret.then === 'function') {
          ret.then(finish, (err) => finish({ ok: false, message: String(err && err.message || err) }));
        }
      } catch (err) {
        finish({ ok: false, message: String(err && err.message || err) });
      }
      // 兜底：某些版本不会调用 callback，也不返回 Promise
      setTimeout(() => finish({ ok: false, message: '原生端没有响应，请确认扩展已启用' }), 20000);
    });
  }

  async function handleClick(event) {
    if (!event || !event.altKey || event.button !== 0) return;
    if (isEditable(event.target)) return;

    const found = findImage(event.target);
    if (!found || !found.rawUrl) return;

    event.preventDefault();
    event.stopImmediatePropagation();

    let url = absoluteUrl(found.rawUrl);
    if (!url) return;

    const scheme = url.split(':')[0].toLowerCase();
    if (scheme === 'blob') {
      const dataUrl = await blobToDataUrl(url);
      if (dataUrl) url = dataUrl;
      else {
        showToast('这个 Blob 图片无法读取，请改用图片直链', false);
        return;
      }
    } else if (scheme === 'data') {
      if (url.length > MAX_DATA_URL_BYTES * 4 / 3) {
        showToast('图片太大，无法通过该方式保存', false);
        return;
      }
    } else if (scheme !== 'http' && scheme !== 'https') {
      debug('跳过不支持的协议:', scheme);
      return;
    }

    showToast('正在保存图片…');
    debug('保存请求:', url.slice(0, 160));

    const response = await sendMessage({
      type: 'saveImage',
      url: url,
      referer: location.href,
      filenameHint: filenameHintFor(found, url)
    });

    if (response && response.ok) {
      const where = response.destination === 'photos' ? '照片 App' : '下载文件夹';
      showToast('✅ 已保存到' + where + (response.fileName ? '：' + response.fileName : ''));
    } else {
      const message = (response && response.message) || '保存失败，请查看扩展设置';
      showToast('❌ ' + message, false);
    }
  }

  document.addEventListener('click', handleClick, { capture: true });

  // 右键菜单式的 Option+拖拽在某些站点会触发 dragstart，这里不处理，保持原生行为。
  debug('已注入');
})();
