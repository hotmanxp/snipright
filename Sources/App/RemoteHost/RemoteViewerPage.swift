import Foundation

/// 浏览器控制端页面（单文件、零外部依赖，内嵌进被控端二进制）。
/// 通过 WebSocket（WSS）接收 H.264/HEVC 帧并交给 WebCodecs `VideoDecoder` 硬件解码，
/// 再把鼠标 / 键盘 / 滚轮 / 文本 / 文件拖拽转换为 JSON 或二进制帧发回被控端。
enum RemoteViewerPage {
    static let html: String = #"""
<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no, viewport-fit=cover">
<meta name="theme-color" content="#0b0d10">
<meta name="apple-mobile-web-app-capable" content="yes">
<meta name="format-detection" content="telephone=no">
<title>SnipRight 远程控制</title>
<style>
  :root { color-scheme: dark; --bg: #0b0d10; --panel: #14181e; --line: rgba(255,255,255,.12); --text: #e8edf3; --muted: #93a0ad; --accent: #4c9aff; --danger: #ff5d5d; --ok: #3ddc84; }
  * { box-sizing: border-box; -webkit-tap-highlight-color: transparent; }
  html, body { margin: 0; height: 100%; background: var(--bg); color: var(--text); font: 13px/1.5 -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Segoe UI", sans-serif; overflow: hidden; }
  #stage { position: fixed; inset: 0; width: 100vw; height: 100vh; height: 100dvh; display: flex; align-items: center; justify-content: center; background: #000; overflow: hidden; }
  #screen { display: block; flex: 0 0 auto; max-width: 100%; max-height: 100%; min-width: 0; min-height: 0; width: auto; height: auto; background: #000; outline: none; touch-action: none; user-select: none; -webkit-user-select: none; cursor: default; }
  #screen:focus { outline: none; }

  #topbar { position: fixed; top: 10px; left: 50%; transform: translateX(-50%); display: flex; align-items: center; gap: 12px; padding: 6px 10px 6px 12px; border-radius: 12px; background: rgba(18, 22, 28, .82); border: 1px solid var(--line); backdrop-filter: blur(14px); -webkit-backdrop-filter: blur(14px); max-width: calc(100vw - 16px); z-index: 20; opacity: .92; transition: opacity .2s; }
  #topbar:hover { opacity: 1; }
  .brand { display: flex; align-items: center; gap: 7px; font-weight: 600; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; max-width: 26vw; }
  .dot { width: 8px; height: 8px; border-radius: 50%; background: #6b7480; flex: none; }
  .dot.on { background: var(--ok); box-shadow: 0 0 8px rgba(61, 220, 132, .7); }
  #stats { color: var(--muted); font-variant-numeric: tabular-nums; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; font-size: 12px; }
  .actions { display: flex; align-items: center; gap: 6px; flex: none; }
  .btn, select { appearance: none; -webkit-appearance: none; border: 1px solid var(--line); background: rgba(255,255,255,.06); color: var(--text); border-radius: 8px; padding: 4px 9px; font-size: 12px; cursor: pointer; font-family: inherit; }
  .btn:hover, select:hover { background: rgba(255,255,255,.12); }
  .btn.active { background: rgba(76, 154, 255, .28); border-color: rgba(76, 154, 255, .6); color: #cfe3ff; }
  .btn.danger { color: #ffb4b4; }
  select option { background: #1a1f26; color: var(--text); }

  #modbar { position: fixed; left: 12px; bottom: max(14px, env(safe-area-inset-bottom)); display: flex; gap: 8px; z-index: 20; }
  #modbar button { width: 46px; height: 46px; border-radius: 12px; border: 1px solid var(--line); background: rgba(18, 22, 28, .8); color: var(--text); font-size: 20px; cursor: pointer; backdrop-filter: blur(12px); -webkit-backdrop-filter: blur(12px); }
  #modbar button.active { background: rgba(76, 154, 255, .35); border-color: var(--accent); color: #fff; }

  #permbar { position: fixed; left: 50%; bottom: max(70px, calc(env(safe-area-inset-bottom) + 60px)); transform: translateX(-50%); display: flex; align-items: center; justify-content: center; gap: 8px; flex-wrap: wrap; width: max-content; max-width: calc(100vw - 20px); padding: 8px 12px; border-radius: 12px; background: rgba(58, 38, 12, .94); border: 1px solid rgba(255, 178, 74, .55); color: #ffe3bd; font-size: 12px; line-height: 1.45; z-index: 25; box-shadow: 0 8px 30px rgba(0,0,0,.4); backdrop-filter: blur(10px); -webkit-backdrop-filter: blur(10px); }
  #permbar[hidden] { display: none; }
  #permbar span { flex: 1 1 auto; min-width: 0; text-align: center; }
  #permbar .btn { flex: none; border-color: rgba(255, 178, 74, .5); background: rgba(255, 178, 74, .16); color: #ffe3bd; }

  #overlay { position: fixed; inset: 0; display: none; align-items: center; justify-content: center; padding: 20px; background: rgba(5, 7, 10, .72); backdrop-filter: blur(8px); -webkit-backdrop-filter: blur(8px); z-index: 40; }
  #overlay.show { display: flex; }
  .panel { width: min(460px, 100%); background: var(--panel); border: 1px solid var(--line); border-radius: 16px; padding: 24px; box-shadow: 0 24px 80px rgba(0,0,0,.5); }
  .panel h2 { margin: 0 0 8px; font-size: 18px; }
  .panel p { margin: 0 0 14px; color: var(--muted); }
  .panel p.hint { font-size: 12px; margin-top: 12px; margin-bottom: 0; }
  .panel .row { display: flex; gap: 8px; flex-wrap: wrap; }
  .panel input { flex: 1 1 200px; min-width: 0; border: 1px solid var(--line); background: #0e1217; color: var(--text); border-radius: 9px; padding: 9px 11px; font-size: 14px; font-family: inherit; outline: none; }
  .panel input:focus { border-color: var(--accent); }
  .panel button.primary { border: 0; background: var(--accent); color: #fff; border-radius: 9px; padding: 9px 16px; font-size: 14px; font-weight: 600; cursor: pointer; font-family: inherit; }
  .panel button.secondary { border: 1px solid var(--line); background: transparent; color: var(--text); border-radius: 9px; padding: 9px 16px; font-size: 14px; cursor: pointer; font-family: inherit; }
  .spinner { width: 22px; height: 22px; border-radius: 50%; border: 3px solid rgba(255,255,255,.15); border-top-color: var(--accent); animation: spin .8s linear infinite; margin: 6px 0 2px; }
  @keyframes spin { to { transform: rotate(360deg); } }

  #dropzone { position: fixed; inset: 0; z-index: 30; display: flex; align-items: center; justify-content: center; background: rgba(10, 30, 55, .72); backdrop-filter: blur(4px); pointer-events: none; }
  #dropzone[hidden] { display: none; }
  #dropzone .box { border: 2px dashed rgba(140, 190, 255, .85); border-radius: 18px; padding: 34px 42px; font-size: 16px; background: rgba(12, 18, 26, .8); }

  #toasts { position: fixed; right: 12px; bottom: max(14px, env(safe-area-inset-bottom)); display: flex; flex-direction: column; gap: 8px; align-items: flex-end; z-index: 50; pointer-events: none; max-width: min(440px, calc(100vw - 24px)); }
  .toast { background: rgba(24, 30, 38, .94); border: 1px solid var(--line); border-radius: 10px; padding: 8px 12px; font-size: 12.5px; box-shadow: 0 8px 30px rgba(0,0,0,.35); transition: opacity .3s, transform .3s; word-break: break-all; }
  .toast.out { opacity: 0; transform: translateY(6px); }

  #ime { position: fixed; left: -9999px; top: 0; width: 10px; height: 10px; opacity: 0; pointer-events: none; }

  @media (max-width: 760px) {
    #topbar { top: 6px; gap: 6px; padding: 5px 7px; flex-wrap: wrap; justify-content: center; width: calc(100vw - 12px); }
    .brand { max-width: 40vw; }
    #stats { order: 3; flex-basis: 100%; text-align: center; }
    .actions .btn, .actions select { padding: 4px 7px; }
    #modbar { left: 50%; transform: translateX(-50%); }
  }
</style>
</head>
<body>
<div id="stage"><canvas id="screen" tabindex="0"></canvas></div>

<header id="topbar">
  <div class="brand"><span class="dot" id="connDot"></span><span id="hostName">SnipRight 远程控制</span></div>
  <div id="stats">等待连接</div>
  <div class="actions">
    <select id="modeSel" title="码率模式"><option value="maxxing">拉满</option><option value="dataSaver">省流</option></select>
    <select id="displaySel" title="显示器" hidden></select>
    <button id="uploadTargetBtn" class="btn" title="点击在「下载」与「桌面」间切换拖拽文件保存位置">文件保存到：下载</button>
    <button id="keyboardBtn" class="btn" title="输入文字 / 呼出软键盘与输入法">键盘</button>
    <button id="fullscreenBtn" class="btn" title="全屏">全屏</button>
    <button id="disconnectBtn" class="btn danger" title="断开连接">断开</button>
  </div>
</header>

<div id="permbar" hidden>
  <span id="permText"></span>
  <button id="permRetryBtn" class="btn" title="重新检查被控端权限">重新检测</button>
  <button id="permAuthBtn" class="btn" title="让被控 Mac 弹出授权提示">在 Mac 上授权</button>
</div>

<div id="modbar" aria-label="修饰键">
  <button data-mod="meta" title="Command (⌘)">⌘</button>
  <button data-mod="ctrl" title="Control (⌃)">⌃</button>
  <button data-mod="alt" title="Option (⌥)">⌥</button>
  <button data-mod="shift" title="Shift (⇧)">⇧</button>
</div>

<div id="overlay"><div class="panel" id="overlayPanel"></div></div>

<div id="dropzone" hidden><div class="box">松开以上传到被控端「<span id="dropTargetName">下载</span>」目录</div></div>

<div id="toasts"></div>
<textarea id="ime" autocomplete="off" autocorrect="off" autocapitalize="off" spellcheck="false" aria-hidden="true"></textarea>

<script>
(function () {
  'use strict';

  var $ = function (id) { return document.getElementById(id); };
  var canvas = $('screen');
  var ctx = canvas.getContext('2d', { alpha: false, desynchronized: true });
  var overlay = $('overlay');
  var overlayPanel = $('overlayPanel');
  var statsEl = $('stats');
  var connDot = $('connDot');
  var hostNameEl = $('hostName');
  var modeSel = $('modeSel');
  var displaySel = $('displaySel');
  var ime = $('ime');
  var keyboardBtn = $('keyboardBtn');
  var dropzone = $('dropzone');
  var permbar = $('permbar');
  var permText = $('permText');
  var permAuthBtn = $('permAuthBtn');
  var permRetryBtn = $('permRetryBtn');
  var RECONNECT_DELAYS = [500, 1000, 2000, 3000, 5000];

  var state = {
    token: new URLSearchParams(location.search).get('t') || sessionStorage.getItem('sr.token') || '',
    ws: null,
    connected: false,
    decoder: null,
    config: null,
    awaitingKey: true,
    decoderErrors: 0,
    hello: null,
    reconnectAttempt: 0,
    reconnectTimer: null,
    pingTimer: null,
    statsTimer: null,
    permTimer: null,
    allowInput: true,
    accessibilityGranted: true,
    lastPermToast: 0,
    rtt: null,
    framesInWindow: 0,
    bytesInWindow: 0,
    fps: 0,
    kbps: 0,
    latched: { meta: false, ctrl: false, alt: false, shift: false },
    uploadTarget: 'downloads',
    uploads: new Map(),
    uploadSeq: 0,
    closedByUser: false,
    lastKeyframeRequest: 0
  };

  function escapeHtml(s) {
    return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) {
      return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c];
    });
  }

  // 手动计算画布显示尺寸：iOS Safari 对 canvas 的 auto 尺寸 / 100vh 处理不一致，
  // 竖屏时容易出现画布尺寸为 0 或超出视口，这里按 visualViewport 等比缩放并显式设置像素尺寸。
  function fitCanvas() {
    var cw = canvas.width | 0;
    var ch = canvas.height | 0;
    if (cw <= 0 || ch <= 0) return;
    var vv = window.visualViewport;
    var vw = Math.max(1, Math.floor((vv && vv.width) || window.innerWidth || document.documentElement.clientWidth || 1));
    var vh = Math.max(1, Math.floor((vv && vv.height) || window.innerHeight || document.documentElement.clientHeight || 1));
    var scale = Math.min(vw / cw, vh / ch);
    if (!isFinite(scale) || scale <= 0) scale = 0.0001;
    var w = Math.max(1, Math.floor(cw * scale));
    var h = Math.max(1, Math.floor(ch * scale));
    canvas.style.width = w + 'px';
    canvas.style.height = h + 'px';
  }

  function updatePermissions(msg) {
    var allow = msg.allowInput !== false;
    var granted = msg.accessibilityGranted !== false;
    state.allowInput = allow;
    state.accessibilityGranted = granted;
    if (!allow) {
      permText.textContent = '被控端已关闭键鼠注入，目前仅可观看画面（可在 Mac 的 SnipHelper → 偏好设置 → 远程控制 中开启「允许键鼠控制」）。';
      permAuthBtn.hidden = true;
      permbar.hidden = false;
    } else if (!granted) {
      permText.textContent = '被控 Mac 还没授予「辅助功能」权限，鼠标 / 键盘暂时不可用。请在 Mac 解锁后打开 SnipHelper → 偏好设置 → 远程控制 → 点「去授权」开启 SnipHelper 的开关。';
      permAuthBtn.hidden = false;
      permbar.hidden = false;
    } else {
      permbar.hidden = true;
    }
  }

  permRetryBtn.addEventListener('click', function () { sendJSON({ type: 'permissions' }); });
  permAuthBtn.addEventListener('click', function () {
    sendJSON({ type: 'authorize-accessibility' });
    toast('已请求被控 Mac 弹出授权提示，请在 Mac 上点「打开系统设置」并开启 SnipHelper 的开关');
  });

  function sendJSON(obj) {
    if (state.ws && state.ws.readyState === WebSocket.OPEN) {
      state.ws.send(JSON.stringify(obj));
    }
  }

  function toast(text) {
    var el = document.createElement('div');
    el.className = 'toast';
    el.textContent = text;
    $('toasts').appendChild(el);
    setTimeout(function () { el.classList.add('out'); setTimeout(function () { el.remove(); }, 350); }, 2800);
  }

  function setOverlay(html) {
    overlayPanel.innerHTML = html;
    overlay.classList.add('show');
  }

  function hideOverlay() {
    overlay.classList.remove('show');
  }

  function showTokenPrompt(message) {
    setOverlay(
      '<h2>连接被控端</h2>' +
      '<p>' + escapeHtml(message || '请输入被控端「偏好设置 → 远程控制」页面显示的配对令牌，或直接用手机扫描被控端的二维码。') + '</p>' +
      '<div class="row"><input id="tokenInput" type="text" placeholder="粘贴配对令牌" autocomplete="off" spellcheck="false" value="' + escapeHtml(state.token) + '"><button id="tokenGo" class="primary">连接</button></div>' +
      '<p class="hint">令牌在每次开启被控端服务时随机生成；通过二维码链接打开本页会自动携带令牌。</p>'
    );
    var go = function () {
      var v = $('tokenInput').value.trim();
      if (!v) return;
      state.token = v;
      sessionStorage.setItem('sr.token', v);
      state.closedByUser = false;
      state.reconnectAttempt = 0;
      connect();
    };
    $('tokenGo').onclick = go;
    $('tokenInput').onkeydown = function (e) { if (e.key === 'Enter') go(); };
    setTimeout(function () { try { $('tokenInput').focus(); } catch (e) {} }, 60);
  }

  function showDisconnected(message) {
    setOverlay(
      '<h2>连接已断开</h2>' +
      '<p>' + escapeHtml(message) + '</p>' +
      '<div class="row"><button id="retryBtn" class="primary">重新连接</button><button id="changeTokenBtn" class="secondary">更换令牌</button></div>'
    );
    $('retryBtn').onclick = function () {
      clearTimeout(state.reconnectTimer);
      state.reconnectAttempt = 0;
      state.closedByUser = false;
      connect();
    };
    $('changeTokenBtn').onclick = function () { state.token = ''; showTokenPrompt('输入新的配对令牌，或重新扫描被控端二维码。'); };
  }

  function showFatal(title, html) {
    setOverlay(
      '<h2>' + escapeHtml(title) + '</h2><p>' + html + '</p>' +
      '<div class="row"><button id="fatalRetry" class="primary">重试</button><button id="fatalToken" class="secondary">更换令牌</button></div>'
    );
    $('fatalRetry').onclick = function () { closeDecoder(); state.awaitingKey = true; sendJSON({ type: 'request-keyframe' }); hideOverlay(); };
    $('fatalToken').onclick = function () { state.token = ''; showTokenPrompt(); };
  }

  // ---------------------------------------------------------------- 连接

  function connect() {
    if (!state.token) { showTokenPrompt(); return; }
    if (state.ws && (state.ws.readyState === 0 || state.ws.readyState === 1)) return;
    clearTimeout(state.reconnectTimer);
    state.closedByUser = false;
    sessionStorage.setItem('sr.token', state.token);
    setOverlay('<h2>正在连接被控端…</h2><p class="hint">' + escapeHtml(location.host) + '</p><div class="spinner"></div>');
    var ws;
    try {
      ws = new WebSocket('wss://' + location.host + '/ws?t=' + encodeURIComponent(state.token));
    } catch (err) {
      showDisconnected('无法创建连接：' + err);
      return;
    }
    ws.binaryType = 'arraybuffer';
    state.ws = ws;

    ws.onopen = function () {
      if (state.ws !== ws) return;
      state.connected = true;
      state.reconnectAttempt = 0;
      connDot.classList.add('on');
      startTimers();
      sendJSON({ type: 'ping', t: Date.now() });
      sendJSON({ type: 'request-keyframe' });
    };

    ws.onmessage = function (ev) {
      if (state.ws !== ws) return;
      if (typeof ev.data === 'string') handleText(ev.data);
      else handleBinary(ev.data);
    };

    ws.onerror = function () { };

    ws.onclose = function (ev) {
      if (state.ws !== ws) return;
      state.ws = null;
      state.connected = false;
      connDot.classList.remove('on');
      stopTimers();
      closeDecoder();
      state.config = null;
      state.awaitingKey = true;
      permbar.hidden = true;
      updateStats();
      if (state.closedByUser) return;
      if (ev.code === 4401 || ev.code === 4403) {
        state.token = '';
        sessionStorage.removeItem('sr.token');
        showTokenPrompt(ev.code === 4401 ? '配对令牌无效或已过期，请重新扫描被控端二维码，或输入新的令牌。' : '该地址不允许访问被控端（仅允许局域网 / Tailscale 私有网络）。');
        return;
      }
      scheduleReconnect();
    };
  }

  function scheduleReconnect() {
    var delay = RECONNECT_DELAYS[Math.min(state.reconnectAttempt, RECONNECT_DELAYS.length - 1)];
    state.reconnectAttempt++;
    showDisconnected('与被控端的连接已断开，' + (delay / 1000).toFixed(delay < 1000 ? 1 : 0) + ' 秒后自动重连…（也可点击下方按钮立即重连）');
    clearTimeout(state.reconnectTimer);
    state.reconnectTimer = setTimeout(connect, delay);
  }

  function startTimers() {
    stopTimers();
    state.pingTimer = setInterval(function () { sendJSON({ type: 'ping', t: Date.now() }); }, 2000);
    state.permTimer = setInterval(function () { sendJSON({ type: 'permissions' }); }, 2000);
    state.statsTimer = setInterval(function () {
      state.fps = state.framesInWindow;
      state.kbps = state.bytesInWindow * 8 / 1000;
      state.framesInWindow = 0;
      state.bytesInWindow = 0;
      updateStats();
    }, 1000);
  }

  function stopTimers() {
    if (state.pingTimer) clearInterval(state.pingTimer);
    if (state.statsTimer) clearInterval(state.statsTimer);
    if (state.permTimer) clearInterval(state.permTimer);
    state.pingTimer = null;
    state.statsTimer = null;
    state.permTimer = null;
  }

  function formatBitrate(kbps) {
    if (kbps >= 1000) return (kbps / 1000).toFixed(1) + ' Mbps';
    return Math.round(kbps) + ' kbps';
  }

  function updateStats() {
    var parts = [];
    if (state.config) parts.push(state.config.width + '×' + state.config.height);
    if (state.connected && state.config) {
      parts.push(Math.round(state.fps) + ' fps');
      parts.push(formatBitrate(state.kbps));
    }
    if (state.rtt != null) parts.push('RTT ' + Math.round(state.rtt) + ' ms');
    statsEl.textContent = parts.length ? parts.join(' · ') : (state.connected ? '已连接' : '等待连接');
  }

  // ---------------------------------------------------------------- 文本消息

  function handleText(text) {
    var msg;
    try { msg = JSON.parse(text); } catch (e) { return; }
    switch (msg.type) {
      case 'hello':
        state.hello = msg;
        hostNameEl.textContent = msg.host || 'SnipRight 远程控制';
        document.title = (msg.host || 'SnipRight') + ' · 远程控制';
        setupDisplays(msg);
        updatePermissions(msg);
        hideOverlay();
        requestAnimationFrame(fitCanvas);
        break;
      case 'permissions':
        updatePermissions(msg);
        break;
      case 'input-denied':
        updatePermissions({ allowInput: msg.reason !== 'disabled', accessibilityGranted: msg.reason !== 'accessibility' });
        if (msg.reason === 'accessibility' && Date.now() - state.lastPermToast > 4000) {
          state.lastPermToast = Date.now();
          toast('键鼠未生效：被控 Mac 尚未授予「辅助功能」权限');
        }
        break;
      case 'permission-requested':
        if (msg.ok === false) toast('无法弹出授权提示：请确认 SnipHelper 正在运行');
        break;
      case 'pong':
        state.rtt = Math.max(0, Date.now() - Number(msg.t || 0));
        break;
      case 'video-config':
        setupDecoder(msg);
        break;
      case 'video-reset':
        state.awaitingKey = true;
        break;
      case 'error':
        toast(msg.message || '被控端返回错误');
        if (msg.code === 'capture') showFatal('被控端暂时无法采集画面', escapeHtml(msg.message || ''));
        break;
      case 'upload-ready':
        onUploadReady(msg);
        break;
      case 'upload-done':
        onUploadDone(msg);
        break;
      case 'upload-error':
        onUploadError(msg);
        break;
      case 'clipboard-ok':
        toast('已写入被控端剪贴板');
        break;
      default:
        break;
    }
  }

  function setupDisplays(hello) {
    var list = hello.displays || [];
    if (list.length <= 1) { displaySel.hidden = true; return; }
    displaySel.hidden = false;
    var html = '';
    for (var i = 0; i < list.length; i++) {
      var d = list[i];
      html += '<option value="' + d.id + '"' + (d.id === hello.selectedDisplayID ? ' selected' : '') + '>' + escapeHtml(d.name) + (d.isMain ? '（主）' : '') + '</option>';
    }
    displaySel.innerHTML = html;
    displaySel.onchange = function () { sendJSON({ type: 'select-display', id: Number(displaySel.value) }); };
  }

  // ---------------------------------------------------------------- 视频解码（WebCodecs）

  function b64ToBytes(b64) {
    var bin = atob(b64 || '');
    var out = new Uint8Array(bin.length);
    for (var i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
    return out;
  }

  function closeDecoder() {
    if (state.decoder) { try { state.decoder.close(); } catch (e) {} }
    state.decoder = null;
  }

  function setupDecoder(msg) {
    if (!('VideoDecoder' in window)) {
      showFatal('浏览器不支持视频解码', '当前浏览器不支持 WebCodecs（VideoDecoder）。请使用新版 Chrome / Edge / Safari 16.4 及以上版本。');
      return;
    }
    closeDecoder();
    state.config = msg;
    state.awaitingKey = true;
    state.decoderErrors = 0;
    canvas.width = msg.width;
    canvas.height = msg.height;
    fitCanvas();

    var base = { codec: msg.codec, optimizeForLatency: true, codedWidth: msg.width, codedHeight: msg.height };
    if (msg.description) base.description = b64ToBytes(msg.description);
    var attempts = [
      Object.assign({ hardwareAcceleration: 'prefer-hardware' }, base),
      base,
      Object.assign({ hardwareAcceleration: 'prefer-software' }, base)
    ];
    var decoder = null;
    var lastError = null;
    for (var i = 0; i < attempts.length; i++) {
      try {
        decoder = new VideoDecoder({ output: onVideoFrame, error: onDecoderError });
        decoder.configure(attempts[i]);
        if (decoder.state === 'configured') break;
        lastError = new Error('decoder state ' + decoder.state);
        try { decoder.close(); } catch (e2) {}
        decoder = null;
      } catch (e) {
        lastError = e;
        try { if (decoder) decoder.close(); } catch (e3) {}
        decoder = null;
      }
    }
    if (!decoder) {
      showFatal('浏览器无法解码该视频流（' + escapeHtml(msg.codec) + '）',
        escapeHtml(String(lastError || '')) + '<br>请在被控端「偏好设置 → 远程控制」里把编码器切换为 H.264 后重试。');
      return;
    }
    state.decoder = decoder;
    updateStats();
    requestKeyframeThrottled(true);
  }

  function onVideoFrame(frame) {
    try {
      if (canvas.width !== frame.displayWidth || canvas.height !== frame.displayHeight) {
        if (frame.displayWidth > 0 && frame.displayHeight > 0) {
          canvas.width = frame.displayWidth;
          canvas.height = frame.displayHeight;
          fitCanvas();
        }
      }
      ctx.drawImage(frame, 0, 0, canvas.width, canvas.height);
    } catch (e) {}
    frame.close();
    state.framesInWindow++;
  }

  function onDecoderError(err) {
    state.decoderErrors++;
    state.awaitingKey = true;
    if (state.decoderErrors <= 2) {
      console.warn('video decode error', err);
      requestKeyframeThrottled(false);
    } else if (state.decoderErrors === 3) {
      toast('视频解码持续出错：请尝试在被控端把编码器改为 H.264，或刷新页面重试。');
    }
  }

  function requestKeyframeThrottled(force) {
    var now = performance.now();
    if (!force && now - state.lastKeyframeRequest < 600) return;
    state.lastKeyframeRequest = now;
    sendJSON({ type: 'request-keyframe' });
  }

  function handleBinary(buffer) {
    if (buffer.byteLength < 10) return;
    var dv = new DataView(buffer);
    if (dv.getUint8(0) !== 0x01) return;
    var flags = dv.getUint8(1);
    var isKey = (flags & 0x01) === 0x01;
    var pts = Number(dv.getBigUint64(2));
    var payload = new Uint8Array(buffer, 10);
    state.bytesInWindow += buffer.byteLength;

    var decoder = state.decoder;
    if (!decoder || decoder.state !== 'configured') return;
    if (state.awaitingKey && !isKey) return;
    if (isKey) state.awaitingKey = false;
    try {
      decoder.decode(new EncodedVideoChunk({ type: isKey ? 'key' : 'delta', timestamp: pts, data: payload }));
    } catch (e) {
      state.awaitingKey = true;
      requestKeyframeThrottled(false);
      return;
    }
    if (decoder.decodeQueueSize > 90) {
      state.awaitingKey = true;
      requestKeyframeThrottled(false);
    }
  }

  // ---------------------------------------------------------------- 鼠标 / 触控

  var pressedButtons = new Map();
  var lastMoveSent = 0;

  function canvasPoint(e) {
    var r = canvas.getBoundingClientRect();
    var cw = canvas.width || 1;
    var ch = canvas.height || 1;
    var scale = Math.min(r.width / cw, r.height / ch);
    var dw = cw * scale;
    var dh = ch * scale;
    var ox = r.left + (r.width - dw) / 2;
    var oy = r.top + (r.height - dh) / 2;
    return {
      x: Math.min(1, Math.max(0, (e.clientX - ox) / dw)),
      y: Math.min(1, Math.max(0, (e.clientY - oy) / dh))
    };
  }

  function buttonName(e) {
    return e.button === 2 ? 'right' : (e.button === 1 ? 'middle' : 'left');
  }

  canvas.addEventListener('pointerdown', function (e) {
    if (!state.connected) return;
    e.preventDefault();
    try { canvas.focus({ preventScroll: true }); } catch (err) {}
    if (document.activeElement === ime) ime.blur();
    try { canvas.setPointerCapture(e.pointerId); } catch (err) {}
    var btn = buttonName(e);
    pressedButtons.set(e.pointerId, btn);
    var p = canvasPoint(e);
    sendJSON({ type: 'mouse', action: 'down', button: btn, x: p.x, y: p.y });
  });

  canvas.addEventListener('pointermove', function (e) {
    if (!state.connected) return;
    var now = performance.now();
    if (e.pointerType === 'mouse' && now - lastMoveSent < 4) return;
    lastMoveSent = now;
    var btn = pressedButtons.get(e.pointerId);
    var p = canvasPoint(e);
    if (btn) sendJSON({ type: 'mouse', action: 'drag', button: btn, x: p.x, y: p.y });
    else sendJSON({ type: 'mouse', action: 'move', x: p.x, y: p.y });
  });

  function releasePointer(e) {
    var btn = pressedButtons.get(e.pointerId);
    if (!btn) return;
    pressedButtons.delete(e.pointerId);
    var p = canvasPoint(e);
    sendJSON({ type: 'mouse', action: 'up', button: btn, x: p.x, y: p.y });
  }

  canvas.addEventListener('pointerup', function (e) { e.preventDefault(); releasePointer(e); });
  canvas.addEventListener('pointercancel', function (e) { releasePointer(e); });
  canvas.addEventListener('contextmenu', function (e) { e.preventDefault(); });

  canvas.addEventListener('wheel', function (e) {
    if (!state.connected) return;
    e.preventDefault();
    var dx = e.deltaX;
    var dy = e.deltaY;
    if (e.deltaMode === 1) { dx *= 16; dy *= 16; }
    else if (e.deltaMode === 2) { dx *= 400; dy *= 400; }
    sendJSON({ type: 'mouse', action: 'wheel', dx: dx, dy: dy });
  }, { passive: false });

  // ---------------------------------------------------------------- 键盘

  var SPECIAL_PREVENT = { Tab: 1, Space: 1, ArrowUp: 1, ArrowDown: 1, ArrowLeft: 1, ArrowRight: 1, Backspace: 1, Delete: 1, Quote: 1, Slash: 1, Backquote: 1, ContextMenu: 1 };

  function collectMods(e) {
    return {
      meta: (e && e.metaKey) || state.latched.meta,
      ctrl: (e && e.ctrlKey) || state.latched.ctrl,
      alt: (e && e.altKey) || state.latched.alt,
      shift: (e && e.shiftKey) || state.latched.shift
    };
  }

  function shouldBypassBrowser(e) {
    if (document.activeElement === ime) return true;
    if (e.isComposing) return true;
    if (!e.metaKey && !e.ctrlKey && !e.altKey && (e.code === 'F5' || e.code === 'F12' || e.code === 'F11')) return true;
    return false;
  }

  window.addEventListener('keydown', function (e) {
    if (e.code === 'F11' && document.activeElement !== ime) { e.preventDefault(); toggleFullscreen(); return; }
    if (shouldBypassBrowser(e)) return;
    if (!state.connected) return;
    sendJSON({ type: 'key', action: 'down', code: e.code, repeat: e.repeat, modifiers: collectMods(e) });
    if (SPECIAL_PREVENT[e.code] || e.metaKey || e.ctrlKey || e.altKey) e.preventDefault();
  }, { capture: true });

  window.addEventListener('keyup', function (e) {
    if (shouldBypassBrowser(e)) return;
    if (!state.connected) return;
    sendJSON({ type: 'key', action: 'up', code: e.code, modifiers: collectMods(e) });
    if (SPECIAL_PREVENT[e.code] || e.metaKey || e.ctrlKey || e.altKey) e.preventDefault();
  }, { capture: true });

  // 软键盘 / 输入法：桌面端用于输入中文与 emoji，手机端用于呼出系统软键盘
  var composing = false;
  keyboardBtn.addEventListener('click', function () {
    if (document.activeElement === ime) { ime.blur(); return; }
    ime.value = '';
    try { ime.focus({ preventScroll: true }); } catch (e) { ime.focus(); }
  });
  ime.addEventListener('focus', function () { keyboardBtn.classList.add('active'); });
  ime.addEventListener('blur', function () { keyboardBtn.classList.remove('active'); });
  ime.addEventListener('compositionstart', function () { composing = true; });
  ime.addEventListener('compositionend', function () { composing = false; flushIME(); });
  ime.addEventListener('input', function () { if (!composing) flushIME(); });

  function flushIME() {
    var v = ime.value;
    if (!v) return;
    ime.value = '';
    if (state.connected) sendJSON({ type: 'text', text: v });
  }

  function tapKey(code, e) {
    sendJSON({ type: 'key', action: 'down', code: code, modifiers: collectMods(e) });
    sendJSON({ type: 'key', action: 'up', code: code, modifiers: collectMods(e) });
  }

  ime.addEventListener('keydown', function (e) {
    if (e.isComposing || composing) return;
    if (e.code === 'Enter') { e.preventDefault(); if (!ime.value) tapKey('Enter', e); flushIME(); }
    else if (e.code === 'Backspace' && !ime.value) { e.preventDefault(); tapKey('Backspace', e); }
    else if (e.code === 'Escape' || e.code === 'Tab') { e.preventDefault(); tapKey(e.code, e); }
    else if (e.code === 'ArrowUp' || e.code === 'ArrowDown' || e.code === 'ArrowLeft' || e.code === 'ArrowRight') {
      if (!ime.value) { e.preventDefault(); tapKey(e.code, e); }
    }
  });

  // 修饰键锁存（手机 / 平板单手操作）
  var modButtons = document.querySelectorAll('#modbar button');
  for (var mi = 0; mi < modButtons.length; mi++) {
    (function (btn) {
      btn.addEventListener('click', function () {
        var mod = btn.getAttribute('data-mod');
        state.latched[mod] = !state.latched[mod];
        btn.classList.toggle('active', state.latched[mod]);
      });
    })(modButtons[mi]);
  }

  // ---------------------------------------------------------------- 顶栏按钮

  modeSel.addEventListener('change', function () {
    sendJSON({ type: 'mode', mode: modeSel.value });
    toast(modeSel.value === 'dataSaver' ? '已切换到省流模式' : '已切换到拉满模式');
  });

  function toggleFullscreen() {
    if (!document.fullscreenElement) {
      var el = document.documentElement;
      if (el.requestFullscreen) el.requestFullscreen().catch(function () {});
      else if (el.webkitRequestFullscreen) el.webkitRequestFullscreen();
    } else if (document.exitFullscreen) {
      document.exitFullscreen().catch(function () {});
    }
  }
  $('fullscreenBtn').addEventListener('click', toggleFullscreen);

  $('disconnectBtn').addEventListener('click', function () {
    state.closedByUser = true;
    clearTimeout(state.reconnectTimer);
    if (state.ws) { try { state.ws.close(1000); } catch (e) {} state.ws = null; }
    state.connected = false;
    connDot.classList.remove('on');
    stopTimers();
    closeDecoder();
    state.config = null;
    updateStats();
    showDisconnected('已主动断开与被控端的连接。');
  });

  // ---------------------------------------------------------------- 文件拖拽上传

  var uploadTargetLabels = { downloads: '下载', desktop: '桌面' };
  var uploadTargetBtn = $('uploadTargetBtn');

  function refreshUploadTarget() {
    var label = uploadTargetLabels[state.uploadTarget];
    uploadTargetBtn.textContent = '文件保存到：' + label;
    $('dropTargetName').textContent = label;
  }
  uploadTargetBtn.addEventListener('click', function () {
    state.uploadTarget = state.uploadTarget === 'downloads' ? 'desktop' : 'downloads';
    refreshUploadTarget();
  });
  refreshUploadTarget();

  var dragDepth = 0;
  function hasFiles(e) {
    if (!e.dataTransfer || !e.dataTransfer.types) return false;
    for (var i = 0; i < e.dataTransfer.types.length; i++) if (e.dataTransfer.types[i] === 'Files') return true;
    return false;
  }
  window.addEventListener('dragenter', function (e) {
    if (!state.connected || !hasFiles(e)) return;
    e.preventDefault();
    dragDepth++;
    dropzone.hidden = false;
  });
  window.addEventListener('dragover', function (e) {
    if (!state.connected || !hasFiles(e)) return;
    e.preventDefault();
    if (e.dataTransfer) e.dataTransfer.dropEffect = 'copy';
  });
  window.addEventListener('dragleave', function (e) {
    if (!state.connected) return;
    dragDepth = Math.max(0, dragDepth - 1);
    if (dragDepth === 0) dropzone.hidden = true;
  });
  window.addEventListener('drop', function (e) {
    if (!state.connected || !hasFiles(e)) return;
    e.preventDefault();
    dragDepth = 0;
    dropzone.hidden = true;
    var files = e.dataTransfer ? Array.prototype.slice.call(e.dataTransfer.files) : [];
    for (var i = 0; i < files.length; i++) queueUpload(files[i]);
  });

  function queueUpload(file) {
    if (!state.connected) { toast('尚未连接被控端'); return; }
    var cid = 'u' + (++state.uploadSeq) + '_' + Date.now();
    state.uploads.set(cid, { file: file, target: state.uploadTarget, id: null, ready: false, sent: 0 });
    sendJSON({ type: 'upload-begin', cid: cid, name: file.name, size: file.size, target: state.uploadTarget });
    toast('开始上传：' + file.name);
  }

  function onUploadReady(msg) {
    var entry = state.uploads.get(msg.cid);
    if (!entry) return;
    entry.id = msg.id;
    entry.ready = true;
    if (msg.name && msg.name !== entry.file.name) toast('目标已存在同名文件，将保存为 ' + msg.name);
    sendUploadChunks(msg.cid).catch(function (err) {
      toast('上传失败：' + (err && err.message ? err.message : err));
      state.uploads.delete(msg.cid);
    });
  }

  async function sendUploadChunks(cid) {
    var entry = state.uploads.get(cid);
    if (!entry || !entry.ready) return;
    var CHUNK = 64 * 1024;
    var file = entry.file;
    var id = entry.id;
    var offset = 0;
    while (offset < file.size) {
      if (!state.ws || state.ws.readyState !== WebSocket.OPEN) throw new Error('连接已断开');
      var slice = await file.slice(offset, offset + CHUNK).arrayBuffer();
      var chunk = new Uint8Array(slice);
      var frame = new Uint8Array(5 + chunk.length);
      frame[0] = 0x02;
      frame[1] = (id >>> 24) & 0xFF;
      frame[2] = (id >>> 16) & 0xFF;
      frame[3] = (id >>> 8) & 0xFF;
      frame[4] = id & 0xFF;
      frame.set(chunk, 5);
      while (state.ws && state.ws.bufferedAmount > 4 * 1024 * 1024) {
        await new Promise(function (r) { setTimeout(r, 20); });
        if (!state.ws || state.ws.readyState !== WebSocket.OPEN) throw new Error('连接已断开');
      }
      if (!state.ws || state.ws.readyState !== WebSocket.OPEN) throw new Error('连接已断开');
      state.ws.send(frame);
      offset += chunk.length;
      entry.sent = offset;
    }
    sendJSON({ type: 'upload-end', id: id });
    state.uploads.delete(cid);
  }

  function onUploadDone(msg) {
    toast('已保存到被控端「' + (msg.directory || '下载') + '」：' + msg.name);
  }

  function onUploadError(msg) {
    toast(msg.message || '上传失败');
    if (msg.cid) state.uploads.delete(msg.cid);
  }

  // ---------------------------------------------------------------- 启动

  window.addEventListener('beforeunload', function () { state.closedByUser = true; });
  window.addEventListener('resize', fitCanvas);
  window.addEventListener('orientationchange', function () {
    fitCanvas();
    setTimeout(fitCanvas, 120);
    setTimeout(fitCanvas, 400);
  });
  if (window.visualViewport) {
    window.visualViewport.addEventListener('resize', fitCanvas);
  }
  if (window.ResizeObserver) {
    try { new ResizeObserver(fitCanvas).observe($('stage')); } catch (e) {}
  }
  fitCanvas();
  updateStats();
  if (state.token) connect(); else showTokenPrompt();
})();
</script>
</body>
</html>
"""#
}