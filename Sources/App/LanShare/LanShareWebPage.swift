import Foundation

/// 局域网共享的网页界面（手机 / 电脑浏览器直接访问，无需安装任何应用）
enum LanShareWebPage {
    static let html: String = #"""
<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="format-detection" content="telephone=no">
<title>SnipRight 局域网传输</title>
<style>
:root {
  color-scheme: light dark;
  --bg: #f5f5f7; --card: #ffffff; --text: #1d1d1f; --sub: #6e6e73;
  --line: rgba(0,0,0,.08); --accent: #0a84ff; --accent-soft: rgba(10,132,255,.12);
  --ok: #248a3d; --bad: #d70015; --shadow: 0 1px 3px rgba(0,0,0,.05);
}
@media (prefers-color-scheme: dark) {
  :root { --bg: #101012; --card: #1c1c1e; --text: #f5f5f7; --sub: #98989d;
    --line: rgba(255,255,255,.1); --accent: #0a84ff; --accent-soft: rgba(10,132,255,.18);
    --ok: #30d158; --bad: #ff453a; --shadow: none; }
}
* { box-sizing: border-box; -webkit-tap-highlight-color: transparent; }
body { margin: 0; padding: 26px 16px 70px; background: var(--bg); color: var(--text);
  font: 15px/1.55 -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Hiragino Sans GB", "Microsoft YaHei", sans-serif; }
.wrap { max-width: 680px; margin: 0 auto; }
header { display: flex; align-items: center; gap: 13px; margin: 4px 0 22px; }
.logo { width: 46px; height: 46px; border-radius: 12px; flex: none; color: #fff; font-weight: 700; font-size: 21px;
  background: linear-gradient(140deg, #0a84ff, #5e5ce6); display: flex; align-items: center; justify-content: center;
  box-shadow: 0 6px 16px rgba(10,132,255,.28); }
h1 { font-size: 21px; margin: 0; line-height: 1.25; word-break: break-word; }
.sub { color: var(--sub); font-size: 13px; margin-top: 3px; }
.card { background: var(--card); border: 1px solid var(--line); border-radius: 16px; padding: 16px 16px 8px;
  margin-bottom: 16px; box-shadow: var(--shadow); }
.card h2 { font-size: 12.5px; color: var(--sub); font-weight: 600; margin: 0 0 6px; letter-spacing: .03em; }
.file { display: flex; align-items: center; gap: 12px; padding: 11px 0; border-top: 1px solid var(--line); }
.file:first-of-type { border-top: none; }
.icon { width: 38px; height: 38px; border-radius: 10px; flex: none; font-size: 19px; background: var(--accent-soft);
  display: flex; align-items: center; justify-content: center; }
.meta { flex: 1 1 auto; min-width: 0; }
.name { font-weight: 500; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.size { color: var(--sub); font-size: 12.5px; margin-top: 1px; }
.btn { appearance: none; border: none; border-radius: 10px; padding: 9px 16px; font-size: 14px; font-weight: 500;
  cursor: pointer; background: var(--accent); color: #fff; text-decoration: none; white-space: nowrap; flex: none;
  font-family: inherit; }
.btn.ghost { background: var(--accent-soft); color: var(--accent); }
.btn:active { opacity: .75; }
.empty { color: var(--sub); font-size: 14px; padding: 8px 0 12px; }
.drop { border: 2px dashed var(--line); border-radius: 13px; padding: 24px 14px; text-align: center; color: var(--sub);
  cursor: pointer; transition: border-color .15s, background .15s, color .15s; margin-bottom: 10px; }
.drop.over { border-color: var(--accent); background: var(--accent-soft); color: var(--accent); }
.drop strong { color: var(--text); font-weight: 600; }
.drop .arrow { font-size: 24px; margin-bottom: 4px; color: var(--accent); }
.uploads { padding-bottom: 6px; }
.up { padding: 8px 0 10px; border-top: 1px solid var(--line); }
.up .row { display: flex; justify-content: space-between; gap: 12px; font-size: 13px; }
.up .row .name { font-weight: 500; }
.bar { height: 5px; border-radius: 3px; background: var(--line); overflow: hidden; margin-top: 6px; }
.bar > i { display: block; height: 100%; width: 0; border-radius: 3px; background: var(--accent); transition: width .12s linear; }
.ok { color: var(--ok); }
.bad { color: var(--bad); }
footer { color: var(--sub); font-size: 12px; text-align: center; margin-top: 24px; }
</style>
</head>
<body>
<div class="wrap">
  <header>
    <div class="logo">S</div>
    <div>
      <h1 id="title">局域网传输</h1>
      <div class="sub" id="subtitle">正在连接…</div>
    </div>
  </header>

  <div class="card">
    <h2>共享的文件</h2>
    <div id="items"><div class="empty">加载中…</div></div>
  </div>

  <div class="card" id="uploadCard" hidden>
    <h2>发送文件到此设备</h2>
    <div class="drop" id="drop">
      <div class="arrow">⬆</div>
      <div><strong>点击选择文件</strong>，或把文件拖到这里</div>
      <div style="font-size:12px;margin-top:4px">文件会直接传到这台设备的主人那里</div>
    </div>
    <input id="picker" type="file" multiple hidden>
    <div class="uploads" id="uploads"></div>
  </div>

  <footer id="footer">由 SnipRight 局域网传输提供</footer>
</div>

<script>
(function () {
  var $ = function (id) { return document.getElementById(id); };
  var info = null;

  function fmt(n) {
    n = Number(n) || 0;
    if (n <= 0) return '0 B';
    var units = ['B', 'KB', 'MB', 'GB', 'TB'], i = 0;
    while (n >= 1024 && i < units.length - 1) { n /= 1024; i++; }
    return (i === 0 ? String(Math.round(n)) : n.toFixed(n >= 100 ? 0 : n >= 10 ? 1 : 2)) + ' ' + units[i];
  }
  function esc(s) {
    return String(s).replace(/[&<>"']/g, function (c) {
      return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c];
    });
  }
  function fmtTime(ts) {
    if (!ts) return '';
    var d = new Date(ts * 1000);
    function pad(n) { return n < 10 ? '0' + n : String(n); }
    return pad(d.getMonth() + 1) + '-' + pad(d.getDate()) + ' ' + pad(d.getHours()) + ':' + pad(d.getMinutes());
  }

  function loadInfo() {
    fetch('/api/info', { cache: 'no-store' }).then(function (r) { return r.json(); }).then(function (d) {
      info = d;
      $('title').textContent = d.name || '局域网传输';
      $('subtitle').textContent = 'SnipRight 局域网共享' + (d.allowUpload ? ' · 可下载共享文件，也可以向它发送文件' : ' · 可下载共享文件');
      $('uploadCard').hidden = !d.allowUpload;
    }).catch(function () {
      $('subtitle').textContent = '无法连接到设备，请确认两台设备仍在同一局域网';
    });
  }

  function loadItems() {
    fetch('/api/items', { cache: 'no-store' }).then(function (r) { return r.json(); }).then(function (d) {
      var box = $('items');
      var items = d.items || [];
      if (!items.length) {
        box.innerHTML = '<div class="empty">对方还没有共享文件</div>';
        return;
      }
      box.innerHTML = items.map(function (it) {
        var icon = it.dir ? '📁' : '📄';
        var size = it.dir ? '文件夹 · 下载时自动压缩为 ZIP' : fmt(it.size);
        var time = fmtTime(it.mod);
        if (time) size += ' · ' + time;
        return '<div class="file"><div class="icon">' + icon + '</div><div class="meta">' +
          '<div class="name">' + esc(it.name) + '</div><div class="size">' + esc(size) + '</div></div>' +
          '<a class="btn ghost" href="/download/' + encodeURIComponent(it.id) + '">下载</a></div>';
      }).join('');
    }).catch(function () {});
  }

  var drop = $('drop'), picker = $('picker'), uploads = $('uploads');
  var queue = [], busy = false;

  function uploadNext() {
    if (busy || !queue.length) return;
    busy = true;
    var job = queue.shift();
    var row = document.createElement('div');
    row.className = 'up';
    row.innerHTML = '<div class="row"><span class="name"></span><span class="st"></span></div><div class="bar"><i></i></div>';
    row.querySelector('.name').textContent = job.name;
    uploads.appendChild(row);
    var bar = row.querySelector('.bar > i');
    var st = row.querySelector('.st');
    var xhr = new XMLHttpRequest();
    xhr.open('POST', '/api/upload?name=' + encodeURIComponent(job.name) + '&from=' + encodeURIComponent('浏览器'));
    xhr.upload.onprogress = function (e) {
      if (!e.lengthComputable) return;
      var p = Math.round(e.loaded / e.total * 100);
      bar.style.width = p + '%';
      st.textContent = p + '%';
    };
    xhr.onload = function () {
      var ok = false, msg = '';
      try { var r = JSON.parse(xhr.responseText); ok = r.ok; msg = r.error || ''; } catch (e) {}
      if (xhr.status === 200 && ok) {
        bar.style.width = '100%';
        st.className = 'st ok';
        st.textContent = '已完成';
        loadItems(); // 上传成功后立即刷新共享列表，不等下一轮轮询
      } else {
        st.className = 'st bad';
        st.textContent = msg || ('失败（' + xhr.status + '）');
      }
      busy = false;
      uploadNext();
    };
    xhr.onerror = function () {
      st.className = 'st bad';
      st.textContent = '网络错误';
      busy = false;
      uploadNext();
    };
    xhr.send(job);
  }

  function addFiles(list) {
    for (var i = 0; i < list.length; i++) queue.push(list[i]);
    uploadNext();
  }

  drop.addEventListener('click', function () { picker.click(); });
  picker.addEventListener('change', function () { addFiles(picker.files); picker.value = ''; });

  document.addEventListener('dragenter', function (e) { e.preventDefault(); drop.classList.add('over'); });
  document.addEventListener('dragover', function (e) { e.preventDefault(); });
  document.addEventListener('dragleave', function (e) {
    if (e.target === document.documentElement || e.target === document.body) drop.classList.remove('over');
  });
  document.addEventListener('drop', function (e) {
    e.preventDefault();
    drop.classList.remove('over');
    if (e.dataTransfer && e.dataTransfer.files && e.dataTransfer.files.length) addFiles(e.dataTransfer.files);
  });

  loadInfo();
  loadItems();
  setInterval(loadItems, 4000);
  setInterval(loadInfo, 12000);
})();
</script>
</body>
</html>
"""#
}