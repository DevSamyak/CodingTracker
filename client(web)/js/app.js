const app = document.getElementById('app')
const sheet = document.getElementById('sheet')
const views = {
  Home: ['dashboard', home],
  Contests: ['emoji_events', contests],
  Rivals: ['sports_martial_arts', rivals],
  Analysis: ['insights', analysis],
}
const number = (n) => (n == null ? '—' : Number(n).toLocaleString('en-US'))
const esc = (value) =>
  String(value ?? '').replace(
    /[&<>"']/g,
    (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c],
  )
function dayKey(offset = 0, base = new Date()) {
  const date = new Date(base)
  date.setDate(date.getDate() + offset)
  return [
    date.getFullYear(),
    String(date.getMonth() + 1).padStart(2, '0'),
    String(date.getDate()).padStart(2, '0'),
  ].join('-')
}
function dateLabel(date) {
  if (!date) return ''
  return new Date(date.length === 10 ? date + 'T12:00:00' : date).toLocaleDateString('en-US', {
    month: 'short',
    day: 'numeric',
    year: 'numeric',
  })
}
function delta(n) {
  return n == null
    ? '—'
    : `<span class="mono ${n < 0 ? 'bad' : 'good'}">${n > 0 ? '+' : ''}${Number(n)}</span>`
}
function logo() {
  return '<span class="logo"><img src="assets/codly.svg" alt="">Codly</span>'
}
function badge(id) {
  return `<svg class="badge" width="20" height="20" viewBox="0 0 24 24" aria-hidden="true">${platforms[id].svg}</svg>`
}
function icon(name) {
  const symbols = {
    settings: '⚙',
    light_mode: '☼',
    dark_mode: '☾',
    arrow_forward: '→',
    north_east: '↗',
    dashboard: '▦',
    emoji_events: '♜',
    insights: '⌁',
    sports_martial_arts: '⚔',
    auto_awesome: '✦',
    show_chart: '↗',
    data_object: '{}',
    sync: '⟳',
    refresh: '⟳',
    verified: '✓',
    close: '×',
    add: '+',
    delete_outline: '−',
    keyboard_arrow_up: '↑',
    keyboard_arrow_down: '↓',
    logout: '↪',
    local_fire_department: '♨',
    track_changes: '◎',
    notifications_none: '♧',
    notifications_active: '✓',
    code: '‹›',
    account_circle: '◉',
    event: '▣',
    offline_pin: '✓',
    cloud_off: '☁',
    verified_user: '✓',
  }
  return `<span class="icon" aria-hidden="true" data-alt="${symbols[name] || '·'}">${name}</span>`
}
function iconButton(action, i, label, value = '') {
  return `<button type="button" class="square quiet" data-action="${action}" data-value="${esc(value)}" aria-label="${esc(label)}" title="${esc(label)}">${icon(i)}</button>`
}
function safeUrl(raw) {
  try {
    const url = new URL(raw)
    if (url.protocol === 'https:') return esc(url.href)
  } catch {}
  return ''
}
function link(url, label, style = 'btn small') {
  const href = safeUrl(url)
  return href
    ? `<a href="${href}" target="_blank" rel="noopener noreferrer" class="${style}">${esc(label)} ${icon('north_east')}</a>`
    : esc(label)
}
function tabs(ids, current, action) {
  return `<div class="tabs">${ids.map((id) => `<button data-action="${action}" data-value="${id}" aria-pressed="${current === id}" class="${id === current ? 'active' : ''}">${id === 'all' ? 'All' : badge(id) + platforms[id].name}</button>`).join('')}</div>`
}
function metric(label, value, ico = '') {
  return `<div class="metric panel">${ico ? icon(ico) : ''}<small>${esc(label)}</small><strong class="mono">${esc(value)}</strong></div>`
}
let toastTimer
function toast(message) {
  const node = document.getElementById('toast')
  node.textContent = message
  node.hidden = false
  clearTimeout(toastTimer)
  toastTimer = setTimeout(() => (node.hidden = true), 4300)
}
function openSheet(title, html, type = '') {
  closeSheet()
  sheet.className = type
  sheet.innerHTML = `<div class="between sheet-head"><h2 id="sheet-title">${esc(title)}</h2>${iconButton('close', 'close', 'Close')}</div>${html}`
  sheet.showModal()
  sheet.scrollTop = 0
}
function closeSheet() {
  state.modalId++
  chart?.destroy()
  chart = null
  if (sheet.open) sheet.close()
  sheet.innerHTML = ''
}
function skeleton(height = 140) {
  return `<div class="skeleton" role="status" aria-label="Loading" style="height:${height}px"></div>`
}
function freshness() {
  if (state.busy) return 'Syncing…'
  if (state.stale || state.error || state.warnings.length) return 'Stale'
  if (!state.syncedAt) return 'Offline'
  const minutes = Math.floor((Date.now() - state.syncedAt) / 60000)
  return minutes ? `Synced ${minutes}m ago` : 'Synced just now'
}
function navbar() {
  const user = state.session.user
  return `<header><div class="shell between">
 ${logo()}
 <nav>${Object.keys(views)
   .map(
     (name) =>
       `<button data-action="view" data-value="${name}" class="${name === state.view ? 'current' : ''}">${icon(views[name][0])}${name}</button>`,
   )
   .join('')}</nav>
 <div class="row user"><button class="quiet" data-action="settings">${safeUrl(user.picture) ? `<img src="${safeUrl(user.picture)}" alt="" referrerpolicy="no-referrer">` : icon('account_circle')}<span>${esc(user.name || user.email)}</span></button>${iconButton('settings', 'settings', 'Settings')}${iconButton('logout', 'logout', 'Sign out')}</div></div></header>`
}
function render() {
  if (!state.session) {
    app.innerHTML = signIn()
    mountGoogle()
    return
  }
  const warning = state.error || [...new Set(state.warnings)].join(' · ')
  app.innerHTML =
    navbar() +
    `<main class="shell dashboard">
 <div class="between wrap heading"><div class="row wrap"><h1>${state.view === 'Home' ? 'Dashboard' : state.view === 'Analysis' ? 'Contest analysis' : state.view}</h1><span class="pill ${freshness() === 'Stale' ? 'warn' : 'good'}"><i class="dot"></i><span id="sync-time">${freshness()}</span></span></div>
 <div class="actions"><button data-action="sync" class="small ${state.busy ? 'spin' : ''}" ${state.busy ? 'disabled' : ''}>${icon('sync')} Sync all</button></div></div>
 ${warning ? `<div class="panel notice row wrap"><span>${esc(warning)}</span><button class="small" data-action="sync">Retry</button></div>` : ''}
 ${views[state.view][1]()}</main>`
  if (state.view === 'Home') setupCarousel()
  animateView()
}
function navigate(view) {
  closeSheet()
  state.view = view
  render()
  window.scrollTo(0, 0)
  if (view === 'Analysis' && !state.history.length && !state.historyLoading) loadHistory()
}
document.addEventListener('click', (event) => {
  const button = event.target.closest('[data-action]')
  if (!button || button.disabled) return
  const { action, value } = button.dataset
  if (action === 'close') return closeSheet()
  if (action === 'theme') {
    config.theme = config.theme === 'dark' ? 'light' : 'dark'
    applyTheme()
    render()
    if (sheet.open) settings()
    return
  }
  if (action === 'retry-login') return restoreSession()
  if (!state.session) return
  if (expired()) return endSession(true)
  if (action === 'settings') return settings()
  if (action === 'accent') return setAccent(value)
  if (action === 'reset') return resetApp()
  const handlers = {
    logout: () => logout(),
    'logout-clear': () => logout(true),
    view: (name) => {
      if (name === 'Analysis' && state.view === 'Home' && coachIds.includes(state.selected)) {
        return openLatest(state.selected)
      }
      navigate(name)
    },
    sync: () => syncAll(true),
    profile: openProfile,
    select: selectProfile,
    goal: setGoal,
    filter: filterContests,
    remind: toggleReminder,
    calendar: downloadCalendar,
    rivalPlatform: chooseRivalPlatform,
    addRival: rivalDialog,
    deleteRival: removeRival,
    coachPlatform: chooseCoachPlatform,
    review: jumpToReview,
    custom: toggleCustom,
    analyze: () => runReview(),
    regenerate: () => runReview(true),
    adapt: () => updateExercise(true),
    progress: () => updateExercise(false),
    retryHistory: loadHistory,
    latest: openLatest,
    move: moveHandle,
    remove: removeHandle,
    clear: clearReports,
  }
  handlers[action]?.(value)
})
sheet.addEventListener('cancel', (event) => {
  event.preventDefault()
  closeSheet()
})
sheet.addEventListener('click', (event) => {
  if (event.target !== sheet) return
  const r = sheet.getBoundingClientRect()
  if (
    event.clientX < r.left ||
    event.clientX > r.right ||
    event.clientY < r.top ||
    event.clientY > r.bottom
  )
    closeSheet()
})
function tick() {
  if (!state.session) return
  if (expired()) return endSession(true)
  const label = document.getElementById('sync-time')
  if (label) label.textContent = freshness()
  updateContests()
  if (state.view === 'Home' && !document.hidden) refreshDailyActivity()
}
applyTheme()
restoreSession()
setInterval(tick, 1000)
document.fonts.load('21px "Material Symbols Rounded"', 'settings').then((fonts) => {
  if (fonts.length) document.documentElement.classList.add('symbols')
})
