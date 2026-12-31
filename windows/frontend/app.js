'use strict';

const app = window.go.main.App;
const $ = id => document.getElementById(id);
const form = $('form');
const textFields = ['host', 'username', 'sshPort', 'remotePort', 'localProxyPort', 'localProxyProtocol', 'identityFile'];

let config = null;      // The form owns the configuration; the backend stores and validates it.
let snapshot = null;
let shownPrompt = 0;

// Wails handles calls concurrently, so edits are chained to reach the backend in order.
let queue = Promise.resolve();
const send = call => (queue = queue.then(call).catch(error => toast(String(error))));

function toast(message) {
  $('toast').textContent = message;
  $('toast').classList.add('visible');
  clearTimeout(toast.timer);
  toast.timer = setTimeout(() => $('toast').classList.remove('visible'), 2000);
}

async function copy(text, notice) {
  try { await app.Copy(text); toast(notice); } catch { toast('复制失败，请重试'); }
}

function setText(id, text) {
  if ($(id).textContent !== text) $(id).textContent = text;
}

function fillForm() {
  for (const name of textFields) {
    if (form.elements[name].value !== config[name]) form.elements[name].value = config[name];
  }
  form.elements.routeMode.value = config.routeMode;
  $('autoReconnect').checked = config.autoReconnect;
  $('connectOnLaunch').checked = config.connectOnLaunch;
}

function edit(changes) {
  Object.assign(config, changes);
  const current = { ...config };
  send(() => app.SetConfig(current));
  renderForm();
}

function renderForm() {
  const direct = config.routeMode === 'direct';
  $('proxyFields').hidden = direct;
  $('clearIdentity').hidden = !config.identityFile;
  setText('routeHint', direct ? '直接使用这台电脑的网络，无需安装其他代理。' : '转接 Clash、v2rayN 等软件的 HTTP / SOCKS 代理端口。');
  setText('routeLocal', direct ? '使用本机网络' : `本机代理 :${config.localProxyPort}`);
}

const clock = milliseconds => new Date(milliseconds).toLocaleTimeString('zh-CN', { hour12: false });

function renderUptime() {
  if (!snapshot?.connectedSince) return setText('uptime', '');
  const seconds = Math.max(0, Math.floor((Date.now() - snapshot.connectedSince) / 1000));
  const parts = [seconds / 3600, seconds / 60 % 60, seconds % 60].map(value => String(Math.floor(value)).padStart(2, '0'));
  setText('uptime', '· ' + parts.join(':'));
}

function renderLogs() {
  const rows = snapshot.logs.map(entry => {
    const row = document.createElement('li');
    row.dataset.level = entry.level;
    const time = document.createElement('time');
    time.textContent = clock(entry.time);
    const message = document.createElement('span');
    message.textContent = entry.message;
    row.append(time, document.createElement('i'), message);
    return row;
  });
  $('logList').replaceChildren(...rows.reverse());
}

function renderPrompt() {
  const prompt = snapshot.prompt;
  const dialog = $('prompt');
  if (!prompt) {
    shownPrompt = 0;
    $('promptAnswer').value = '';
    if (dialog.open) dialog.close();
    return;
  }
  if (prompt.id === shownPrompt) return;
  shownPrompt = prompt.id;
  setText('promptTitle', prompt.confirm ? '确认服务器身份' : 'SSH 安全认证');
  setText('promptIntro', prompt.confirm ? '请核对服务器指纹后再继续。' : `连接 ${prompt.destination}。认证内容仅交给 SSH，不保存到磁盘。`);
  setText('promptMessage', prompt.message);
  setText('promptAccept', prompt.confirm ? '信任并连接' : '继续连接');
  $('promptAnswer').hidden = prompt.confirm;
  $('promptAnswer').value = '';
  $('promptAnswer').placeholder = prompt.passphrase ? '输入密钥口令' : '输入密码或验证码';
  if (!dialog.open) dialog.showModal();
  // Trusting a server needs a deliberate choice, so Enter does nothing until a button is selected.
  (prompt.confirm ? $('promptTitle') : $('promptAnswer')).focus();
}

function answerPrompt(accepted) {
  if (!shownPrompt) return;
  app.AnswerPrompt(shownPrompt, accepted ? $('promptAnswer').value : '', accepted);
  $('promptAnswer').value = '';
  $('prompt').close();
}

