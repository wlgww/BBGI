'use strict';

// ============================================================ 与程序通信
const pending = new Map();
let seq = 0;
const host = window.chrome && window.chrome.webview;
if (host) {
  host.addEventListener('message', (e) => {
    const m = e.data;
    const p = pending.get(m.id);
    if (!p) return;
    pending.delete(m.id);
    if (m.error) {
      const err = new Error(m.error);
      err.code = m.code;
      p.reject(err);
    } else p.resolve(m.result);
  });
}
function api(path, body = null, query = {}) {
  if (!host) return Promise.reject(new Error('请通过「启动材料配置工具」打开。'));
  return new Promise((resolve, reject) => {
    const id = ++seq;
    pending.set(id, { resolve, reject });
    host.postMessage({ id, path, body, query });
  });
}

// 工具只用两个固定的配置组：特产和怪物材料分开
const SPEC_GROUP = '特产采集';
const HOE_GROUP = '怪物材料';

// ============================================================ 小工具
const $ = (id) => document.getElementById(id);
const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const splitList = (s) => String(s || '').split(/[,，、\s]+/).map((x) => x.trim()).filter(Boolean);
const sameSet = (a, b) => a.size === b.size && [...a].every((x) => b.has(x));
// 材料图标：优先用完整图标，还没下载好时用背包格子截图，都没有就显示名字首字
function iconHtml(icon, name, size) {
  const letter = esc(String(name || '?').slice(0, 1));
  const full = icon && icon.full, fb = icon && icon.fallback;
  const url = full || fb;
  if (!url) return `<span class="mat-icon ${size} none">${letter}</span>`;
  const kind = full ? 'full' : 'crop';
  const next = full && fb ? `this.onerror=null;this.parentNode.className='mat-icon ${size} crop';this.src='${esc(encodeURI(fb))}'`
    : `this.parentNode.classList.add('none');this.parentNode.textContent='${letter}'`;
  return `<span class="mat-icon ${size} ${kind}"><img src="${esc(encodeURI(url))}" alt="" loading="lazy" onerror="${next}"></span>`;
}

// 后台下载完整图标：定时询问，下好的就换上
let iconTimer = null;
function watchIcons() {
  if (iconTimer) return;
  iconTimer = setInterval(async () => {
    try {
      const r = await api('icons');
      const names = Object.keys(r.ready || {});
      if (names.length) {
        const apply = (icon) => { if (icon && r.ready[icon.name]) icon.full = r.ready[icon.name]; };
        spec.data?.items.forEach((i) => apply(i.icon));
        hoe.families.forEach((f) => apply(f.icon));
        repo.data?.countries.forEach((c) => c.items.forEach((i) => apply(i.icon)));
        renderSpec();
        renderMatList();
        if (!$('repoDrawer').hidden) renderRepo();
      }
      if (r.mapReady && !r.pending) { clearInterval(iconTimer); iconTimer = null; }
    } catch { /* 忽略 */ }
  }, 1500);
}
function debounce(fn, ms) { let t; return (...a) => { clearTimeout(t); t = setTimeout(() => fn(...a), ms); }; }

function toast(text, isErr = false) {
  const el = document.createElement('div');
  el.className = 'toast' + (isErr ? ' err' : '');
  el.textContent = text;
  $('toasts').appendChild(el);
  setTimeout(() => el.remove(), isErr ? 6000 : 3200);
}

// 弹窗：buttons = [{ text, kind, value }]，返回被点按钮的 value
function modal(title, html, buttons) {
  return new Promise((resolve) => {
    $('modalTitle').textContent = title;
    $('modalBody').innerHTML = html;
    const box = $('modalActions');
    box.innerHTML = '';
    for (const b of buttons) {
      const btn = document.createElement('button');
      btn.className = 'btn' + (b.kind ? ' ' + b.kind : '');
      btn.textContent = b.text;
      btn.onclick = () => { $('modal').hidden = true; resolve(b.value); };
      box.appendChild(btn);
    }
    $('modal').hidden = false;
    box.lastElementChild?.focus();
  });
}
function busyModal(title, text) {
  $('modalTitle').textContent = title;
  $('modalBody').innerHTML = `<span class="spinner"></span>&nbsp; ${esc(text)}`;
  $('modalActions').innerHTML = '';
  $('modal').hidden = false;
}

// ============================================================ BetterGI 状态
let bgiRunning = false;
let closedByUs = false;
function setBgi(running) {
  bgiRunning = running;
  const el = $('bgiStatus');
  el.classList.toggle('running', running);
  el.classList.toggle('stopped', !running);
  el.querySelector('.label').textContent = running ? 'BetterGI 运行中' : 'BetterGI 未运行';
  $('bgiStartBtn').hidden = running;
}
async function pollBgi() {
  try { const r = await api('ping'); setBgi(r.bgiRunning); } catch { /* 忽略 */ }
}
$('bgiStartBtn').onclick = async () => {
  try { await api('bgi/start'); toast('正在打开 BetterGI…'); setTimeout(pollBgi, 2500); }
  catch (e) { toast(e.message, true); }
};

