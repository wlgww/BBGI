'use strict';
// 刷取统计。依赖 app.js 里的 api / esc / $ / iconHtml

const statState = { days: 7, data: null, open: new Set() };
const GROUP_COLORS = ['#246bfd', '#18a058', '#f0a020', '#8a5cf6', '#e5484d', '#0ea5b7', '#d9468f', '#64748b'];
const WEEK = ['日', '一', '二', '三', '四', '五', '六'];

function fmtDur(sec, short = false) {
  if (!sec) return short ? '0' : '—';
  const h = Math.floor(sec / 3600), m = Math.round((sec % 3600) / 60);
  if (short) return h ? `${h}h${m ? m + 'm' : ''}` : `${m || 1}m`;
  return h ? `${h} 小时 ${m} 分` : `${m || '不到 1'} 分钟`;
}
function dayKey(s) { return s.slice(0, 10); }
function fmtNum(n) { return Number(n || 0).toLocaleString('zh-CN'); }
function dayLabel(key, withWeek = true) {
  const d = new Date(key + 'T00:00:00');
  const today = new Date(); today.setHours(0, 0, 0, 0);
  const diff = Math.round((today - d) / 86400000);
  const base = diff === 0 ? '今天' : diff === 1 ? '昨天' : `${d.getMonth() + 1}月${d.getDate()}日`;
  return withWeek && diff > 1 ? `${base} 星期${WEEK[d.getDay()]}` : base;
}

async function loadStats() {
  $('statRuns').innerHTML = '<div class="empty">读取中…</div>';
  try {
    statState.data = await api('stats', null, { days: statState.days });
    renderStats();
  } catch (e) { $('statRuns').innerHTML = `<div class="empty">${esc(e.message)}</div>`; }
}

