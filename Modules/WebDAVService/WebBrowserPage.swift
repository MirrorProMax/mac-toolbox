import Foundation

/// #08 网页文件浏览器的页面外壳。
///
/// 只负责把目录数据渲染成一个带内嵌 JSON 的单页，和历史的文件列表页互不干扰：
/// 老地址 `/` 与 `/<共享名>/…` 保持原样供其他 App 按路径取文件，
/// 新地址 `/web/…` 用这套页面，支持视频 / 音频 / 图片在线播放。
struct WebBrowserPage {
    struct Crumb {
        let name: String
        let href: String
    }

    struct Entry {
        let name: String
        let isDirectory: Bool
        let size: String
        let modified: String
        /// 目录指向 `/web/…`，文件指向原始路径 `/<共享名>/…`，媒体直接用它播放。
        let href: String
        let kind: String
    }

    static func render(title: String, crumbs: [Crumb], entries: [Entry], uploadBase: String?) -> String {
        var data: [String: Any] = [
            "crumbs": crumbs.map { ["name": $0.name, "href": $0.href] },
            "entries": entries.map { entry in
                [
                    "name": entry.name,
                    "isDir": entry.isDirectory,
                    "size": entry.size,
                    "modified": entry.modified,
                    "href": entry.href,
                    "kind": entry.kind,
                ] as [String: Any]
            }
        ]
        if let uploadBase { data["uploadBase"] = uploadBase }

        var json = "{}"
        if let raw = try? JSONSerialization.data(withJSONObject: data, options: []),
           let text = String(data: raw, encoding: .utf8) {
            // 防止文件名里的 `</script>` 提前闭合脚本块。
            json = text.replacingOccurrences(of: "<", with: "\\u003c")
        }

        return """
        <!doctype html>
        <html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
        <title>\(escapeHTML(title))</title>
        <style>
        *{box-sizing:border-box}
        body{margin:0;font:15px -apple-system,BlinkMacSystemFont,sans-serif;color:#1d1d1f;background:#f5f5f7}
        header{position:sticky;top:0;padding:14px 18px;background:rgba(245,245,247,.93);backdrop-filter:blur(12px);border-bottom:1px solid #e5e5ea;z-index:5}
        h1{font-size:17px;margin:0 0 8px;font-weight:600}
        nav{font-size:13px;color:#6e6e73;line-height:1.7;word-break:break-all}
        nav a{color:#0066cc;text-decoration:none}
        .tools{display:flex;gap:8px;flex-wrap:wrap;margin-top:10px}
        input,button{font:inherit;padding:7px 11px;border:1px solid #d2d2d7;border-radius:8px;background:#fff;color:#1d1d1f}
        button{cursor:pointer}
        button.primary{background:#0066cc;color:#fff;border-color:#0066cc}
        main{padding:16px 18px 48px}
        .grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(150px,1fr));gap:12px}
        .card{background:#fff;border:1px solid #e5e5ea;border-radius:12px;padding:12px;position:relative;min-height:108px;display:flex;flex-direction:column;gap:6px;cursor:pointer}
        .card:hover{border-color:#b7b7bc}
        .icon{font-size:26px;line-height:1}
        .name{font-size:13px;word-break:break-all;line-height:1.35;flex:1}
        .meta{font-size:11px;color:#86868b}
        .del{position:absolute;top:8px;right:8px;padding:2px 7px;font-size:12px;border-radius:6px;color:#b3261e}
        .empty{color:#86868b;padding:24px 0}
        #player{position:fixed;inset:0;background:rgba(0,0,0,.94);display:none;align-items:center;justify-content:center;z-index:20;padding:20px}
        #player.on{display:flex}
        #stage{max-width:100%;text-align:center;color:#fff}
        #stage video,#stage img{max-width:100%;max-height:82vh;border-radius:8px}
        #stage audio{width:min(480px,100%)}
        #stage iframe{width:min(900px,100%);height:80vh;border:0;background:#fff;border-radius:8px}
        #stage .caption{font-size:13px;margin-top:12px;color:#d8d8dc;word-break:break-all}
        #stage .caption a{color:#7ab4ff}
        #close{position:fixed;top:calc(14px + env(safe-area-inset-top));right:16px;background:rgba(255,255,255,.16);border:0;color:#fff;font-size:18px;width:38px;height:38px;border-radius:50%}
        #tip{position:fixed;left:0;right:0;bottom:0;background:#1d1d1f;color:#fff;padding:11px 18px;text-align:center;font-size:13px;transform:translateY(100%);transition:.2s;z-index:30}
        #tip.on{transform:none}
        </style></head><body>
        <header>
        <h1>文件浏览器</h1>
        <nav id="crumbs"></nav>
        <div class="tools" id="tools">
        <input id="filter" placeholder="筛选当前目录" style="flex:1;min-width:120px">
        <button id="mkdir">新建文件夹</button>
        <input id="file" type="file" multiple style="display:none">
        <button class="primary" id="upload">上传</button>
        </div>
        </header>
        <main><div class="grid" id="grid"></div></main>
        <div id="player"><button id="close" aria-label="关闭">✕</button><div id="stage"></div></div>
        <div id="tip"></div>
        <script>
        const DATA = \(json);
        const crumbs = document.getElementById('crumbs');
        const grid = document.getElementById('grid');
        const player = document.getElementById('player');
        const stage = document.getElementById('stage');
        const tip = document.getElementById('tip');
        let keyword = '';

        function esc(value) {
          const box = document.createElement('div');
          box.textContent = value;
          return box.innerHTML;
        }
        function toast(message) {
          tip.textContent = message;
          tip.classList.add('on');
          clearTimeout(toast.timer);
          toast.timer = setTimeout(() => tip.classList.remove('on'), 2600);
        }
        function renderCrumbs() {
          crumbs.innerHTML = DATA.crumbs.map((crumb, index) =>
            index === DATA.crumbs.length - 1 ? esc(crumb.name) :
            '<a href="' + esc(crumb.href) + '">' + esc(crumb.name) + '</a>'
          ).join(' / ');
        }
        function iconFor(entry) {
          if (entry.kind === 'video') return '🎬';
          if (entry.kind === 'audio') return '🎵';
          if (entry.kind === 'image') return '🖼️';
          if (entry.kind === 'pdf') return '📄';
          return '📃';
        }
        function render() {
          renderCrumbs();
          const query = keyword.trim().toLowerCase();
          const items = DATA.entries.filter(e => !query || e.name.toLowerCase().includes(query));
          if (!items.length) {
            grid.innerHTML = '<div class="empty">' + (DATA.entries.length ? '没有匹配的文件' : '这里还没有文件') + '</div>';
            return;
          }
          grid.innerHTML = items.map((entry, index) => {
            if (entry.isDir) {
              return '<div class="card" data-index="' + index + '"><div class="icon">📁</div><div class="name">' + esc(entry.name) + '</div><div class="meta">文件夹</div></div>';
            }
            return '<div class="card" data-index="' + index + '"><button class="del" data-index="' + index + '">废纸篓</button><div class="icon">' + iconFor(entry) + '</div><div class="name">' + esc(entry.name) + '</div><div class="meta">' + esc(entry.size) + ' · ' + esc(entry.modified) + '</div></div>';
          }).join('');
          grid.querySelectorAll('.card').forEach(card => {
            card.onclick = event => {
              if (event.target.classList.contains('del')) return;
              const entry = DATA.entries[Number(card.dataset.index)];
              if (entry.isDir) { location.href = entry.href; return; }
              openFile(entry);
            };
          });
          grid.querySelectorAll('.del').forEach(button => {
            button.onclick = event => {
              event.stopPropagation();
              removeFile(DATA.entries[Number(button.dataset.index)]);
            };
          });
        }
        function closePlayer() {
          stage.innerHTML = '';
          player.classList.remove('on');
        }
        function openFile(entry) {
          const playable = ['video', 'audio', 'image', 'pdf'].includes(entry.kind);
          if (!playable) { location.href = entry.href; return; }
          let node;
          if (entry.kind === 'pdf') {
            node = document.createElement('iframe');
            node.src = entry.href;
          } else {
            node = document.createElement(entry.kind === 'image' ? 'img' : entry.kind);
            node.src = entry.href;
            if (entry.kind === 'video') { node.controls = true; node.playsInline = true; node.autoplay = true; }
            if (entry.kind === 'audio') { node.controls = true; }
          }
          stage.innerHTML = '';
          stage.appendChild(node);
          const caption = document.createElement('div');
          caption.className = 'caption';
          caption.innerHTML = esc(entry.name) + ' · <a href="' + esc(entry.href) + '" download>下载</a>';
          stage.appendChild(caption);
          player.classList.add('on');
        }
        function removeFile(entry) {
          if (!confirm('将「' + entry.name + '」移到废纸篓？')) return;
          run(async () => {
            const response = await fetch(entry.href, {method: 'DELETE'});
            if (!response.ok) throw new Error('移到废纸篓失败，稍后再试');
          });
        }
        async function run(task) {
          try { await task(); location.reload(); }
          catch (error) { toast(error.message); }
        }
        document.getElementById('close').onclick = closePlayer;
        player.onclick = event => { if (event.target === player) closePlayer(); };
        document.getElementById('filter').oninput = event => { keyword = event.target.value; render(); };
        if (!DATA.uploadBase) {
          document.getElementById('tools').style.display = 'none';
        } else {
          document.getElementById('upload').onclick = () => run(async () => {
            const files = document.getElementById('file').files;
            if (!files.length) throw new Error('先选择文件');
            for (const file of files) {
              const response = await fetch(DATA.uploadBase + encodeURIComponent(file.name), {method: 'PUT', body: file});
              if (!response.ok) throw new Error(file.name + ' 上传失败，检查磁盘空间后再试');
            }
          });
          document.getElementById('mkdir').onclick = () => run(async () => {
            const name = prompt('文件夹名');
            if (!name) return;
            const response = await fetch(DATA.uploadBase + encodeURIComponent(name) + '/', {method: 'MKCOL'});
            if (!response.ok) throw new Error('创建失败，换个名字再试');
          });
        }
        render();
        </script></body></html>
        """
    }

    private static func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }
}