// ============================================================ 一键运行
// 用 BetterGI 的启动参数直接开始一条龙或配置组；BetterGI 已在运行时要先关掉它，参数才会生效
$('runBtn').onclick = async () => {
  let t;
  try { t = await api('run/targets'); } catch (e) { toast(e.message, true); return; }
  if (!t.oneDragon.length && !t.groups.length) { toast('没有找到一条龙配置或配置组。', true); return; }
  let last = {};
  try { last = JSON.parse(localStorage.getItem('runPick') || '{}'); } catch { /* 忽略 */ }
  const lastGroups = new Set(last.kind === 'groups' ? last.names : []);
  const odHtml = t.oneDragon.map((n, i) => {
    const on = last.kind ? (last.kind === 'oneDragon' && last.names[0] === n) : i === 0;
    return `<label><input type="radio" name="runKind" value="od:${esc(n)}"${on ? ' checked' : ''}> ${esc(n)}</label>`;
  }).join('');
  const grpHtml = t.groups.map((n) =>
    `<label><input type="checkbox" class="run-grp" value="${esc(n)}"${lastGroups.has(n) ? ' checked' : ''}> ${esc(n)}</label>`).join('');
  const html = (t.oneDragon.length ? `<div class="run-sec">一条龙</div><div class="run-list">${odHtml}</div>` : '')
    + (t.groups.length ? `<div class="run-sec"><label><input type="radio" name="runKind" value="groups"${last.kind === 'groups' || !t.oneDragon.length ? ' checked' : ''}> 配置组（可多选，按顺序依次执行）</label></div><div class="run-list">${grpHtml}</div>` : '')
    + `<div class="run-hint">会直接启动 BetterGI 并自动开始，不用在 BetterGI 里点。${t.bgiRunning ? '<br><b>BetterGI 正在运行，需要先关掉它</b>（正在跑的任务会中断）。' : ''}<br>「创建桌面快捷方式」后，以后双击桌面图标就能直接开跑，不用打开本工具。</div>`;
  const pickP = modal('一键运行', html, [
    { text: '取消', value: null },
    { text: '创建桌面快捷方式', value: 'shortcut' },
    { text: t.bgiRunning ? '关闭并运行' : '立即运行', kind: 'primary', value: 'run' },
  ]);
  document.querySelectorAll('.run-grp').forEach((c) => c.addEventListener('change', () => {
    const g = document.querySelector('input[name="runKind"][value="groups"]'); if (g && c.checked) g.checked = true;
  }));
  const act = await pickP;
  if (!act) return;
  const kindEl = document.querySelector('input[name="runKind"]:checked');
  let pick;
  if (!kindEl) { toast('请先选择要运行的内容。', true); return; }
  if (kindEl.value === 'groups') pick = { kind: 'groups', names: [...document.querySelectorAll('.run-grp:checked')].map((c) => c.value) };
  else pick = { kind: 'oneDragon', names: [kindEl.value.slice(3)] };
  if (pick.kind === 'groups' && !pick.names.length) { toast('请至少勾选一个配置组。', true); return; }
  localStorage.setItem('runPick', JSON.stringify(pick));
  const what = pick.kind === 'oneDragon' ? `一条龙「${pick.names[0]}」` : `配置组「${pick.names.join('、')}」`;
  try {
    if (act === 'shortcut') {
      const r = await api('run/shortcut', pick);
      toast(`已在桌面创建「${r.file.replace(/\.lnk$/, '')}」，双击即可运行${what}`);
      return;
    }
    const r0 = await api('ping');
    if (r0.bgiRunning) {
      busyModal('正在关闭 BetterGI', '启动参数只在 BetterGI 启动时生效，先关掉正在运行的 BetterGI（Windows 可能会弹出管理员确认）…');
      const c = await api('bgi/close', { force: true });
      $('modal').hidden = true;
      if (!c.closed) { toast(c.message, true); return; }
      setBgi(false);
    }
    await api('run/start', pick);
    toast(`正在启动 BetterGI 并运行${what}…`);
    setTimeout(pollBgi, 3000);
  } catch (e) { $('modal').hidden = true; toast(e.message, true); }
};

// 保存：BetterGI 在运行时自动结束它（它运行时会用旧配置覆盖文件），保存后再自动打开
async function saveWithBgiCheck(path, body) {
  for (let attempt = 0; attempt < 2; attempt++) {
    try {
      const r = await api(path, body);
      if (closedByUs) {
        closedByUs = false;
        try { await api('bgi/start'); toast('已保存，正在重新打开 BetterGI…'); setTimeout(pollBgi, 3000); } catch (e) { toast('重新打开 BetterGI 失败：' + e.message, true); }
      }
      return r;
    } catch (e) {
      if (e.code !== 'BGI_RUNNING' || attempt) throw e;
      busyModal('正在关闭 BetterGI', '保存前先关掉 BetterGI，保存后会自动重新打开（Windows 可能会弹出管理员确认）…');
      const c = await api('bgi/close', { force: true });
      $('modal').hidden = true;
      if (!c.closed) throw new Error(c.message);
      closedByUs = true; setBgi(false);
    }
  }
  return null;
}

