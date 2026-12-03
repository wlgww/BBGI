'use strict';
// 锄大地页面。依赖 app.js 里的 api / esc / $ / toast / saveWithBgiCheck / afterSaved

const daily = { loaded: false, orig: '', data: null, regions: [] };
const D_FIELDS = ['dParty', 'dWalker', 'dHurry', 'dTravel', 'dElite', 'dMonster', 'dPickup', 'dKazuha', 'dScan', 'dFightTimeout', 'dMaxMinutes', 'dExclude', 'dSort', 'dBagScan'];

function dailySnapshot() {
  return JSON.stringify(D_FIELDS.map((id) => { const el = $(id); return el.type === 'checkbox' ? el.checked : el.value.trim(); })
    .concat(daily.regions.filter((r) => r.on).map((r) => r.name)));
}
function dailyRenderState() {
  const changed = daily.orig && dailySnapshot() !== daily.orig;
  const on = daily.regions.filter((r) => r.on);
  $('dRoutes').textContent = daily.regions.length ? `已选 ${on.length} 个地区，${on.reduce((a, r) => a + r.routes, 0)} 条路线` : '';
  $('dailyState').innerHTML = changed ? '有改动，记得保存'
    : daily.data && daily.data.paused ? '配置组目前暂停，保存后恢复运行'
    : daily.data && daily.data.exists ? '已保存，在 BetterGI 调度器里运行「锄大地」' : '还没创建，保存后会新建「锄大地」配置组';
}
// 已选地区按顺序排在前面，可以上下移动；未选的地区在下面，点一下加入末尾
function renderRegions() {
  const byOrder = $('dSort').value === '地区顺序';
  const sel = daily.regions.filter((r) => r.on), rest = daily.regions.filter((r) => !r.on);
  $('dRegions').innerHTML = `
    <div class="region-order">${sel.map((r, i) => `
      <div class="region-item${byOrder ? ' draggable' : ''}" data-name="${esc(r.name)}" ${byOrder ? 'draggable="true" title="拖动调整顺序"' : ''}>
        ${byOrder ? '<span class="drag-handle">⋮⋮</span>' : ''}
        <b class="region-no">${byOrder ? i + 1 : '•'}</b><span class="region-name">${esc(r.name)}</span><small>${r.routes} 条</small>
        <button class="icon-btn small" data-act="off" title="不刷这个地区">✕</button>
      </div>`).join('') || '<p class="hint">还没有选择地区。</p>'}</div>
    ${rest.length ? `<div class="region-rest"><span class="muted small">不刷：</span>${rest.map((r) => `<button class="region-chip" data-act="on" data-name="${esc(r.name)}">＋ ${esc(r.name)}<small>${r.routes}</small></button>`).join('')}</div>` : ''}
    <p class="hint">${byOrder ? '拖动地区调整先后：先刷 1 号，再刷 2 号……每个地区里收益高的路线先跑。' : '当前按收益高低在所有已选地区里挑路线；想按地区先后刷，把「路线顺序」改成「按我排的地区顺序」。'}</p>`;
}
function moveRegion(name, dir) {
  const arr = daily.regions;
  const i = arr.findIndex((r) => r.name === name);
  let j = i;
  do { j += dir; } while (j >= 0 && j < arr.length && !arr[j].on);
  if (j < 0 || j >= arr.length) return;
  [arr[i], arr[j]] = [arr[j], arr[i]];
}
async function dailyLoad() {
  let d;
  try { d = await api('daily'); } catch (e) { toast(e.message, true); return; }
  daily.data = d;
  daily.regions = (d.regions || []).map((r) => ({ ...r }));
  $('dailyNotInstalled').hidden = d.installed;
  $('dHurry').innerHTML = [''].concat(d.hurryAvatars).map((a) => `<option value="${esc(a)}">${a ? esc(a) : '不使用'}</option>`).join('');
  $('dPickup').innerHTML = d.pickupModes.map((m) => `<option>${esc(m)}</option>`).join('');
  $('dSort').innerHTML = d.sorts.map((s) => `<option value="${esc(s.value)}">${esc(s.label)}</option>`).join('');
  $('dParty').value = d.party; $('dWalker').value = d.walker; $('dHurry').value = d.hurry;
  $('dTravel').value = d.travel; $('dElite').value = d.elite; $('dMonster').value = d.monster;
  $('dPickup').value = d.pickup; $('dKazuha').checked = d.kazuha; $('dScan').value = d.scanSeconds; $('dMaxMinutes').value = d.maxMinutes || 0; $('dFightTimeout').value = d.fightTimeout;
  $('dExclude').value = d.exclude; $('dSort').value = d.sort; $('dBagScan').checked = d.bagScan;
  renderRegions();
  daily.orig = dailySnapshot();
  dailyRenderState();
}

