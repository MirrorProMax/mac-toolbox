import Foundation

/// #08 网页文件浏览器的页面外壳。
///
/// 只负责渲染单页，和历史的文件列表页互不干扰：
/// 老地址 `/` 与 `/<共享名>/…` 保持原样供其他 App 按路径取文件，
/// 新地址 `/web/…` 用这套页面，提供图标 / 列表 / 分栏三种视图、
/// 缩略图预览、键盘导航、排序、筛选和媒体在线播放。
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
        .tools{display:flex;gap:8px;flex-wrap:wrap;margin-top:10px;align-items:center}
        input,button,select{font:inherit;padding:7px 11px;border:1px solid #d2d2d7;border-radius:8px;background:#fff;color:#1d1d1f}
        button{cursor:pointer}
        button.primary{background:#0066cc;color:#fff;border-color:#0066cc}
        .hint{font-size:11px;color:#86868b;margin-left:auto}
        .toggle{display:flex;align-items:center;gap:5px;font-size:12px;color:#6e6e73;white-space:nowrap;cursor:pointer}
        .toggle input{padding:0;width:15px;height:15px;accent-color:#0066cc}
        main{padding:16px 18px 48px}
        .grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(150px,1fr));gap:12px}
        .grid.list-mode,.grid.column-mode{display:block}
        .card{background:#fff;border:1px solid #e5e5ea;border-radius:12px;padding:10px;position:relative;display:flex;flex-direction:column;gap:6px;cursor:pointer;min-width:0}
        .card:hover{border-color:#b7b7bc}
        .card.sel,table.list tbody tr.sel,.crow.sel{background:#e8f2ff;border-color:#0066cc}
        .thumbbox{position:relative;width:100%;aspect-ratio:4/3;border-radius:8px;background:#f2f2f7;display:flex;align-items:center;justify-content:center;overflow:hidden;flex:none}
        .thumbbox .emoji{font-size:30px;line-height:1}
        .thumbbox img{position:absolute;inset:0;width:100%;height:100%;object-fit:cover}
        .thumbbox.contain img{object-fit:contain}
        .name{font-size:13px;word-break:break-all;line-height:1.35}
        .meta{font-size:11px;color:#86868b}
        .del{position:absolute;top:16px;right:16px;padding:2px 7px;font-size:12px;border-radius:6px;color:#b3261e;background:rgba(255,255,255,.92)}
        .empty{color:#86868b;padding:24px 0}
        table.list{width:100%;border-collapse:collapse;background:#fff;border:1px solid #e5e5ea;border-radius:12px;overflow:hidden}
        table.list th,table.list td{text-align:left;padding:9px 12px;border-bottom:1px solid #eee;font-size:13px}
        table.list th{font-size:12px;color:#86868b;font-weight:500;background:#fafafa;cursor:pointer;user-select:none;white-space:nowrap}
        table.list th.on{color:#0066cc}
        table.list tr:last-child td{border-bottom:0}
        table.list tbody tr{cursor:pointer}
        table.list tbody tr:hover{background:#f2f7ff}
        table.list .namecell{display:flex;align-items:center;gap:9px;word-break:break-all}
        table.list .mini{width:30px;height:30px;border-radius:5px;position:relative;flex:none;background:#f2f2f7;display:flex;align-items:center;justify-content:center;overflow:hidden}
        table.list .mini img{position:absolute;inset:0;width:100%;height:100%;object-fit:cover}
        table.list td:nth-child(3),table.list td:nth-child(4){color:#86868b;white-space:nowrap}
        table.list button{padding:2px 8px;font-size:12px;border-radius:6px;color:#b3261e}
        .cols{display:flex;align-items:stretch;gap:0;overflow-x:auto;padding-bottom:8px;min-height:430px}
        .col{flex:0 0 auto;background:#fff;border:1px solid #e5e5ea;border-right:0;display:flex;flex-direction:column;min-height:420px}
        .col:first-child{border-radius:12px 0 0 12px}
        .col:last-child{border-right:1px solid #e5e5ea;border-radius:0 12px 12px 0}
        .coltitle{padding:9px 12px;font-size:12px;color:#86868b;border-bottom:1px solid #eee;background:#fafafa;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
        .col.active .coltitle{background:#0066cc;color:#fff}
        .colbody{overflow:auto;max-height:66vh;flex:1}
        .crow{padding:6px 10px;display:flex;align-items:flex-start;gap:8px;font-size:13px;cursor:pointer}
        .crow:hover{background:#f2f7ff}
        .crow.sel{background:#0066cc;color:#fff}
        .cico{width:18px;text-align:center;flex:none;font-size:14px;line-height:1.4}
        .cname{flex:1;min-width:0;overflow-wrap:anywhere;word-break:break-word}
        .cempty{padding:16px 12px;color:#86868b;font-size:12px}
        .pbody{padding:14px;display:flex;flex-direction:column;gap:10px;font-size:13px;word-break:break-all}
        .col.preview{flex:1 1 320px;max-width:none;min-width:230px}
        .pbody video,.pbody img{width:100%;max-width:100%;max-height:62vh;object-fit:contain;border-radius:6px;background:#000}
        .pbody audio{width:100%}
        .pbody iframe{width:100%;height:62vh;border:0;background:#f5f5f7}
        .pico{font-size:40px;text-align:center;padding:18px 0}
        .pname{font-weight:600}
        .pbody a{color:#0066cc}
        #player{position:fixed;inset:0;background:rgba(0,0,0,.94);display:none;align-items:center;justify-content:center;z-index:20;padding:20px}
        #player.on{display:flex}
        #stage{width:100%;max-width:1600px;text-align:center;color:#fff}
        #stage video{display:block;width:100%;height:calc(100vh - 96px);object-fit:contain;background:#000;border-radius:8px}
        #stage img{display:block;max-width:100%;max-height:calc(100vh - 96px);object-fit:contain;margin:0 auto;border-radius:8px}
        #stage audio{width:min(480px,100%)}
        #stage iframe{width:100%;height:calc(100vh - 96px);border:0;background:#fff;border-radius:8px}
        #stage .caption{font-size:13px;margin-top:12px;color:#d8d8dc;word-break:break-all}
        #stage .caption a{color:#7ab4ff}
        #close{position:fixed;top:calc(14px + env(safe-area-inset-top));right:16px;background:rgba(255,255,255,.16);border:0;color:#fff;font-size:18px;width:38px;height:38px;border-radius:50%}
        @media (max-width:767px){
        #player{padding:0}
        #stage{width:100%;max-width:none}
        #stage video{height:100vh;border-radius:0}
        #stage img{max-width:100vw;max-height:100vh;border-radius:0}
        #stage iframe{height:100vh;border-radius:0}
        #stage .caption{position:fixed;left:0;right:0;bottom:0;margin:0;padding:9px 14px;background:rgba(0,0,0,.72)}
        #close{top:calc(10px + env(safe-area-inset-top));right:10px}
        }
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
        <select id="sort"><option value="name">名称</option><option value="sizeValue">大小</option><option value="dateValue">修改日期</option></select>
        <button id="sortdir" title="切换排序方向">顺序 ↑</button>
        <label class="toggle"><input type="checkbox" id="hidden">显示隐藏项</label>
        <button id="mkdir">新建文件夹</button>
        <input id="file" type="file" multiple style="display:none">
        <button class="primary" id="upload">上传</button>
        <span class="hint">方向键选择 · Enter 打开 · 退格返回上级</span>
        </div>
        </header>
        <main><div class="grid" id="grid" tabindex="0"></div></main>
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
        let sortKey = localStorage.getItem('websort') || 'name';
        const defaultAsc = key => key !== 'sizeValue';
        const savedAsc = localStorage.getItem('websortasc');
        let sortAsc = savedAsc === null ? defaultAsc(sortKey) : savedAsc !== '0';
        var showHidden = localStorage.getItem('webhidden') === '1';
        let activeUploadBase = DATA.uploadBase;
        let columns = [];
        let focus = {col: -1, row: 0};
        let currentPath = DATA.crumbs[DATA.crumbs.length - 1].href;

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
        function trimSlash(name) {
          return name.endsWith('/') ? name.slice(0, -1) : name;
        }
        function iconFor(entry) {
          if (entry.isDir) return '📁';
          if (entry.kind === 'video') return '🎬';
          if (entry.kind === 'audio') return '🎵';
          if (entry.kind === 'image') return '🖼️';
          if (entry.kind === 'pdf') return '📄';
          return '📃';
        }
        function isHidden(name) {
          return name.startsWith('.') || name.startsWith('$');
        }
        function visible(entries) {
          const query = keyword.trim().toLowerCase();
          const items = entries.filter(e =>
            (showHidden || !isHidden(e.name)) && (!query || e.name.toLowerCase().includes(query)));
          items.sort((a, b) => {
            if (a.isDir !== b.isDir) return a.isDir ? -1 : 1;
            let diff = 0;
            if (sortKey === 'name') diff = a.name.localeCompare(b.name, 'zh-CN');
            else diff = (a[sortKey] || 0) - (b[sortKey] || 0);
            return sortAsc ? diff : -diff;
          });
          return items;
        }
        function thumbHTML(entry, cls, contain) {
          const box = cls ? ' class="' + cls + '"' : '';
          const fit = contain ? ' contain' : '';
          if (!entry.thumb) return '<span' + box + '><span class="emoji">' + iconFor(entry) + '</span></span>';
          return '<span' + box + '><span class="emoji">' + iconFor(entry) + '</span>' +
            '<img src="' + esc(entry.thumb) + '" loading="lazy" onerror="this.remove()"></span>';
        }
        function renderCrumbs() {
          crumbsEl.innerHTML = DATA.crumbs.map((crumb, index) =>
            index === DATA.crumbs.length - 1 ? esc(crumb.name) :
            '<a href="' + esc(crumb.href) + '">' + esc(crumb.name) + '</a>'
          ).join(' / ');
        }
        function updateTools() {
          tools.style.display = activeUploadBase ? 'flex' : 'none';
          document.getElementById('sort').value = sortKey;
          const dir = document.getElementById('sortdir');
          dir.textContent = sortAsc ? '顺序 ↑' : '倒序 ↓';
          dir.title = sortAsc ? '点一下改为倒序' : '点一下改为顺序';
          document.getElementById('hidden').checked = showHidden;
        }
        function bindRows(root, entries, col) {
          const selector = '[data-col="' + col + '"][data-row]';
          root.querySelectorAll(selector).forEach(node => {
            node.onclick = event => {
              if (event.target.closest('.del')) return;
              const row = Number(node.dataset.row);
              if (col >= 0) focusEntry(col, row);
              else { focus = {col: -1, row: row}; highlight(); handleEntry(entries[row]); }
            };
          });
          if (col < 0) {
            root.querySelectorAll('.del').forEach(button => {
              button.onclick = event => {
                event.stopPropagation();
                removeFile(entries[Number(button.dataset.row)]);
              };
            });
          }
        }
        function highlight() {
          document.querySelectorAll('.sel').forEach(node => node.classList.remove('sel'));
          document.querySelectorAll('.col').forEach(node => node.classList.remove('active'));
          const target = document.querySelector('[data-col="' + focus.col + '"][data-row="' + focus.row + '"]');
          if (target) {
            target.classList.add('sel');
            target.scrollIntoView({block: 'nearest', inline: 'nearest'});
          }
          if (focus.col >= 0 && columns[focus.col]) {
            const colNode = document.querySelectorAll('.col')[focus.col];
            if (colNode) colNode.classList.add('active');
          }
        }
        function emptyHTML(total) {
          return '<div class="empty">' + (total ? '没有匹配的文件' : '还没有文件') + '</div>';
        }
        function renderIcon() {
          const items = visible(DATA.entries);
          if (!items.length) { grid.innerHTML = emptyHTML(DATA.entries.length); return; }
          grid.innerHTML = items.map((entry, index) => {
            const del = entry.isDir ? '' : '<button class="del">废纸篓</button>';
            return '<div class="card" data-col="-1" data-row="' + index + '">' + del +
              thumbHTML(entry, 'thumbbox') + '<div class="name">' + esc(entry.name) + '</div>' +
              '<div class="meta">' + (entry.isDir ? '文件夹' : esc(entry.size) + ' · ' + esc(entry.modified)) + '</div></div>';
          }).join('');
          bindRows(grid, items, -1);
          highlight();
        }
        function sortHeader(key, label) {
          return '<th data-sort="' + key + '" class="' + (sortKey === key ? 'on' : '') + '">' +
            label + (sortKey === key ? (sortAsc ? ' ↑' : ' ↓') : '') + '</th>';
        }
        function renderList() {
          const items = visible(DATA.entries);
          if (!items.length) {
            grid.innerHTML = '<table class="list"><thead><tr>' + sortHeader('name', '名称') +
              sortHeader('sizeValue', '大小') + sortHeader('dateValue', '修改日期') + '<th></th></tr></thead><tbody><tr><td colspan="4">' +
              emptyHTML(DATA.entries.length) + '</td></tr></tbody></table>';
          } else {
            grid.innerHTML = '<table class="list"><thead><tr>' + sortHeader('name', '名称') +
              sortHeader('sizeValue', '大小') + sortHeader('dateValue', '修改日期') + '<th></th></tr></thead><tbody>' +
              items.map((entry, index) => {
                const del = entry.isDir ? '' : '<button class="del">废纸篓</button>';
                return '<tr data-col="-1" data-row="' + index + '"><td><div class="namecell">' +
                  thumbHTML(entry, 'mini') + '<span>' + esc(entry.name) + '</span></div></td><td>' +
                  esc(entry.size) + '</td><td>' + esc(entry.modified) + '</td><td>' + del + '</td></tr>';
              }).join('') + '</tbody></table>';
          }
          grid.querySelectorAll('[data-sort]').forEach(node => {
            node.onclick = () => setSort(node.dataset.sort);
          });
          bindRows(grid, items, -1);
          highlight();
        }
        function setSort(key) {
          if (sortKey === key) sortAsc = !sortAsc;
          else { sortKey = key; sortAsc = defaultAsc(key); }
          localStorage.setItem('websort', sortKey);
          localStorage.setItem('websortasc', sortAsc ? '1' : '0');
          updateTools();
          applyView();
        }
        function toggleDirection() {
          sortAsc = !sortAsc;
          localStorage.setItem('websortasc', sortAsc ? '1' : '0');
          updateTools();
          applyView();
        }
        function handleEntry(entry) {
          if (entry.isDir) location.href = entry.href;
          else openFile(entry);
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
              // 当前目录那一列不能共用 DATA 引用：focusEntry 展开子目录会改 DATA.entries，
              // 共享引用会把父列内容一起改成子目录的内容。做一份快照，数组也复制。
              const payload = paths[i] === currentPath
                ? Object.assign({}, DATA, {crumbs: DATA.crumbs.slice(), entries: DATA.entries.slice()})
                : await loadPath(paths[i]);
              columns.push({title: DATA.crumbs[i].name, path: paths[i], data: payload,
                selected: DATA.crumbs[i + 1] ? trimSlash(DATA.crumbs[i + 1].name) : null});
            }
            focus = {col: columns.length - 1, row: 0};
            renderColumns();
          } catch (error) { toast(error.message); }
        }
        const measureCanvas = document.createElement('canvas');
        const measureCtx = measureCanvas.getContext('2d');
        function columnWidth(entries) {
          measureCtx.font = '13px -apple-system,BlinkMacSystemFont,sans-serif';
          const widths = entries.map(e => measureCtx.measureText(e.name).width).sort((a, b) => b - a);
          const second = widths.length > 1 ? widths[1] : (widths[0] || 0);
          return Math.round(Math.max(160, Math.min(420, second + 54)));
        }
        function renderColumns() {
          const parts = columns.map((column, index) => {
            const items = visible(column.data.entries);
            const rows = items.length
              ? items.map((entry, rowIndex) =>
                  '<div class="crow" data-col="' + index + '" data-row="' + rowIndex + '">' +
                  '<span class="cico">' + iconFor(entry) + '</span><span class="cname">' + esc(entry.name) + '</span></div>'
                ).join('')
              : '<div class="cempty">空文件夹</div>';
            const width = columnWidth(items);
            return '<div class="col" style="flex-basis:' + width + 'px;width:' + width + 'px"><div class="coltitle">' + esc(column.title) + '</div><div class="colbody">' + rows + '</div></div>';
          }).join('');
          grid.innerHTML = '<div class="cols">' + parts +
            '<div class="col preview"><div class="coltitle">预览</div><div class="colbody"><div class="pbody" id="preview"></div></div></div></div>';
          columns.forEach((column, index) => {
            bindRows(grid, visible(column.data.entries), index);
          });
          highlight();
          renderPreview();
        }
        function focusedEntry() {
          if (focus.col < 0 || !columns[focus.col]) return null;
          const items = visible(columns[focus.col].data.entries);
          return items[focus.row] || null;
        }
        let navSeq = 0;
        async function focusEntry(col, row) {
          const column = columns[col];
          if (!column) return;
          const entry = visible(column.data.entries)[row];
          if (!entry) return;
          focus = {col: col, row: row};
          column.selected = trimSlash(entry.name);
          highlight();
          const seq = ++navSeq;
          if (!entry.isDir) { renderPreview(); return; }
          // 访达规则：选中文件夹就立即在右栏展开，不必按方向键右。
          try {
            const payload = await loadPath(entry.href);
            if (seq !== navSeq) return;
            columns = columns.slice(0, col + 1);
            columns.push({title: trimSlash(entry.name), path: entry.href, data: payload, selected: null});
            DATA.crumbs = payload.crumbs;
            DATA.entries = payload.entries;
            DATA.uploadBase = payload.uploadBase;
            activeUploadBase = payload.uploadBase;
            currentPath = entry.href;
            renderCrumbs();
            updateTools();
            history.pushState({}, '', entry.href);
            focus = {col: col, row: row};
            renderColumns();
          } catch (error) { if (seq === navSeq) toast(error.message); }
        }
        function stepColumn(step) {
          const next = focus.col + step;
          if (next < 0 || next >= columns.length) return;
          focus = {col: next, row: 0};
          highlight();
          renderPreview();
        }
        function renderPreview() {
          const box = document.getElementById('preview');
          if (!box) return;
          const entry = focusedEntry();
          if (!entry) { box.innerHTML = '<div class="cempty">用方向键选一个文件查看</div>'; return; }
          let content;
          if (entry.kind === 'image') {
            content = '<img src="' + esc(entry.href) + '" alt="">';
          } else if (entry.kind === 'video' || entry.kind === 'audio') {
            content = '<' + entry.kind + ' src="' + esc(entry.href) + '" controls playsinline preload="metadata"></' + entry.kind + '>';
          } else if (entry.kind === 'pdf') {
            content = '<iframe src="' + esc(entry.href) + '"></iframe>';
          } else {
            content = thumbHTML(entry, 'thumbbox contain');
          }
          box.innerHTML = '<div class="pname">' + esc(entry.name) + '</div>' + content +
            '<div class="meta">' + (entry.isDir ? '文件夹' : esc(entry.size) + ' · ' + esc(entry.modified)) + '</div>' +
            (entry.isDir ? '' : '<div><a href="' + esc(entry.href) + '" download>下载</a></div>');
        }
        function applyView() {
          document.querySelectorAll('.views button').forEach(button => {
            button.classList.toggle('on', button.dataset.view === view);
          });
          grid.className = 'grid ' + view + '-mode';
          grid.innerHTML = '';
          focus = {col: -1, row: 0};
          if (view === 'icon') renderIcon();
          else if (view === 'list') renderList();
          else initColumns();
        }
        function goUp() {
          if (DATA.crumbs.length < 2) return;
          const parent = DATA.crumbs[DATA.crumbs.length - 2].href;
          if (parent.startsWith('/web/')) location.href = parent;
        }
        function columnKey(event) {
          const key = event.key;
          if (!columns.length) return;
          const items = visible(columns[focus.col].data.entries);
          if (key === 'ArrowDown' || key === 'ArrowUp') {
            event.preventDefault();
            if (!items.length) return;
            const step = key === 'ArrowDown' ? 1 : -1;
            const row = Math.max(0, Math.min(items.length - 1, focus.row + step));
            focusEntry(focus.col, row);
          } else if (key === 'ArrowRight') {
            event.preventDefault();
            stepColumn(1);
          } else if (key === 'ArrowLeft') {
            event.preventDefault();
            if (focus.col > 0) {
              const parent = columns[focus.col - 1];
              const row = visible(parent.data.entries).findIndex(e => trimSlash(e.name) === parent.selected);
              focus = {col: focus.col - 1, row: Math.max(0, row)};
              highlight();
              renderPreview();
            } else goUp();
          } else if (key === 'Enter') {
            event.preventDefault();
            const entry = items[focus.row];
            if (entry && !entry.isDir) openFile(entry);
          }
        }
        function gridColumns() {
          const cards = grid.querySelectorAll('.card');
          if (!cards.length) return 1;
          const top = cards[0].offsetTop;
          let count = 0;
          for (const card of cards) {
            if (card.offsetTop !== top) break;
            count++;
          }
          return Math.max(1, count);
        }
        function flatKey(event) {
          const items = visible(DATA.entries);
          if (!items.length) return;
          const key = event.key;
          const span = view === 'icon' ? gridColumns() : 1;
          if (key === 'ArrowDown' || key === 'ArrowUp' || key === 'ArrowLeft' || key === 'ArrowRight') {
            event.preventDefault();
            const step = key === 'ArrowDown' ? span : key === 'ArrowUp' ? -span : key === 'ArrowRight' ? 1 : -1;
            focus.row = Math.max(0, Math.min(items.length - 1, focus.row + step));
            highlight();
          } else if (key === 'Enter') {
            event.preventDefault();
            const entry = items[focus.row];
            if (entry) handleEntry(entry);
          }
        }
        document.addEventListener('keydown', event => {
          const tag = event.target.tagName;
          if (tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT') return;
          if (player.classList.contains('on')) {
            if (event.key === 'Escape') closePlayer();
            return;
          }
          if (event.key === 'Backspace') { event.preventDefault(); goUp(); return; }
          if (view === 'column') columnKey(event);
          else flatKey(event);
        });
        document.querySelectorAll('.views button').forEach(button => {
          button.onclick = () => {
            const next = button.dataset.view;
            localStorage.setItem('webview', next);
            if (next === view) return;
            view = next;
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
          if (!confirm('把「' + entry.name + '」移到废纸篓？')) return;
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
          if (view === 'column') {
            if (columns.length) { focus = {col: columns.length - 1, row: 0}; renderColumns(); }
          } else applyView();
        };
        document.getElementById('sort').onchange = event => setSort(event.target.value);
        document.getElementById('sortdir').onclick = toggleDirection;
        document.getElementById('hidden').onchange = event => {
          showHidden = event.target.checked;
          localStorage.setItem('webhidden', showHidden ? '1' : '0');
          if (view === 'column') {
            if (columns.length) { focus = {col: columns.length - 1, row: 0}; renderColumns(); }
          } else applyView();
          grid.focus();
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
        grid.focus();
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