async function afterSaved(title, html) {
  await modal(title, html, [{ text: '好的', kind: 'primary', value: true }]);
}
// ============================================================ 标签页
document.querySelectorAll('.tab').forEach((t) => {
  t.onclick = () => {
    document.querySelectorAll('.tab').forEach((x) => x.classList.toggle('active', x === t));
    document.querySelectorAll('.page').forEach((p) => p.classList.toggle('active', p.id === 'page-' + t.dataset.tab));
  };
});

// ============================================================ 区域特产
const spec = { data: null, enabled: new Set(), priority: [], orig: null };

function specLoad(data) {
  spec.data = data;
  spec.enabled = new Set(data.items.filter((i) => i.enabled > 0).map((i) => i.key));
  const names = new Set(data.items.map((i) => i.name));
  spec.priority = data.priority.filter((n) => names.has(n));
  $('specNotInstalled').hidden = data.installed;
  $('specTarget').value = data.target;
  $('specParty').value = data.party || '';
  $('specWalker').value = data.walker || '';
  $('specNotify').checked = !!data.notify;
  $('specFast').checked = !!data.fast;
  $('blockList').value = data.blockList.join('\n');
  spec.orig = specSnapshot();
  renderSpec();
}

function specSnapshot() {
  return {
    enabled: new Set(spec.enabled), priority: spec.priority.join('|'),
    target: String($('specTarget').value), party: $('specParty').value.trim(), walker: $('specWalker').value, notify: $('specNotify').checked, fast: $('specFast').checked,
    block: $('blockList').value.trim(),
  };
}

function renderSpec() {
  const q = $('specSearch').value.trim();
  const items = spec.data.items.filter((i) => !q || i.name.includes(q) || i.country.includes(q));
  const byCountry = new Map();
  for (const i of items) { if (!byCountry.has(i.country)) byCountry.set(i.country, []); byCountry.get(i.country).push(i); }
  $('specEmpty').hidden = spec.data.items.length > 0;
  $('specList').innerHTML = [...byCountry].map(([country, list]) => `
    <div class="region">
      <div class="region-title">${esc(country)}</div>
      <div class="spec-grid">
        ${list.map((i) => {
          const on = spec.enabled.has(i.key);
          const pri = spec.priority.includes(i.name);
          const was = i.enabled > 0;
          let meta = i.subscribed ? `${i.subscribed} 条路线` : '未订阅';
          if (on && !was) meta += ' · <span class="changed">保存后启用</span>';
          else if (!on && was) meta += ' · <span class="changed">保存后停用</span>';
          else if (on) meta += ` · 已启用 ${i.enabled} 条`;
          return `
          <div class="spec-item${on ? ' on' : ''}" data-key="${esc(i.key)}">
            ${iconHtml(i.icon, i.name, 'lg')}
            <div class="info"><div class="name">${esc(i.name)}</div><div class="meta">${meta}</div></div>
            <button class="star${pri ? ' on' : ''}" data-act="star" title="${pri ? '取消优先' : '优先刷取'}" ${on ? '' : 'disabled'}>${pri ? '★' : '☆'}</button>
            <input type="checkbox" class="switch" data-act="toggle" ${on ? 'checked' : ''} ${i.subscribed || was ? '' : 'disabled'} title="启用">
          </div>`;
        }).join('')}
      </div>
    </div>`).join('') || (spec.data.items.length ? '<div class="empty">没有匹配的特产。</div>' : '');
  renderPriority();
  renderSpecChanges();
}

function renderPriority() {
  const list = $('priList');
  list.innerHTML = spec.priority.map((n, i) => `
    <li data-name="${esc(n)}">
      <span>${esc(n)}</span>
      <button data-act="up" title="上移" ${i === 0 ? 'disabled' : ''}>↑</button>
      <button data-act="down" title="下移" ${i === spec.priority.length - 1 ? 'disabled' : ''}>↓</button>
      <button data-act="remove" title="移出优先">✕</button>
    </li>`).join('');
  $('priEmpty').hidden = spec.priority.length > 0;
  $('priCount').textContent = spec.priority.length;
  const n = $('blockList').value.split('\n').filter((l) => l.trim() && !l.trim().startsWith('#')).length;
  $('blockCount').textContent = n ? `${n} 条` : '';
}

function renderSpecChanges() {
  if (!spec.orig) return;
  const now = specSnapshot();
  const add = [...now.enabled].filter((k) => !spec.orig.enabled.has(k)).length;
  const del = [...spec.orig.enabled].filter((k) => !now.enabled.has(k)).length;
  const parts = [];
  if (add) parts.push(`启用 <b>${add}</b> 种`);
  if (del) parts.push(`停用 <b>${del}</b> 种`);
  if (now.priority !== spec.orig.priority) parts.push('优先顺序已改');
  if (now.target !== spec.orig.target || now.party !== spec.orig.party || now.walker !== spec.orig.walker || now.notify !== spec.orig.notify || now.fast !== spec.orig.fast) parts.push('设置已改');
  if (now.block !== spec.orig.block) parts.push('屏蔽路线已改');
  $('specChanges').innerHTML = parts.length ? parts.join('，') : `已启用 <b>${now.enabled.size}</b> 种特产`;
}