function render(next) {
  if (snapshot && next.revision < snapshot.revision) return;
  const first = !snapshot;
  const started = next.wantsConnection && !snapshot?.wantsConnection;
  snapshot = next;
  if (first || started) {
    // Connecting trims and validates the fields, so show what is really in use.
    config = { ...next.config };
    fillForm();
  }
  const { state } = next;
  $('hero').dataset.state = state;
  $('heroIcon').setAttribute('href', state === 'connected' ? '#i-check-shield' : '#i-globe');
  setText('eyebrow', state === 'connected' ? 'CONNECTED' : state === 'idle' ? 'READY WHEN YOU ARE' : 'CONNECTION STATUS');
  setText('title', next.title);
  setText('detail', next.detail);
  setText('toggleText', next.wantsConnection ? '停止连接' : '启动连接');
  $('toggleIcon').setAttribute('href', next.wantsConnection ? '#i-stop' : '#i-power');
  $('toggle').classList.toggle('busy', state === 'connecting');
  $('settings').disabled = $('autoReconnect').disabled = next.wantsConnection;
  $('locked').hidden = !next.wantsConnection;
  setText('routeHost', next.displayHost || 'Python / HTTP 请求');
  for (const name of ['proxyURL', 'pythonExample', 'environmentExample', 'curlExample']) setText(name, next[name]);
  renderForm();
  renderUptime();
  renderLogs();
  renderPrompt();
}

const refresh = async () => render(await app.Snapshot());

function selectTab(name) {
  for (const tab of document.querySelectorAll('nav [data-tab]')) {
    const selected = tab.dataset.tab === name;
    tab.setAttribute('aria-selected', selected);
    $(tab.dataset.tab).hidden = !selected;
  }
  document.querySelector('main').scrollTop = 0;
}

async function refreshAutostart() {
  const status = await app.Autostart();
  $('autostart').checked = status.enabled;
  $('startupSettings').hidden = !status.blocked;
  setText('autostartHint', status.blocked ? '已在 Windows 启动应用设置中停用' : '登录 Windows 后在系统托盘待命');
}

function toggleConnection() {
  send(() => snapshot.wantsConnection ? app.Disconnect() : app.Connect());
}

form.addEventListener('submit', event => event.preventDefault());
form.addEventListener('input', event => {
  if (event.target.name) edit({ [event.target.name]: event.target.value });
});
$('password').addEventListener('input', event => {
  const password = event.target.value;
  send(() => app.SetPassword(password));
});
$('reveal').addEventListener('click', () => {
  const reveal = $('password').type === 'password';
  $('password').type = reveal ? 'text' : 'password';
  $('reveal').setAttribute('aria-pressed', reveal);
  $('reveal').title = reveal ? '隐藏密码' : '显示密码';
});
$('chooseIdentity').addEventListener('click', async () => {
  try {
    const path = await app.ChooseIdentity();
    if (path) { form.elements.identityFile.value = path; edit({ identityFile: path }); }
  } catch (error) { toast(String(error)); }
});
$('clearIdentity').addEventListener('click', () => { form.elements.identityFile.value = ''; edit({ identityFile: '' }); });
$('autoReconnect').addEventListener('change', event => edit({ autoReconnect: event.target.checked }));
$('connectOnLaunch').addEventListener('change', event => edit({ connectOnLaunch: event.target.checked }));
$('autostart').addEventListener('change', async event => {
  try { await app.SetAutostart(event.target.checked); } catch { toast('无法修改启动项，请在 Windows 设置中检查。'); }
  refreshAutostart();
});
$('startupSettings').addEventListener('click', () => app.OpenStartupSettings());
$('toggle').addEventListener('click', toggleConnection);
$('showUsage').addEventListener('click', () => selectTab('usage'));
$('copyURL').addEventListener('click', () => copy(snapshot.proxyURL, '代理地址已复制'));
$('copyLogs').addEventListener('click', () => copy(snapshot.logs.map(entry => `${clock(entry.time)}  ${entry.message}`).join('\r\n'), '日志已复制'));
$('clearLogs').addEventListener('click', () => app.ClearLogs());
for (const tab of document.querySelectorAll('nav [data-tab]')) tab.addEventListener('click', () => selectTab(tab.dataset.tab));
for (const button of document.querySelectorAll('.code button')) {
  button.addEventListener('click', () => copy(button.parentElement.querySelector('pre').textContent, '代码已复制'));
}
$('prompt').addEventListener('submit', event => { event.preventDefault(); answerPrompt(true); });
$('prompt').addEventListener('cancel', event => { event.preventDefault(); answerPrompt(false); });
$('promptCancel').addEventListener('click', () => answerPrompt(false));
document.addEventListener('keydown', event => {
  if (event.ctrlKey && event.key === 'Enter' && snapshot && !$('prompt').open) toggleConnection();
});

window.runtime.EventsOn('change', refresh);
window.addEventListener('focus', refreshAutostart);
setInterval(renderUptime, 1000);
refresh();
refreshAutostart();
