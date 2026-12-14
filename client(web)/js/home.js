function profileCard(p) {
  const id = p.platformId
  return `<button class="profile" data-action="profile" data-value="${id}" style="--brand:${platforms[id].color}" aria-pressed="${id === state.selected}">
 <span class="between"><span class="row">${badge(id)} ${platforms[id].name}</span>${icon('north_east')}</span>
 <span class="between"><strong class="mono" data-count="${Number(p.rating) || 0}">${number(p.rating)}</strong><span class="pill">Peak ${number(p.maxRating)}</span></span>
 <span class="between"><span class="handle mono">${esc(p.username)}</span><span>${esc(p.rank || 'Unrated')}</span></span></button>`
}
function home() {
  const ids = state.data.order.filter((id) => state.profiles[id])
  const profile = state.profiles[state.selected] || state.profiles[ids[0]]
  const latest = state.data.reports[state.data.latest]
  return `<section class="reveal"><div class="between wrap"><h2>Connected profiles</h2><button data-action="settings" class="small">${icon('add')} Connect handle / Reorder</button></div>
 ${state.busy && !ids.length ? skeleton(195) : ids.length ? `<div class="profiles" aria-label="Connected profile cards">${ids.map((id) => profileCard(state.profiles[id])).join('')}</div>` : `<div class="panel stack"><h3>Connect your first profile</h3><p>Add a public handle to start tracking your progress.</p><div class="actions"><button class="primary" data-action="settings">Connect handle</button></div></div>`}</section>
 <div class="double reveal">${goalCard()}
 <section class="panel spotlight"><div class="spot"><span class="pill">${icon('auto_awesome')} AI coach</span><h2>${esc(latest?.headline || 'Review your last contest')}</h2>
 <p>${esc(latest?.metrics?.contestName || 'See where you lost time and which problems to revisit.')}</p>
 <button class="primary small" data-action="latest">${latest ? 'View report' : 'Analyze contest'} ${icon('arrow_forward')}</button></div></section></div>
 ${profile ? activityHub(profile) : ''}`
}
function dailyChallenge() {
  const daily = state.potd
  return daily
    ? `<section class="panel stack"><div class="between wrap"><h3 class="row">${badge('leetcode')} Daily challenge</h3><small class="mono">${dateLabel(daily.date)}</small></div><div class="between wrap"><div class="row wrap"><h2>${esc(daily.title)}</h2><span class="pill ${{ Easy: 'good', Medium: 'warn', Hard: 'bad' }[daily.difficulty] || ''}">${esc(daily.difficulty)}</span></div>${link(daily.url, 'Solve on LeetCode')}</div></section>`
    : state.busy
      ? skeleton(110)
      : '<div class="panel between"><p>Daily challenge unavailable.</p><button data-action="sync">Retry</button></div>'
}
function activityHub(profile) {
  const ids = state.data.order.filter((id) => state.profiles[id])
  return `<section class="stack" id="hub"><div class="between wrap"><h2>Activity Hub</h2>${tabs(ids, profile.platformId, 'select')}</div>
 <div class="hub">${metric('Problems solved', number(profile.problemsSolved), 'verified')}${metric('Contests attended', number(profile.totalContests), 'emoji_events')}${metric('Total submissions', submissionCount(profile), 'code')}${heatmap(state.activity[profile.platformId] || {})}</div>
 ${profile.platformId === 'leetcode' ? dailyChallenge() : ''}</section>`
}
function setupCarousel() {
  const list = document.querySelector('.profiles')
  if (!list) return
  const selected = list.querySelector('[aria-pressed=true]') || list.firstElementChild
  list.scrollLeft = selected.offsetLeft - list.offsetLeft - (list.clientWidth - selected.offsetWidth) / 2
  // Keep the activity numbers in step with a touch swipe without recreating the carousel.
  list.addEventListener('scrollend', () => {
    if (!list.isConnected || list.scrollWidth <= list.clientWidth) return
    const center = list.scrollLeft + list.clientWidth / 2
    const distance = (card) =>
      Math.abs(card.offsetLeft - list.offsetLeft + card.offsetWidth / 2 - center)
    const active = [...list.children].sort((a, b) => distance(a) - distance(b))[0]
    if (active.dataset.value === state.selected) return
    state.selected = active.dataset.value
    for (const card of list.children) card.setAttribute('aria-pressed', card === active)
    document.getElementById('hub').outerHTML = activityHub(state.profiles[state.selected])
  })
}
function submissionCount(p) {
  const missing =
    (['codechef', 'atcoder'].includes(p.platformId) && !p.totalSubmissions) ||
    (p.platformId === 'codechef' && p.totalSubmissions === p.problemsSolved)
  return missing ? '—' : number(p.totalSubmissions)
}
function selectProfile(id) {
  state.selected = id
  render()
}
function totalOn(key) {
  return Object.values(state.activity).reduce(
    (sum, days) => sum + Number(days[key] || 0),
    state.data.manual[key] || 0,
  )
}
function goalCard() {
  const solved = totalOn(dayKey()),
    target = state.data.goal
  let streak = 0
  const start = solved ? 0 : 1
  while (totalOn(dayKey(-start - streak)) > 0) streak++
  return `<section class="panel stack" id="goal"><div class="between wrap"><h2 class="row"><span class="warn">${icon('local_fire_department')}</span>${streak} day streak</h2><button data-action="solve" class="small">+1 solve</button></div>
 <div class="between"><span class="row">${icon('track_changes')} Daily goal</span><strong class="mono">${solved} / ${target}</strong></div>
 ${progress(solved, target)}<div class="between wrap"><small>Daily target</small><div class="tabs">${[1, 2, 3, 5].map((n) => `<button class="${target === n ? 'active' : ''}" data-action="goal" data-value="${n}">${n}</button>`).join('')}</div></div></section>`
}
function progress(value, total) {
  const pct = Math.min(100, Math.round((100 * value) / (total || 1)))
  return `<div class="progress" role="progressbar" aria-valuenow="${pct}" aria-label="Progress"><i style="--progress:${pct}%"></i></div>`
}
function setGoal(n) {
  state.data.goal = Number(n)
  saveState()
  document.getElementById('goal').outerHTML = goalCard()
}
function logSolve() {
  const today = dayKey()
  state.data.manual[today] = (state.data.manual[today] || 0) + 1
  setGoal(state.data.goal)
  if (totalOn(today) === state.data.goal) celebrate()
}
document.addEventListener('pointerover', (e) => {
  if (e.target.dataset.label) document.getElementById('day-info').textContent = e.target.dataset.label
})
let profileRounds = []
async function openProfile(id) {
  selectProfile(id)
  const p = state.profiles[id]
  const path = profilePath(id, p.username)
  openSheet(
    platforms[id].name + ' · @' + p.username,
    `<div class="stack"><div class="report-stats profile-stats">${metric('Rating', number(p.rating))}${metric('Peak', number(p.maxRating))}${metric('Solved', number(p.problemsSolved))}${metric('Contests', number(p.totalContests))}</div><h3>Rating history</h3><div id="plot">${skeleton(220)}</div><h3>Past contests</h3><div id="rounds">${skeleton(185)}</div></div>`,
  )
  const version = state.modalId
  const [ratings, history] = await Promise.allSettled([
    request(path + '/rating-history'),
    fetchHistory(id, p.username),
  ])
  if (version !== state.modalId) return
  const retry = `<button data-action="profile" data-value="${id}">Retry</button>`
  document.getElementById('plot').innerHTML = ratings.value
    ? '<div class="graph"><canvas id="ratings" aria-label="Rating history"></canvas></div>'
    : retry
  drawRatings(ratings.value?.points || [])
  profileRounds = history.value || []
  document.getElementById('rounds').innerHTML = history.reason
    ? retry
    : profileRounds
        .map(
          (round, i) =>
            `<div class="item"><div><b>${esc(round.event)}</b><p>${dateLabel(round.date)} · Rank ${round.place ? '#' + number(round.place) : '—'}</p></div><div class="actions">${delta(round.ratingChange)}${coachIds.includes(id) ? `<button data-action="review" data-value="${i}" class="small primary">Analyze</button>` : ''}</div></div>`,
        )
        .join('') || '<p>No contests recorded yet.</p>'
}