$('specList').addEventListener('click', (e) => {
  const act = e.target.dataset.act;
  if (!act) return;
  const key = e.target.closest('.spec-item').dataset.key;
  const item = spec.data.items.find((i) => i.key === key);
  if (act === 'toggle') {
    if (e.target.checked) spec.enabled.add(key);
    else { spec.enabled.delete(key); spec.priority = spec.priority.filter((n) => n !== item.name); }
  } else if (act === 'star') {
    if (spec.priority.includes(item.name)) spec.priority = spec.priority.filter((n) => n !== item.name);
    else spec.priority.push(item.name);
  }
  renderSpec();
});
$('priList').addEventListener('click', (e) => {
  const act = e.target.dataset.act;
  if (!act) return;
  const name = e.target.closest('li').dataset.name;
  const i = spec.priority.indexOf(name);
  if (act === 'up' && i > 0) [spec.priority[i - 1], spec.priority[i]] = [spec.priority[i], spec.priority[i - 1]];
  if (act === 'down' && i < spec.priority.length - 1) [spec.priority[i + 1], spec.priority[i]] = [spec.priority[i], spec.priority[i + 1]];
  if (act === 'remove') spec.priority.splice(i, 1);
  renderSpec();
});
$('specSearch').addEventListener('input', renderSpec);
$('specClear').onclick = () => {
  if (!spec.enabled.size && !spec.priority.length) { toast('已经没有选中的特产了。'); return; }
  spec.enabled.clear(); spec.priority = [];
  renderSpec(); toast('已清空特产选择，点「保存」后生效。');
};
['specTarget', 'specParty', 'specNotify', 'blockList'].forEach((id) => $(id).addEventListener('input', () => { renderPriority(); renderSpecChanges(); }));
$('specNotify').addEventListener('change', renderSpecChanges);
$('specFast').addEventListener('change', renderSpecChanges);
$('specWalker').addEventListener('change', renderSpecChanges);
$('specReload').onclick = async () => {
  try {
    const keepEnabled = new Set(spec.enabled), keepPri = [...spec.priority];
    const data = await api('spec', null, { group: SPEC_GROUP });
    specLoad(data);
    toast(`已重新读取：${data.items.length} 种特产`);
    void keepEnabled; void keepPri;
  } catch (e) { toast(e.message, true); }
};

$('specSave').onclick = async () => {
  const btn = $('specSave');
  const target = parseInt($('specTarget').value, 10);
  if (!(target >= 1 && target <= 9999)) { toast('目标数量需要在 1 到 9999 之间。', true); return; }
  const body = {
    group: SPEC_GROUP, target, party: $('specParty').value.trim(), walker: $('specWalker').value, notify: $('specNotify').checked, fast: $('specFast').checked,
    enabled: [...spec.enabled], priority: spec.priority, blockList: $('blockList').value.split('\n'),
  };
  btn.disabled = true;
  try {
    const r = await saveWithBgiCheck('spec/save', body);
    if (!r) return;
    specLoad(await api('spec', null, { group: r.group }));
    const lines = [];
    if (r.added.length) lines.push(`新启用：${r.added.map(esc).join('、')}`);
    if (r.removed.length) lines.push(`已停用：${r.removed.map(esc).join('、')}（路线移到了「停用的特产路线」文件夹）`);
    lines.push(`目标数量：${r.target}`);
    lines.push(`优先刷取：${r.priority.length ? r.priority.map(esc).join(' → ') : '无'}`);
    await afterSaved('已保存', `配置组「${esc(r.group)}」已更新。<ul>${lines.map((l) => `<li>${l}</li>`).join('')}</ul>在 BetterGI 的调度器里运行这个配置组即可。`);
  } catch (e) { $('modal').hidden = true; toast(e.message, true); }
  finally { btn.disabled = false; }
};

// 订阅下载完成后合并新特产：保留还没保存的开关和优先顺序
function specMerge(data) {
  if (!spec.data) { specLoad(data); return; }
  const known = new Set(spec.data.items.map((i) => i.key));
  const added = data.items.filter((i) => !known.has(i.key));
  spec.data.items = data.items;
  renderSpec();
  return added;
}

// ============================================================ 脚本仓库面板
const repo = { data: null, sel: new Set(), watching: null };

async function repoOpen() {
  $('repoDrawer').hidden = false;
  $('repoMeta').textContent = '读取中…';
  try { repo.data = await api('repo/specialties'); renderRepo(); watchIcons(); }
  catch (e) { $('repoMeta').textContent = e.message; $('repoList').innerHTML = ''; }
}
function repoClose() { $('repoDrawer').hidden = true; }