D_FIELDS.forEach((id) => { $(id).addEventListener('input', dailyRenderState); $(id).addEventListener('change', dailyRenderState); });
$('dRegions').addEventListener('click', (e) => {
  const b = e.target.closest('[data-act]'); if (!b) return;
  const name = b.closest('[data-name]').dataset.name;
  const act = b.dataset.act;
  const arr = daily.regions;
  if (act === 'off') arr.find((r) => r.name === name).on = false;
  else if (act === 'on') {
    // 加到已选地区的末尾
    const i = arr.findIndex((r) => r.name === name); const [r] = arr.splice(i, 1); r.on = true;
    let last = -1; arr.forEach((x, k) => { if (x.on) last = k; });
    arr.splice(last + 1, 0, r);
  }
  renderRegions(); dailyRenderState();
});
$('dSort').addEventListener('change', renderRegions);

// 拖动排序：把拖动的地区放到目标地区的上方或下方
let dragName = null;
$('dRegions').addEventListener('dragstart', (e) => {
  const it = e.target.closest('.region-item.draggable'); if (!it) return;
  dragName = it.dataset.name;
  e.dataTransfer.effectAllowed = 'move';
  e.dataTransfer.setData('text/plain', dragName);
  setTimeout(() => it.classList.add('dragging'), 0);
});
$('dRegions').addEventListener('dragend', () => {
  dragName = null;
  document.querySelectorAll('.region-item').forEach((x) => x.classList.remove('dragging', 'drop-before', 'drop-after'));
});
$('dRegions').addEventListener('dragover', (e) => {
  const it = e.target.closest('.region-item.draggable'); if (!it || !dragName) return;
  e.preventDefault();
  const r = it.getBoundingClientRect(), after = e.clientY > r.top + r.height / 2;
  document.querySelectorAll('.region-item').forEach((x) => x.classList.remove('drop-before', 'drop-after'));
  if (it.dataset.name !== dragName) it.classList.add(after ? 'drop-after' : 'drop-before');
});
$('dRegions').addEventListener('drop', (e) => {
  const it = e.target.closest('.region-item.draggable'); if (!it || !dragName) return;
  e.preventDefault();
  const target = it.dataset.name; if (target === dragName) return;
  const r = it.getBoundingClientRect(), after = e.clientY > r.top + r.height / 2;
  const arr = daily.regions;
  const [moved] = arr.splice(arr.findIndex((x) => x.name === dragName), 1);
  const ti = arr.findIndex((x) => x.name === target);
  arr.splice(after ? ti + 1 : ti, 0, moved);
  dragName = null;
  renderRegions(); dailyRenderState();
});

$('dailySave').onclick = async () => {
  const regions = daily.regions.filter((r) => r.on).map((r) => r.name);
  if (!regions.length) { toast('请至少选择一个地区。', true); return; }
  const btn = $('dailySave'); btn.disabled = true;
  const body = {
    party: $('dParty').value.trim(), walker: $('dWalker').value, hurry: $('dHurry').value, travel: $('dTravel').value,
    elite: $('dElite').value, monster: $('dMonster').value, pickup: $('dPickup').value,
    kazuha: $('dKazuha').checked, scanSeconds: $('dScan').value, maxMinutes: $('dMaxMinutes').value || '0', fightTimeout: $('dFightTimeout').value, exclude: $('dExclude').value,
    sort: $('dSort').value, regions, bagScan: $('dBagScan').checked,
  };
  const existed = daily.data && daily.data.exists;
  try {
    const r = await saveWithBgiCheck('daily/save', body);
    if (!r) return;
    await dailyLoad();
    await afterSaved('已保存', `配置组「${esc(r.group)}」已${existed ? '更新' : '创建'}。
      <ul><li>地区：${regions.map(esc).join('、')}，可选路线 ${r.routes} 条</li>
      <li>目标：精英 ${r.elite}、小怪 ${r.monster}</li>${r.maxMinutes ? `<li>最长运行 ${r.maxMinutes} 分钟</li>` : ''}</ul>
      在 BetterGI 的调度器里运行「锄大地」即可。`);
  } catch (e) { $('modal').hidden = true; toast(e.message, true); }
  finally { btn.disabled = false; }
};

document.querySelectorAll('.tab').forEach((t) => t.addEventListener('click', () => {
  if (t.dataset.tab === 'daily' && !daily.loaded) { daily.loaded = true; dailyLoad(); }
}));
window.DailyApp = { daily, dailyLoad };
