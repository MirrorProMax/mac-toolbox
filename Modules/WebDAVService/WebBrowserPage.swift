import Foundation

/// #08 网页文件浏览器的页面外壳。
///
/// 只负责渲染单页，和历史的文件列表页互不干扰：
/// 老地址 `/` 与 `/<共享名>/…` 保持原样供其他 App 按路径取文件，
/// 新地址 `/web/…` 用这套页面，支持图标 / 列表 / 分栏三种视图和媒体在线播放。
/// 数据由 WebFileServer 序列化成 JSON 后传入，避免两处重复拼装。
struct WebBrowserPage {
    static func render(title: String, json: String) -> String {
        """
        <!doctype html>
        <html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
        <title>\(escapeHTML(title))</title>
        <style>
        *{box-sizing:border-box}
        body{margin:0;font:15px -apple-system,BlinkMacSystemFont,sans-serif;color:#1d1d1f;background:#f5f5f7}
        header{position:sticky;top:0;padding:14px 18px;background:rgba(245,245,247,.93);backdrop-filter:blur(12px);border-bottom:1px solid #e5e5ea;z-index:5}
        .top{display:flex;align-items:center;gap:12px;margin-bottom:8px}
        h1{font-size:17px;margin:0;font-weight:600;flex:1}
        .views{display:flex;border:1px solid #d2d2d7;border-radius:8px;overflow:hidden;background:#fff}
        .views button{border:0;border-radius:0;padding:5px 12px;font-size:13px;background:#fff;color:#6e6e73}
        .views button+button{border-left:1px solid #d2d2d7}
        .views button.on{background:#0066cc;color:#fff}
        nav{font-size:13px;color:#6e6e73;line-height:1.7;word-break:break-all}
        nav a{color:#0066cc;text-decoration:none}
        .tools{display:flex;gap:8px;flex-wrap:wrap;margin-top:10px}
        input,button{font:inherit;padding:7px 11px;border:1px solid #d2d2d7;border-radius:8px;background:#fff;color:#1d1d1f}
        button{cursor:pointer}
        button.primary{background:#0066cc;color:#fff;border-color:#0066cc}
        main{padding:16px 18px 48px}
        .grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(150px,1fr));gap:12px}
        .grid.list-mode,.grid.column-mode{display:block}
        .card{background:#fff;border:1px solid #e5e5ea;border-radius:12px;padding:12px;position:relative;min-height:108px;display:flex;flex-direction:column;gap:6px;cursor:pointer}
        .card:hover{border-color:#b7b7bc}
        .icon{font-size:26px;line-height:1}
        .name{font-size:13px;word-break:break-all;line-height:1.35;flex:1}
        .meta{font-size:11px;color:#86868b}
        .del{position:absolute;top:8px;right:8px;padding:2px 7px;font-size:12px;border-radius:6px;color:#b3261e}
        .empty{color:#86868b;padding:24px 0}
        table.list{width:100%;border-collapse:collapse;background:#fff;border:1px solid #e5e5ea;border-radius:12px;overflow:hidden}
        table.list th,table.list td{text-align:left;padding:9px 12px;border-bottom:1px solid #eee;font-size:13px}
        table.list th{font-size:12px;color:#86868b;font-weight:500;background:#fafafa}
        table.list tr:last-child td{border-bottom:0}
        table.list tbody tr{cursor:pointer}
        table.list tbody tr:hover{background:#f2f7ff}
        table.list td:first-child{word-break:break-all}
        table.list td:first-child span:first-child{margin-right:8px}
        table.list td:nth-child(2),table.list td:nth-child(3){color:#86868b;white-space:nowrap}
        table.list button{padding:2px 8px;font-size:12px;border-radius:6px;color:#b3261e}
        .cols{display:flex;align-items:stretch;gap:0;overflow-x:auto;padding-bottom:8px}
        .col{flex:0 0 230px;max-width:230px;background:#fff;border:1px solid #e5e5ea;border-right:0;min-height:420px;display:flex;flex-direction:column}
        .col:first-child{border-radius:12px 0 0 12px}
        .col:last-child{border-right:1px solid #e5e5ea;border-radius:0 12px 12px 0}
        .coltitle{padding:9px 12px;font-size:12px;color:#86868b;border-bottom:1px solid #eee;background:#fafafa;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
        .colbody{overflow:auto;max-height:66vh;flex:1}
        .crow{padding:7px 10px;display:flex;align-items:center;gap:7px;font-size:13px;cursor:pointer;white-space:nowrap}
        .crow:hover{background:#f2f7ff}
        .crow.sel{background:#0066cc;color:#fff}
        .cname{overflow:hidden;text-overflow:ellipsis}
        .cempty{padding:16px 12px;color:#86868b;font-size:12px}
        .pbody{padding:14px;display:flex;flex-direction:column;gap:10px;font-size:13px;word-break:break-all}
        .pbody video,.pbody img{max-width:100%;max-height:280px;border-radius:6px}
        .pbody audio{width:100%}
        .pbody iframe{width:100%;height:280px;border:0;background:#f5f5f7}
        .pico{font-size:40px;text-align:center;padding:18px 0}
        .pname{font-weight:600}
        .pbody a{color:#0066cc}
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
        <div class="top"><h1>文件浏览器</h1>
        <div class="views"><button data-view="icon">图标</button><button data-view="list">列表</button><button data-view="column">分栏</button></div>
        </div>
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
        const crumbsEl = document.getElementById('crumbs');
        const grid = document.getElementById('grid');
        const tools = document.getElementById('tools');
        const player = document.getElementById('player');
        const stage = document.getElementById('stage');
        const tip = document.getElementById('tip');
        let keyword = '';
        let view = localStorage.getItem('webview') || 'icon';
        if (!['icon', 'list', 'column'].includes(view)) view = 'icon';
        let activeUploadBase = DATA.uploadBase;
        let columns = [];
        let selectedFile = null;
        const currentPath = DATA.crumbs[DATA.crumbs.length - 1].href;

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
          crumbsEl.innerHTML = DATA.crumbs.map((crumb, index) =>
            index === DATA.crumbs.length - 1 ? esc(crumb.name) :
            '<a href="' + esc(crumb.href) + '">' + esc(crumb.name) + '</a>'
          ).join(' / ');
        }
        function updateTools() {
          tools.style.display = activeUploadBase ? 'flex' : 'none';
        }
        function iconFor(entry) {
          if (entry.kind === 'video') return '🎬';
          if (entry.kind === 'audio') return '🎵';
          if (entry.kind === 'image') return '🖼️';
          if (entry.kind === 'pdf') return '📄';
          return '📃';
        }
        function filtered(entries) {
          const query = keyword.trim().toLowerCase();
          return entries.filter(e => !query || e.name.toLowerCase().includes(query));
        }
        function bindRows(root, entries, onClick) {
          root.querySelectorAll('[data-index]').forEach(node => {
            node.onclick = event => {
              if (event.target.classList.contains('del')) return;
              onClick(entries[Number(node.dataset.index)]);
            };
          });
          root.querySelectorAll('.del').forEach(button => {
            button.onclick = event => {
              event.stopPropagation();
              removeFile(entries[Number(button.dataset.index)]);
            };
          });
        }
        function emptyHTML(total) {
          return '<div class="empty">' + (total ? '没有匹配的文件' : '这里还没有文件') + '</div>';
        }
        function renderIcon() {
          const items = filtered(DATA.entries);
          if (!items.length) { grid.innerHTML = emptyHTML(DATA.entries.length); return; }
          grid.innerHTML = items.map((entry, index) => {
            if (entry.isDir) {
              return '<div class="card" data-index="' + index + '"><div class="icon">📁</div><div class="name">' + esc(entry.name) + '</div><div class="meta">文件夹</div></div>';
            }
            return '<div class="card" data-index="' + index + '"><button class="del" data-index="' + index + '">废纸篓</button><div class="icon">' + iconFor(entry) + '</div><div class="name">' + esc(entry.name) + '</div><div class="meta">' + esc(entry.size) + ' · ' + esc(entry.modified) + '</div></div>';
          }).join('');
          bindRows(grid, items, handleEntry);
        }
        function renderList() {
          const items = filtered(DATA.entries);
          if (!items.length) { grid.innerHTML = emptyHTML(DATA.entries.length); return; }
          grid.innerHTML = '<table class="list"><thead><tr><th>名称</th><th>大小</th><th>修改日期</th><th></th></tr></thead><tbody>' +
            items.map((entry, index) => {
              const del = entry.isDir ? '' : '<button class="del" data-index="' + index + '">废纸篓</button>';
              return '<tr data-index="' + index + '"><td><span>' + (entry.isDir ? '📁' : iconFor(entry)) + '</span><span>' + esc(entry.name) + '</span></td><td>' + esc(entry.size) + '</td><td>' + esc(entry.modified) + '</td><td>' + del + '</td></tr>';
            }).join('') + '</tbody></table>';
          bindRows(grid, items, handleEntry);
        }
        function handleEntry(entry) {
          if (entry.isDir) location.href = entry.href;
          else openFile(entry);
        }
        function trimSlash(name) {
          return name.endsWith('/') ? name.slice(0, -1) : name;
        }
        function apiFor(webPath) {
          return '/web/api/list' + (webPath.startsWith('/web') ? webPath.slice(4) : webPath);
        }
        async function loadPath(webPath) {
          const response = await fetch(apiFor(webPath));
          if (!response.ok) throw new Error('读取目录失败，稍后再试');
          return response.json();
        }
        async function initColumns() {
          const paths = DATA.crumbs.map(crumb => crumb.href);
          columns = [];
          try {
            for (let i = 0; i < paths.length; i++) {
              const payload = paths[i] === currentPath ? DATA : await loadPath(paths[i]);
              columns.push({
                path: paths[i],
                data: payload,
                selected: DATA.crumbs[i + 1] ? DATA.crumbs[i + 1].name : null
              });
            }
            renderColumns();
          } catch (error) { toast(error.message); }
        }
        function renderColumns() {
          const parts = columns.map((column, index) => {
            const name = DATA.crumbs[index] ? DATA.crumbs[index].name : '文件夹';
            const rows = column.data.entries.length
              ? column.data.entries.map((entry, rowIndex) => {
                  const selected = trimSlash(entry.name) === column.selected ? ' sel' : '';
                  return '<div class="crow' + selected + '" data-col="' + index + '" data-index="' + rowIndex + '"><span>' + (entry.isDir ? '📁' : iconFor(entry)) + '</span><span class="cname">' + esc(entry.name) + '</span></div>';
                }).join('')
              : '<div class="cempty">空文件夹</div>';
            return '<div class="col"><div class="coltitle">' + esc(name) + '</div><div class="colbody">' + rows + '</div></div>';
          }).join('');
          grid.innerHTML = '<div class="cols">' + parts + '<div class="col"><div class="coltitle">预览</div><div class="colbody"><div class="pbody" id="preview"></div></div></div></div>';
          grid.querySelectorAll('.crow').forEach(row => {
            row.onclick = () => selectColumnEntry(Number(row.dataset.col), Number(row.dataset.index));
          });
          renderPreview();
        }
        async function selectColumnEntry(columnIndex, rowIndex) {
          const column = columns[columnIndex];
          const entry = column.data.entries[rowIndex];
          if (!entry.isDir) {
            column.selected = entry.name;
            selectedFile = entry;
            renderColumns();
            return;
          }
          columns = columns.slice(0, columnIndex + 1);
          columns[columnIndex].selected = trimSlash(entry.name);
          selectedFile = null;
          try {
            const payload = await loadPath(entry.href);
            columns.push({path: entry.href, data: payload, selected: null});
            DATA.crumbs = payload.crumbs;
            DATA.uploadBase = payload.uploadBase;
            activeUploadBase = payload.uploadBase;
            renderCrumbs();
            updateTools();
            history.pushState({}, '', entry.href);
            renderColumns();
          } catch (error) { toast(error.message); }
        }
        function renderPreview() {
          const box = document.getElementById('preview');
          if (!box) return;
          if (!selectedFile) { box.innerHTML = '<div class="cempty">选一个文件查看</div>'; return; }
          const entry = selectedFile;
          let content;
          if (entry.kind === 'video' || entry.kind === 'audio' || entry.kind === 'image') {
            const tag = entry.kind === 'image' ? 'img' : entry.kind;
            content = '<' + tag + ' src="' + esc(entry.href) + '"' + (tag === 'img' ? '' : ' controls') + (tag === 'video' ? ' playsinline' : '') + '></' + tag + '>';
          } else if (entry.kind === 'pdf') {
            content = '<iframe src="' + esc(entry.href) + '"></iframe>';
          } else {
            content = '<div class="pico">' + iconFor(entry) + '</div><div class="pname">' + esc(entry.name) + '</div><div class="pmeta">' + esc(entry.size) + ' · ' + esc(entry.modified) + '</div><button id="popen">打开</button>';
          }
          box.innerHTML = content + '<div class="pmeta">' + esc(entry.name) + '</div><a href="' + esc(entry.href) + '" download>下载</a>';
          const open = document.getElementById('popen');
          if (open) open.onclick = () => openFile(entry);
        }
        function applyView() {
          document.querySelectorAll('.views button').forEach(button => {
            button.classList.toggle('on', button.dataset.view === view);
          });
          grid.className = 'grid ' + view + '-mode';
          grid.innerHTML = '';
          selectedFile = null;
          if (view === 'icon') renderIcon();
          else if (view === 'list') renderList();
          else initColumns();
        }
        document.querySelectorAll('.views button').forEach(button => {
          button.onclick = () => {
            const next = button.dataset.view;
            localStorage.setItem('webview', next);
            if (next === view) return;
            view = next;
            if (location.pathname !== currentPath) { location.href = currentPath; return; }
            applyView();
          };
        });
        window.addEventListener('popstate', () => location.reload());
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
        document.getElementById('filter').oninput = event => {
          keyword = event.target.value;
          if (view === 'icon') renderIcon();
          else if (view === 'list') renderList();
        };
        document.getElementById('upload').onclick = () => run(async () => {
          const files = document.getElementById('file').files;
          if (!files.length) throw new Error('先选择文件');
          for (const file of files) {
            const response = await fetch(activeUploadBase + encodeURIComponent(file.name), {method: 'PUT', body: file});
            if (!response.ok) throw new Error(file.name + ' 上传失败，检查磁盘空间后再试');
          }
        });
        document.getElementById('mkdir').onclick = () => run(async () => {
          const name = prompt('文件夹名');
          if (!name) return;
          const response = await fetch(activeUploadBase + encodeURIComponent(name) + '/', {method: 'MKCOL'});
          if (!response.ok) throw new Error('创建失败，换个名字再试');
        });
        renderCrumbs();
        updateTools();
        applyView();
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