function renderRepo() {
  const d = repo.data;
  if (!d) return;
  const all = d.countries.flatMap((c) => c.items);
  const subCount = all.filter((i) => i.subscribed).length;
  const t = d.repoTime ? `${d.repoTime.slice(0, 4)}-${d.repoTime.slice(4, 6)}-${d.repoTime.slice(6, 8)}` : '未知';
  $('repoMeta').textContent = `共 ${all.length} 种特产、${d.total} 条路线，已订阅 ${subCount} 种 · 仓库索引更新于 ${t}`;
  $('repoAllBox').classList.toggle('done', d.allSubscribed);
  $('repoAllHint').textContent = d.allSubscribed
    ? '已经订阅了整个「地方特产」，新特产会随 BetterGI 更新订阅自动出现。'
    : `订阅整个「地方特产」文件夹（${d.total} 条路线），以后不用再一个个订阅。`;
  $('repoSubAll').hidden = d.allSubscribed;

  const q = $('repoSearch').value.trim();
  const onlyNew = $('repoOnlyNew').checked;
  $('repoList').innerHTML = d.countries.map((c) => {
    const items = c.items.filter((i) => (!q || i.name.includes(q) || c.name.includes(q)) && (!onlyNew || !i.subscribed));
    if (!items.length) return '';
    return `<div class="repo-region"><span>${esc(c.name)}</span><span>${items.length} 种</span></div>` + items.map((i) => {
      const sel = repo.sel.has(i.path);
      let tag;
      if (i.local > 0) tag = `<span class="tag ok">已下载 ${i.local} 条</span>`;
      else if (i.subscribed) tag = '<span class="tag wait">已订阅，待下载</span>';
      else tag = '';
      const box = i.subscribed && i.local > 0 ? '<input type="checkbox" disabled checked>' : `<input type="checkbox" ${sel ? 'checked' : ''}>`;
      return `<label class="repo-item${sel ? ' sel' : ''}" data-path="${esc(i.path)}">${box}${iconHtml(i.icon, i.name, 'md')}
        <div class="info"><div class="name">${esc(i.name)}</div><div class="meta">${i.routes} 条路线</div></div>${tag}</label>`;
    }).join('');
  }).join('') || '<div class="empty">没有匹配的特产。</div>';
  $('repoSubSel').disabled = repo.sel.size === 0;
  const routes = all.filter((i) => repo.sel.has(i.path)).reduce((n, i) => n + i.routes, 0);
  $('repoSelInfo').textContent = repo.sel.size ? `已选 ${repo.sel.size} 种，${routes} 条路线` : '勾选要订阅的特产';
}

// 订阅交接：BetterGI 通过监听剪贴板接收订阅链接，窗口回到前台时弹出确认窗口
const SEND_HELP = `<ul>
  <li>工具会把订阅链接<b>复制到剪贴板</b>（剪贴板原有内容会被替换），并切换到 BetterGI 窗口；BetterGI 没开的话会先启动它。</li>
  <li>BetterGI 会弹出「脚本订阅」窗口，点<b>确认导入</b>后开始下载。</li></ul>`;
async function afterSend(r) {
  if (!r.bgiRunning) {
    await modal('正在打开 BetterGI', 'BetterGI 启动后（可能需要管理员确认），<b>点一下它的窗口</b>，就会弹出「脚本订阅」窗口，点「确认导入」即可。', [{ text: '知道了', kind: 'primary' }]);
  } else if (!r.activated) {
    await modal('请切换到 BetterGI', '订阅链接已复制到剪贴板。请<b>点一下 BetterGI 的窗口</b>把它切到前台，它就会弹出「脚本订阅」窗口，点「确认导入」即可。', [{ text: '知道了', kind: 'primary' }]);
  } else {
    toast('已切换到 BetterGI，请在弹出的「脚本订阅」窗口里点「确认导入」');
  }
}

async function repoSubscribe(paths, label) {
  const ok = await modal('交给 BetterGI 订阅',
    `将把「${esc(label)}」的订阅请求发给 BetterGI。${SEND_HELP}
      <ul><li>下载好的特产会自动出现在这里的列表中，默认不启用，打开开关后保存即可。</li></ul>`,
    [{ text: '取消', value: false }, { text: '发送到 BetterGI', kind: 'primary', value: true }]);
  if (!ok) return;
  try {
    await afterSend(await api('repo/subscribe', { paths }));
    repo.sel.clear();
    repoWatch();
  } catch (e) { toast(e.message, true); }
}

// 订阅后每 3 秒检查一次下载进度，最多 5 分钟
function repoWatch() {
  if (repo.watching) clearInterval(repo.watching);
  const until = Date.now() + 5 * 60 * 1000;
  repo.watching = setInterval(async () => {
    if (Date.now() > until) { clearInterval(repo.watching); repo.watching = null; return; }
    try {
      const data = await api('spec', null, { group: SPEC_GROUP });
      const added = specMerge(data) || [];
      if (added.length) toast(`新下载了 ${added.length} 种特产：${added.slice(0, 5).map((i) => i.name).join('、')}${added.length > 5 ? ' 等' : ''}`);
      if (!$('repoDrawer').hidden) { repo.data = await api('repo/specialties'); renderRepo(); }
    } catch { /* 忽略 */ }
  }, 3000);
}