function renderStats() {
  const s = statState.data; if (!s) return;
  const showShort = $('statShort').checked;
  const runs = s.runs.filter((r) => showShort || r.running || r.seconds >= 60 || r.gains.length);

  // 组配色：按总时长排序
  const byGroup = new Map();
  for (const r of runs) byGroup.set(r.group, (byGroup.get(r.group) || 0) + r.seconds);
  const groups = [...byGroup.entries()].sort((a, b) => b[1] - a[1]).map(([g]) => g);
  const color = (g) => GROUP_COLORS[groups.indexOf(g) % GROUP_COLORS.length];

  // 概览
  const total = runs.reduce((a, r) => a + r.seconds, 0);
  const items = s.materials.reduce((a, m) => a + m.count, 0);
  const done = runs.filter((r) => !r.running);
  const avg = done.length ? Math.round(done.reduce((a, r) => a + r.seconds, 0) / done.length) : 0;
  const mora = runs.reduce((a, r) => a + (r.moraReal != null ? r.moraReal : (r.mora || 0)), 0);
  const moraSec = runs.filter((r) => r.moraReal != null || r.mora).reduce((a, r) => a + r.seconds, 0);
  $('statKpis').innerHTML = [
    ['总刷取时长', fmtDur(total), `${groups.length} 个配置组`],
    ['运行次数', `${runs.length} 次`, `平均每次 ${fmtDur(avg)}`],
    ['采到的材料', `${items} 个`, `${s.materials.length} 种`],
    ['摩拉', `约 ${fmtNum(mora)}`, moraSec ? `锄地每小时约 ${fmtNum(Math.round(mora * 3600 / moraSec))}` : '有背包读数的用实际值，没有的按打掉的怪物估算'],
  ].map(([k, v, sub]) => `<div class="card kpi"><span class="muted small">${k}</span><b>${v}</b><span class="muted small">${sub}</span></div>`).join('');

  // 每天的时长（按配置组堆叠）
  const days = [];
  const today = new Date(); today.setHours(0, 0, 0, 0);
  for (let i = statState.days - 1; i >= 0; i--) {
    const d = new Date(today - i * 86400000);
    days.push(`${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`);
  }
  const perDay = new Map(days.map((d) => [d, new Map()]));
  for (const r of runs) { const m = perDay.get(dayKey(r.start)); if (m) m.set(r.group, (m.get(r.group) || 0) + r.seconds); }
  const max = Math.max(60, ...[...perDay.values()].map((m) => [...m.values()].reduce((a, b) => a + b, 0)));
  $('statChart').innerHTML = days.map((d) => {
    const m = perDay.get(d);
    const sum = [...m.values()].reduce((a, b) => a + b, 0);
    const segs = groups.filter((g) => m.get(g)).map((g) =>
      `<i style="height:${(m.get(g) / max) * 100}%;background:${color(g)}" title="${esc(g)}：${fmtDur(m.get(g))}"></i>`).join('');
    return `<div class="day-col${statState.days > 14 ? ' thin' : ''}">
      <span class="day-sum">${sum ? fmtDur(sum, true) : ''}</span>
      <div class="day-bar">${segs}</div>
      <span class="day-lab">${statState.days > 14 ? Number(d.slice(8)) : esc(dayLabel(d, false))}</span>
    </div>`;
  }).join('');
  $('statLegend').innerHTML = groups.map((g) => `<span><i style="background:${color(g)}"></i>${esc(g)} ${fmtDur(byGroup.get(g), true)}</span>`).join('');

  // 收获
  $('statMats').innerHTML = s.materials.map((m) => `
    <div class="gain-card">
      ${iconHtml(m.icon, m.name, 'lg')}
      <div><div class="gain-name">${esc(m.name)}</div>
        <div class="gain-num">+${m.count}</div>
        <div class="muted small">${fmtDur(m.seconds)}${m.seconds ? ` · 每小时约 ${Math.round(m.count * 3600 / m.seconds)} 个` : ''}</div></div>
    </div>`).join('') || '<p class="hint">这段时间还没有数量记录。运行「特产采集」后会显示刷到了什么。</p>';

  // 运行记录：按天分组
  const byDay = new Map();
  for (const r of runs) { const k = dayKey(r.start); if (!byDay.has(k)) byDay.set(k, []); byDay.get(k).push(r); }
  $('statRuns').innerHTML = [...byDay.entries()].map(([d, list]) => `
    <div class="run-day"><b>${esc(dayLabel(d))}</b><span class="muted small">${list.length} 次 · ${fmtDur(list.reduce((a, r) => a + r.seconds, 0))}</span></div>
    ${list.map((r, i) => {
      const unfinished = r.running;
      const status = unfinished ? (d === days[days.length - 1] && i === 0 ? '进行中' : '中断') : fmtDur(r.seconds);
      // 收获摘要：有背包扫描的汇总就用实际增加量，没有就用日志里的拾取次数；最多显示 3 种
      const list = r.gains.length ? r.gains.map((g) => ({ ...g, txt: `+${g.count}`, cls: '' })) : r.picks.map((g) => ({ ...g, txt: `×${g.count}`, cls: ' pick' }));
      const chips = (list.slice(0, 3).map((g) => `<span class="gain${g.cls}">${iconHtml(g.icon, g.name, 'sm')}${esc(g.name)} <b>${g.txt}</b></span>`).join('')
        + (list.length > 3 ? `<span class="muted small">等 ${list.length} 种</span>` : '')) || '<span class="muted small">—</span>';
      const id = `${d}-${i}`;
      const open = statState.open.has(id);
      return `<div class="run-row${r.tasks.length ? ' clickable' : ''}${open ? ' open' : ''}" data-id="${id}">
        <span class="run-time">${esc(r.start.slice(11))}</span>
        <span class="run-group" style="--c:${color(r.group)}">${esc(r.group)}</span>
        <span class="run-dur">${unfinished ? `<span class="warn-text">${status}</span>` : status}</span>
        <span class="run-mora" title="${r.moraReal != null ? '背包里前后两次读到的摩拉之差' : '按打掉的怪物数量估算'}">${r.moraReal != null ? `<b>+${fmtNum(r.moraReal)}</b> 摩拉` : r.mora ? `约 ${fmtNum(r.mora)} 摩拉` : ''}</span>
        <span class="run-gains">${chips}</span>
        <span class="run-more">${r.tasks.length ? `${r.tasks.length} 条路线 <svg viewBox="0 0 24 24"><path d="M6 9l6 6 6-6"/></svg>` : ''}</span>
      </div>      ${open ? `<div class="run-detail">
        ${r.gains.length ? `<p class="hint">上方是背包里实际增加的数量；下面每条路线后面是日志里记下的拾取次数，仅供参考。</p>` : `<p class="hint">下面是日志里记下的拾取次数（一次拾取可能有多个），这个配置组不统计背包里的实际增加量。</p>`}
        ${r.tasks.map((k) => `<div class="task-row">
          <span class="muted small">${esc(k.time)}</span>
          <span class="task-name" title="${esc(k.name)}">${esc(k.name)}</span>
          <span class="task-dur">${k.unfinished ? '<span class="warn-text">未正常结束</span>' : fmtDur(k.seconds)}</span>
          <span class="task-mora">${k.mora ? `约 ${fmtNum(k.mora)} 摩拉` : ''}</span>
          <span class="task-picks">${k.picks.length ? k.picks.map((p) => `${esc(p.name)} ×${p.count}`).join('　') : '<span class="muted">没有拾取</span>'}</span>
        </div>`).join('')}
      </div>` : ''}`;
    }).join('')}`).join('') || '<div class="empty">这段时间没有运行记录。</div>';
}

$('statDays').addEventListener('click', (e) => {
  const b = e.target.closest('button'); if (!b) return;
  statState.days = +b.dataset.d; statState.open.clear();
  $('statDays').querySelectorAll('button').forEach((x) => x.classList.toggle('on', x === b));
  loadStats();
});
$('statShort').addEventListener('change', renderStats);
$('statRuns').addEventListener('click', (e) => {
  const row = e.target.closest('.run-row.clickable'); if (!row) return;
  const id = row.dataset.id;
  if (statState.open.has(id)) statState.open.delete(id); else statState.open.add(id);
  renderStats();
});
$('statReload').onclick = loadStats;
document.querySelectorAll('.tab').forEach((t) => t.addEventListener('click', () => { if (t.dataset.tab === 'stats') loadStats(); }));
window.StatsApp = { loadStats, statState };