$('repoOpen').onclick = repoOpen;
$('repoClose').onclick = repoClose;
$('repoDrawer').addEventListener('click', (e) => { if (e.target.id === 'repoDrawer') repoClose(); });
document.addEventListener('keydown', (e) => { if (e.key === 'Escape' && !$('repoDrawer').hidden && $('modal').hidden) repoClose(); });
$('repoSearch').addEventListener('input', renderRepo);
$('repoOnlyNew').addEventListener('change', renderRepo);
$('repoList').addEventListener('change', (e) => {
  const path = e.target.closest('.repo-item')?.dataset.path;
  if (!path) return;
  if (e.target.checked) repo.sel.add(path); else repo.sel.delete(path);
  renderRepo();
});
$('repoSubSel').onclick = () => {
  const names = repo.data.countries.flatMap((c) => c.items).filter((i) => repo.sel.has(i.path)).map((i) => i.name);
  repoSubscribe([...repo.sel], names.length > 3 ? `${names.slice(0, 3).join('、')} 等 ${names.length} 种特产` : names.join('、'));
};
$('repoSubAll').onclick = () => repoSubscribe(['pathing/地方特产'], `全部区域特产（${repo.data.total} 条路线）`);

// 怪物材料页：路线来源「锄地一条龙」的版本与更新
async function hoeRepoOpen() {
  let r;
  try { r = await api('repo/hoe'); } catch (e) { toast(e.message, true); return; }
  const status = !r.installed ? '<span class="tag wait">未安装</span>'
    : r.newer ? '<span class="tag wait">有新版本</span>' : '<span class="tag ok">已是最新</span>';
  const t = r.repoTime ? `${r.repoTime.slice(0, 4)}-${r.repoTime.slice(4, 6)}-${r.repoTime.slice(6, 8)}` : '未知';
  const html = `这一页的怪物路线全部来自脚本「锄地一条龙」，新怪物、新路线会随它的更新一起到来。
    <div class="ver-grid">
      <span>本地版本</span><b>${esc(r.localVersion || '未安装')} ${status}</b>
      <span>仓库版本</span><b>${esc(r.repoVersion || '未知')}</b>
      <span>仓库更新时间</span><b>${esc(r.repoUpdated || '未知')}</b>
      <span>本地路线</span><b>${r.routes} 条（${r.monsters} 种会掉材料的怪物）</b>
    </div>
    <p class="hint">仓库版本是 BetterGI 上次更新仓库索引（${t}）时的信息；想查最新版本，先在 BetterGI 的「脚本仓库」里更新一次仓库。</p>
    <p class="hint">仓库里 <b>pathing/敌人与魔物</b> 下按怪物分的路线，锄地一条龙不会读取，所以这里不提供订阅。</p>`;
  const label = !r.installed ? '安装锄地一条龙' : r.newer ? '更新到最新版' : '重新下载最新版';
  const go = await modal('仓库 · 锄地一条龙', html, [{ text: '关闭', value: false }, { text: label, kind: r.newer || !r.installed ? 'primary' : '', value: true }]);
  if (!go) return;
  const ok = await modal('交给 BetterGI 更新',
    `将把「锄地一条龙」的订阅请求发给 BetterGI。${SEND_HELP}
      <ul><li>脚本自己的路线记录和设置会保留；本工具保存的配置组不受影响。</li></ul>`,
    [{ text: '取消', value: false }, { text: '发送到 BetterGI', kind: 'primary', value: true }]);
  if (!ok) return;
  try {
    await afterSend(await api('repo/subscribe', { paths: ['js/AutoHoeingOneDragon'] }));
    hoeWatchUpdate(r.localVersion, r.routes);
  } catch (e) { toast(e.message, true); }
}

// 更新后自动重新读取怪物和路线（最多等 5 分钟）
function hoeWatchUpdate(oldVer, oldRoutes) {
  const until = Date.now() + 5 * 60 * 1000;
  const timer = setInterval(async () => {
    if (Date.now() > until) { clearInterval(timer); return; }
    try {
      const r = await api('repo/hoe');
      if (r.localVersion !== oldVer || r.routes !== oldRoutes) {
        clearInterval(timer);
        hoeMeta(await api('hoe/reload'));
        await hoeLoad();
        toast(`锄地一条龙已更新到 ${r.localVersion}，现在有 ${r.routes} 条路线`);
      }
    } catch { /* 忽略 */ }
  }, 3000);
}
$('hoeRepoOpen').onclick = hoeRepoOpen;

// ============================================================ 怪物材料
const hoe = { families: [], famByKey: new Map(), materials: new Set(), unchecked: new Set(), exclude: [], excludeUnchecked: true, group: '', exists: false, preview: null };

function hoeMeta(meta) {
  hoe.families = meta.families;
  hoe.famByKey = new Map(meta.families.map((f) => [f.key, f]));
  hoe.defaultExclude = splitList(meta.defaultExclude);
  $('hoeNotInstalled').hidden = meta.installed;
}

async function hoeLoad() {
  const r = await api('hoe/group', null, { name: HOE_GROUP });
  Object.assign(hoe, {
    group: HOE_GROUP, exists: r.exists, materials: new Set(r.materials), unchecked: new Set(r.unchecked),
    exclude: splitList(r.exclude), excludeUnchecked: r.excludeUnchecked,
  });
  $('hoeParty').value = r.party || '';
  $('hoeBagScan').checked = r.bagScan !== false;
  $('hoeGroupHint').textContent = r.disabled ? '这个配置组目前暂停（没有选材料），选好材料保存后恢复运行。' : r.exists ? '' : (r.inheritedFrom ? `沿用了上次在「${r.inheritedFrom}」里的选择，保存后会新建「${HOE_GROUP}」配置组。` : `保存后会在调度器里新建「${HOE_GROUP}」配置组。`);
  renderHoe();
}
function familyTitle(f) { return f.items[0] || f.key; }

function renderMatList() {
  const q = $('matSearch').value.trim();
  const list = hoe.families.filter((f) => !q || f.key.includes(q) || f.monsters.some((m) => m.name.includes(q)));
  // 已选的排在前面
  list.sort((a, b) => (hoe.materials.has(b.key) - hoe.materials.has(a.key)));
  $('matList').innerHTML = list.map((f) => {
    const on = hoe.materials.has(f.key);
    const who = f.monsters.map((m) => m.name);
    return `
    <label class="mat-item${on ? ' on' : ''}" data-key="${esc(f.key)}">
      <input type="checkbox" ${on ? 'checked' : ''}>
      ${iconHtml(f.icon, familyTitle(f), 'md')}
      <div class="mat-text">
        <div class="title">${esc(familyTitle(f))}</div>
        <div class="tiers">${f.items.slice(1).map(esc).join(' → ')}</div>
        <div class="who" title="${esc(who.join('、'))}">${esc(who.slice(0, 6).join('、'))}${who.length > 6 ? ` 等 ${who.length} 种` : ''}</div>
      </div>
    </label>`;
  }).join('') || '<div class="empty">没有匹配的材料。</div>';
}

function renderMobList() {
  const fams = hoe.families.filter((f) => hoe.materials.has(f.key));
  $('mobEmpty').hidden = fams.length > 0;
  $('mobList').innerHTML = fams.map((f) => `
    <div class="mob-family">${esc(familyTitle(f))} 系列</div>
    ${f.monsters.map((m) => {
      const on = !hoe.unchecked.has(m.name);
      const badge = m.type === '精英' ? '<span class="badge elite">精英</span>' : m.type === '首领' ? '<span class="badge boss">首领</span>' : '';
      return `<label class="mob-item${on ? '' : ' off'}" data-name="${esc(m.name)}"><input type="checkbox" ${on ? 'checked' : ''}><span class="nm">${esc(m.name)}</span>${badge}</label>`;
    }).join('')}`).join('');
}

function renderExclude() {
  $('excludeChips').innerHTML = hoe.exclude.map((x) => `<span class="chip">${esc(x)}<button data-x="${esc(x)}" title="移除">×</button></span>`).join('');
  $('excludeUnchecked').checked = hoe.excludeUnchecked;
}

function renderHoe() {
  renderMatList(); renderMobList(); renderExclude(); schedulePreview();
}

function selectionBody() {
  const names = new Set();
  for (const k of hoe.materials) for (const m of hoe.famByKey.get(k)?.monsters || []) names.add(m.name);
  return {
    materials: [...hoe.materials],
    unchecked: [...hoe.unchecked].filter((n) => names.has(n)),
    exclude: hoe.exclude.join('，'),
    excludeUnchecked: hoe.excludeUnchecked,
  };
}

let previewSeq = 0;
const schedulePreview = debounce(runPreview, 300);
async function runPreview() {
  const my = ++previewSeq;
  const body = selectionBody();
  if (!body.materials.length) { showPreview(null); return; }
  $('previewState').innerHTML = '<span class="spinner"></span>';
  try {
    const r = await api('hoe/preview', body);
    if (my === previewSeq) showPreview(r);
  } catch (e) { if (my === previewSeq) { $('previewState').textContent = ''; toast(e.message, true); } }
}

function showPreview(r) {
  hoe.preview = r;
  $('previewState').textContent = '';
  if (!r) {
    $('statRoutes').textContent = '–'; $('statMinutes').textContent = '–';
    $('conflictWarn').hidden = true; $('targetLine').innerHTML = ''; $('routeList').innerHTML = '';
    $('hoeSummary').textContent = '先选择材料';
    return;
  }
  $('statRoutes').textContent = r.count;
  $('statMinutes').textContent = r.minutes;
  $('conflictWarn').hidden = !r.conflicts.length;
  $('conflictWarn').innerHTML = r.conflicts.length
    ? `<b>${r.conflicts.map(esc).join('、')}</b> 和已勾选的怪物名字有重叠，没法单独排除（锄地一条龙按名字的一部分匹配），含它们的路线仍会跑。`
    : '';
  const autoEx = r.excludes.filter((x) => !hoe.exclude.includes(x));
  $('targetLine').innerHTML = r.targets.length
    ? `打：<b>${r.targets.map(esc).join('、')}</b>` + (autoEx.length ? `<br>另外排除取消勾选的：${autoEx.map(esc).join('、')}` : '')
    : '还没有勾选任何怪物。';
  $('routeList').innerHTML = r.routes.map((x) => `
    <li><div class="rn">${esc(x.name)}<span>${x.seconds ? Math.round(x.seconds / 60 * 10) / 10 + ' 分钟' : ''}</span></div>
    <div class="rm">${x.monsters.map(esc).join('、')}</div></li>`).join('');
  $('hoeSummary').innerHTML = r.count ? `将保存 <b>${r.count}</b> 条路线` : '没有匹配的路线';
}

$('matSearch').addEventListener('input', renderMatList);
$('matList').addEventListener('change', (e) => {
  const key = e.target.closest('.mat-item').dataset.key;
  if (e.target.checked) hoe.materials.add(key); else hoe.materials.delete(key);
  renderMatList(); renderMobList(); schedulePreview();
});
$('mobList').addEventListener('change', (e) => {
  const name = e.target.closest('.mob-item').dataset.name;
  if (e.target.checked) hoe.unchecked.delete(name); else hoe.unchecked.add(name);
  e.target.closest('.mob-item').classList.toggle('off', !e.target.checked);
  schedulePreview();
});
$('hoeClear').onclick = () => {
  if (!hoe.materials.size) { toast('已经没有选中的材料了。'); return; }
  hoe.materials.clear(); hoe.unchecked.clear();
  renderMatList(); renderMobList(); schedulePreview();
  toast('已清空材料选择，点「保存」后生效（配置组会暂停运行）。');
};
$('mobAll').onclick = () => { hoe.unchecked.clear(); renderMobList(); schedulePreview(); };
$('mobNone').onclick = () => {
  for (const k of hoe.materials) for (const m of hoe.famByKey.get(k).monsters) hoe.unchecked.add(m.name);
  renderMobList(); schedulePreview();
};
$('excludeInput').addEventListener('keydown', (e) => {
  if (e.key === 'Enter' || e.key === '，' || e.key === ',') {
    e.preventDefault();
    for (const x of splitList(e.target.value)) if (!hoe.exclude.includes(x)) hoe.exclude.push(x);
    e.target.value = '';
    renderExclude(); schedulePreview();
  } else if (e.key === 'Backspace' && !e.target.value && hoe.exclude.length) {
    hoe.exclude.pop(); renderExclude(); schedulePreview();
  }
});
$('excludeBox').addEventListener('click', (e) => {
  const x = e.target.dataset.x;
  if (x) { hoe.exclude = hoe.exclude.filter((v) => v !== x); renderExclude(); schedulePreview(); }
  else $('excludeInput').focus();
});
$('excludeUnchecked').addEventListener('change', (e) => { hoe.excludeUnchecked = e.target.checked; schedulePreview(); });

$('hoeSave').onclick = async () => {
  const btn = $('hoeSave');
  const group = HOE_GROUP;
  btn.disabled = true;
  try {
    const r = await saveWithBgiCheck('hoe/save', { ...selectionBody(), group, party: $('hoeParty').value.trim(), bagScan: $('hoeBagScan').checked });
    if (!r) return;
    const meta = await api('meta');
    hoeMeta(meta.hoe);
    await hoeLoad();
    if (r.paused) { await afterSaved('已保存', `没有选择任何材料，配置组「${esc(r.group)}」已设为不运行。之后选好材料再保存就会恢复。`); return; }
    const warn = r.conflicts.length ? `<li>注意：${r.conflicts.map(esc).join('、')} 无法单独排除</li>` : '';
    await afterSaved('已保存', `配置组「${esc(r.group)}」已保存，共 <b>${r.count}</b> 条路线。
      <ul><li>打：${r.targets.map(esc).join('、')}</li><li>排除：${r.excludes.map(esc).join('、') || '无'}</li>${warn}</ul>
      在 BetterGI 的调度器里运行这个配置组即可。`);
  } catch (e) { $('modal').hidden = true; toast(e.message, true); }
  finally { btn.disabled = false; }
};

// ============================================================ 启动
async function init() {
  try {
    const meta = await api('meta');
    setBgi(meta.bgiRunning);
    specLoad(meta.spec);
    hoeMeta(meta.hoe);
    await hoeLoad();
    setInterval(pollBgi, 3000);
    watchIcons();
    window.__ready = true;
  } catch (e) {
    toast(e.message, true);
    window.__ready = 'error: ' + e.message;
  }
}
// 供自检使用
window.App = { api, spec, hoe, hoeLoad, selectionBody, runPreview, renderSpec };
init();
